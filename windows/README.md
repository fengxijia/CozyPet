# CozyPet Windows · 第一阶段

独立的 Tauri 2 桌面版本。保留 macOS Swift 工程，不会覆盖 Mac 的应用或用户数据。

## 已实现

- 透明、无边框、置顶桌宠窗口；系统托盘恢复隐藏窗口、退出程序。
- Doro 与 Taffy 原始 GIF 表情；切换表情列出所有可用项，当前项打勾。点击宠物本体后可按 ↑／↓ 循环切换表情（含跑步）。
- Doro「跑步」：原 GIF 向左、镜像向右；到当前显示器可用区域边缘自动转向。
- 跑步画面为常规尺寸的 64%；GIF 0.64 倍速，平移 48.64 逻辑点/秒，与当前 Mac 参数一致。
- 保留小数位置，避免坐标取整造成左右速度不同；支持负坐标、多显示器和 DPI 缩放。
- Windows 鼠标按住时暂停自动移动；松手后从拖动后的新位置继续。
- 完整／小图标／隐藏，菜单仅列其他显示模式；双击切换大小。
- 托盘「开机启动」可勾选；单实例；记住宠物和显示大小，启动时保证可见。

此阶段**没有**迁移聊天、便签、朗读、工作流、角色导入和本地 TTS。不会显示没有实现的播放或聊天按钮。Nobi 没有独立的可移植 GIF 包，暂不加入。没有 Live2D。

## 当前验证状态

- 前端 TypeScript 检查、生产构建和 4 个测试通过。
- Rust 原生部分在 macOS 编译通过，3 个移动算法测试通过；跨平台预览窗口已启动验证并关闭。
- Windows 目标交叉检查在资源编译阶段被本机缺少 `llvm-rc` 阻断，尚未完成 Windows 编译。
- **还没有生成或验证 Windows EXE 安装包，也没有完成 Windows 真机验收。** 下方的 Windows 构建脚本或 GitHub Actions 用于完成这一步。

## 在 Windows 构建

目标：Windows 10/11 x64。ARM64 需另外验证。

第一次构建需要：

1. [Node.js 22 LTS](https://nodejs.org/) 或更新的受支持 LTS。
2. [Visual Studio Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/)，选择「使用 C++ 的桌面开发」，包含 MSVC 和 Windows SDK。
3. [Rust](https://rustup.rs/) 默认 MSVC 工具链。
4. [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)。安装包会处理缺少 WebView2 的情况。

安装后重新打开 PowerShell，在本目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\build-windows.ps1
```

这只对当前脚本进程设置执行策略，不修改系统策略。成功后安装程序在：

```
src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/*-setup.exe
```

安装程序尚未代码签名。开发工具只在构建时需要，普通用户安装成品不需要 Node 或 Rust。

## 不在自己的电脑安装编译工具

仓库提供 `.github/workflows/windows-build.yml`。代码提交到 GitHub 后，在 Actions 运行 **Windows desktop pet**，从成功任务的 Artifacts 下载 **CozyPet-Windows-x64**，解压后安装 EXE。工作流只生成构建附件，不自动发布 Release。

本地源码目录与交付 ZIP 不包含 Mac 的 API key、便签、聊天记录或个人角色配置。

## 开发与验证

```sh
npm ci
npm test
npm run build
cargo test --locked --manifest-path src-tauri/Cargo.toml
npm run tauri -- dev
```

`npm run dev` 提供浏览器预览：可右键选表情并检查 GIF 速度，但不模拟原生窗口移动、托盘或启动项。GIF 节奏由 canvas 解码控制，避免浏览器原生 `<img>` 无法调速的问题。

Windows 真机验收：

- 运行安装包，透明区域无白底，任务栏没有多余窗口，托盘图标存在。
- 跑步至少两次往返；左右等速、边缘转向，任务栏不被遮住。
- 跑步时拖动并保持按住两秒，松手后在新高度继续；不同缩放比例的显示器之间重复。
- 右键菜单展开时暂停移动；切表情停止跑步；切宠物恢复发呆。
- 小图标、隐藏、托盘恢复、双击、重复启动和退出都可用。
- 勾选开机启动后重新登录检查；取消勾选后再次检查。

## 代码分工

- `src-tauri/src/motion.rs`：位置累积、速度、边界与回归测试。
- `src-tauri/src/main.rs`：原生窗口移动、拖动暂停、托盘、启动项、单实例。
- `src/gif.ts`：GIF 透明帧合成与按时间播放。
- `src/main.ts`：表情、菜单、宠物、显示模式与原生事件。
- `public/pets/`：从现有 Mac 工程复制的原始 GIF；`npm run assets` 可重新同步。

素材沿用本项目已有来源，仅作个人使用；这次没有重新授权或评估商业分发权。
