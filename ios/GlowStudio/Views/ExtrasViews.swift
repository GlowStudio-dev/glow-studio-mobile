import SwiftUI
import PhotosUI

// MARK: - Hue-appens automasjoner (f.eks. utelys ved solnedgang)
/// Automasjoner fra Hue-appen (f.eks. utelys fra solnedgang til soloppgang)
/// – vises som tidsplanene, i samme liste. Trykk for å se hvilke lys de gjelder.
struct HueAutomationRows: View {
    @EnvironmentObject var hue: HueStore
    @Binding var items: [Extras.HueAutomation]
    @State private var open: Extras.HueAutomation?

    var body: some View {
        Group {
            ForEach($items) { $a in
                Button { open = a } label: {
                    row(icon: a.icon, on: a.enabled, when: a.when, name: a.name, details: details(a)) {
                        a.enabled.toggle(); let id = a.id, v = a.enabled
                        Haptics.tap(); Task { await hue.setHueAutomation(id, enabled: v) }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(item: $open) { a in HueAutomationDetail(item: a) }
    }

    private func row(icon: String, on: Bool, when: String, name: String, details: String, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: icon, color: on ? Theme.accent : .gray, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if !when.isEmpty { Text(when).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7) }
                    Text(name).font(when.isEmpty ? .headline : .subheadline).foregroundStyle(when.isEmpty ? .primary : .secondary).lineLimit(1)
                }
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: toggle) {
                Image(systemName: on ? "checkmark.circle.fill" : "pause.circle").font(.title3).foregroundStyle(on ? Theme.accent : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? String(localized: "Pause") : String(localized: "Turn on"))
        }
        .contentShape(Rectangle())
    }

    private func details(_ a: Extras.HueAutomation) -> String {
        var room = hue.rooms.first { $0.id == a.group }?.name ?? "–"
        if a.groups > 1 { room += " +\(a.groups - 1)" }
        return ([HueAutomationDetail.dayText(a.days), room] + (a.kind.map { [$0] } ?? []) + [String(localized: "in the Hue app")]).joined(separator: " · ")
    }
}

/// Hva en Hue-automasjon gjør: når, hvor og hvilke lys og scener.
struct HueAutomationDetail: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let item: Extras.HueAutomation
    @State private var swapped: [String: String] = [:]     // gammel scene -> ny (vises med en gang)
    @State private var note: String?
    @State private var editSun = false

    static func dayText(_ d: Set<Int>) -> String {
        d.count == 7 ? String(localized: "Every day") : d == Set(0..<5) ? String(localized: "Weekdays")
            : d == [5, 6] ? String(localized: "Weekends") : d.sorted().map { Calendar.current.shortWeekdaySymbols[($0 + 1) % 7] }.joined(separator: " ")
    }

    private var groups: [HueRoom] {
        let ids = (item.refs["room"] ?? []).union(item.refs["zone"] ?? [])
        return hue.rooms.filter { ids.contains($0.id) }
    }
    private var lights: [HueLight] {
        var ids = item.refs["light"] ?? []
        for g in groups { ids.formUnion(g.lightIds) }
        return ids.compactMap { hue.lights[$0] }.sorted { $0.name < $1.name }
    }
    private var scenes: [HueScene] { hue.scenes.filter { (item.refs["scene"] ?? []).contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !item.when.isEmpty { LabeledContent(String(localized: "When"), value: item.when) }
                    LabeledContent(String(localized: "Days"), value: Self.dayText(item.days))
                    if let k = item.kind { LabeledContent(String(localized: "Type"), value: k) }
                }
                if !groups.isEmpty {
                    Section(String(localized: "Rooms and zones")) { ForEach(groups) { Label($0.name, systemImage: Symbols.room($0.archetype, zone: $0.isZone)) } }
                }
                if !scenes.isEmpty {
                    // trykk på scenen for å bytte den – lagres i automasjonen på Bridge (vises også i Hue-appen)
                    Section {
                        ForEach(scenes) { sc in
                            let current = swapped[sc.id].flatMap { id in hue.scenes.first { $0.id == id } } ?? sc
                            let choices = hue.scenes.filter { $0.groupId == sc.groupId }
                            Menu {
                                ForEach(choices) { ch in
                                    Button {
                                        Task {
                                            do {
                                                try await hue.setHueAutomationScene(item.id, from: current.id, to: ch.id)
                                                swapped[sc.id] = ch.id; Haptics.success()
                                                note = String(localized: "Saved «\(ch.name)».")
                                            } catch { note = error.localizedDescription }
                                        }
                                    } label: {
                                        if ch.id == current.id { Label(ch.name, systemImage: "checkmark") } else { Text(ch.name) }
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(current.name).foregroundStyle(.primary)
                                    Spacer()
                                    Text(String(localized: "Change")).foregroundStyle(Theme.accent)
                                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    } header: { Text(String(localized: "Scenes")) }
                    footer: { if let note { Text(note) } }
                }
                Section(String(localized: "Lights")) {
                    if lights.isEmpty { Text(String(localized: "No lights found.")).foregroundStyle(.secondary) }
                    ForEach(lights) { l in
                        HStack {
                            LightGlyph(symbol: Symbols.light(l.archetype), on: l.on, color: l.color, size: 28)
                            Text(l.name)
                            Spacer()
                            Button(String(localized: "Blink")) { hue.identify(l.id) }.font(.caption).buttonStyle(.bordered)
                        }
                    }
                }
                if item.sunEditable {
                    Section { Button { editSun = true } label: { Label(String(localized: "Edit times, room and scene …"), systemImage: "slider.horizontal.3") } }
                } else {
                    Section { Text(String(localized: "Made in the Hue app. You can change the scene and turn it on and off here – the rest is edited in the Hue app.")).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .sheet(isPresented: $editSun) { SunAutomationSheet(editId: item.id) { dismiss() } }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
    }
}

// MARK: - Ferie-modus
struct VacationSection: View {
    @EnvironmentObject var hue: HueStore
    @State private var active: [String] = []
    @State private var chosen: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "GlowVacRooms") ?? [])
    @State private var on = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var off = Calendar.current.date(bySettingHour: 23, minute: 30, second: 0, of: Date()) ?? Date()
    @State private var spread = 30
    @State private var busy = false
    @State private var note: String?

    private var rooms: [HueRoom] { hue.rooms.filter { !$0.isZone && !$0.lightIds.isEmpty } }

    var body: some View {
        Section {
            if !active.isEmpty {
                Label(String(localized: "Vacation mode is on"), systemImage: "airplane.departure").foregroundStyle(.green).font(.headline)
            }
            ForEach(rooms) { r in
                Toggle(r.name, isOn: Binding(get: { chosen.contains(r.id) }, set: { v in
                    if v { chosen.insert(r.id) } else { chosen.remove(r.id) }
                }))
            }
            DatePicker(String(localized: "Turn on around"), selection: $on, displayedComponents: .hourAndMinute)
            DatePicker(String(localized: "Turn off around"), selection: $off, displayedComponents: .hourAndMinute)
            Picker(String(localized: "Random spread"), selection: $spread) {
                ForEach([15, 30, 45, 60, 90], id: \.self) { Text("± \($0) min").tag($0) }
            }
            HStack {
                Button {
                    Task { await start() }
                } label: { Label(String(localized: "Turn on vacation mode"), systemImage: "airplane") }
                    .buttonStyle(.borderedProminent).disabled(chosen.isEmpty || busy)
                if !active.isEmpty {
                    Button(String(localized: "Turn off"), role: .destructive) {
                        Task { busy = true; await hue.stopVacation(); active = await hue.vacationStatus(); busy = false
                               note = String(localized: "Vacation mode is off. Welcome home!") }
                    }.buttonStyle(.bordered)
                }
                if busy { ProgressView() }
            }
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text(String(localized: "Vacation mode")) }
        footer: { Text(String(localized: "Makes it look like someone is home: the rooms you choose turn on and off every evening at slightly different times. Everything is stored on the Bridge, so it works even when the phone is off.")) }
        .task {
            active = await hue.vacationStatus()
            if chosen.isEmpty { chosen = Set(rooms.prefix(3).map(\.id)) }
        }
    }

    private func start() async {
        busy = true
        defer { busy = false }
        let cal = Calendar.current
        let a = (cal.component(.hour, from: on), cal.component(.minute, from: on))
        let b = (cal.component(.hour, from: off), cal.component(.minute, from: off))
        UserDefaults.standard.set(Array(chosen), forKey: "GlowVacRooms")
        do {
            try await hue.startVacation(rooms: rooms.filter { chosen.contains($0.id) }, on: a, off: b, spread: spread)
            active = await hue.vacationStatus()
            Haptics.success()
            note = String(localized: "Vacation mode is on for \(chosen.count) rooms. Have a good trip!")
        } catch { note = error.localizedDescription }
    }
}

// MARK: - Hjemme/borte
struct HomeAwaySection: View {
    @EnvironmentObject var hue: HueStore
    @ObservedObject private var ha = HomeAway.shared

    var body: some View {
        Section {
            Toggle(isOn: $ha.enabled) {
                Label(String(localized: "Home & away"), systemImage: "location.fill")
            }
            .disabled(!ha.hasHome)
            Button { ha.setHomeHere() } label: {
                Label(ha.hasHome ? String(localized: "Move home to where I am now") : String(localized: "Set home to where I am now"),
                      systemImage: "house.and.flag.fill")
            }
            if ha.enabled {
                Toggle(String(localized: "Turn everything off when the last person leaves"), isOn: $ha.leaveOff)
                Picker(String(localized: "When the first person comes home"), selection: Binding(get: { ha.arriveScene ?? "" }, set: { ha.arriveScene = $0.isEmpty ? nil : $0 })) {
                    Text(String(localized: "Do nothing")).tag("")
                    ForEach(hue.rooms) { r in
                        ForEach(hue.scenes.filter { $0.groupId == r.id }) { s in Text("\(r.name) · \(s.name)").tag(s.id) }
                    }
                }
                Toggle(String(localized: "Only when it's dark"), isOn: $ha.onlyDark)
                if ha.authorization != .authorizedAlways {
                    Button { ha.requestAlways() } label: {
                        Label(String(localized: "Allow location “Always” so it works when the app is closed"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
            if let s = ha.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text(String(localized: "Home & away")) }
        footer: { Text(String(localized: "Uses your phone’s location around your home. Works for the whole family when everyone has Glow Studio: the lights go off when the last one leaves. Away from home it uses “Control from away”. Your location never leaves the phone.")) }
    }
}

// MARK: - Legg til scene fra et annet rom / lag scene fra bilde (i et rom)
struct RoomSceneExtras: View {
    @EnvironmentObject var hue: HueStore
    let room: HueRoom
    @State private var photo: PhotosPickerItem?
    @State private var note: String?
    @AppStorage("GlowSpatial") private var spatial = false
    @State private var auto = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { auto = true } label: {
                Label(String(localized: "Create scenes automatically"), systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                    .glassCard(tint: Theme.accent.opacity(0.25), corner: 16)
            }
            .buttonStyle(.plain)
            HStack(spacing: 10) {
                Menu {
                    let here = Set(hue.scenes.filter { $0.groupId == room.id }.map { $0.name.lowercased() })
                    ForEach(hue.rooms.filter { $0.id != room.id }) { r in
                        let list = hue.scenes.filter { $0.groupId == r.id && !here.contains($0.name.lowercased()) }
                        if !list.isEmpty {
                            Menu(r.name) {
                                ForEach(list) { s in
                                    Button(s.name) {
                                        Task {
                                            do { try await hue.copyScene(s, to: room); Haptics.success(); note = String(localized: "«\(s.name)» was added to \(room.name).") }
                                            catch { note = error.localizedDescription }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Label(String(localized: "From another room"), systemImage: "plus.square.on.square")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                        .glassCard(corner: 16)
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(String(localized: "From a photo"), systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                        .glassCard(corner: 16)
                }
            }
            Toggle(String(localized: "Spread colours by position (My home)"), isOn: $spatial).font(.caption)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .sheet(isPresented: $auto) { AutoScenesSheet(room: room) { note = $0 } }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
                    note = String(localized: "Could not read the picture."); return
                }
                let cols = Extras.imagePalette(img)
                var drafts = Extras.paletteDrafts(hue.lightsIn(room), colors: cols)
                if spatial { drafts = Extras.spatial(drafts, positions: Extras.lampPositions()) }
                hue.preview(drafts)
                let name = Generator.suggestName(drafts, seed: UInt64(Date().timeIntervalSince1970))
                do { _ = try await hue.saveScene(name: name, room: room, drafts: drafts, activate: true); Haptics.success()
                     note = String(localized: "Saved «\(name)».") }
                catch { note = error.localizedDescription }
                photo = nil
            }
        }
    }
}

// MARK: - Lampeveiviser
struct LampWizardView: View {
    @EnvironmentObject var hue: HueStore
    @State private var selected: Set<String> = []
    @State private var preset = "safety"
    @State private var oldId = ""
    @State private var newId = ""
    @State private var serial = ""
    @State private var note: String?
    @State private var confirmTouch = false
    @State private var confirmReplace = false

    private var lights: [HueLight] { hue.lights.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

    var body: some View {
        List {
            Section {
                ForEach(lights) { l in
                    Button {
                        if selected.contains(l.id) { selected.remove(l.id) } else { selected.insert(l.id) }
                    } label: {
                        HStack {
                            Image(systemName: selected.contains(l.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.accent)
                            Text(l.name).foregroundStyle(.primary)
                        }
                    }
                }
                Button(selected.count == lights.count ? String(localized: "Select none") : String(localized: "Select all")) {
                    selected = selected.count == lights.count ? [] : Set(lights.map(\.id))
                }
            } header: { Text(String(localized: "Choose lights")) }

            Section {
                Picker(String(localized: "When the power comes back"), selection: $preset) {
                    ForEach(Extras.powerupPresets, id: \.0) { Text($0.1).tag($0.0) }
                }
                Button(String(localized: "Apply")) {
                    Task {
                        do { try await hue.setPowerup(Array(selected), preset: preset); note = String(localized: "Done.") }
                        catch { note = error.localizedDescription }
                    }
                }.disabled(selected.isEmpty)
            } header: { Text(String(localized: "After a power cut")) }
            footer: { Text(String(localized: "What should the lights do when the power comes back (or you flip the wall switch)?")) }

            Section {
                HStack {
                    Button(String(localized: "Daylight")) { Task { await hue.setWhite(Array(selected), daylight: true); note = String(localized: "Done.") } }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "Incandescent")) { Task { await hue.setWhite(Array(selected), daylight: false); note = String(localized: "Done.") } }
                        .buttonStyle(.bordered)
                }
                .disabled(selected.isEmpty)
            } header: { Text(String(localized: "White light")) }
            footer: { Text(String(localized: "Crisp white daylight for working, or warm and dimmed like an old incandescent bulb.")) }

            Section {
                Picker(String(localized: "Old light"), selection: $oldId) {
                    Text("–").tag("")
                    ForEach(lights) { Text($0.name).tag($0.id) }
                }
                Picker(String(localized: "New light"), selection: $newId) {
                    Text("–").tag("")
                    ForEach(lights) { Text($0.name).tag($0.id) }
                }
                Button(String(localized: "Move the settings to the new light")) { confirmReplace = true }
                    .disabled(oldId.isEmpty || newId.isEmpty || oldId == newId)
            } header: { Text(String(localized: "Replace a light")) }
            footer: { Text(String(localized: "Replaced a light? Choose the old and the new one, and the new one gets the same name, room and setting in every scene. Add the new light in the Hue app first.")) }

            Section {
                TextField(String(localized: "Serial number (optional), e.g. A1B2C3"), text: $serial)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button(String(localized: "Search for new lights")) {
                    Task {
                        do { try await hue.searchLights(serials: Extras.serials(serial))
                             note = String(localized: "Searching for about 1 minute … Turn the light off and on. New lights appear under “Lights and rooms”.") }
                        catch { note = error.localizedDescription }
                    }
                }
                Button("Touchlink") { confirmTouch = true }
            } header: { Text(String(localized: "Find lights")) }
            footer: { Text(String(localized: "Bridge can’t find a light? Search for new lights – you can type the serial number (6 characters on the light or box). Touchlink resets a light standing right next to the Bridge, e.g. a used light or one that belonged to another system.")) }

            if let note { Section { Text(note).font(.footnote) } }
        }
        .navigationTitle(String(localized: "Light wizard"))
        .confirmationDialog("Touchlink", isPresented: $confirmTouch, titleVisibility: .visible) {
            Button(String(localized: "Start Touchlink")) {
                Task {
                    do { try await hue.touchlink(); note = String(localized: "Touchlink sent. When the light has blinked, search for new lights.") }
                    catch { note = error.localizedDescription }
                }
            }
        } message: { Text(String(localized: "Hold the light right next to the Bridge (under 30 cm) and switch it on. The light blinks and is reset. Continue?")) }
        .confirmationDialog(String(localized: "Replace a light"), isPresented: $confirmReplace, titleVisibility: .visible) {
            Button(String(localized: "Move the settings to the new light")) {
                Task {
                    do { try await hue.replaceLight(old: oldId, new: newId)
                         note = String(localized: "Done! The new light has taken over. You can delete the old one in the Hue app.") }
                    catch { note = error.localizedDescription }
                }
            }
        }
    }
}
