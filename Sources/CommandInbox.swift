import Foundation

/// Lets the `rgb` command-line tool use the running menu bar app's Bluetooth link.
///
/// The tool drops a folder into the inbox holding an `args` file (one argument per line).
/// This runs the command and writes `out`, `err` and `code` back into the same folder.
@MainActor
final class CommandInbox {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/RzerRGB/jobs", isDirectory: true)

    private let model: LightingModel
    private var source: DispatchSourceFileSystemObject?
    private var handled = Set<String>()

    init(model: LightingModel) {
        self.model = model
        let files = FileManager.default
        try? files.createDirectory(at: Self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Anything left from an earlier run has nobody waiting for it.
        for stale in (try? files.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)) ?? [] {
            try? files.removeItem(at: stale)
        }
        let descriptor = open(Self.directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func scan() {
        let files = FileManager.default
        for job in (try? files.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)) ?? [] {
            let name = job.lastPathComponent
            // The tool builds the folder under a dotted name and renames it once `args` is complete.
            guard !name.hasPrefix("."), !handled.contains(name),
                  let text = try? String(contentsOf: job.appendingPathComponent("args"), encoding: .utf8) else { continue }
            handled.insert(name)
            let arguments = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            Task {
                let result = await model.runCommand(arguments)
                try? result.out.write(to: job.appendingPathComponent("out"), atomically: true, encoding: .utf8)
                try? result.err.write(to: job.appendingPathComponent("err"), atomically: true, encoding: .utf8)
                try? "\(result.code)".write(to: job.appendingPathComponent("code"), atomically: true, encoding: .utf8)
            }
        }
    }
}
