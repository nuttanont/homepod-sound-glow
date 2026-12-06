import Foundation

/// Runs engine/glow_engine.py. Audio goes in on stdin; JSON events come out on stdout.
final class EngineProcess {
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private var buffer = Data()
    private var stdinClosed = false
    private let lock = NSLock()

    var inputFD: Int32 { stdinPipe.fileHandleForWriting.fileDescriptor }

    init(python: String, script: String, arguments: [String]) {
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-u", script] + arguments
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stdoutPipe
    }

    /// `onExit` fires once, after stdout hit EOF (so the last lines, such as a final
    /// error, have been delivered) and the process has exited.
    func start(onLine: @escaping (String) -> Void, onExit: @escaping (Int32) -> Void) throws {
        let process = self.process
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            if chunk.isEmpty {  // EOF: the engine closed stdout, i.e. it is exiting
                handle.readabilityHandler = nil
                if !self.buffer.isEmpty {
                    onLine(String(decoding: self.buffer, as: UTF8.self))
                    self.buffer.removeAll()
                }
                DispatchQueue.global().async {
                    process.waitUntilExit()
                    onExit(process.terminationStatus)
                }
                return
            }
            self.buffer.append(chunk)
            while let nl = self.buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: self.buffer[..<nl], as: UTF8.self)
                self.buffer.removeSubrange(...nl)
                if !line.isEmpty { onLine(line) }
            }
        }
        try process.run()
    }

    /// Close stdin so the engine sees EOF and tears the AirPlay session down itself.
    /// Escalate to SIGTERM (handled by the engine) and then SIGKILL only if it hangs.
    /// Call only after the audio writer has stopped using `inputFD`.
    func terminate() {
        lock.lock()
        if !stdinClosed {
            stdinClosed = true
            try? stdinPipe.fileHandleForWriting.close()
        }
        lock.unlock()
        let process = self.process
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }

    static func runScan(python: String, script: String,
                        completion: @escaping (Result<[HomePodDevice], Error>) -> Void) {
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = [script, "scan"]
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { completion(.failure(error)); return }
        // Read while it runs: a full pipe would otherwise block the child forever.
        DispatchQueue.global().async {
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            Paths.writeLog("pyatv scan exit=\(p.terminationStatus) output: " + String(decoding: data.suffix(2000), as: UTF8.self))
            struct Reply: Decodable { let devices: [HomePodDevice] }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                if let r = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)) {
                    completion(.success(r.devices)); return
                }
            }
            completion(.failure(NSError(domain: "SoundGlow", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "engine returned no device list (check Python path in General)"])))
        }
    }
}
