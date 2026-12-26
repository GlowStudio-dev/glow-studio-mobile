import SwiftUI

/// «Automatiseringer» inne i et rom, som i Hue-appen: tidsplaner og Hue-automasjoner som gjelder rommet,
/// med av/på rett på raden.
struct RoomAutomationsSection: View {
    @EnvironmentObject var hue: HueStore
    let room: HueRoom
    @State private var schedules: [GlowSchedule] = []
    @State private var autos: [Extras.HueAutomation] = []
    @State private var open: Extras.HueAutomation?

    private func applies(_ a: Extras.HueAutomation) -> Bool {
        let groups = (a.refs["room"] ?? []).union(a.refs["zone"] ?? [])
        if groups.contains(room.id) || a.group == room.id { return true }
        return !(a.refs["light"] ?? []).isDisjoint(with: Set(room.lightIds))
    }

    var body: some View {
        let mine = schedules.filter { $0.group == room.id }
        let theirs = autos.filter(applies)
        Group {
            if !mine.isEmpty || !theirs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Automations")).font(.title2.bold())
                    ForEach(mine) { s in
                        row(icon: s.kind.icon, time: s.kind == .timer ? String(localized: "\(s.minutes) min") : s.timeText,
                            name: s.name, sub: HueAutomationDetail.dayText(s.days),
                            on: Binding(get: { s.enabled }, set: { v in
                                var c = s; c.enabled = v
                                if let i = schedules.firstIndex(where: { $0.id == s.id }) { schedules[i].enabled = v }
                                Task { try? await hue.saveSchedule(c) }
                            }))
                    }
                    ForEach(theirs) { a in
                        Button { open = a } label: {
                            row(icon: a.icon, time: a.when, name: a.name, sub: [HueAutomationDetail.dayText(a.days), a.kind].compactMap { $0 }.joined(separator: " · "),
                                on: Binding(get: { a.enabled }, set: { v in
                                    if let i = autos.firstIndex(where: { $0.id == a.id }) { autos[i].enabled = v }
                                    Task { await hue.setHueAutomation(a.id, enabled: v) }
                                }))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            }
        }
        .task {
            schedules = await hue.loadSchedules()
            autos = await hue.loadHueAutomations()
        }
        .sheet(item: $open) { HueAutomationDetail(item: $0) }
    }

    private func row(icon: String, time: String, name: String, sub: String, on: Binding<Bool>) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).frame(width: 36).foregroundStyle(on.wrappedValue ? .primary : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if !time.isEmpty { Text(time).font(.headline.monospacedDigit()) }
                    Text(time.isEmpty ? name : "• " + name).font(.headline).lineLimit(1)
                }
                Text(sub).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Toggle("", isOn: on).labelsHidden().tint(Theme.accent)
        }
        .padding(14)
        .glassCard(corner: 18)
    }
}
