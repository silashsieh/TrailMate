import Foundation

// Puts the `trailmate` command on the user's PATH, the way VS Code installs
// `code`: a symlink in /usr/local/bin to the tool inside this app, so the tool
// is updated whenever the app is. Runs only when the user clicks the button in
// Settings, and only ever creates, replaces, or removes a link of its own.
nonisolated struct CommandLineToolInstaller: Sendable {
    enum Status: Equatable {
        case notInstalled
        case installed
        // A TrailMate link, but into another copy of the app, such as a second
        // build. Safe to replace.
        case linkedToOtherCopy(path: String)
        // A TrailMate link to where no TrailMate is any more: the app was
        // moved, renamed, or deleted. Safe to replace.
        case linkedToMissingCopy(path: String)
        // Someone else's file, folder, or link. Never touched.
        case occupied
    }

    enum Problem: Error, Equatable, LocalizedError {
        case translocated
        case readOnlyVolume
        case toolMissing
        case occupied(path: String)
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .translocated:
                return String(localized: "macOS is running TrailMate from a temporary location. Move TrailMate to the Applications folder, open it from there, and try again.")
            case .readOnlyVolume:
                return String(localized: "TrailMate is running from a disk image. Drag it to the Applications folder, open it from there, and try again.")
            case .toolMissing:
                return String(localized: "This copy of TrailMate does not contain the command-line tool. Download TrailMate again.")
            case .occupied(let path):
                return String(localized: "\(path) already exists and does not belong to TrailMate, so it was left alone. Move or rename it, and try again.")
            case .cancelled:
                return String(localized: "Administrator approval was cancelled. Nothing was changed.")
            case .failed(let reason):
                return String(localized: "The command-line tool could not be changed: \(reason)")
            }
        }
    }

    // Runs a script with arguments, and reports how it ended.
    typealias ScriptRunner = @Sendable (_ script: String, _ arguments: [String]) async throws -> ScriptProcess.Result

    let appURL: URL
    let linkURL: URL
    var isOnReadOnlyVolume: @Sendable (URL) -> Bool = {
        (try? $0.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }
    var runAsUser: ScriptRunner = ScriptProcess.run
    var runAsAdministrator: ScriptRunner = ScriptProcess.runAsAdministrator

    static let installedURL = URL(fileURLWithPath: "/usr/local/bin/trailmate")

    static var live: CommandLineToolInstaller {
        var linkURL = installedURL
        #if DEBUG
        // A test host must not be able to change the Mac it runs on, even if a
        // UI test clicks the button.
        if UITestSupport.isTesting {
            linkURL = AppProcessConfiguration.current.runtimePaths.rootDirectory
                .appendingPathComponent("bin/trailmate", isDirectory: false)
        }
        #endif
        return CommandLineToolInstaller(appURL: Bundle.main.bundleURL, linkURL: linkURL)
    }

    var toolURL: URL {
        appURL.appendingPathComponent(Self.toolPathInApp, isDirectory: false)
    }

    var status: Status {
        // Neither call follows the link, so a dangling one is still seen.
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path) else {
            let exists = (try? FileManager.default.attributesOfItem(atPath: linkURL.path)) != nil
            return exists ? .occupied : .notInstalled
        }
        guard target.hasSuffix(".app/" + Self.toolPathInApp) else { return .occupied }
        if target == toolURL.path { return .installed }
        // This one does follow the link.
        return FileManager.default.fileExists(atPath: linkURL.path)
            ? .linkedToOtherCopy(path: target) : .linkedToMissingCopy(path: target)
    }

    func install() async throws {
        // A link into either place would stop working as soon as the app quits
        // or the image is ejected.
        guard !appURL.path.contains("/AppTranslocation/") else { throw Problem.translocated }
        guard !isOnReadOnlyVolume(appURL) else { throw Problem.readOnlyVolume }
        guard FileManager.default.isExecutableFile(atPath: toolURL.path) else { throw Problem.toolMissing }
        try await run(Self.installScript)
    }

    func uninstall() async throws {
        try await run(Self.uninstallScript)
    }

    // MARK: - Scripts

    private static let toolPathInApp = "Contents/Helpers/trailmate"
    private static let occupiedExitCode: Int32 = 73

    // One script serves both the plain and the administrator path, and checks
    // the link itself: the password prompt can stay open for minutes, so what
    // the app saw before it may no longer be true. `ln` runs without -f, so
    // anything that appears in between makes it fail rather than be replaced.
    // $1 is the tool and $2 the link.
    private static let removeOwnLinkScript = """
        set -eu
        if [ -L "$2" ]; then
          case "$(/usr/bin/readlink "$2")" in
            *.app/\(toolPathInApp)) /bin/rm -f "$2" ;;
            *) exit \(occupiedExitCode) ;;
          esac
        elif [ -e "$2" ]; then
          exit \(occupiedExitCode)
        fi

        """
    private static let uninstallScript = removeOwnLinkScript
    private static let installScript = removeOwnLinkScript + """
        umask 022
        /bin/mkdir -p "$(/usr/bin/dirname "$2")"
        /bin/ln -s "$1" "$2"
        """

    private func run(_ script: String) async throws {
        // Checked here as well, so that a hopeless attempt does not ask for a
        // password first.
        if status == .occupied { throw Problem.occupied(path: linkURL.path) }
        let runner = canWriteLink ? runAsUser : runAsAdministrator
        let result = try await runner(script, [toolURL.path, linkURL.path])
        switch result {
        case .finished(0, _): return
        case .finished(Self.occupiedExitCode, _): throw Problem.occupied(path: linkURL.path)
        case .finished(let code, let message): throw Problem.failed(message.isEmpty ? "exit \(code)" : message)
        case .cancelled: throw Problem.cancelled
        }
    }

    // /usr/local/bin does not exist on a fresh Mac, so ask the closest folder
    // that does.
    private var canWriteLink: Bool {
        var folder = linkURL.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: folder.path), folder.path != "/" {
            folder.deleteLastPathComponent()
        }
        return FileManager.default.isWritableFile(atPath: folder.path)
    }
}
