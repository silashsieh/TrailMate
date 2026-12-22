import ArgumentParser

@main
enum EntryPoint {
    static func main() {
        TrailMateCommand.main(NegativeNumbers.protect(Array(CommandLine.arguments.dropFirst())))
    }
}
