import Foundation

/// Unpacks a downloaded zip before its signature can be checked, so within limits of size and time.
public enum Unpack {
    public enum Failure: LocalizedError {
        case tooLarge, tooSlow, damaged

        public var errorDescription: String? {
            switch self {
            case .tooLarge: "The download is too large."
            case .tooSlow: "Unpacking the download took too long."
            case .damaged: "The download could not be unpacked."
            }
        }
    }

    /// `maxSize` is how many bytes the files may take together. After a failure the folder may hold a part of them.
    public static func zip(_ file: URL, to folder: URL, maxSize: Int, timeout: Duration = .seconds(60)) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, folder.path]
        try unzip.run()
        defer {
            // Nothing may be written any more once the caller removes the folder. `waitUntilExit` could wait forever here:
            // after the sleep below this may be another thread than the one that started the process.
            if unzip.isRunning {
                kill(unzip.processIdentifier, SIGKILL)
                for _ in 0..<500 where unzip.isRunning { usleep(10_000) }
            }
        }
        let end = ContinuousClock.now + timeout
        while unzip.isRunning {
            guard size(of: folder) <= maxSize else { throw Failure.tooLarge }
            guard .now < end else { throw Failure.tooSlow }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard unzip.terminationStatus == 0 else { throw Failure.damaged }
        guard size(of: folder) <= maxSize else { throw Failure.tooLarge }
    }

    private static func size(of folder: URL) -> Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        // A file that is still being written may be gone a moment later; the next look counts it.
        return files?.reduce(0) { $0 + ((try? ($1 as? URL)?.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } ?? 0
    }
}
