import Foundation

// Preference domains for tests, from a fixed set of names that every run uses
// again. cfprefsd keeps a file open for each domain it has seen, so a new name
// per test ends with no app on the Mac able to save its settings.
@MainActor
enum TestDefaults {
    // Names come back into use as late as possible, because something a test
    // left running may still write to its domain for a moment.
    private static let namesBeforeReuse = 100
    private static var created = 0
    private static var free: [String] = []

    // The name of an empty domain that no other test is using.
    static func checkOut() -> String {
        let name: String
        if created >= namesBeforeReuse, !free.isEmpty {
            name = free.removeFirst()
        } else {
            created += 1
            name = "com.sh.TrailMate.Tests.\(created)"
        }
        clear(name)
        return name
    }

    static func checkIn(_ name: String) {
        clear(name)
        free.append(name)
    }

    private static func clear(_ name: String) {
        UserDefaults.standard.removePersistentDomain(forName: name)
    }
}
