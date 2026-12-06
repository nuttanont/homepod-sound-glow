import SwiftUI

enum SettingsTab: String, CaseIterable {
    case audio = "Audio", glow = "Glow", general = "General"
    var icon: String {
        switch self {
        case .audio: return "hifispeaker.2"
        case .glow: return "light.max"
        case .general: return "gearshape"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var tab: SettingsTab = .glow

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        VStack(spacing: 4) {
                            Image(systemName: t.icon).font(.system(size: 22))
                            Text(t.rawValue).font(.callout)
                        }
                        .frame(width: 72, height: 58)
                        .foregroundStyle(tab == t ? Color.primary : Color.secondary)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(tab == t ? Color.primary.opacity(0.1) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
            Divider()
            Group {
                switch tab {
                case .audio: AudioTab()
                case .glow: GlowTab()
                case .general: GeneralTab()
                }
            }
            .padding(20)
        }
        .frame(width: 460)
        .navigationTitle(tab.rawValue)
    }
}

// MARK: Glow

struct GlowTab: View {
    @EnvironmentObject var model: AppModel
    @State private var editingCustom = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sound Glow").font(.title3.weight(.semibold))
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Light up the HomePods")
                        Text("Colors the light on top while streaming.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $model.glowEnabled).toggleStyle(.switch).labelsHidden()
                }
                .padding(14)
                Divider().padding(.horizontal, 14)
                HStack(spacing: 0) {
                    ForEach(Palette.presets) { p in
                        Swatch(name: p.name, selected: model.paletteID == p.id) {
                            StripeCircle(colors: p.colors)
                        } action: { model.paletteID = p.id }
                        .frame(maxWidth: .infinity)
                    }
                    Swatch(name: "Custom", selected: model.paletteID == "custom") {
                        if model.paletteID == "custom" {
                            StripeCircle(colors: model.customColors)
                        } else {
                            ZStack {
                                Circle().fill(AngularGradient(
                                    colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                                    center: .center))
                                Image(systemName: "plus").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                    } action: {
                        model.paletteID = "custom"
                        editingCustom = true
                    }
                    .frame(maxWidth: .infinity)
                    .popover(isPresented: $editingCustom, arrowEdge: .bottom) { CustomEditor() }
                }
                .padding(.vertical, 16)
                .disabled(!model.glowEnabled)
                .opacity(model.glowEnabled ? 1 : 0.45)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))

            Text("Needs HomePod software 27.2 and Sound Glow turned on in the Home app. Turning it off takes effect the next time playback starts.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StripeCircle: View {
    let colors: [String]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, hex in Color(hex: hex) }
        }
        .clipShape(Circle())
    }
}

struct Swatch<Content: View>: View {
    let name: String
    let selected: Bool
    @ViewBuilder let content: () -> Content
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                content()
                    .frame(width: 44, height: 44)
                    .padding(3)
                    .overlay(Circle().stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
                Text(name)
                    .font(.callout)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct CustomEditor: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom colors").font(.headline)
            HStack(spacing: 14) {
                ForEach(Array(model.customColors.indices), id: \.self) { i in
                    // Bounds-checked: SwiftUI may still read a removed index during an update.
                    ColorPicker("", selection: Binding(
                        get: { i < model.customColors.count ? Color(hex: model.customColors[i]) : .white },
                        set: { if i < model.customColors.count { model.customColors[i] = $0.hexString } }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }
                Spacer()
                Button { if model.customColors.count < 5 { model.customColors.append("#FFFFFF") } } label: {
                    Image(systemName: "plus")
                }.disabled(model.customColors.count >= 5)
                Button { if model.customColors.count > 1 { model.customColors.removeLast() } } label: {
                    Image(systemName: "minus")
                }.disabled(model.customColors.count <= 1)
            }
            StripeCircle(colors: model.customColors).frame(width: 60, height: 60)
                .frame(maxWidth: .infinity)
            Text("Changes apply to the HomePod right away while streaming.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 280)
    }
}

// MARK: Audio

struct AudioTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Stream").font(.title3.weight(.semibold))
            Form {
                HStack {
                    Picker("HomePod", selection: $model.deviceAddress) {
                        if model.devices.isEmpty { Text("None found").tag("") }
                        ForEach(model.devices) { d in Text(d.name).tag(d.address) }
                    }
                    Button { model.scanDevices() } label: {
                        if model.isScanning { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(model.isScanning)
                }
                HStack {
                    Picker("Play from", selection: $model.sourceBundleID) {
                        Text("All apps").tag("")
                        ForEach(model.apps) { a in Text(a.name).tag(a.bundleID) }
                    }
                    Button { Task { await model.loadApps() } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .disabled(model.isStreaming)

            HStack {
                Button {
                    if model.isStreaming { model.stop() } else { Task { await model.start() } }
                } label: {
                    Label(model.isStreaming ? "Stop" : "Start streaming",
                          systemImage: model.isStreaming ? "stop.fill" : "play.fill")
                        .frame(minWidth: 140)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            Text("Keep the Mac's own sound output on its speakers (not AirPlay) and turn it down. Sound Glow sends the HomePod audio itself, about 2 seconds behind.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            if model.devices.isEmpty { model.scanDevices() }
            if model.apps.isEmpty { await model.loadApps() }
        }
    }
}

// MARK: General

struct GeneralTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("General").font(.title3.weight(.semibold))
            Form {
                TextField("Python", text: $model.pythonPath)
                LabeledContent("Engine", value: Paths.engineScript)
                    .lineLimit(1).truncationMode(.middle)
            }
            HStack {
                Text("Log").font(.headline)
                Spacer()
                Button("Show state folder") { NSWorkspace.shared.open(Paths.supportDir) }
            }
            ScrollView {
                Text(model.log.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 150)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        }
    }
}
