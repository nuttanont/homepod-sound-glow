import CoreMedia
import Foundation
import ScreenCaptureKit

/// Captures one app's audio (or all apps) with ScreenCaptureKit and writes it to
/// a file descriptor as an endless 16-bit stereo WAV stream.
final class AudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    static let sampleRate = 48_000
    private let fd: Int32
    private let queue = DispatchQueue(label: "soundglow.audio")
    private var stream: SCStream?
    private var silenceTimer: DispatchSourceTimer?
    private var lastAudio = DispatchTime.now()
    private var closed = false
    /// Unwritten tail of the last chunk; kept so the WAV stream never loses frame alignment.
    private var pending = Data()

    init(fd: Int32) {
        self.fd = fd
        // Never block: if the engine is not reading yet (still connecting), audio is
        // dropped instead of stalling this queue, so stop() can always return promptly.
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }

    func start(bundleID: String?) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw NSError(domain: "SoundGlow", code: 2, userInfo: [NSLocalizedDescriptionKey: "No display to attach capture to"])
        }
        let filter: SCContentFilter
        if let bundleID {
            guard let app = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else {
                throw NSError(domain: "SoundGlow", code: 3, userInfo: [NSLocalizedDescriptionKey: "Source app is not running"])
            }
            filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        } else {
            let me = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        }

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Self.sampleRate
        config.channelCount = 2
        // Video is required by the API; keep it as small and slow as possible.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        queue.sync { writeWAVHeader() }
        try await stream.startCapture()
        self.stream = stream
        startSilenceTimer()
    }

    /// After this returns nothing writes to the fd again, so the caller may close it.
    func stop() {
        silenceTimer?.cancel()
        silenceTimer = nil
        queue.sync { closed = true; pending.removeAll() }
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, !closed else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0,
              let desc = sampleBuffer.formatDescription?.audioStreamBasicDescription else { return }
        var pcm = [Int16](repeating: 0, count: frames * 2)
        try? sampleBuffer.withAudioBufferList { list, _ in
            let isFloat = desc.mFormatFlags & kAudioFormatFlagIsFloat != 0
            guard isFloat else { return }
            if list.count >= 2 {  // non-interleaved: one buffer per channel
                guard let l = list[0].mData?.assumingMemoryBound(to: Float.self),
                      let r = list[1].mData?.assumingMemoryBound(to: Float.self) else { return }
                for i in 0..<frames {
                    pcm[2 * i] = Self.toInt16(l[i])
                    pcm[2 * i + 1] = Self.toInt16(r[i])
                }
            } else if list.count == 1, let p = list[0].mData?.assumingMemoryBound(to: Float.self) {
                let ch = max(1, Int(desc.mChannelsPerFrame))
                for i in 0..<frames {
                    pcm[2 * i] = Self.toInt16(p[i * ch])
                    pcm[2 * i + 1] = Self.toInt16(p[i * ch + (ch > 1 ? 1 : 0)])
                }
            }
        }
        lastAudio = .now()
        pcm.withUnsafeBytes { writeAll($0) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("SoundGlow capture stopped: \(error)")
    }

    // MARK: Output

    private static func toInt16(_ v: Float) -> Int16 {
        Int16(max(-1, min(1, v)) * 32_767)
    }

    /// The engine must get a steady stream; fill gaps (paused app) with silence.
    private func startSilenceTimer() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        let chunkMs = 20
        let silence = [Int16](repeating: 0, count: Self.sampleRate * chunkMs / 1000 * 2)
        t.schedule(deadline: .now(), repeating: .milliseconds(chunkMs))
        t.setEventHandler { [weak self] in
            guard let self, !self.closed else { return }
            if DispatchTime.now().uptimeNanoseconds - self.lastAudio.uptimeNanoseconds > 100_000_000 {
                silence.withUnsafeBytes { self.writeAll($0) }
            }
        }
        t.resume()
        silenceTimer = t
    }

    private func writeWAVHeader() {
        var h = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { h.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { h.append(contentsOf: $0) } }
        let rate = UInt32(Self.sampleRate)
        h.append(contentsOf: Array("RIFF".utf8)); u32(0xFFFF_FFFF)
        h.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(2)
        u32(rate); u32(rate * 4); u16(4); u16(16)
        h.append(contentsOf: Array("data".utf8)); u32(0xFFFF_FFFF - 36)
        h.withUnsafeBytes { writeAll($0) }
    }

    /// Runs on `queue`. Writes a whole chunk or drops it; a partially written chunk
    /// is finished before anything new is sent.
    private func writeAll(_ bytes: UnsafeRawBufferPointer) {
        guard !closed, bytes.count > 0 else { return }
        if !pending.isEmpty {
            let done = pending.withUnsafeBytes { write(from: $0) }
            if done < 0 { return }
            pending.removeFirst(done)
            if !pending.isEmpty { return }  // pipe still full: drop this chunk
        }
        let done = write(from: bytes)
        if done >= 0 && done < bytes.count {
            pending = Data(bytes[done...])
        }
    }

    /// Returns bytes written (0 when the pipe is full), or -1 after a fatal error.
    private func write(from bytes: UnsafeRawBufferPointer) -> Int {
        guard var p = bytes.baseAddress else { return 0 }
        var written = 0
        while written < bytes.count {
            let n = Darwin.write(fd, p, bytes.count - written)
            if n > 0 { written += n; p += n; continue }
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN { break }
            closed = true  // engine gone (EPIPE) or fd closed
            return -1
        }
        return written
    }
}
