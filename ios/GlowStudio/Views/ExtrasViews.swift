import SwiftUI
import PhotosUI

// MARK: - Hue-appens automasjoner (f.eks. utelys ved solnedgang)
struct HueAutomationsSection: View {
    @EnvironmentObject var hue: HueStore
    @State private var items: [Extras.HueAutomation] = []

    var body: some View {
        Section {
            if items.isEmpty {
                Text(String(localized: "No other automations from the Hue app.")).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach($items) { $a in
                HStack(spacing: 12) {
                    IconBadge(symbol: "sparkles", color: .orange, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if !a.when.isEmpty { Text(a.when).font(.headline) }
                            Text(a.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                        Text([a.kind, hue.rooms.first { $0.id == a.group }?.name].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { a.enabled }, set: { v in
                        a.enabled = v
                        let id = a.id
                        Task { await hue.setHueAutomation(id, enabled: v) }
                    })).labelsHidden()
                }
            }
        } header: { Text(String(localized: "From the Hue app")) }
        footer: { Text(String(localized: "Automations you made in the Hue app. Turn them on and off here – edit them in the Hue app.")) }
        .task { items = await hue.loadHueAutomations() }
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
