import Combine
import Foundation
import PetCore

/// 晨间回顾和便签喇叭共用同一条播放队列，停止、编辑和续读也共用同一份状态。
@MainActor
final class NotesReader: ObservableObject {
    @Published private(set) var isReading = false

    private let state: PetStateMachine
    private let store: NotesStore
    private let voice: VoicePlayer
    private var currentIndex = 0
    private var sessionID: UUID?
    private var onComplete: (() -> Void)?
    private var notesObservation: AnyCancellable?

    var hasContent: Bool {
        store.activeNotes.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    init(state: PetStateMachine, store: NotesStore, voice: VoicePlayer) {
        self.state = state
        self.store = store
        self.voice = voice
        // 文字、顺序或条目发生变化时先停播，避免使用已经失效的下标和文字。
        notesObservation = store.$notes.dropFirst().sink { [weak self] _ in
            self?.stop(resetPosition: true)
        }
    }

    func start(greeting: String? = nil, onComplete: (() -> Void)? = nil) {
        stop()
        let session = UUID()
        sessionID = session
        self.onComplete = onComplete
        isReading = true

        if let greeting {
            currentIndex = 0
            state.say(greeting, mood: .cheer) { [weak self] natural in
                guard let self, self.sessionID == session else { return }
                guard natural else { self.interrupted(); return }
                self.playNote(at: 0, session: session)
            }
        } else {
            if currentIndex >= store.activeNotes.count { currentIndex = 0 }
            playNote(at: currentIndex, session: session)
        }
    }

    func stop(resetPosition: Bool = false) {
        let wasReading = isReading
        sessionID = nil
        onComplete = nil
        isReading = false
        if resetPosition { currentIndex = 0 }
        if wasReading { voice.cancel() }
    }

    private func interrupted() {
        sessionID = nil
        onComplete = nil
        isReading = false
    }

    private func playNote(at index: Int, session: UUID) {
        guard sessionID == session else { return }
        let notes = store.activeNotes
        var next = index
        while next < notes.count,
              notes[next].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            next += 1
        }
        guard next < notes.count else {
            let completion = onComplete
            interrupted()
            currentIndex = 0
            completion?()
            return
        }
        currentIndex = next
        let followingIndex = next + 1
        let text = notes[next].text.trimmingCharacters(in: .whitespacesAndNewlines)
        state.say(text, mood: state.mood, autoHideAfter: 6) { [weak self] natural in
            guard let self, self.sessionID == session else { return }
            guard natural else { self.interrupted(); return }
            self.playNote(at: followingIndex, session: session)
        }
    }
}
