import SwiftUI

/// Ett rom: scener, effekter i lampene og hver lampe for seg.
struct RoomDetailView: View {
    @EnvironmentObject var hue: HueStore
    let roomId: String
    private var room: HueRoom? { hue.rooms.first { $0.id == roomId } }

    var body: some View {
        if let room {
            List {
                Section {
                    Toggle(String(localized: "On"), isOn: Binding(get: { hue.roomOn(room) }, set: { hue.setRoom(room, on: $0) }))
                    LabeledContent(String(localized: "Brightness")) {
                        Slider(value: Binding(get: { hue.roomBrightness(room) }, set: { hue.setRoom(room, brightness: $0) }), in: 1...100)
                    }
                }
                let scenes = hue.scenes.filter { $0.groupId == room.id }
                if !scenes.isEmpty {
                    Section(String(localized: "Scenes")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) { ForEach(scenes) { s in Button { hue.recall(s) } label: { SceneTile(scene: s) } } }
                        }
                    }
                }
                let fx = hue.effectsIn(room)
                if !fx.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(["no_effect"] + fx, id: \.self) { e in
                                    Button(EffectNames.name(e)) { hue.setEffect(room: room, e) }.buttonStyle(.bordered)
                                }
                            }
                        }
                    } header: { Text(String(localized: "Effects in the lights")) }
                    footer: { Text(String(localized: "The effects run inside the lights and keep going even if the phone is off.")) }
                }
                Section(String(localized: "Lights")) {
                    ForEach(hue.lightsIn(room)) { l in
                        HStack {
                            Circle().fill(l.on ? l.color : Color(white: 0.2)).frame(width: 18, height: 18)
                            Text(l.name)
                            Spacer()
                            if !l.effects.isEmpty {
                                Menu {
                                    ForEach(["no_effect"] + l.effects.filter { $0 != "no_effect" }, id: \.self) { e in
                                        Button(EffectNames.name(e)) { hue.setEffect(l.id, e) }
                                    }
                                } label: { Image(systemName: "sparkles") }
                            }
                            Toggle("", isOn: Binding(get: { l.on }, set: { _ in hue.toggleLight(l.id) })).labelsHidden()
                        }
                    }
                }
            }
            .navigationTitle(room.name)
        }
    }
}
