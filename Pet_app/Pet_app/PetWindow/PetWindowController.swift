import AppKit
import SwiftUI

/// 桌宠在屏幕上的显示形态。
/// - `full`：完整模式 —— 气泡 + 桌宠 + 输入条
/// - `hidden`：藏起来 —— 整个浮窗 orderOut，只剩菜单栏图标
enum PetDisplayMode: String, CaseIterable {
    case full
    case hidden

    var label: String {
        switch self {
        case .full: "完整"
        case .hidden: "隐藏"
        }
    }

    /// 该模式下浮窗的 content size
    var windowSize: NSSize {
        switch self {
        case .full: NSSize(width: 280, height: 340)
        case .hidden: NSSize(width: 280, height: 340) // 不显示，尺寸无意义；保持原值方便复原
        }
    }
}

/// Borderless 浮窗默认 `canBecomeKey == false`，导致在非 key 屏幕上首次点击被系统吞掉
/// （不会送到 SwiftUI gesture），桌宠看起来就「拖不动」。重写一下让它能成为 key。
final class PetFloatWindow: NSWindow {
    var isPetDragging = false
    var expressionKeysSelected = false
    var onExpressionStep: ((Int) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 让 hosting 区接受 first mouse —— 否则跨 app 切到桌宠所在屏，第一次点击只激活窗口、
/// 不会触发 DragGesture，需要点第二次才能拖。
///
/// 这里故意写死成 `NSHostingView<PetSpriteView>` 而非泛型：Swift 6.3 编译器在 Release `-O`
/// 优化「泛型子类的隐式 deinit」时 inliner 会 segfault。锁死一种 Content 类型就绕过去了。
final class FirstMouseHostingView: NSHostingView<PetSpriteView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class PetWindowController: NSWindowController {
    private let state: PetStateMachine
    private let petStore: PetStore
    private let chat: ChatModel
    private weak var app: AppDelegate?
    private let onTap: () -> Void
    private var movementTask: Task<Void, Never>?
    private var keyboardMonitor: Any?

    func move(for action: PetAction) {
        movementTask?.cancel()
        guard action == .run, let win = window else { return }
        movementTask = Task { @MainActor [weak self] in
            var lastTime = ProcessInfo.processInfo.systemUptime
            var preciseX = win.frame.minX
            var previousOrigin = win.frame.origin
            while let self, !Task.isCancelled, self.state.action == .run, win.isVisible {
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = min(max(now - lastTime, 0), 0.05)
                lastTime = now
                // performDrag 会运行嵌套事件循环；期间绝不能再写窗口位置。
                if (win as? PetFloatWindow)?.isPetDragging == true || NSEvent.pressedMouseButtons & 1 != 0 {
                    previousOrigin = win.frame.origin
                    preciseX = win.frame.minX
                    try? await Task.sleep(for: .milliseconds(16))
                    continue
                }
                // 拖动后从新位置继续，不把桌宠拉回原来的轨迹。
                if abs(win.frame.origin.x - previousOrigin.x) > 2 || abs(win.frame.origin.y - previousOrigin.y) > 2 {
                    previousOrigin = win.frame.origin
                    preciseX = win.frame.minX
                    try? await Task.sleep(for: .milliseconds(16))
                    continue
                }
                let bounds = (win.screen ?? NSScreen.main)?.visibleFrame ?? win.frame
                let minX = bounds.minX
                let maxX = max(minX, bounds.maxX - win.frame.width)
                // 保留小数累积值，避免窗口坐标取整造成左右速度不对称。
                let delta = CGFloat(elapsed) * 48.64 * (self.state.runningRight ? 1 : -1)
                let nextX = min(max(preciseX + delta, minX), maxX)
                preciseX = nextX
                win.setFrameOrigin(NSPoint(x: nextX, y: win.frame.minY))
                if nextX <= minX { self.state.runningRight = true }
                else if nextX >= maxX { self.state.runningRight = false }
                previousOrigin = win.frame.origin
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    init(state: PetStateMachine, petStore: PetStore, chat: ChatModel, app: AppDelegate, onTap: @escaping () -> Void) {
        self.state = state
        self.petStore = petStore
        self.chat = chat
        self.app = app
        self.onTap = onTap

        let rootView = PetSpriteView(state: state, petStore: petStore, chat: chat, app: app, onTap: onTap)
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        // 底下要塞一个输入条，所以比纯 sprite 时高一点、宽一点
        let size = NSSize(width: 280, height: 340)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: screen.maxX - size.width - 40,
            y: screen.minY + 80
        )
        let win = PetFloatWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.contentView = hostingView
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.level = .floating
        win.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary,
        ]
        win.isMovableByWindowBackground = true
        win.ignoresMouseEvents = false
        win.acceptsMouseMovedEvents = true
        super.init(window: win)
        // 在响应链之前处理本窗口的方向键，不依赖 SwiftUI 图片更新后的 first responder。
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak win] event in
            if event.keyCode == 125 || event.keyCode == 126 {
                UserDefaults.standard.set([
                    "time": Date.now.timeIntervalSince1970,
                    "keyCode": Int(event.keyCode),
                    "petIsKeyWindow": win.map { NSApp.keyWindow === $0 } ?? false,
                    "petSelected": win?.expressionKeysSelected ?? false,
                    "textEditor": win.map { $0.firstResponder is NSTextView || $0.firstResponder is NSTextField } ?? false
                ], forKey: "pet.keyboard.lastArrow")
            }
            guard let win, win.expressionKeysSelected, NSApp.keyWindow === win,
                  !(win.firstResponder is NSTextView), !(win.firstResponder is NSTextField),
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  event.keyCode == 125 || event.keyCode == 126,
                  let step = win.onExpressionStep else { return event }
            step(event.keyCode == 125 ? 1 : -1)
            return nil
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    func showPet() {
        window?.orderFrontRegardless()
    }

    /// 切换显示模式。负责窗口层面的尺寸 / 显隐；
    /// PetSpriteView 自己通过 @ObservedObject 观察 AppDelegate.displayMode 来切内容。
    /// 缩放时保持「窗口底部中线」不动 —— 桌宠在用户视野里看起来像是缩在原地，而不是飘到角落。
    func applyDisplayMode(_ mode: PetDisplayMode) {
        movementTask?.cancel()
        guard let win = window else { return }
        switch mode {
        case .hidden:
            win.orderOut(nil)
        case .full:
            let oldFrame = win.frame
            let oldBottomCenter = NSPoint(x: oldFrame.midX, y: oldFrame.minY)
            let newSize = mode.windowSize
            win.setContentSize(newSize)
            let newFrame = win.frame
            let dx = oldBottomCenter.x - newFrame.midX
            win.setFrameOrigin(NSPoint(x: newFrame.origin.x + dx, y: oldBottomCenter.y))
            if !win.isVisible {
                win.orderFrontRegardless()
            }
        }
        if state.action == .run, mode != .hidden { move(for: .run) }
    }
}
