import Foundation

// swift-argument-parser reads every argument that starts with "-" as an option,
// so `teleport 37.77 -122.42` would fail with "Unknown option '-122.42'". The
// usual answer, a "--" separator, also turns a later --json into a coordinate.
// Instead the leading "-" of anything that looks like a number is swapped for
// U+2212 before parsing, and swapped back as the value reaches its command.
// Coordinates pasted with a typographic minus work for the same reason.
enum NegativeNumbers {
    static func protect(_ arguments: [String]) -> [String] {
        arguments.map { argument in
            guard argument.wholeMatch(of: /-[0-9.][-+0-9.,eE\s]*/) != nil else { return argument }
            return "\u{2212}" + argument.dropFirst()
        }
    }

    static func restore(_ argument: String) -> String {
        argument.replacingOccurrences(of: "\u{2212}", with: "-")
    }
}
