import AppIntents

// Siri, Snarveier, widgets og Kontrollsenter bruker disse.

struct RoomEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Room"
    static var defaultQuery = RoomQuery()
    let id: String
    let name: String
    let grouped: String?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct RoomQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RoomEntity] {
        await HueDirect.groups().filter { identifiers.contains($0.id) }.map { RoomEntity(id: $0.id, name: $0.name, grouped: $0.grouped) }
    }
    func suggestedEntities() async throws -> [RoomEntity] {
        await HueDirect.groups().map { RoomEntity(id: $0.id, name: $0.name, grouped: $0.grouped) }
    }
}

struct SceneEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Scene"
    static var defaultQuery = SceneQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct SceneQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SceneEntity] {
        await HueDirect.scenes().filter { identifiers.contains($0.id) }.map { SceneEntity(id: $0.id, name: $0.name) }
    }
    func suggestedEntities() async throws -> [SceneEntity] {
        await HueDirect.scenes().map { SceneEntity(id: $0.id, name: $0.name) }
    }
}

struct SetRoomIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn a room on or off"
    @Parameter(title: "Room") var room: RoomEntity
    @Parameter(title: "On", default: true) var on: Bool

    init() {}
    init(room: RoomEntity, on: Bool) { self.room = room; self.on = on }

    func perform() async throws -> some IntentResult {
        guard let g = room.grouped else { return .result() }
        try await HueDirect.setGroup(g, on: on)
        return .result()
    }
}

struct ToggleRoomIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle a room"
    @Parameter(title: "Room") var room: RoomEntity

    init() {}
    init(room: RoomEntity) { self.room = room }

    func perform() async throws -> some IntentResult {
        let now = await HueDirect.groups().first { $0.id == room.id }
        if let g = now?.grouped { try await HueDirect.setGroup(g, on: !(now?.on ?? false)) }
        return .result()
    }
}

struct RecallSceneIntent: AppIntent {
    static var title: LocalizedStringResource = "Activate a scene"
    @Parameter(title: "Scene") var scene: SceneEntity

    init() {}
    init(scene: SceneEntity) { self.scene = scene }

    func perform() async throws -> some IntentResult {
        try await HueDirect.recall(scene.id)
        return .result()
    }
}

struct AllOffIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn everything off"
    init() {}
    func perform() async throws -> some IntentResult {
        try await HueDirect.allOff()
        return .result()
    }
}
