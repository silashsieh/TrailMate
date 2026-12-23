import Darwin

// Makes the three descriptors every program expects safe to rely on, whatever
// the caller did with them. Has to run before anything else is opened.
enum StandardStreams {
    static func prepare() {
        // The number of a stream that was closed at launch goes to whatever is
        // opened next. That would be TrailMate's socket, and a message printed
        // to the stream would arrive there as a command. open() always takes
        // the lowest free number, so each one is filled in its turn.
        for descriptor in STDIN_FILENO...STDERR_FILENO where fcntl(descriptor, F_GETFD) == -1 {
            _ = open("/dev/null", O_RDWR)
        }
        // A reader that went away shows up as a failed write. Otherwise it
        // would end the tool at its first note, before the command is sent.
        signal(SIGPIPE, SIG_IGN)
    }
}
