import Foundation

/// A short technical log of the latest run, in ~/Library/Logs/Fang. It never leaves the Mac.
final class Log {
    static let shared = Log()
    private let queue = DispatchQueue(label: "fang.log")
    private var handle: FileHandle?
    private var lines = 0

    private init() {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Fang", isDirectory: true)
        let file = folder.appendingPathComponent("mouse.log")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: file.path, contents: nil)
        handle = try? FileHandle(forWritingTo: file)
    }

    func add(_ text: String) {
        let time = Date().timeIntervalSince1970
        queue.async {
            guard self.lines < 3000 else { return }
            self.lines += 1
            let line = String(format: "%.3f ", time) + text + "\n"
            try? self.handle?.write(contentsOf: Data(line.utf8))
        }
    }
}
