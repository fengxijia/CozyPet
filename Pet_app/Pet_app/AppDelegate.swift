import AppKit
import Combine
import SDWebImage
import SwiftUI
import PetCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    private(set) var petWindowController: PetWindowController?
    private var workflowWindow: NSWindow?
    private var chatWindow: NSWindow?
    private var settingsWindow: NSWindow?

    let workflowStore = WorkflowStore()
    let petStore = PetStore()
    let voice = VoicePlayer()
    let notesStore = NotesStore()
    /// state 现在依赖 voice + Settings.makeTTSProvider 注入，所以延迟初始化。
    /// 这样所有桌宠 say() 都会自动走 TTS（开屏、提醒、聊天回复）。
    lazy var state: PetStateMachine = PetStateMachine(
        voice: voice,
        ttsProviderFactory: { [petStore] in SettingsView.makeTTSProvider(for: petStore.active) }
    )
    /// 桌宠下面那条小输入框直接绑这个 ChatModel —— 跟菜单"和小宠聊天…"打开的历史
    /// 窗口共享同一份 messages，所以无论从哪里发的话上下文都连得上。
    lazy var chat: ChatModel = ChatModel(state: state, petStore: petStore, voice: voice)

    lazy var notesReader = NotesReader(state: state, store: notesStore, voice: voice)
    private var morningReflectionDay: Date?
    private var wakeObserver: NSObjectProtocol?
    private var petSwitchObservation: AnyCancellable?
    private var pendingNotesPlayback: Task<Void, Never>?
    @Published private(set) var isPreparingVoice = false
    private let lastMorningReflectionKey = "morning.lastCompletedDay"

    /// 显示形态：正常显示 / 隐藏（旧 mini 设置自动回退到 full）。持久化到 UserDefaults。
    @Published var displayMode: PetDisplayMode = {
        let raw = UserDefaults.standard.string(forKey: "pet.displayMode") ?? PetDisplayMode.full.rawValue
        return PetDisplayMode(rawValue: raw) ?? .full
    }()

    func setDisplayMode(_ mode: PetDisplayMode) {
        guard displayMode != mode else { return }
        displayMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "pet.displayMode")
        petWindowController?.applyDisplayMode(mode)
    }

    func performPetAction(_ action: PetAction) {
        state.perform(action)
        petWindowController?.move(for: action)
    }

    func stepPetExpression(by delta: Int, actions: [PetAction]) {
        let blocked = state.hasPriorityExpression
        UserDefaults.standard.set([
            "time": Date.now.timeIntervalSince1970,
            "blockedByEmotion": blocked,
            "conversationActive": state.conversationActive,
            "voicePlaying": voice.isPlaying,
            "voicePaused": voice.isPaused,
            "bubbleVisible": state.bubbleVisible
        ], forKey: "pet.keyboard.lastDispatch")
        guard !blocked else { return }
        state.stepExpression(by: delta, actions: actions)
        if let action = state.action { petWindowController?.move(for: action) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        petSwitchObservation = petStore.$roster.map(\.active).removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.cancelCurrentPetAudio()
        }
        invalidatePetGifCache()
        showPet()
        // 登录后第一件事：弹工作流面板。哪怕工作流为空也提示用户去配置。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.openWorkflowPanel()
            self.beginMorningReflectionIfNeeded()
        }
        // 本地 Taffy TTS 服务：仅当 backend 选了本地 & 总开关打开时自动拉起。
        syncLocalTTSServerWithSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleTTSBackendChanged),
            name: .ttsBackendChanged, object: nil
        )
        // 合盖过夜后也能迎接新一天；同一天重新开面板或唤醒不会反复播放。
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.beginMorningReflectionIfNeeded() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingNotesPlayback?.cancel()
        notesReader.stop()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        // 不让 Python 子进程变孤儿
        LocalTTSServer.shared.stop()
    }

    private func cancelCurrentPetAudio() {
        chat.stop()
        pendingNotesPlayback?.cancel()
        pendingNotesPlayback = nil
        isPreparingVoice = false
        notesReader.stop(resetPosition: true)
        voice.cancel()
        state.resetForPetSwitch()
    }

    func startNotesPlayback() {
        pendingNotesPlayback?.cancel()
        guard state.canSpeak else {
            state.showStatus("这只宠物还没有可用的声线，请在设置里配置语音。")
            return
        }
        let backend = petStore.active.resolvedVoiceBackend
        guard backend == TTSBackend.bertVITS2Local.rawValue || backend == TTSBackend.hybridTaffy.rawValue else {
            notesReader.start()
            return
        }
        let server = LocalTTSServer.shared
        if server.status == .ready {
            notesReader.start()
            return
        }
        server.startIfNeeded()
        isPreparingVoice = true
        state.showStatus("正在准备这只宠物的声音，准备好就会播放…")
        pendingNotesPlayback = Task { @MainActor [weak self] in
            for _ in 0..<180 {
                guard let self, !Task.isCancelled else { return }
                switch server.status {
                case .ready:
                    self.isPreparingVoice = false
                    self.pendingNotesPlayback = nil
                    self.notesReader.start()
                    return
                case .notInstalled, .crashed:
                    self.isPreparingVoice = false
                    self.pendingNotesPlayback = nil
                    self.state.showStatus("本地声音服务没有启动，请到设置里检查。")
                    return
                default:
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.isPreparingVoice = false
            self.pendingNotesPlayback = nil
            self.state.showStatus("声音准备超时，请到设置里检查本地服务。")
        }
    }

    @objc private func handleTTSBackendChanged() {
        syncLocalTTSServerWithSettings()
    }

    /// 声音是按宠物的，所以只要 TTS 开着、且名册里有任意一只宠物用到本地后端
    /// （混合塔菲 / 纯本地，典型就是塔菲），就把本地 server 拉起来。
    private func syncLocalTTSServerWithSettings() {
        let d = UserDefaults.standard
        let enabled = SettingsView.isTTSEnabled(d)
        let anyPetUsesLocal = petStore.roster.pets.contains { pet in
            let b = pet.resolvedVoiceBackend
            return b == TTSBackend.bertVITS2Local.rawValue || b == TTSBackend.hybridTaffy.rawValue
        }
        if enabled && anyPetUsesLocal {
            LocalTTSServer.shared.startIfNeeded()
        } else {
            LocalTTSServer.shared.stop()
        }
    }

    /// SDWebImage 用 URL 字符串当 cache key —— 桌宠 GIF 无论在 bundle 还是用户自定义目录里，
    /// 覆盖文件后路径不变，缓存就会一直返回旧帧。每次启动主动失效一下，
    /// 这样换图后只需重启 app 就能看到新表情。用户在 Settings 里换图则走单 key 即时失效。
    private func invalidatePetGifCache() {
        let cache = SDImageCache.shared
        if let dir = Bundle.main.resourceURL {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil
            )) ?? []
            for url in urls where url.pathExtension.lowercased() == "gif" {
                cache.removeImage(forKey: url.absoluteString, fromDisk: true)
            }
        }
        // 用户自定义形象（~/Library/Application Support/Pet/sprites/<prefix>/）也要清。
        for url in PetSprites.allUserSpriteURLs() {
            cache.removeImage(forKey: url.absoluteString, fromDisk: true)
        }
        cache.clearMemory()
    }

    // MARK: - Pet window

    func showPet() {
        if petWindowController == nil {
            petWindowController = PetWindowController(state: state, petStore: petStore, chat: chat, app: self) { [weak self] in
                // 点桌宠本体只是抚摸 —— 输入条永远在桌宠下面，想说话直接点输入框就行。
                self?.state.noteInteraction()
            }
        }
        // 启动时尊重持久化的显示模式（除了「隐藏」之外都要 orderFront）
        if displayMode == .hidden {
            // 用户上次选了隐藏，那就别冒出来；菜单栏图标还在，他要回来就点
            petWindowController?.applyDisplayMode(.hidden)
        } else {
            petWindowController?.showPet()
            petWindowController?.applyDisplayMode(displayMode)
        }
    }

    // MARK: - Auxiliary windows

    func openWorkflowPanel() {
        if workflowWindow == nil {
            let view = WorkflowPanel(state: state, store: workflowStore, voice: voice,
                                     notesStore: notesStore, notesReader: notesReader)
            workflowWindow = makeUtilityWindow(title: "今日工作流", content: view)
        }
        workflowWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func beginMorningReflectionIfNeeded() {
        let today = Calendar.current.startOfDay(for: .now)
        let lastCompleted = UserDefaults.standard.object(forKey: lastMorningReflectionKey) as? Date
        guard morningReflectionDay != today, lastCompleted != today else { return }
        morningReflectionDay = today
        let interactionID = state.interactionID
        speakWhenTTSReady { [weak self] in
            guard let self, self.state.interactionID == interactionID else { return }
            self.notesReader.start(greeting: "新的一天开始了。让我们来复习一下之前的感悟。") { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(today, forKey: self.lastMorningReflectionKey)
            }
        }
    }

    /// 本地 / 混合后端冷启动时，Bert-VITS2 模型要几秒才加载完。开场白等 server ready 再念，
    /// 否则开机第一句会因为 server 还在 loading 而合成失败、变成静音。
    /// 云端 backend 或没开 TTS 时立即念。最多等 90s，超时也照念（至少弹出气泡）。
    private func speakWhenTTSReady(_ say: @escaping @MainActor () -> Void) {
        let d = UserDefaults.standard
        // 用「当前激活宠物」实际解析出的后端来判断要不要等本地 server —— say() 也是按 active pet
        // 建 provider 的，二者必须一致；否则全局设成 ElevenLabs、但塔菲解析成本地/混合时，会跳过等待、
        // 开场白照样打到还在 starting 的本地 server 而静音。
        let backend = TTSBackend(rawValue: petStore.active.resolvedVoiceBackend)
            ?? TTSBackend(rawValue: d.string(forKey: SettingsKeys.ttsBackend) ?? "")
            ?? .hybridTaffy
        let usesLocal = (backend == .bertVITS2Local || backend == .hybridTaffy)
            && SettingsView.isTTSEnabled(d)
        guard usesLocal else { say(); return }
        Task { @MainActor in
            // 上限 90s：实测冷启动加载 BERT 子模型要 30~40s，旧的 20s 上限会在模型还没
            // ready 时就开口、整句静音。跟 LocalTTSServer 自己的 120s health 轮询对齐量级。
            // 真 ready 会立刻 break，所以上限调高只影响"起不来"时的等待，没副作用。
            for _ in 0..<180 {  // 180 × 0.5s = 90s 上限
                switch LocalTTSServer.shared.status {
                case .ready, .crashed, .notInstalled:
                    say(); return        // 就绪、或确定起不来了，别再干等
                default:
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            say()
        }
    }

    /// 菜单"和小宠聊天…" 走这里；用来翻历史。日常发消息直接用桌宠下面那条 InlineChatBar。
    func openChat() {
        if chatWindow == nil {
            let view = ChatView(state: state, petStore: petStore, voice: voice, model: chat)
            chatWindow = makeUtilityWindow(title: "和\(petStore.active.name)的聊天记录", content: view)
        }
        chatWindow?.title = "和\(petStore.active.name)的聊天记录"
        chatWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(petStore: petStore)
            settingsWindow = makeUtilityWindow(title: "设置", content: view)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 给 utility 窗口一个合理初始尺寸 + 允许用户自由拖大小。
    /// 注意：故意不设 `hosting.preferredContentSize` —— 它会反向钳制窗口尺寸，导致拖不动。
    private func makeUtilityWindow<Content: View>(title: String, content: Content) -> NSWindow {
        let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        // 初始尺寸偏小：宁可让用户拖大，也别一开就糊脸
        let maxAllowed = NSSize(
            width: min(620, visible.width - 80),
            height: min(620, visible.height - 80)
        )
        let hosting = NSHostingController(rootView: content)
        let fit = hosting.sizeThatFits(in: maxAllowed)
        let size = NSSize(
            width: max(420, min(fit.width, maxAllowed.width)),
            height: max(360, min(fit.height, maxAllowed.height))
        )

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.contentMinSize = NSSize(width: 380, height: 320)
        win.contentViewController = hosting
        win.setContentSize(size)
        win.center()
        win.isReleasedWhenClosed = false
        return win
    }
}
