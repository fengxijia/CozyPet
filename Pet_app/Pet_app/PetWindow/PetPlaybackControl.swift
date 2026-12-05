import SwiftUI

struct PetPlaybackControl: View {
    @ObservedObject var voice: VoicePlayer
    @ObservedObject var reader: NotesReader
    @ObservedObject var app: AppDelegate
    let state: PetStateMachine
    var compact = false

    private var label: String {
        if app.isPreparingVoice { return "正在准备声音" }
        if voice.isPlaying { return voice.isPaused ? "继续朗读" : "暂停朗读" }
        return "播放爱心便签"
    }

    var body: some View {
        Button {
            state.noteInteraction()
            if voice.isPlaying {
                if voice.isPaused { voice.resume() }
                else { voice.pause() }
            } else {
                app.startNotesPlayback()
            }
        } label: {
            Image(systemName: app.isPreparingVoice ? "hourglass" : (voice.isPlaying && !voice.isPaused ? "pause.fill" : "play.fill"))
                .font(.system(size: compact ? 10 : 12, weight: .semibold))
                .foregroundStyle(.pink)
                .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.pink.opacity(0.3), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(app.isPreparingVoice || (!voice.isPlaying && !reader.hasContent))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("petPlaybackControl")
    }
}
