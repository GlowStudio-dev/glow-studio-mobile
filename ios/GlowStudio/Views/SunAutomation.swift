import SwiftUI

/// Sol opp og ned (som Utelys i Hue-appen): slå på en scene ved solnedgang (eller et klokkeslett)
/// og av igjen ved soloppgang. Lagres på Bridge – likt Windows-appen.
struct SunAutomationSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let editId: String?
    var onSaved: () -> Void = {}

    @State private var plan = HueStore.SunPlan()
    @State private var loading = false
    @State private var saving = false
    @State private var note: String?
    @State private var hasEnd = true

    private var groups: [HueRoom] { hue.rooms.filter { !$0.isZone } + hue.rooms.filter(\.isZone) }
    private var scenes: [HueScene] { hue.scenes.filter { $0.groupId == plan.groupId }.sorted { $0.name < $1.name } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "Name"), text: $plan.name)
                    Picker(String(localized: "Room or zone"), selection: $plan.groupId) {
                        ForEach(groups) { Text($0.name).tag($0.id) }
                    }
                    Picker(String(localized: "Scene"), selection: $plan.sceneId) {
                        if scenes.isEmpty { Text(String(localized: "No scenes")).tag("") }
                        ForEach(scenes) { Text($0.name).tag($0.id) }
                    }
                }
                Section(String(localized: "Turn on")) { pointEditor($plan.start, allowNone: false) }
                Section(String(localized: "Turn off")) {
                    Toggle(String(localized: "Turn off again"), isOn: $hasEnd)
                    if hasEnd { pointEditor(Binding(get: { plan.end ?? HueStore.SunPoint(kind: "sunrise") }, set: { plan.end = $0 }), allowNone: true) }
                }
                Section(String(localized: "Days")) {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { i in
                            let on = plan.days.contains(i)
                            Button(Calendar.current.veryShortWeekdaySymbols[(i + 1) % 7]) {
                                if on { if plan.days.count > 1 { plan.days.remove(i) } } else { plan.days.insert(i) }
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(on ? Theme.accent.opacity(0.85) : Color.white.opacity(0.08), in: Circle())
                        }
                    }
                }
                Section {
                    Text(String(localized: "Saved on the Bridge and works even when your phone is off. It also shows up and can be edited in the Hue app."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let note { Label(note, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                }
            }
            .disabled(loading || saving)
            .navigationTitle(editId == nil ? String(localized: "Sunrise and sunset") : plan.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) { save() }.disabled(plan.sceneId.isEmpty || plan.groupId.isEmpty || saving)
                }
            }
            .onChange(of: plan.groupId) { _, _ in
                if !scenes.contains(where: { $0.id == plan.sceneId }) { plan.sceneId = scenes.first?.id ?? "" }
            }
            .task { await load() }
        }
    }

    @ViewBuilder private func pointEditor(_ p: Binding<HueStore.SunPoint>, allowNone: Bool) -> some View {
        // bare selve soloppgangen/solnedgangen – ingen minutter før/etter (som i Windows-appen)
        Picker(String(localized: "When"), selection: p.kind) {
            Text(String(localized: "Sunset")).tag("sunset")
            Text(String(localized: "Sunrise")).tag("sunrise")
            Text(String(localized: "Time")).tag("time")
        }
        if p.wrappedValue.kind == "time" {
            DatePicker(String(localized: "Time"), selection: Binding(
                get: { Calendar.current.date(bySettingHour: p.wrappedValue.hour, minute: p.wrappedValue.minute, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    p.wrappedValue.hour = c.hour ?? 22; p.wrappedValue.minute = c.minute ?? 0
                }), displayedComponents: .hourAndMinute)
        }
    }

    private func load() async {
        if let editId {
            loading = true
            do { plan = try await hue.loadSunPlan(editId); hasEnd = plan.end != nil }
            catch { note = error.localizedDescription }
            loading = false
        } else {
            plan.name = String(localized: "Outdoor lights")
            plan.groupId = groups.first?.id ?? ""
            plan.sceneId = scenes.first?.id ?? ""
        }
    }

    private func save() {
        var p = plan
        if !hasEnd { p.end = nil } else if p.end == nil { p.end = HueStore.SunPoint(kind: "sunrise") }
        if p.name.trimmingCharacters(in: .whitespaces).isEmpty { p.name = String(localized: "Outdoor lights") }
        saving = true
        Task {
            do {
                try await hue.saveSunPlan(p, id: editId)
                Haptics.success(); onSaved(); dismiss()
            } catch { note = error.localizedDescription }
            saving = false
        }
    }
}
