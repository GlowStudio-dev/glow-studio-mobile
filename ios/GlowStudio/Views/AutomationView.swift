import SwiftUI

/// Automatisering: tidsplaner og døgnrytme – begge lagres på Bridge og virker selv om telefonen er av.
struct AutomationView: View {
    @EnvironmentObject var hue: HueStore
    @State private var schedules: [GlowSchedule] = []
    @State private var hueAutos: [Extras.HueAutomation] = []
    @State private var editing: GlowSchedule?
    @State private var sunNew = false
    @State private var loading = false
    @State private var message: String?
    @State private var busyRoom: String?
    @State private var timerRoom: String?
    @State private var timerMinutes = 30
    @State private var showTimer = false

    var body: some View {
        NavigationStack {
            List {
                // Ferdige oppsett som i Hue – trykk, velg rom og tid, ferdig.
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            template(String(localized: "Wake up"), String(localized: "Slowly brighter in the morning"), "sunrise.fill", .orange) {
                                editing = GlowSchedule(name: String(localized: "Wake-up"), kind: .wake, hour: 7, minute: 0, days: Set(0..<5), minutes: 20, group: hue.rooms.first?.id)
                            }
                            template(String(localized: "Go to sleep"), String(localized: "Dims down and turns off"), "moon.stars.fill", .indigo) {
                                editing = GlowSchedule(name: String(localized: "Go to sleep"), kind: .sleep, hour: 23, minute: 0, minutes: 20, group: hue.rooms.first?.id)
                            }
                            template(String(localized: "Sunrise and sunset"), String(localized: "Like outdoor lights"), "sunset.fill", .orange) {
                                sunNew = true
                            }
                            template(String(localized: "Timer"), String(localized: "Off in a while"), "timer", .pink) {
                                timerRoom = hue.rooms.first?.id; showTimer = true
                            }
                            template(String(localized: "Scene at a time"), String(localized: "For example cosy in the evening"), "sparkles", Theme.accent) {
                                editing = GlowSchedule(name: String(localized: "Evening glow"), kind: .scene, hour: 19, minute: 0, minutes: 10, group: hue.rooms.first?.id)
                            }
                            template(String(localized: "Lights on"), String(localized: "At a fixed time"), "lightbulb.fill", .yellow) {
                                editing = GlowSchedule(name: String(localized: "Lights on"), kind: .on, hour: 16, minute: 0, minutes: 0, group: hue.rooms.first?.id)
                            }
                            template(String(localized: "Lights off"), String(localized: "At a fixed time"), "power", .gray) {
                                editing = GlowSchedule(name: String(localized: "Lights off"), kind: .off, hour: 1, minute: 0, minutes: 0, group: hue.rooms.first?.id)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    .listRowBackground(Color.clear)
                } header: { Text(String(localized: "Add")) }

                Section {
                    if schedules.isEmpty && !loading {
                        VStack(spacing: 8) {
                            Image(systemName: "alarm.waves.left.and.right.fill").font(.system(size: 36)).foregroundStyle(Theme.accent)
                            Text(String(localized: "No schedules yet.")).font(.headline)
                            Text(String(localized: "Wake up to light, or let the lights go off by themselves at night."))
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    ForEach(schedules) { s in
                        Button { if s.kind != .timer { editing = s } } label: { row(s) }.buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) { Task { await hue.deleteSchedule(s); await reload() } } label: {
                                    Label(String(localized: "Delete"), systemImage: "trash")
                                }
                            }
                    }
                    HueAutomationRows(items: $hueAutos)            // automasjoner laget i Hue-appen (f.eks. utelys), i samme liste
                    Button { editing = GlowSchedule(group: hue.rooms.first?.id) } label: {
                        HStack(spacing: 12) {
                            IconBadge(symbol: "plus", color: Theme.accent, size: 36)
                            Text(String(localized: "New schedule")).font(.headline)
                        }
                    }
                } header: { Text(String(localized: "Schedules")) }
                footer: { Text(String(localized: "Wake-ups, bedtimes and timers are regular Hue automations, so they also show in the Hue app – and the ones you made there show here. Scenes and lights on/off at a fixed time are stored on the Bridge and show only in Glow Studio.")) }


                SensorsSection()

                HomeAwaySection()

                VacationSection()

                Section {
                    ForEach(hue.rooms.filter { !$0.isZone }) { r in
                        HStack(spacing: 12) {
                            IconBadge(symbol: Symbols.room(r.archetype), color: hue.hasDaylight(r) ? .orange : .gray, size: 32)
                            Text(r.name)
                            Spacer()
                            if busyRoom == r.id { ProgressView() }
                            else if hue.hasDaylight(r) {
                                Button(String(localized: "Remove from Bridge"), role: .destructive) { Task { await toggleDaylight(r, on: false) } }
                                    .buttonStyle(.bordered).font(.caption)
                            } else {
                                Button(String(localized: "Save to Bridge")) { Task { await toggleDaylight(r, on: true) } }
                                    .buttonStyle(.borderedProminent).font(.caption)
                            }
                        }
                    }
                } header: { Text(String(localized: "Daylight rhythm")) }
                footer: { Text(String(localized: "Warm in the evening, crisp by day. The Bridge runs the rhythm itself and it shows up as a smart scene in the Hue app.")) }

                if let message { Section { Text(message).font(.footnote).foregroundStyle(.secondary) } }
            }
            .glowPage()
            .navigationTitle(String(localized: "Automation"))
            .refreshable { await reload() }
            .task { await reload() }
            .sheet(isPresented: $showTimer) { timerSheet.presentationDetents([.medium]) }
            .sheet(isPresented: $sunNew) { SunAutomationSheet(editId: nil) { Task { await reload() } } }
            .sheet(item: $editing) { s in
                ScheduleEditor(schedule: s) { saved in
                    Task {
                        do { try await hue.saveSchedule(saved); message = nil } catch { message = error.localizedDescription }
                        await reload()
                    }
                }
            }
        }
    }

    private func template(_ title: String, _ sub: String, _ symbol: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 10) {
                IconBadge(symbol: symbol, color: color, size: 40)
                Text(title).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2).frame(height: 32, alignment: .top)
            }
            .padding(14).frame(width: 150, alignment: .leading)
            .glassCard(tint: color.opacity(0.14), corner: 20)
        }
        .buttonStyle(PressableStyle())
    }

    private var timerSheet: some View {
        NavigationStack {
            Form {
                Picker(String(localized: "Room"), selection: $timerRoom) {
                    ForEach(hue.rooms) { r in Text(r.name).tag(Optional(r.id)) }
                }
                Stepper(String(localized: "\(timerMinutes) min"), value: $timerMinutes, in: 5...240, step: 5)
                HStack {
                    ForEach([15, 30, 60, 90], id: \.self) { m in
                        Button("\(m)") { timerMinutes = m }.buttonStyle(.bordered).tint(timerMinutes == m ? Theme.accent : .gray)
                    }
                }
                Section {
                    Button {
                        guard let r = hue.rooms.first(where: { $0.id == timerRoom }) else { return }
                        Task {
                            do { try await hue.startTimer(room: r, minutes: timerMinutes); Haptics.success()
                                message = String(localized: "\(r.name) turns off in \(timerMinutes) min.") }
                            catch { message = error.localizedDescription }
                            showTimer = false
                            await reload()
                        }
                    } label: { Label(String(localized: "Start timer"), systemImage: "timer").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                } footer: { Text(String(localized: "The timer runs on the Hue Bridge, so it works even if the phone is off.")) }
            }
            .navigationTitle(String(localized: "Timer"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ s: GlowSchedule) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: s.kind.icon, color: s.enabled ? Theme.accent : .gray, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(s.kind == .timer ? String(localized: "\(s.minutes) min") : s.timeText).font(.title3.bold().monospacedDigit())
                    Text(s.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(rowDetails(s)).font(.caption).foregroundStyle(.secondary)
                if !s.lastError.isEmpty {
                    Text(String(localized: "Bridge says: \(s.lastError)")).font(.caption2).foregroundStyle(.red)
                }
            }
            Spacer()
            Image(systemName: s.enabled ? "checkmark.circle.fill" : "pause.circle").foregroundStyle(s.enabled ? Theme.accent : .secondary)
        }
    }

    private func rowDetails(_ s: GlowSchedule) -> String {
        var room = hue.rooms.first { $0.id == s.group }?.name ?? "–"
        if s.groups > 1 { room += " +\(s.groups - 1)" }
        var bits = [s.kind == .timer ? String(localized: "Timer") : (s.once ? String(localized: "Once") : dayText(s.days)), room]
        if s.api == "v2" { bits.append(String(localized: "in the Hue app")) }
        return bits.joined(separator: " · ")
    }

    private func dayText(_ d: Set<Int>) -> String {
        if d.count == 7 { return String(localized: "Every day") }
        if d == Set(0..<5) { return String(localized: "Weekdays") }
        if d == [5, 6] { return String(localized: "Weekends") }
        let f = DateFormatter()
        let names = f.shortWeekdaySymbols ?? []
        return d.sorted().compactMap { names.indices.contains(($0 + 1) % 7) ? names[($0 + 1) % 7] : nil }.joined(separator: ", ")
    }

    private func reload() async {
        loading = true
        schedules = await hue.loadSchedules()
        // hentes her (ikke i radene selv): en tom liste i SwiftUI starter aldri .task, så utelyset dukket aldri opp
        hueAutos = await hue.loadHueAutomations()
        loading = false
    }

    private func toggleDaylight(_ r: HueRoom, on: Bool) async {
        busyRoom = r.id
        defer { busyRoom = nil }
        do {
            if on { try await hue.saveDaylight(room: r); message = String(localized: "The rhythm is saved to the Bridge. You’ll find it in the Hue app.") }
            else { await hue.removeDaylight(room: r); message = nil }
        } catch { message = error.localizedDescription }
    }
}

struct ScheduleEditor: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    @State var schedule: GlowSchedule
    var onSave: (GlowSchedule) -> Void

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); schedule.hour = c.hour ?? 7; schedule.minute = c.minute ?? 0 })
    }

    private func scenesFor(_ g: String?) -> [HueScene] {
        guard let g, let room = hue.rooms.first(where: { $0.id == g }) else { return [] }
        let mine = Set(room.lightIds)
        let parents = Set(hue.rooms.filter { $0.id != g && !mine.isEmpty && mine.isSubset(of: Set($0.lightIds)) }.map(\.id))
        return hue.scenes.filter { $0.groupId == g } + hue.scenes.filter { parents.contains($0.groupId) }
    }

    private func pickDefaultScene(_ g: String?, force: Bool) {
        guard schedule.kind == .scene else { return }
        let list = scenesFor(g)
        if force || schedule.scene == nil || !list.contains(where: { $0.id == schedule.scene }) {
            schedule.scene = list.first?.id
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker(String(localized: "Type"), selection: $schedule.kind) {
                    ForEach(GlowSchedule.Kind.editable) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                TextField(String(localized: "Name"), text: $schedule.name)
                DatePicker(String(localized: "Time"), selection: time, displayedComponents: .hourAndMinute)
                Section(String(localized: "Days")) {
                    HStack {
                        ForEach(0..<7, id: \.self) { d in
                            let names = DateFormatter().veryShortWeekdaySymbols ?? []
                            Button(names.indices.contains((d + 1) % 7) ? names[(d + 1) % 7] : "\(d)") {
                                if schedule.days.contains(d) { schedule.days.remove(d) } else { schedule.days.insert(d) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Circle().fill(schedule.days.contains(d) ? Theme.accent : Theme.panel))
                            .buttonStyle(.plain)
                        }
                    }
                }
                Picker(String(localized: "Room"), selection: $schedule.group) {
                    ForEach(hue.rooms) { Text($0.name).tag(Optional($0.id)) }
                }
                if schedule.kind == .scene {
                    // scenene som fargebobler – trykk for å velge (rommets egne og scener fra soner rommet er med i)
                    Section(String(localized: "Scene")) {
                        let list = scenesFor(schedule.group)
                        if list.isEmpty {
                            Text(String(localized: "This room has no scenes yet. Make one under Scenes first."))
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                                ForEach(list) { sc in
                                    Button { schedule.scene = sc.id; Haptics.tap() } label: {
                                        let cols = sc.colors.isEmpty ? [Theme.warm] : sc.colors
                                        VStack(spacing: 6) {
                                            Circle().fill(AngularGradient(colors: cols + [cols[0]], center: .center))
                                                .frame(width: 46, height: 46)
                                                .overlay(Circle().strokeBorder(.white, lineWidth: schedule.scene == sc.id ? 3 : 0).padding(-4))
                                            Text(sc.name).font(.caption.weight(.semibold)).lineLimit(2)
                                                .multilineTextAlignment(.center).frame(height: 30, alignment: .top)
                                        }
                                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                if schedule.kind != .on && schedule.kind != .off {
                    Stepper(String(localized: "Transition: \(schedule.minutes) min"), value: $schedule.minutes, in: 0...60, step: 5)
                }
                Toggle(String(localized: "On"), isOn: $schedule.enabled)
            }
            .navigationTitle(schedule.id.isEmpty ? String(localized: "New schedule") : schedule.name)
            // nytt rom eller ny type: velg rommets første scene med en gang, så tidsplanen aldri står uten scene
            .onChange(of: schedule.group) { _, g in pickDefaultScene(g, force: true) }
            .onChange(of: schedule.kind) { _, _ in pickDefaultScene(schedule.group, force: false) }
            .onAppear { pickDefaultScene(schedule.group, force: false) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) { onSave(schedule); dismiss() }
                        .disabled(schedule.days.isEmpty || schedule.group == nil || (schedule.kind == .scene && schedule.scene == nil))
                }
            }
        }
    }
}
