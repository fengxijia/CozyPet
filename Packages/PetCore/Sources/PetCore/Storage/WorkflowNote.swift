import Foundation

/// 爱心便签。未提供归档标记的旧数据仍参与朗读。
public struct WorkflowNote: Identifiable, Codable, Hashable, Sendable {
    public static let defaultIcon = "❤️"

    public var id: UUID
    public var text: String
    public var icon: String
    public var archived: Bool?

    public var isArchived: Bool { archived ?? false }

    public init(
        id: UUID = UUID(),
        text: String = "",
        icon: String = WorkflowNote.defaultIcon,
        archived: Bool? = nil
    ) {
        self.id = id
        self.text = text
        self.icon = icon
        self.archived = archived
    }

    enum CodingKeys: String, CodingKey { case id, text, icon, archived }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        icon = (try? c.decode(String.self, forKey: .icon)) ?? Self.defaultIcon
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived)
    }
}
