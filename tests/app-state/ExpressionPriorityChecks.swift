import Foundation
import PetCore

@MainActor
final class VoicePlayer {
    var isPlaying = false
    var ready: (@MainActor () -> Void)?
    var finish: (@MainActor (Bool) -> Void)?
    func speak(text: String, using provider: any TTSProvider,
               onReady: (@MainActor () -> Void)? = nil,
               onFinish: (@MainActor (Bool) -> Void)? = nil) {
        isPlaying = true
        ready = onReady
        finish = onFinish
    }
}
struct Provider: TTSProvider {}

@main
@MainActor
struct ExpressionPriorityChecks {
    static func main() async throws {
        let state = PetStateMachine()
        assert(state.expressionPlayback == .interactive)
        state.selectMood(.cheer)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(31))
        assert(state.mood == .idle && state.isIdleActivity)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(91))
        assert(state.mood == .sleep)
        state.noteInteraction()
        assert(state.mood == .idle && !state.isIdleActivity)
        print("PASS: inactivity transitions and click wake-up")

        state.setExpressionPlayback(.cycle)
        state.selectMood(.cheer)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(9))
        assert(state.mood == .angry && state.expressionPlayback == .cycle)
        print("PASS: manual choice preserves background mode; cycle resumes")

        state.perform(.run)
        assert(state.action == .run)
        state.beginConversation()
        assert(state.action == nil && state.mood == .think)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(1000))
        assert(state.mood == .think)
        state.updateConversationMood(.love)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(1000))
        state.selectMood(.angry)
        state.perform(.run)
        assert(state.mood == .love && state.action == nil)
        print("PASS: conversation interrupts running and outranks cycle/manual actions")

        state.setExpressionPlayback(.interactive)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(1000))
        assert(state.mood == .love)
        state.setExpressionPlayback(.cycle)
        state.say("test", mood: .sad, autoHideAfter: 0.01)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(1000))
        assert(state.mood == .sad && state.hasPriorityExpression)
        try await Task.sleep(for: .milliseconds(60))
        assert(!state.hasPriorityExpression)
        state.updateBackgroundExpression(at: .now.addingTimeInterval(9))
        assert(state.mood == .think && state.expressionPlayback == .cycle)
        print("PASS: emotion wins in either mode; original mode resumes after reply")

        state.beginConversation()
        state.cancelConversation()
        assert(!state.hasPriorityExpression && state.mood == .idle)
        print("PASS: cancellation releases conversation priority")

        state.resetForPetSwitch()
        state.stepExpression(by: -1, actions: [.run])
        assert(state.action == .run)
        state.stepExpression(by: 1, actions: [.run])
        assert(state.action == nil && state.mood == .idle)
        state.stepExpression(by: 1, actions: [.run])
        state.stepExpression(by: 1, actions: [.run])
        assert(state.mood == .sad)
        state.selectMood(.idle)
        state.stepExpression(by: -1, actions: [])
        assert(state.mood == .sleep && state.action == nil)
        print("PASS: keyboard stepping wraps, stops running, and reads live state")

        let voice = VoicePlayer()
        let speaking = PetStateMachine(voice: voice, ttsProviderFactory: { Provider() })
        speaking.setExpressionPlayback(.cycle)
        speaking.say("pending", mood: .cheer, autoHideAfter: 0.01)
        assert(speaking.mood == .cheer && !speaking.bubbleVisible)
        speaking.updateBackgroundExpression(at: .now.addingTimeInterval(1000))
        assert(speaking.mood == .cheer)
        voice.ready?()
        assert(speaking.bubbleVisible)
        voice.isPlaying = false
        try await Task.sleep(for: .milliseconds(360))
        assert(!speaking.hasPriorityExpression)
        print("PASS: emotion holds during TTS preparation and releases after playback")

        speaking.say("previous visible bubble", mood: .sad)
        voice.ready?()
        assert(speaking.bubbleVisible)
        speaking.say("cancel before first audio", mood: .love)
        assert(!speaking.bubbleVisible, "Previous bubble must not keep the new pending speech locked")
        voice.isPlaying = false
        assert(!speaking.hasPriorityExpression, "Audio cancellation must unlock before a slow provider returns")
        voice.finish?(false)
        if speaking.hasPriorityExpression {
            print("FAIL: cancelling TTS before first audio permanently blocks arrow switching")
            Foundation.exit(1)
        }
        speaking.stepExpression(by: 1, actions: [.run])
        assert(speaking.mood != .love)
        print("PASS: cancelling pending TTS releases arrow switching")

        speaking.say("previous voice", mood: .sad)
        let previousFinish = voice.finish
        speaking.say("replacement voice", mood: .cheer)
        previousFinish?(false)
        assert(speaking.hasPriorityExpression && speaking.mood == .cheer)
        voice.isPlaying = false
        voice.finish?(false)
        print("PASS: stale cancellation cannot unlock the replacement emotion")

        speaking.say("old pet", mood: .angry)
        let staleReady = voice.ready
        voice.isPlaying = false
        speaking.resetForPetSwitch()
        staleReady?()
        assert(speaking.mood == .idle && !speaking.bubbleVisible && !speaking.hasPriorityExpression)
        print("PASS: switching pets rejects stale speech callbacks")
    }
}
