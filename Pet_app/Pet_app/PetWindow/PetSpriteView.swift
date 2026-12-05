import SwiftUI
import SDWebImageSwiftUI
import PetCore

struct PetSpriteView: View {
    @Bindable var state: PetStateMachine
    @ObservedObject var petStore: PetStore
    @ObservedObject var chat: ChatModel
    @ObservedObject var app: AppDelegate
    let onTap: () -> Void

    @State private var bobbing: CGFloat = 0
    /// 当前 mood 抽到的具体变体（用户自定义 file URL 或 bundle 资源）。nil 表示还没抽过。
    /// 只在 mood 切换 / 激活宠物切换 / 收到 .petSpritesChanged 时重抽，
    /// 避免每次 re-render 都换图导致闪烁。
    @State private var pickedSource: SpriteSource?

    var body: some View {
        switch app.displayMode {
        case .hidden:
            // 窗口本身已 orderOut；这里给个空视图防止意外被显示。
            Color.clear
        case .full:
            fullBody
        }
    }

    private var fullBody: some View {
        // 间距要大于 sprite 最大 scaleEffect 造成的向上视觉溢出（160 × max 1.10 ≈ 8px）
        // —— scaleEffect 不参与布局，只增加视觉尺寸，留小了会盖住气泡。
        let side = spriteSide
        return VStack(spacing: 6) {
            SpeechBubbleView(text: state.bubbleText, visible: state.bubbleVisible)
                // 收窄一点，少遮后面的字。横向更长的话会自动换行。
                .frame(maxWidth: 200)
                .animation(.easeInOut(duration: 0.25), value: state.bubbleVisible)

            ZStack {
                spriteForCurrentMood
                // AppKit 原生拖拽 —— 透明覆盖在 sprite 上，零延迟跟随鼠标。
                // 点一次（窗口没动）= tap；右键弹自己搭的 NSMenu。
                PetDragHandle(
                    onTap: {
                        state.noteInteraction()
                        onTap()
                    },
                    onPickMode: { app.setDisplayMode($0) },
                    currentMode: app.displayMode,
                    currentMood: state.mood,
                    onExpressionStep: { delta in
                        app.stepPetExpression(by: delta, actions: availableActions)
                    },
                    currentAction: state.action,
                    expressionPlayback: state.expressionPlayback,
                    onPickPlayback: { state.setExpressionPlayback($0) },
                    onPickMood: { state.selectMood($0) },
                    availableActions: availableActions,
                    onAction: { app.performPetAction($0) },
                    pets: petStore.roster.pets,
                    activePetID: petStore.roster.active,
                    onPickPet: { switchPet(to: $0) }
                )
            }
            .frame(width: side, height: side)
            .scaleEffect(scaleForMood)
            .offset(y: bobbing)
            .animation(.spring(response: 0.45, dampingFraction: 0.6), value: state.mood)
            .onAppear { startBobbing() }
            .overlay(alignment: .bottomTrailing) {
                PetPlaybackControl(voice: app.voice, reader: app.notesReader, app: app, state: state)
                    .offset(x: 16, y: 2)
            }

            InlineChatBar(chat: chat)
                .frame(maxWidth: 200)
        }
        .padding(8)
    }

    private func startBobbing() {
        guard bobbing == 0 else { return }
        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
            bobbing = -6
        }
    }

    private func switchPet(to id: String) {
        guard id != petStore.roster.active else { return }
        petStore.setActive(id: id)
    }

    /// 解析一个 (prefix, mood) 到可加载资源：先查用户自定义目录（file URL），
    /// 再回退到 bundle 的 `<prefix>-<mood>`（GIF 文件或 asset catalog 位图）。
    private func resolve(prefix: String, mood: String) -> SpriteSource? {
        if let url = PetSprites.customSpriteURL(prefix: prefix, mood: mood) {
            return .gif(url)
        }
        return resolveSprite(name: "\(prefix)-\(mood)")
    }

    /// 动作素材与情绪素材分开。任一跑动方向缺素材时，水平翻转另一方向；
    /// 其他动作不拿整张静止图冒充，缺素材时保持原来的情绪动画。
    private func actionSource(for action: PetAction) -> (source: SpriteSource, mirrored: Bool)? {
        if action == .run {
            return actionSource(for: state.runningRight ? .runRight : .runLeft)
        }
        let prefix = petStore.active.assetPrefix
        if let source = resolve(prefix: prefix, mood: "action-\(action.rawValue)") {
            return (source, false)
        }
        if action == .runLeft,
           let source = resolve(prefix: prefix, mood: "action-run-right") {
            return (source, true)
        }
        if action == .runRight,
           let source = resolve(prefix: prefix, mood: "action-run-left") {
            return (source, true)
        }
        return nil
    }

    private var availableActions: [PetAction] {
        PetAction.allCases.filter { $0 != .runLeft && $0 != .runRight && actionSource(for: $0) != nil }
    }

    /// pickedSource 没命中时的回退链：
    /// 1. 当前宠物 + 当前 mood（用户图优先，其次 bundle）
    /// 2. 当前宠物 + idle
    /// 3. 全局 pet-<mood>
    /// 4. 全局 pet-idle
    /// 全没就 emoji。
    private var fallbackCandidates: [SpriteSource] {
        let prefix = petStore.active.assetPrefix
        let mood = state.mood.rawValue
        var list: [SpriteSource] = []
        if let s = resolve(prefix: prefix, mood: mood) { list.append(s) }
        if let s = resolve(prefix: prefix, mood: "idle") { list.append(s) }
        if let s = resolve(prefix: "pet", mood: mood) { list.append(s) }
        if let s = resolve(prefix: "pet", mood: "idle") { list.append(s) }
        return list
    }

    /// 给当前 (active pet, mood) 抽一个变体。用户给了图就只在用户变体里抽
    /// （用户自定义全胜，不混 bundle）；否则扫 bundle 的 `<prefix>-<mood>`、`-2`…`-5`。
    /// 没抽到就置 nil，让 fallbackCandidates 兜底。
    private func repickVariant() {
        let prefix = petStore.active.assetPrefix
        let mood = state.mood.rawValue
        if prefix == "doro", state.isIdleActivity, state.mood == .idle,
           let waiting = resolve(prefix: prefix, mood: "daze") {
            pickedSource = waiting
            return
        }
        let userURLs = PetSprites.userSpriteURLs(prefix: prefix, mood: mood)
        if !userURLs.isEmpty {
            pickedSource = userURLs.randomElement().map(SpriteSource.gif)
            return
        }
        var bundle: [SpriteSource] = []
        for n in 1...5 {
            let name = n == 1 ? "\(prefix)-\(mood)" : "\(prefix)-\(mood)-\(n)"
            if let url = Bundle.main.url(forResource: name, withExtension: "gif") {
                bundle.append(.gif(url))
            } else if NSImage(named: name) != nil {
                bundle.append(.asset(name))
            }
        }
        pickedSource = bundle.randomElement()
    }

    /// 资源来源：bundle GIF 文件 / 用户自定义 file URL（都走 `.gif`，`AnimatedImage(url:)` 通吃
    /// GIF / PNG / WebP），或 asset catalog 位图（`.asset`）。
    private enum SpriteSource {
        case gif(URL)
        case asset(String)
    }

    private func resolveSprite(name: String) -> SpriteSource? {
        if let url = Bundle.main.url(forResource: name, withExtension: "gif") {
            return .gif(url)
        }
        if NSImage(named: name) != nil {
            return .asset(name)
        }
        return nil
    }

    @ViewBuilder
    private var spriteForCurrentMood: some View {
        // pickedSource 命中就直接用（`??` 短路，不必构建整条回退链）。
        let actionClip = state.action.flatMap { actionSource(for: $0) }
        let resolved = actionClip?.source ?? pickedSource ?? fallbackCandidates.first
        let running = actionClip != nil && (state.action == .run || state.action == .runLeft || state.action == .runRight)
        Group {
            switch resolved {
            case .gif(let url):
                // customLoopCount(0) = 强制无限循环，盖掉 GIF 内嵌的次数
                // （有些导入的图只循环 1 次，播完就卡成静止帧，比如 sleep.gif）。
                AnimatedImage(url: url)
                    .customLoopCount(0)
                    .playbackRate(running ? PetAction.runningPlaybackRate : 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            case .asset(let name):
                AnimatedImage(name: name)
                    .customLoopCount(0)
                    .playbackRate(running ? PetAction.runningPlaybackRate : 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            case nil:
                Text(placeholder)
                    .font(.system(size: 96))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .allowsTightening(false)
            }
        }
        .scaleEffect(x: actionClip?.mirrored == true ? -1 : 1, y: 1)
        .onAppear { repickVariant() }
        .onChange(of: state.mood) { _, _ in repickVariant() }
        .onChange(of: state.isIdleActivity) { _, _ in repickVariant() }
        .onChange(of: petStore.roster.active) { _, _ in repickVariant() }
        .onReceive(NotificationCenter.default.publisher(for: .petSpritesChanged)) { _ in repickVariant() }
    }

    private var spriteSide: CGFloat {
        let clip = state.action.flatMap { actionSource(for: $0) }
        let source = clip?.source ?? pickedSource ?? fallbackCandidates.first
        let running = clip != nil && (state.action == .run || state.action == .runLeft || state.action == .runRight)
        return 160 * spriteScale(source: source, hasAction: clip != nil, running: running)
    }

    /// 以跑步 GIF 的头部大小为参照，分别校正原表情的构图比例。
    private func spriteScale(source: SpriteSource?, hasAction: Bool, running: Bool) -> CGFloat {
        guard petStore.active.assetPrefix == "doro" else { return 1 }
        if running { return 0.64 }
        if hasAction { return 1 }
        let name: String
        switch source {
        case .gif(let url): name = url.deletingPathExtension().lastPathComponent
        case .asset(let asset): name = asset
        case nil: return 1
        }
        let key = name.hasPrefix("doro-") ? String(name.dropFirst(5)) : name
        switch key {
        case "think": return 0.42
        case "daze": return 0.45
        case "idle-2": return 0.48
        case "idle-3": return 0.51
        case "angry-2", "cheer-2", "sleep": return 0.55
        case "cheer", "love-2", "talk": return 0.62
        case "sad", "remind": return 0.65
        case "idle", "love": return 0.70
        case "angry": return 0.85
        default: return 0.58
        }
    }

    private var placeholder: String {
        switch state.mood {
        case .idle: "🐾"
        case .think: "🤔"
        case .sad: "🥺"
        case .cheer: "✨"
        case .angry: "😡"
        case .love: "💗"
        case .sleep: "💤"
        }
    }

    private var scaleForMood: CGFloat {
        if petStore.active.assetPrefix == "doro" { return 1 }
        return switch state.mood {
        case .cheer: 1.10
        case .sad: 0.95
        case .sleep: 0.92
        case .think: 0.9
        default: 1.0
        }
    }

}

/// 桌宠脚下的小输入条 —— 跟 SpeechBubbleView 同款 ultraThinMaterial + 圆角，
/// 不要那种纯白冷冰冰的对话框。回复直接通过 ChatModel 流回 state.bubbleText，
/// 桌宠头顶的气泡就会显示，所以这里只管"输入"。
private struct InlineChatBar: View {
    @ObservedObject var chat: ChatModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("和我说说…", text: $chat.input, axis: .horizontal)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.pink.opacity(0.35), lineWidth: 0.8)
                )
                .focused($focused)
                .onSubmit { submit() }

            Button {
                submit()
            } label: {
                Image(systemName: chat.sending ? "stop.circle.fill" : "paperplane.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.pink.opacity(0.9))
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            }
            .buttonStyle(.plain)
            .disabled(!chat.sending && chat.input.trimmingCharacters(in: .whitespaces).isEmpty)
            .help(chat.sending ? "停止" : "发送（Enter）")
        }
    }

    private func submit() {
        if chat.sending {
            chat.stop()
        } else {
            chat.send()
        }
    }
}

/// 透明的 AppKit 拖拽手柄。
/// SwiftUI 的 DragGesture 走 gesture pipeline，跟随鼠标会有可感的延迟；
/// `NSWindow.performDrag(with:)` 走 AppKit 原生 drag loop，跟系统标题栏一样跟手。
/// 同时承担：
/// - 点一下（窗口没动）→ onTap
/// - 右键 → 弹自己拼的 NSMenu（替代 SwiftUI 的 .contextMenu）
struct PetDragHandle: NSViewRepresentable {
    let onTap: () -> Void
    let onPickMode: (PetDisplayMode) -> Void
    let currentMode: PetDisplayMode
    let currentMood: PetMood
    let onExpressionStep: (Int) -> Void
    let currentAction: PetAction?
    let expressionPlayback: PetExpressionPlayback
    let onPickPlayback: (PetExpressionPlayback) -> Void
    let onPickMood: (PetMood) -> Void
    let availableActions: [PetAction]
    let onAction: (PetAction) -> Void
    let pets: [PetProfile]
    let activePetID: String
    let onPickPet: (String) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = PetDragHandleView()
        v.apply(onTap: onTap, onPickMode: onPickMode,
                currentMode: currentMode, currentMood: currentMood, onExpressionStep: onExpressionStep, currentAction: currentAction, expressionPlayback: expressionPlayback, onPickPlayback: onPickPlayback, onPickMood: onPickMood,
                availableActions: availableActions, onAction: onAction,
                pets: pets, activePetID: activePetID, onPickPet: onPickPet)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let v = nsView as? PetDragHandleView else { return }
        v.apply(onTap: onTap, onPickMode: onPickMode,
                currentMode: currentMode, currentMood: currentMood, onExpressionStep: onExpressionStep, currentAction: currentAction, expressionPlayback: expressionPlayback, onPickPlayback: onPickPlayback, onPickMood: onPickMood,
                availableActions: availableActions, onAction: onAction,
                pets: pets, activePetID: activePetID, onPickPet: onPickPet)
    }
}

final class PetDragHandleView: NSView {
    private var onTap: (() -> Void)?
    private var onPickMode: ((PetDisplayMode) -> Void)?
    private var currentMode: PetDisplayMode = .full
    private var currentMood: PetMood = .idle
    private var onExpressionStep: ((Int) -> Void)?
    private var currentAction: PetAction?
    private var expressionPlayback: PetExpressionPlayback = .interactive
    private var onPickPlayback: ((PetExpressionPlayback) -> Void)?
    private var onPickMood: ((PetMood) -> Void)?
    private var availableActions: [PetAction] = []
    private var onAction: ((PetAction) -> Void)?
    private var pets: [PetProfile] = []
    private var activePetID: String = ""
    private var onPickPet: ((String) -> Void)?

    func apply(
        onTap: @escaping () -> Void,
        onPickMode: @escaping (PetDisplayMode) -> Void,
        currentMode: PetDisplayMode,
        currentMood: PetMood,
        onExpressionStep: @escaping (Int) -> Void,
        currentAction: PetAction?,
        expressionPlayback: PetExpressionPlayback,
        onPickPlayback: @escaping (PetExpressionPlayback) -> Void,
        onPickMood: @escaping (PetMood) -> Void,
        availableActions: [PetAction],
        onAction: @escaping (PetAction) -> Void,
        pets: [PetProfile],
        activePetID: String,
        onPickPet: @escaping (String) -> Void
    ) {
        self.onTap = onTap
        self.onPickMode = onPickMode
        self.currentMode = currentMode
        self.currentMood = currentMood
        self.onExpressionStep = onExpressionStep
        self.currentAction = currentAction
        self.expressionPlayback = expressionPlayback
        self.onPickPlayback = onPickPlayback
        self.onPickMood = onPickMood
        self.availableActions = availableActions
        self.onAction = onAction
        self.pets = pets
        self.activePetID = activePetID
        self.onPickPet = onPickPet
        (window as? PetFloatWindow)?.onExpressionStep = onExpressionStep
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("桌宠")
        setAccessibilityValue(currentAction?.label ?? currentMood.label)
        setAccessibilityHelp("点击后按上下键切换表情，按住可拖动")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers.isEmpty, event.keyCode == 125 || event.keyCode == 126 else {
            super.keyDown(with: event)
            return
        }
        onExpressionStep?(event.keyCode == 125 ? 1 : -1)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? PetFloatWindow)?.onExpressionStep = onExpressionStep
    }

    override func mouseDown(with event: NSEvent) {
        guard let win = window else { return }
        let petWindow = win as? PetFloatWindow
        // 先获取焦点：轻微移动、拖动和连续点击都不再漏掉键盘操作。
        NSApp.activate(ignoringOtherApps: true)
        win.makeKey()
        win.makeFirstResponder(self)
        petWindow?.expressionKeysSelected = true
        petWindow?.isPetDragging = true
        defer {
            petWindow?.isPetDragging = false
            win.makeFirstResponder(self)
        }
        let originBefore = win.frame.origin
        win.performDrag(with: event) // blocks until mouseUp；AppKit 原生 drag，零延迟
        if win.frame.origin == originBefore {
            // 没动 → 是一次点击
            onTap?()
            win.makeKey()
            win.makeFirstResponder(self)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()

        let moods = NSMenu(title: "切换表情")
        for mode in PetExpressionPlayback.allCases {
            let item = NSMenuItem(title: mode.label, action: #selector(handlePlayback(_:)), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.state = mode == expressionPlayback ? .on : .off
            item.target = self
            moods.addItem(item)
        }
        let moodParent = NSMenuItem(title: "切换表情", action: nil, keyEquivalent: "")
        moodParent.submenu = moods
        menu.addItem(moodParent)

        if !pets.isEmpty {
            let petMenu = NSMenu(title: "切换宠物")
            for pet in pets {
                let item = NSMenuItem(title: pet.name, action: #selector(handlePet(_:)), keyEquivalent: "")
                item.representedObject = pet.id
                item.state = pet.id == activePetID ? .on : .off
                item.target = self
                petMenu.addItem(item)
            }
            let parent = NSMenuItem(title: "切换宠物", action: nil, keyEquivalent: "")
            parent.submenu = petMenu
            menu.addItem(parent)
        }

        menu.addItem(.separator())

        for mode in PetDisplayMode.allCases where mode != currentMode {
            let it = NSMenuItem(title: mode.label, action: #selector(handleMode(_:)), keyEquivalent: "")
            it.representedObject = mode.rawValue
            it.target = self
            menu.addItem(it)
        }

        NSMenu.popUpContextMenu(menu, with: event, for: self)
        window?.makeKey()
        window?.makeFirstResponder(self)
        (window as? PetFloatWindow)?.expressionKeysSelected = true
    }

    @objc private func handlePlayback(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = PetExpressionPlayback(rawValue: raw) else { return }
        onPickPlayback?(mode)
    }

    @objc private func handleMood(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mood = PetMood(rawValue: raw) else { return }
        onPickMood?(mood)
    }
    @objc private func handleAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = PetAction(rawValue: raw), availableActions.contains(action) else { return }
        onAction?(action)
    }
    @objc private func handlePet(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              pets.contains(where: { $0.id == id }) else { return }
        onPickPet?(id)
    }
    @objc private func handleMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = PetDisplayMode(rawValue: raw) else { return }
        onPickMode?(mode)
    }
}
