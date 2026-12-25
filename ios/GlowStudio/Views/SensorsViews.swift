import SwiftUI

/// Sensorer og brytere i Automatisering: temperatur, lysnivå, batteri, følsomhet og eget knappeoppsett.
struct SensorsSection: View {
    @EnvironmentObject var hue: HueStore
    @State private var snap: SensorSnapshot?
    @State private var message: String?
    @State private var setup: HueSensor?

    var body: some View {
        Section {
            if let snap {
                if snap.sensors.isEmpty {
                    Text(String(localized: "No sensors or switches found on the Bridge. Add them in the Hue app and they will show up here."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(snap.sensors) { s in row(s, snap) }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(Theme.warm) }
        } header: { Text(String(localized: "Sensors and switches")) }
        footer: { Text(String(localized: "See temperature, light level and battery, set how sensitive the motion sensor should be, and decide what each button on the switch does. Everything is stored on the Bridge.")) }
        .task(id: hue.demo) {
            // Rolig oppdatering mens siden er åpen, så bevegelse og temperatur er ferske
            while !Task.isCancelled {
                snap = await hue.loadSensors()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .sheet(item: $setup) { s in
            if let snap { ButtonSetupSheet(sensor: s, snap: snap) { msg in message = msg; Task { self.snap = await hue.loadSensors() } } }
        }
    }

    private static func look(_ k: HueSensor.Kind) -> (String, Color) {
        switch k {
        case .motion: return ("figure.walk.motion", Color(hex: "5EC8FF"))
        case .contact: return ("door.left.hand.closed", Color(hex: "FFC15E"))
        case .toggleSwitch: return ("switch.2", Color(hex: "B28CFF"))
        }
    }

    private func chip(_ text: String, _ color: Color = .primary) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3).background(Color.white.opacity(0.08), in: Capsule())
    }

    @ViewBuilder private func row(_ s: HueSensor, _ snap: SensorSnapshot) -> some View {
        let (symbol, tint) = Self.look(s.kind)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                IconBadge(symbol: symbol, color: s.kind == .toggleSwitch || s.enabled ? tint : .gray, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.name).font(.headline)
                    Text(s.product).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if s.kind != .toggleSwitch {
                    Toggle("", isOn: Binding(get: { s.enabled }, set: { on in
                        Task {
                            do { try await hue.setSensorEnabled(s, on); message = nil } catch { message = error.localizedDescription }
                            self.snap = await hue.loadSensors()
                        }
                    })).labelsHidden()
                } else {
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    switch s.kind {
                    case .motion:
                        if s.motion { chip(String(localized: "Motion now"), .green) }
                        else if let a = Sensors.ago(s.changed) { chip(String(localized: "Motion \(a)")) }
                        if let t = s.temp { chip(t.formatted(.number.precision(.fractionLength(1))) + " °C") }
                        if let l = s.lux { chip("\(Sensors.lightWord(l)) · \(Int(l.rounded())) lux") }
                    case .contact:
                        chip((s.open ? String(localized: "Opened") : String(localized: "Closed")) + (Sensors.ago(s.changed).map { " · \($0)" } ?? ""),
                             s.open ? .orange : .primary)
                    case .toggleSwitch:
                        if let b = s.buttons.filter({ $0.updated != nil }).max(by: { ($0.updated ?? "") < ($1.updated ?? "") }) {
                            chip(String(localized: "Last pressed: \(Sensors.buttonLabel(s.model, b.control)) \(Sensors.ago(b.updated) ?? "")"))
                        }
                    }
                    if let b = s.battery {
                        chip(String(localized: "Battery \(b) %") + (s.batteryLow ? String(localized: " – replace soon") : ""), s.batteryLow ? .red : .primary)
                    }
                }
            }
            if s.kind == .motion, let mx = s.sensMax, mx > 0 {
                SensitivityRow(sensor: s, max: mx) { n in
                    Task {
                        do { try await hue.setSensitivity(s, n); message = String(localized: "Sensitivity saved to the Bridge.") }
                        catch { message = error.localizedDescription }
                        self.snap = await hue.loadSensors()
                    }
                }
                Text(String(localized: "Low sensitivity suits a hallway with pets, high suits rooms where you sit still."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if s.kind == .toggleSwitch {
                let n = s.buttons.filter { b in s.v1Num.map { snap.rules[ButtonKey(sensor: $0, control: b.control)] != nil } ?? false }.count
                Text(n > 0 ? String(localized: "\(n) buttons set up in Glow Studio · tap to change") : String(localized: "Tap to choose what each button does"))
                    .font(.caption).foregroundStyle(Theme.accent)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { if s.kind == .toggleSwitch { Haptics.tap(); setup = s } }
    }
}

private struct SensitivityRow: View {
    let sensor: HueSensor
    let max: Int
    let onDone: (Int) -> Void
    @State private var v: Double = 0
    var body: some View {
        HStack {
            Text(String(localized: "Sensitivity")).font(.subheadline).foregroundStyle(.secondary)
            Slider(value: $v, in: 0...Double(max), step: 1, onEditingChanged: { editing in
                if !editing, Int(v) != sensor.sensitivity { onDone(Int(v)) }
            })
            Text(Sensors.sensitivityWord(Int(v), max)).font(.subheadline).frame(minWidth: 70, alignment: .trailing)
        }
        .onAppear { v = Double(sensor.sensitivity ?? 0) }
    }
}

struct ButtonSetupSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let sensor: HueSensor
    let snap: SensorSnapshot
    let done: (String) -> Void
    @State private var action: [Int: String] = [:]
    @State private var room: [Int: String] = [:]
    @State private var scene: [Int: String] = [:]
    @State private var pause = true
    @State private var busy = false
    @State private var error: String?

    private var rooms: [HueRoom] { hue.rooms.filter { ScheduleCodec.v1Number($0.idV1) != nil } }
    private var hue2: [(id: String, on: Bool)] { Sensors.hueBehaviors(snap.behaviors, device: sensor.device) }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(sensor.buttons, id: \.control) { b in
                    Section(Sensors.buttonLabel(sensor.model, b.control)) {
                        Picker(String(localized: "Does"), selection: Binding(get: { action[b.control] ?? "hue" }, set: { action[b.control] = $0 })) {
                            ForEach(Sensors.actionKeys, id: \.self) { Text(Sensors.actionText($0)).tag($0) }
                        }
                        let a = action[b.control] ?? "hue"
                        if a != "hue" && a != "alloff" {
                            Picker(String(localized: "Room"), selection: Binding(get: { room[b.control] ?? "" }, set: { room[b.control] = $0; scene[b.control] = nil })) {
                                ForEach(rooms) { r in Text(r.name).tag(ScheduleCodec.v1Number(r.idV1) ?? "") }
                            }
                        }
                        if a == "scene" {
                            let rid = rooms.first { ScheduleCodec.v1Number($0.idV1) == room[b.control] }?.id
                            Picker(String(localized: "Scene"), selection: Binding(get: { scene[b.control] ?? "" }, set: { scene[b.control] = $0 })) {
                                Text("–").tag("")
                                ForEach(hue.scenes.filter { $0.groupId == rid && ScheduleCodec.v1Number($0.idV1) != nil }) { sc in
                                    Text(sc.name).tag(ScheduleCodec.v1Number(sc.idV1) ?? "")
                                }
                            }
                        }
                    }
                }
                Section {
                    if hue2.contains(where: { $0.on }) {
                        Toggle(String(localized: "Pause the Hue app setup for this switch, so the buttons don't do two things at once."), isOn: $pause)
                            .font(.footnote)
                    } else if !hue2.isEmpty {
                        Text(String(localized: "The Hue app setup for this switch is paused.")).font(.footnote).foregroundStyle(.secondary)
                        Button(String(localized: "Give back to the Hue app")) { run(restore: true) }
                    } else {
                        Text(String(localized: "Buttons you don't change keep doing what they do today.")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if sensor.v1Num == nil {
                        Text(String(localized: "The Bridge doesn't support button setup for this switch.")).font(.footnote).foregroundStyle(.red)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle(sensor.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button(String(localized: "Save")) { run(restore: false) }.disabled(sensor.v1Num == nil) }
                }
            }
            .onAppear {
                for b in sensor.buttons {
                    let cur = sensor.v1Num.flatMap { snap.rules[ButtonKey(sensor: $0, control: b.control)] }
                    action[b.control] = cur?.action ?? "hue"
                    room[b.control] = cur?.group ?? rooms.first.flatMap { ScheduleCodec.v1Number($0.idV1) } ?? ""
                    scene[b.control] = cur?.scene
                }
            }
        }
    }

    private func run(restore: Bool) {
        busy = true; error = nil
        Task {
            do {
                if restore {
                    try await hue.restoreSwitch(sensor, snap)
                    done(String(localized: "The switch follows the Hue app again."))
                } else {
                    var ch: [Int: (String, String?, String?)] = [:]
                    for b in sensor.buttons {
                        let r = room[b.control].flatMap { $0.isEmpty ? nil : $0 }
                        let sc = scene[b.control].flatMap { $0.isEmpty ? nil : $0 }
                        ch[b.control] = (action[b.control] ?? "hue", r, sc)
                    }
                    try await hue.saveButtons(sensor, snap, ch, pauseHue: pause && hue2.contains { $0.on })
                    done(String(localized: "Button setup saved to the Bridge."))
                }
                Haptics.success()
                dismiss()
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// Levende effekter i et rom (samme som PC-appen): kort med farger, og under hvert kort velger du
/// strømmemodus (raskt) eller slow (rolige overganger). Lamper og sider velges med «Velg lamper og sider».
struct LiveEffectsRow: View {
    @EnvironmentObject var hue: HueStore
    @ObservedObject private var fx = LiveFx.shared
    @AppStorage("GlowFxSpeed") private var speed = 75.0
    @State private var pickLamps = false
    let room: HueRoom
    let isPro: Bool
    let showPro: () -> Void

    private func run(_ e: LiveEffect, _ mode: String) {
        Haptics.tap()
        if !isPro { showPro(); return }
        let active = fx.running?.room == room.id && fx.running?.effect == e.id
        // samme effekt og samme modus = stopp; en annen modus (f.eks. fra strømmemodus til slow) = bytt
        if active && fx.mode == mode { fx.stop() } else { fx.start(hue, room: room, effect: e.id, speed: speed, mode: mode) }
    }

    private func modeButton(_ icon: String, _ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(icon)
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
                if on { Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)) }
            }
            .font(.caption.weight(on ? .bold : .semibold)).frame(maxWidth: .infinity).padding(.vertical, 7)
            .background(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
            .overlay(Capsule().stroke(on ? Color.white.opacity(0.9) : Color.white.opacity(0.12), lineWidth: on ? 2 : 1))
            .foregroundStyle(on ? .white : .primary)
            .shadow(color: on ? Theme.accent.opacity(0.6) : .clear, radius: 6)
        }
        .accessibilityLabel(title + (on ? ", " + String(localized: "On") : ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(LiveFx.effects, id: \.id) { e in
                    let active = fx.running?.room == room.id && fx.running?.effect == e.id
                    let onStream = active && fx.mode == "stream", onSlow = active && fx.mode == "slow"
                    VStack(spacing: 6) {
                        Button { run(e, active ? fx.mode : "stream") } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(LocalizedStringKey(e.id)).font(.headline).foregroundStyle(.white)
                                    if active { Image(systemName: onSlow ? "moon.fill" : "bolt.fill").font(.caption).foregroundStyle(.white) }
                                }
                                Text(onSlow ? String(localized: "Slow – tap to stop") : onStream ? String(localized: "Streaming – tap to stop")
                                     : NSLocalizedString(e.desc, comment: ""))
                                    .font(.caption2.weight(active ? .semibold : .regular)).foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(3).multilineTextAlignment(.leading)
                            }
                            .padding(12).frame(width: 160, height: 96, alignment: .topLeading)
                            .background(LinearGradient(colors: [Color(hex: e.a).opacity(active ? 0.85 : 0.4), Color(hex: e.b).opacity(active ? 0.85 : 0.4)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(active ? Color.white.opacity(0.9) : .clear, lineWidth: 2))
                        }
                        .buttonStyle(PressableStyle())
                        // bare modusen som er på er fylt – den andre er nøytral, så du ser med en gang hva som går
                        HStack(spacing: 6) {
                            modeButton("⚡", String(localized: "Streaming"), on: onStream) { run(e, "stream") }
                            modeButton("🌙", "Slow", on: onSlow) { run(e, "slow") }
                        }
                        .buttonStyle(.plain).frame(width: 160)
                    }
                }
            }
        }
        HStack(spacing: 10) {
            Image(systemName: "tortoise.fill").foregroundStyle(.secondary)
            Slider(value: $speed, in: 0...100, step: 5)
                .onChange(of: speed) { _, v in fx.speed = v }      // virker med en gang på effekten som går
            Image(systemName: "hare.fill").foregroundStyle(.secondary)
        }
        .accessibilityLabel(String(localized: "Speed"))
        Button { pickLamps = true } label: {
            Label(String(localized: "Choose lights and sides …"), systemImage: "lightbulb.2")
        }
        .font(.subheadline)
        if fx.streaming && fx.running?.room == room.id {
            Label(String(localized: "Streaming mode – as fast as music sync"), systemImage: "bolt.fill")
                .font(.caption).foregroundStyle(.secondary)
        }
        Text(String(localized: "When you stop, the lights go back to the scene you had before."))
            .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $pickLamps) { LiveLampsSheet(room: room).environmentObject(hue) }
    }
}

/// Velg hvilke lamper som er med i effektene og hvilken side de er på (Politi: A rødt, B blått).
struct LiveLampsSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let room: HueRoom
    @State private var sides: [String: LiveFx.Side] = [:]

    private var lights: [HueLight] {
        room.lightIds.compactMap { hue.lights[$0] }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(lights, id: \.id) { l in
                        Picker(l.name, selection: Binding(get: { sides[l.id] ?? .a }, set: { sides[l.id] = $0 })) {
                            Text("Side A").tag(LiveFx.Side.a)
                            Text("Side B").tag(LiveFx.Side.b)
                            Text("Not included").tag(LiveFx.Side.off)
                        }
                    }
                } footer: {
                    Text("Choose which lights take part in the effect and which side they are on. Police: side A flashes red and side B blue. Fire & ice: side A warm, side B cold.")
                }
                Section {
                    Button("All in, alternating sides") {
                        for (i, l) in lights.enumerated() { sides[l.id] = i % 2 == 0 ? .a : .b }
                    }
                }
            }
            .navigationTitle(String(localized: "Lights and sides"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { LiveFx.setSides(room: room.id, sides); Haptics.success(); dismiss() }
                }
            }
            .onAppear {
                let cur = LiveFx.sides(room: room.id)
                for (i, l) in lights.enumerated() { sides[l.id] = cur[l.id] ?? (i % 2 == 0 ? .a : .b) }
            }
        }
    }
}

/// Liten tekst nederst når appen kobler til Hue Bridge (og et kort «Tilkoblet» etterpå).
struct LinkStatusBar: View {
    @EnvironmentObject var hue: HueStore
    var body: some View {
        Group {
            if let t = hue.linkText, !hue.demo {
                HStack(spacing: 8) {
                    if hue.linkProblem { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    else if t.hasSuffix("…") { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    Text(t).font(.caption.weight(.medium)).lineLimit(1)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: hue.linkText)
    }
}
