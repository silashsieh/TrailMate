import ArgumentParser

@main
enum EntryPoint {
    static func main() {
        StandardStreams.prepare()
        TrailMateCommand.main(NegativeNumbers.protect(Array(CommandLine.arguments.dropFirst())))
    }
}
