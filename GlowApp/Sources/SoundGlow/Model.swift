import AppKit
import ScreenCaptureKit
import SwiftUI

struct Palette: Identifiable, Equatable {
    let id: String
    let name: String
    let colors: [String]

    static let presets: [Palette] = [
        // Saturated values; the engine adds a black stripe to every cover.
        Palette(id: "warm", name: "Warm", colors: ["#FF2D2D", "#FF8C00", "#FFD400"]),
        Palette(id: "cool", name: "Cool", colors: ["#1E40FF", "#8A2BE2", "#00B4FF"]),
        Palette(id: "aurora", name: "Aurora", colors: ["#00C853", "#00E5C0", "#7CFC00"]),
        Palette(id: "candy", name: "Candy", colors: ["#FF4FA3", "#B14CFF", "#4CC9FF"]),
    ]
}

struct HomePodDevice: Identifiable, Hashable, Decodable {
    let id: String
    let name: String
    let address: String
    let model: String
}

struct SourceApp: Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
}

@MainActor
final class AppModel: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var glowEnabled: Bool { didSet { persist() } }
    @Published var paletteID: String { didSet { persist() } }
    @Published var customColors: [String] { didSet { persist() } }
    @Published var deviceAddress: String { didSet { persist() } }
    @Published var sourceBundleID: String { didSet { persist() } }  // "" = all apps
    @Published var pythonPath: String { didSet { persist() } }

    @Published var devices: [HomePodDevice] = []
    @Published var apps: [SourceApp] = []
    @Published var isScanning = false
    @Published var isStreaming = false
    @Published var status = "Idle"
    @Published var log: [String] = []

    private var engine: EngineProcess?
    private var capture: AudioCapture?

    init() {
        glowEnabled = defaults.object(forKey: "glowEnabled") as? Bool ?? true
        paletteID = defaults.string(forKey: "paletteID") ?? "candy"
        customColors = defaults.stringArray(forKey: "customColors") ?? ["#FF2D55", "#FFCC00", "#34C759"]
        deviceAddress = defaults.string(forKey: "deviceAddress") ?? ""
        sourceBundleID = defaults.string(forKey: "sourceBundleID") ?? ""
        pythonPath = defaults.string(forKey: "pythonPath") ?? Paths.defaultPython
        writeState()
        append("launch: python=\(pythonPath) engine=\(Paths.engineScript)")
        DispatchQueue.main.async { [weak self] in self?.scanDevices() }
    }

    var activeColors: [String] {
        if paletteID == "custom" { return customColors }
        return Palette.presets.first { $0.id == paletteID }?.colors ?? Palette.presets[0].colors
    }

    private func persist() {
        defaults.set(glowEnabled, forKey: "glowEnabled")
        defaults.set(paletteID, forKey: "paletteID")
        defaults.set(customColors, forKey: "customColors")
        defaults.set(deviceAddress, forKey: "deviceAddress")
        defaults.set(sourceBundleID, forKey: "sourceBundleID")
        defaults.set(pythonPath, forKey: "pythonPath")
        writeState()
    }

    /// The engine watches this file and pushes a new cover when it changes.
    private func writeState() {
        let state: [String: Any] = ["glow": glowEnabled, "colors": activeColors]
        guard let data = try? JSONSerialization.data(withJSONObject: state) else { return }
        try? FileManager.default.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
        try? data.write(to: Paths.stateFile, options: .atomic)
    }

    func append(_ line: String) {
        log.append(line)
        Paths.writeLog(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    // MARK: Discovery

    private let discovery = Discovery()

    /// Bonjour in-app first (this is what makes macOS ask for Local Network access),
    /// then the Python scanner as a fallback.
    func scanDevices() {
        guard !isScanning else { return }
        isScanning = true
        status = "Looking for HomePods…"
        discovery.scan { [weak self] found in
            Task { @MainActor in
                guard let self else { return }
                self.append("bonjour: \(found.map { "\($0.name) \($0.address) \($0.model)" })")
                if found.contains(where: { $0.model.hasPrefix("AudioAccessory") }) {
                    self.applyScan(found)
                } else {
                    self.pythonScan()
                }
            }
        }
    }

    private func pythonScan() {
        EngineProcess.runScan(python: pythonPath, script: Paths.engineScript) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let found):
                    self.append("pyatv: \(found.map { "\($0.name) \($0.address) \($0.model)" })")
                    self.applyScan(found)
                case .failure(let err):
                    self.isScanning = false
                    self.status = "Scan failed: \(err.localizedDescription)"
                    self.append("scan: \(err.localizedDescription)")
                }
            }
        }
    }

    private func applyScan(_ found: [HomePodDevice]) {
        isScanning = false
        // Mac computers advertise AirPlay too; HomePods are AudioAccessory*.
        devices = found.filter { $0.model.hasPrefix("AudioAccessory") }
        if !devices.contains(where: { $0.address == deviceAddress }) {
            deviceAddress = devices.first?.address ?? ""
        }
        status = devices.isEmpty
            ? "No HomePod found. Allow Local Network for Sound Glow in System Settings → Privacy & Security."
            : "Idle"
    }

    func loadApps() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let me = Bundle.main.bundleIdentifier
            var seen = Set<String>()
            apps = content.applications
                .filter { !$0.applicationName.isEmpty && $0.bundleIdentifier != me }
                .filter { seen.insert($0.bundleIdentifier).inserted }
                .map { SourceApp(bundleID: $0.bundleIdentifier, name: $0.applicationName) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            status = "Allow Screen & System Audio Recording for Sound Glow in System Settings"
            append("apps: \(error.localizedDescription)")
        }
    }

    // MARK: Streaming

    func start() async {
        guard !isStreaming else { return }
        guard !deviceAddress.isEmpty else { status = "Choose a HomePod first"; return }
        writeState()
        let name = apps.first { $0.bundleID == sourceBundleID }?.name ?? "Mac"
        let engine = EngineProcess(
            python: pythonPath, script: Paths.engineScript,
            arguments: ["stream", "--host", deviceAddress, "--state", Paths.stateFile.path, "--name", name])
        let id = ObjectIdentifier(engine)
        do {
            // Events from an engine that was already replaced (Stop then quick Start) are ignored.
            try engine.start(
                onLine: { [weak self] line in Task { @MainActor in
                    guard let self, self.isCurrent(id) else { return }
                    self.handleEngine(line)
                } },
                onExit: { [weak self] code in Task { @MainActor in
                    guard let self else { return }
                    guard self.isCurrent(id) else { self.append("previous engine exited (\(code))"); return }
                    self.engineExited(code)
                } })
            let capture = AudioCapture(fd: engine.inputFD)
            self.engine = engine
            self.capture = capture
            isStreaming = true
            status = "Connecting…"
            try await capture.start(bundleID: sourceBundleID.isEmpty ? nil : sourceBundleID)
        } catch {
            status = "Could not start: \(error.localizedDescription)"
            append("start: \(error.localizedDescription)")
            stop()
        }
    }

    private func isCurrent(_ id: ObjectIdentifier) -> Bool {
        engine.map(ObjectIdentifier.init) == id
    }

    func stop() {
        // Order matters: the capture must stop writing before the engine closes the pipe fd.
        capture?.stop()
        capture = nil
        engine?.terminate()
        engine = nil
        isStreaming = false
        if status.hasPrefix("Streaming") || status == "Connecting…" { status = "Idle" }
    }

    private func handleEngine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String
        else { append(line); return }
        append(line)
        switch event {
        case "streaming": status = "Streaming to \(obj["device"] as? String ?? "HomePod")"
        case "error": status = "Error: \(obj["message"] as? String ?? "unknown")"
        default: break
        }
    }

    private func engineExited(_ code: Int32) {
        append("engine exited (\(code))")
        capture?.stop()
        capture = nil
        engine = nil
        isStreaming = false
        if !status.hasPrefix("Error") { status = "Idle" }
    }
}

enum Paths {
    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoundGlow", isDirectory: true)
    }
    static var stateFile: URL { supportDir.appendingPathComponent("state.json") }
    static var logFile: URL { supportDir.appendingPathComponent("app.log") }

    static func writeLog(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: logFile) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: logFile)
        }
    }

    /// Bundled copy inside the .app, else the repo copy recorded at build time.
    static var engineScript: String {
        if let bundled = Bundle.main.path(forResource: "glow_engine", ofType: "py") { return bundled }
        return repoRoot + "/engine/glow_engine.py"
    }
    static var defaultPython: String { repoRoot + "/.venv/bin/python" }
    static var repoRoot: String {
        Bundle.main.object(forInfoDictionaryKey: "SGRepoPath") as? String
            ?? FileManager.default.currentDirectoryPath
    }
}

extension Color {
    init(hex: String) {
        let v = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let n = UInt64(v, radix: 16) ?? 0
        self.init(.sRGB,
                  red: Double((n >> 16) & 0xFF) / 255,
                  green: Double((n >> 8) & 0xFF) / 255,
                  blue: Double(n & 0xFF) / 255)
    }

    /// Always "#RRGGBB": wide-gamut (P3) picks can fall outside 0...1 in sRGB, so clamp.
    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}
