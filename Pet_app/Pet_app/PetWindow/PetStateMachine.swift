import Foundation
import Observation
import PetCore

public enum PetMood: String, CaseIterable, Sendable {
    case idle
    case think
    case sad
    case cheer
    case angry
    case love
    case sleep

    public var label: String {
        switch self {
        case .idle: "发呆"
        case .think: "思考"
        case .sad: "难过"
        case .cheer: "开心"
        case .angry: "生气"
        case .love: "比心"
        case .sleep: "打瞌睡"
        }
    }
}

enum PetExpressionPlayback: String, CaseIterable {
    case cycle
    case interactive

    var label: String { self == .cycle ? "循环播放" : "互动模式" }
}

public enum PetAction: String, CaseIterable, Sendable {
    static let runningPlaybackRate: Double = 0.64

    case run
    case runLeft = "run-left"
    case runRight = "run-right"
    case jump
    case greet

    public var label: String {
        switch self {
        case .run: "跑步"
        case .runLeft: "向左跑"
        case .runRight: "向右跑"
        case .jump: "向上跳"
        case .greet: "打招呼"
        }
    }

    var duration: Double {
        switch self {
        case .run, .runLeft, .runRight: 2.4
        case .jump: 1.2
        case .greet: 1.8
        }
    }
}

@Observable
@MainActor
final class PetStateMachine {
    var mood: PetMood = .idle
    var bubbleText: String? = nil
    var bubbleVisible: Bool = false
    private(set) var action: PetAction?
    var runningRight = false

    /// 从最后一次交互算起超过这个秒数 → 切到 sleep（打瞌睡）
    var sleepAfterIdleSeconds: Double = 90
    private var lastInteraction: Date = .now
    private(set) var interactionID: UInt = 0
    private var idleWatchdog: Task<Void, Never>?
    /// 当前 say() 的「该不该隐藏气泡」倒计时；新 say() 进来就 cancel 旧的
    private var hideTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private(set) var expressionPlayback: PetExpressionPlayback = .interactive
    private(set) var conversationActive = false
    private var speechEmotionActive = false
    private var speechUsesAudio = false
    private var speechID = UUID()
    private var lastExpressionChange: Date = .now
    private(set) var isIdleActivity = false
    var idleAfterInactivitySeconds: Double = 30

    var hasPriorityExpression: Bool {
        // 音频取消的异步回调可能延迟；无气泡且音频已停止时不能留下隐形锁。
        conversationActive || (speechEmotionActive &&
            (!speechUsesAudio || bubbleVisible || (voice?.isPlaying ?? false)))
    }

    private func stopAction() {
        actionTask?.cancel()
        actionTask = nil
        action = nil
    }

    func setExpressionPlayback(_ mode: PetExpressionPlayback) {
        expressionPlayback = mode
        lastExpressionChange = .now
        // 改播放规则不覆盖正在思考、合成语音或说话的情绪。
        guard !hasPriorityExpression else { return }
        stopAction()
        isIdleActivity = false
        if mode == .interactive { mood = .idle }
    }

    func beginConversation() {
        hideTask?.cancel()
        speechID = UUID()
        speechEmotionActive = false
        conversationActive = true
        stopAction()
        noteInteraction()
        bubbleVisible = false
        bubbleText = nil
        mood = .think
    }

    func updateConversationMood(_ mood: PetMood) {
        guard conversationActive else { return }
        stopAction()
        self.mood = mood
    }

    func cancelConversation() {
        guard conversationActive else { return }
        conversationActive = false
        bubbleVisible = false
        mood = .idle
        lastExpressionChange = .now
    }

    /// 背景行为只能在对话/语音情绪和主动动作结束后接管。
    func updateBackgroundExpression(at now: Date = .now) {
        guard !hasPriorityExpression, action == nil else { return }
        if expressionPlayback == .cycle {
            guard now.timeIntervalSince(lastExpressionChange) >= 8 else { return }
            let moods = PetMood.allCases
            let index = moods.firstIndex(of: mood) ?? 0
            mood = moods[(index + 1) % moods.count]
            lastExpressionChange = now
            isIdleActivity = false
        } else {
            let elapsed = now.timeIntervalSince(lastInteraction)
            if elapsed >= sleepAfterIdleSeconds {
                isIdleActivity = true
                mood = .sleep
            } else if elapsed >= idleAfterInactivitySeconds {
                isIdleActivity = true
                mood = .idle
            }
        }
    }

    /// 把语音播放下沉到状态机：所有 say() 都会自动念。
    /// 用 factory 闭包而非直接传 provider —— 这样 Settings 里改 voice id / 关 TTS 即时生效。
    private let voice: VoicePlayer?
    private let ttsProviderFactory: @MainActor () -> (any TTSProvider)?

    init(
        voice: VoicePlayer? = nil,
        ttsProviderFactory: @escaping @MainActor () -> (any TTSProvider)? = { nil }
    ) {
        self.voice = voice
        self.ttsProviderFactory = ttsProviderFactory
        startIdleWatchdog()
    }

    /// 当前激活宠物此刻能否真出声 —— 跟 `say()` 用的是同一个 factory，
    /// 所以它同时反映「全局没开 TTS」和「当前宠物的后端没配好（如 ElevenLabs 缺 key/voice）」两种情况。
    /// UI 的喇叭按钮用它来决定是直接念，还是弹「去配置」提示。
    var canSpeak: Bool { ttsProviderFactory() != nil }

    /// - onSpeechFinish: TTS 播完触发；参数 true = 自然念完，false = 被打断 / 没 TTS。
    ///   想"念完 A 再念 B"的链式调用时传它（自己用 `guard natural else { return }` 收尾）。
    func say(_ text: String, mood: PetMood = .idle, autoHideAfter seconds: Double = 30,
             onSpeechFinish: (@MainActor (Bool) -> Void)? = nil) {
        noteInteraction()
        conversationActive = false
        speechEmotionActive = true
        stopAction()
        self.mood = mood // 情绪立即生效，不等 TTS 首包。
        let currentSpeechID = UUID()
        speechID = currentSpeechID
        let snapshotMood = mood

        // 新台词来了，旧的 hide 倒计时一律失效
        hideTask?.cancel()
        hideTask = nil

        // 新句等待音频时，旧气泡不能被误当成新句仍在说话的证据。
        bubbleVisible = false
        bubbleText = nil
        speechUsesAudio = false
        if !text.isEmpty, let voice, let provider = ttsProviderFactory() {
            speechUsesAudio = true
            // TTS 路径：onReady 时亮气泡 + 启动「轮询 voice.isPlaying 真为 false 后再倒数」的 hide。
            // 不用 AVAudioPlayer 的 audioPlayerDidFinishPlaying 来触发 —— 它在 ElevenLabs 的 mp3 上
            // 偶尔会早触发，导致 30s 倒数提前开始，气泡说到一半就消失。
            voice.speak(
                text: text, using: provider,
                onReady: { [weak self] in
                    guard let self, self.speechID == currentSpeechID else { return }
                    self.mood = mood
                    self.bubbleText = text
                    self.bubbleVisible = true
                    self.scheduleVoiceAwareHide(text: text, mood: snapshotMood, grace: seconds)
                },
                onFinish: { [weak self] natural in
                    // 先释放本会话的锁，再通知便签队列；队列可能立即开始下一句。
                    if let self, self.speechID == currentSpeechID, !natural {
                        self.hideTask?.cancel()
                        self.hideTask = nil
                        self.speechEmotionActive = false
                        self.bubbleVisible = false
                        self.lastExpressionChange = .now
                    }
                    onSpeechFinish?(natural)
                }
            )
        } else {
            self.mood = mood
            self.bubbleText = text
            self.bubbleVisible = true
            self.scheduleHide(text: text, mood: snapshotMood, after: seconds)
            // 没 TTS / 空文本：不算"自然念完"，链式 caller 自然停在这里。
            onSpeechFinish?(false)
        }
    }

    /// 等到 voice.isPlaying 真的转 false，再额外等 grace 秒。
    /// 期间被新的 say() 覆盖 bubbleText 就直接退出。
    private func scheduleVoiceAwareHide(text: String, mood snapshotMood: PetMood, grace: Double) {
        hideTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // 1) 一直等到语音真停了（轮询 isPlaying；不依赖 AVAudioPlayer 的早触发 delegate）
            while let v = self.voice, v.isPlaying {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if Task.isCancelled || self.bubbleText != text { return }
            }
            // 2) 给用户 grace 秒读完字幕
            try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
            if Task.isCancelled { return }
            // 3) 灭灯前再确认一次：万一这期间又有新一句开播了，让它接管
            if let v = self.voice, v.isPlaying { return }
            if self.bubbleText == text {
                self.bubbleVisible = false
                self.speechEmotionActive = false
                self.lastExpressionChange = .now
                if self.mood == snapshotMood { self.mood = .idle }
            }
        }
    }

    private func scheduleHide(text: String, mood snapshotMood: PetMood, after seconds: Double) {
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            if self.bubbleText == text {
                self.bubbleVisible = false
                self.speechEmotionActive = false
                self.lastExpressionChange = .now
                if self.mood == snapshotMood { self.mood = .idle }
            }
        }
    }

    /// 每次交互（点桌宠 / 发消息 / 打开面板）调用，重置打瞌睡计时。
    /// 当前若停在 sleep，先回到 idle，让后续 say() 自己再切表情。
    func noteInteraction() {
        interactionID &+= 1
        lastInteraction = .now
        lastExpressionChange = .now
        isIdleActivity = false
        if mood == .sleep && !hasPriorityExpression { mood = .idle }
    }

    func resetForPetSwitch() {
        conversationActive = false
        speechEmotionActive = false
        speechID = UUID()
        hideTask?.cancel()
        actionTask?.cancel()
        action = nil
        mood = .idle
        bubbleText = nil
        bubbleVisible = false
        noteInteraction()
    }

    func showStatus(_ text: String) {
        guard !hasPriorityExpression else { return }
        stopAction()
        speechID = UUID()
        speechUsesAudio = false
        speechEmotionActive = true
        hideTask?.cancel()
        bubbleText = text
        bubbleVisible = true
        mood = .think
        scheduleHide(text: text, mood: .think, after: 12)
    }

    func stepExpression(by delta: Int, actions: [PetAction]) {
        guard !hasPriorityExpression else { return }
        let moods = PetMood.allCases
        let count = moods.count + actions.count
        let current: Int
        if let action, let index = actions.firstIndex(of: action) {
            current = moods.count + index
        } else {
            current = moods.firstIndex(of: mood) ?? 0
        }
        let next = (current + delta % count + count) % count
        if next < moods.count { selectMood(moods[next]) }
        else { perform(actions[next - moods.count]) }
    }

    func selectMood(_ mood: PetMood) {
        guard !hasPriorityExpression else { return }
        noteInteraction()
        actionTask?.cancel()
        actionTask = nil
        action = nil
        self.mood = mood
    }

    func perform(_ action: PetAction) {
        guard !hasPriorityExpression else { return }
        noteInteraction()
        actionTask?.cancel()
        self.action = action
        if action == .run { runningRight = false; return }
        actionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(action.duration))
            guard let self, !Task.isCancelled, self.action == action else { return }
            self.action = nil
        }
    }

    private func startIdleWatchdog() {
        idleWatchdog?.cancel()
        idleWatchdog = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.updateBackgroundExpression()
            }
        }
    }
}
