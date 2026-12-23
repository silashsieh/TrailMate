import Foundation
import Security
import Testing
@testable import TrailMate

// The installer against temporary directories. No test may use the live link
// path, and none can raise a password prompt: the administrator path runs the
// same script without the privileges.
struct CommandLineToolInstallerTests {
    private final class Fixture {
        let root: URL
        let app: URL
        let link: URL
        var installer: CommandLineToolInstaller

        // The awkward name proves that paths reach the shell as plain data.
        init(linkFolder: String = "usr/local/bin") throws {
            root = URL(fileURLWithPath: "/tmp/TrailMate-Tests-\(UUID().uuidString)", isDirectory: true)
            app = root.appendingPathComponent("My $(touch pwned) \"Apps\" 'n' `x`/TrailMate.app")
            link = root.appendingPathComponent(linkFolder).appendingPathComponent("trailmate")
            try Self.makeTool(in: app)
            installer = CommandLineToolInstaller(appURL: app, linkURL: link)
            installer.runAsAdministrator = { _, _ in
                Issue.record("asked for administrator rights")
                return .cancelled
            }
        }

        deinit {
            _ = try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: link.deletingLastPathComponent().path)
            try? FileManager.default.removeItem(at: root)
        }

        static func makeTool(in app: URL) throws {
            let helpers = app.appendingPathComponent("Contents/Helpers")
            try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
            FileManager.default.createFile(
                atPath: helpers.appendingPathComponent("trailmate").path, contents: Data("tool".utf8),
                attributes: [.posixPermissions: 0o755])
        }

        func makeLinkFolder() throws {
            try FileManager.default.createDirectory(
                at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        var destination: String? { try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) }
    }

    @Test func testsNeverSeeTheLiveLink() {
        #expect(CommandLineToolInstaller.installedURL.path == "/usr/local/bin/trailmate")
        #expect(CommandLineToolInstaller.live.linkURL != CommandLineToolInstaller.installedURL)
    }

    @Test func theAppContainsTheToolItOffersToInstall() {
        let tool = CommandLineToolInstaller.live.toolURL
        #expect(tool.path == Bundle.main.bundleURL.path + "/Contents/Helpers/trailmate")
        #expect(FileManager.default.isExecutableFile(atPath: tool.path))
    }

    @Test func installCreatesTheFolderAndLinkAndUninstallRemovesTheLink() async throws {
        let fixture = try Fixture()
        #expect(fixture.installer.status == .notInstalled)

        try await fixture.installer.install()
        #expect(fixture.installer.status == .installed)
        #expect(fixture.destination == fixture.installer.toolURL.path)
        #expect(try String(contentsOf: fixture.link, encoding: .utf8) == "tool")

        // Again, over the link it made.
        try await fixture.installer.install()
        #expect(fixture.installer.status == .installed)

        try await fixture.installer.uninstall()
        #expect(fixture.installer.status == .notInstalled)
        #expect(FileManager.default.isExecutableFile(atPath: fixture.installer.toolURL.path))
        try await fixture.installer.uninstall()

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)
        #expect(!leftovers.contains("pwned"))
        #expect(!FileManager.default.fileExists(atPath: "pwned"))
    }

    // Without its own entitlements file the tool would get those of an app,
    // the identity among them, which only a provisioning profile may back.
    @Test func theToolDoesNotClaimAnAppsIdentity() throws {
        var code: SecStaticCode?
        var information: CFDictionary?
        #expect(SecStaticCodeCreateWithPath(CommandLineToolInstaller.live.toolURL as CFURL, [], &code) == errSecSuccess)
        #expect(SecCodeCopySigningInformation(
            try #require(code), SecCSFlags(rawValue: kSecCSRequirementInformation), &information) == errSecSuccess)
        let fields = try #require(information as? [String: Any])
        let entitlements = fields[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        #expect(entitlements?["com.apple.application-identifier"] == nil)
    }

    @Test func linkIntoAnotherCopyIsReplaced() async throws {
        let fixture = try Fixture()
        try fixture.makeLinkFolder()
        let other = fixture.root.appendingPathComponent("TrailMate 2.app")
        try Fixture.makeTool(in: other)
        let target = other.path + "/Contents/Helpers/trailmate"
        try FileManager.default.createSymbolicLink(atPath: fixture.link.path, withDestinationPath: target)
        #expect(fixture.installer.status == .linkedToOtherCopy(path: target))

        try await fixture.installer.install()
        #expect(fixture.installer.status == .installed)
        #expect(FileManager.default.isExecutableFile(atPath: target))
    }

    @Test func movingTheAppBreaksTheLinkUntilItIsInstalledAgain() async throws {
        let fixture = try Fixture()
        try await fixture.installer.install()
        let old = fixture.installer.toolURL.path
        let moved = fixture.root.appendingPathComponent("Moved.app")
        try FileManager.default.moveItem(at: fixture.app, to: moved)

        fixture.installer = CommandLineToolInstaller(appURL: moved, linkURL: fixture.link)
        #expect(fixture.installer.status == .linkedToMissingCopy(path: old))

        try await fixture.installer.install()
        #expect(fixture.installer.status == .installed)
    }

    @Test(arguments: ["file", "folder", "link", "dangling link"])
    func anythingElseAtThePathIsLeftAlone(kind: String) async throws {
        let fixture = try Fixture()
        try fixture.makeLinkFolder()
        let manager = FileManager.default
        switch kind {
        case "file": try Data("mine".utf8).write(to: fixture.link)
        case "folder": try manager.createDirectory(at: fixture.link, withIntermediateDirectories: false)
        case "link": try manager.createSymbolicLink(atPath: fixture.link.path, withDestinationPath: "/usr/bin/true")
        default: try manager.createSymbolicLink(atPath: fixture.link.path, withDestinationPath: "/nowhere/trailmate")
        }
        let before = try manager.attributesOfItem(atPath: fixture.link.path) as NSDictionary
        let installer = fixture.installer
        #expect(installer.status == .occupied)

        let refusal = CommandLineToolInstaller.Problem.occupied(path: fixture.link.path)
        await #expect(throws: refusal) { try await installer.install() }
        await #expect(throws: refusal) { try await installer.uninstall() }

        #expect(try manager.attributesOfItem(atPath: fixture.link.path) as NSDictionary == before)
        if kind == "folder" { #expect(try manager.contentsOfDirectory(atPath: fixture.link.path).isEmpty) }
    }

    // The password prompt can stay open long enough for the path to change, so
    // the script has to refuse on its own.
    @Test func scriptRefusesWhatAppearedAfterTheCheck() async throws {
        let fixture = try Fixture()
        try fixture.makeLinkFolder()
        let link = fixture.link
        fixture.installer.runAsUser = { script, arguments in
            try Data("mine".utf8).write(to: link)
            return try await ScriptProcess.run(script, arguments: arguments)
        }
        let installer = fixture.installer
        await #expect(throws: CommandLineToolInstaller.Problem.occupied(path: link.path)) {
            try await installer.install()
        }
        #expect(try String(contentsOf: link, encoding: .utf8) == "mine")
    }

    // MARK: - Where the app runs from

    @Test func translocatedDiskImageAndIncompleteAppsAreRefused() async throws {
        let fixture = try Fixture()
        let translocated = CommandLineToolInstaller(
            appURL: URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/1234/d/TrailMate.app"),
            linkURL: fixture.link)
        await #expect(throws: CommandLineToolInstaller.Problem.translocated) { try await translocated.install() }

        let onDiskImage = CommandLineToolInstaller(
            appURL: fixture.app, linkURL: fixture.link, isOnReadOnlyVolume: { _ in true })
        await #expect(throws: CommandLineToolInstaller.Problem.readOnlyVolume) { try await onDiskImage.install() }

        let incomplete = CommandLineToolInstaller(
            appURL: fixture.root.appendingPathComponent("Empty.app"), linkURL: fixture.link)
        await #expect(throws: CommandLineToolInstaller.Problem.toolMissing) { try await incomplete.install() }

        #expect(fixture.installer.status == .notInstalled)
        #expect(!fixture.installer.isOnReadOnlyVolume(fixture.app))
    }

    // MARK: - Administrator rights

    @Test func administratorIsAskedOnlyWhenTheFolderIsProtected() async throws {
        let fixture = try Fixture()
        try fixture.makeLinkFolder()
        let folder = fixture.link.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        fixture.installer.runAsUser = { _, _ in
            Issue.record("tried without administrator rights")
            return .cancelled
        }
        fixture.installer.runAsAdministrator = { script, arguments in
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder) }
            return try await ScriptProcess.run(script, arguments: arguments)
        }

        try await fixture.installer.install()
        #expect(fixture.installer.status == .installed)
        try await fixture.installer.uninstall()
        #expect(fixture.installer.status == .notInstalled)

        fixture.installer.runAsAdministrator = { _, _ in .cancelled }
        let installer = fixture.installer
        await #expect(throws: CommandLineToolInstaller.Problem.cancelled) { try await installer.install() }
        #expect(fixture.installer.status == .notInstalled)
    }

    // The real AppleScript, minus the clause that raises the prompt: proves
    // that it hands every argument to the shell unchanged and that the exit
    // code can be read back.
    @Test func administratorScriptPassesArgumentsAndExitCodeThrough() async throws {
        let clause = " with prompt (item 1 of argv) with administrator privileges"
        let lines = ScriptProcess.administratorScript.map { $0.replacingOccurrences(of: clause, with: "") }
        #expect(lines != ScriptProcess.administratorScript)
        let awkward = #"a "b" 'c' $HOME `id` \ ü"#
        let script = #"[ "$1" = "$2" ] || exit 9; echo "said no" >&2; exit 73"#

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = lines.flatMap { ["-e", $0] } + ["prompt", "/bin/sh", "-c", script, "sh", awkward, awkward]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        #expect(ScriptProcess.result(fromAppleScriptError: text) == .finished(code: 73, message: "said no"))
    }

    @Test func dismissedPromptIsACancellation() {
        #expect(ScriptProcess.result(fromAppleScriptError: "0:112: execution error: User canceled. (-128)") == .cancelled)
        #expect(ScriptProcess.result(fromAppleScriptError: "odd") == .finished(code: 1, message: "odd"))
    }

    // Seen on macOS 27.0.1, where osascript logs to the same stream.
    @Test func logLinesBeforeTheErrorAreNotShown() {
        let log = "2026-12-23 14:56:54.328 osascript[1:2] [xprotect] Rule path is not accessible\n"
        #expect(ScriptProcess.result(fromAppleScriptError: log + "159:186: execution error: said no (73)\n")
            == .finished(code: 73, message: "said no"))
        #expect(ScriptProcess.result(fromAppleScriptError: log + "0:112: execution error: User canceled. (-128)\n") == .cancelled)
    }

    // MARK: - MCP registration

    @Test func mcpRegistrationNamesTheInstalledCommand() throws {
        let data = Data(MCPRegistration.json().utf8)
        let document = try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
        #expect(document == ["mcpServers": ["trailmate": ["command": "/usr/local/bin/trailmate", "args": ["mcp"]]]])
        #expect(!MCPRegistration.json().contains(#"\/"#))
    }
}
