import Foundation
import Testing
@testable import PetCore

@Suite("Love-note archive compatibility")
struct WorkflowNoteTests {
    @Test("older notes without icon or archive metadata still load")
    func loadsLegacyNotes() throws {
        let json = #"[{"id":"FF6983D6-AF15-4686-B7C7-7B53FEBC6593","text":"记住以前想通的事"}]"#
        let notes = try JSONDecoder().decode([WorkflowNote].self, from: Data(json.utf8))
        #expect(notes.count == 1)
        #expect(notes[0].text == "记住以前想通的事")
        #expect(notes[0].icon == WorkflowNote.defaultIcon)
        #expect(!notes[0].isArchived)
    }

    @Test("archiving survives save and reload without changing note content")
    func persistsArchivedNote() throws {
        let original = WorkflowNote(text: "暂时收起来的感悟", icon: "💡", archived: true)
        let data = try JSONEncoder().encode(original)
        let reloaded = try JSONDecoder().decode(WorkflowNote.self, from: data)
        #expect(reloaded == original)
        #expect(reloaded.isArchived)
    }

    @Test("restoring preserves identity and removes the archive marker")
    func restoresNote() throws {
        var note = WorkflowNote(text: "重新加入晨间回顾", icon: "☀️", archived: true)
        let originalID = note.id
        note.archived = nil
        let data = try JSONEncoder().encode(note)
        let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let reloaded = try JSONDecoder().decode(WorkflowNote.self, from: data)
        #expect(fields["archived"] == nil)
        #expect(reloaded.id == originalID)
        #expect(reloaded.text == "重新加入晨间回顾")
        #expect(reloaded.icon == "☀️")
        #expect(!reloaded.isArchived)
    }
}
