import Foundation

// `open` adds -psn_/-NS* arguments in some launch paths; ignore them.
var arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") && !$0.hasPrefix("-NS") }

// The `rgb` wrapper passes a file to receive the exit code, because `open` does not forward it.
var exitFile: String?
if let index = arguments.firstIndex(of: "--exit-file"), index + 1 < arguments.count {
    exitFile = arguments[index + 1]
    arguments.removeSubrange(index...(index + 1))
}

if arguments.isEmpty || arguments == ["--demo"] {
    // Launched as an app (double-click or login item): live in the menu bar.
    // `--demo` shows the app with a made-up keyboard and touches no real one: for a look around, or screenshots.
    LightingModel.demo = !arguments.isEmpty
    RzerRGBApp.main()
} else if arguments.first == "--snapshot", arguments.count >= 2 {
    // Development aid: `--snapshot out.png [exercise|paint]` draws the panel to a file.
    let path = arguments[1]
    let script = arguments.dropFirst(2).first
    MainActor.assumeIsolated { renderSnapshot(to: path, script: script) }
} else {
    Task {
        let code = await runCLI(arguments)
        if let exitFile { try? "\(code)".write(toFile: exitFile, atomically: true, encoding: .utf8) }
        exit(code)
    }
    dispatchMain()
}
