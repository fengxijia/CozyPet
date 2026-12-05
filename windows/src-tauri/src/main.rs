#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod motion;
use std::{sync::{Arc, atomic::{AtomicBool, AtomicU64, Ordering}}, time::{Duration, Instant}};
use tauri::{Emitter, Manager, PhysicalPosition, LogicalSize, menu::{Menu, MenuItem, CheckMenuItem}, tray::TrayIconBuilder};
use tauri_plugin_autostart::ManagerExt;

#[derive(Default)]
struct Movement { running: AtomicBool, paused: AtomicBool, generation: AtomicU64 }
#[tauri::command]
fn set_running(running: bool, state: tauri::State<Arc<Movement>>) {
    state.running.store(running, Ordering::SeqCst);
    state.generation.fetch_add(1, Ordering::SeqCst);
}
#[tauri::command]
fn pause_movement(paused: bool, state: tauri::State<Arc<Movement>>) { state.paused.store(paused, Ordering::SeqCst); }
#[tauri::command]
fn display_mode(mode: &str, window: tauri::WebviewWindow) -> Result<(), String> {
    if mode == "hidden" { return window.hide().map_err(|e| e.to_string()); }
    let (width, height) = match mode { "mini" => (110.0, 110.0), "full" => (260.0, 230.0), _ => return Err("无效显示模式".into()) };
    let pos = window.outer_position().map_err(|e| e.to_string())?;
    let old = window.outer_size().map_err(|e| e.to_string())?;
    let scale = window.scale_factor().map_err(|e| e.to_string())?;
    window.set_size(LogicalSize::new(width, height)).map_err(|e| e.to_string())?;
    let mut x = pos.x as f64 + (old.width as f64 - width * scale) / 2.0;
    let mut y = pos.y as f64 + old.height as f64 - height * scale;
    if let Some(monitor) = window.current_monitor().map_err(|e| e.to_string())? {
        let area = monitor.work_area();
        x = x.clamp(area.position.x as f64, (area.position.x as f64 + area.size.width as f64 - width*scale).max(area.position.x as f64));
        y = y.clamp(area.position.y as f64, (area.position.y as f64 + area.size.height as f64 - height*scale).max(area.position.y as f64));
    }
    window.set_position(PhysicalPosition::new(x.round() as i32,y.round() as i32)).map_err(|e| e.to_string())?;
    window.show().map_err(|e| e.to_string())
}
#[cfg(windows)]
fn mouse_down() -> bool { unsafe { windows_sys::Win32::UI::Input::KeyboardAndMouse::GetAsyncKeyState(0x01) < 0 } }
#[cfg(not(windows))]
fn mouse_down() -> bool { false }

fn start_movement(window: tauri::WebviewWindow, state: Arc<Movement>) {
    std::thread::spawn(move || {
        let mut last = Instant::now();
        let mut x = 0.0;
        let mut expected = None;
        let mut generation = u64::MAX;
        let mut right = false;
        loop {
            std::thread::sleep(Duration::from_millis(16));
            let dt = last.elapsed().as_secs_f64(); last = Instant::now();
            let Ok(pos) = window.outer_position() else { break };
            let current_generation = state.generation.load(Ordering::SeqCst);
            if current_generation != generation { generation = current_generation; right = false; expected = None; let _ = window.emit("run-direction", right); }
            if expected != Some(pos) { x = pos.x as f64; }
            if !state.running.load(Ordering::SeqCst) || state.paused.load(Ordering::SeqCst) || mouse_down() || !window.is_visible().unwrap_or(false) {
                x = pos.x as f64; expected = Some(pos); continue;
            }
            let (Ok(Some(monitor)), Ok(size)) = (window.current_monitor(), window.outer_size()) else { continue };
            let area = monitor.work_area();
            let (next, next_right) = motion::advance(x, right, dt, area.position.x as f64, area.position.x as f64 + area.size.width as f64 - size.width as f64, monitor.scale_factor());
            x = next;
            let target = PhysicalPosition::new(x.round() as i32, pos.y);
            if window.set_position(target).is_ok() { expected = Some(target); }
            if right != next_right { right = next_right; let _ = window.emit("run-direction", right); }
        }
    });
}
fn reveal(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") { let _ = window.emit("show-pet", ()); let _ = window.show(); let _ = window.set_focus(); }
}
fn main() {
    let state = Arc::new(Movement::default());
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| reveal(app)))
        .plugin(tauri_plugin_autostart::Builder::new().build())
        .manage(state.clone())
        .invoke_handler(tauri::generate_handler![set_running, pause_movement, display_mode])
        .setup(move |app| {
            let show = MenuItem::with_id(app, "show", "显示桌宠", true, None::<&str>)?;
            let autostart = CheckMenuItem::with_id(app, "autostart", "开机启动", true, app.autolaunch().is_enabled().unwrap_or(false), None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "退出 CozyPet", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show, &autostart, &quit])?;
            let autostart_item = autostart.clone();
            TrayIconBuilder::new().icon(app.default_window_icon().unwrap().clone()).tooltip("CozyPet")
                .menu(&menu).show_menu_on_left_click(true)
                .on_menu_event(move |app, event| match event.id.as_ref() {
                    "show" => reveal(app),
                    "quit" => app.exit(0),
                    "autostart" => {
                        let manager = app.autolaunch();
                        let enabled = manager.is_enabled().unwrap_or(false);
                        let result = if enabled { manager.disable() } else { manager.enable() };
                        let _ = autostart_item.set_checked(manager.is_enabled().unwrap_or(false));
                        if let Err(err) = result { let _ = app.emit("pet-error", format!("无法设置开机启动：{err}")); }
                    },
                    _ => ()
                }).build(app)?;
            let window = app.get_webview_window("main").unwrap();
            if let Some(monitor) = window.primary_monitor()? {
                let area = monitor.work_area(); let scale = monitor.scale_factor();
                window.set_position(PhysicalPosition::new(area.position.x + area.size.width as i32 - (300.0*scale) as i32, area.position.y + area.size.height as i32 - (310.0*scale) as i32))?;
            }
            start_movement(window.clone(), state.clone());
            Ok(())
        }).run(tauri::generate_context!()).expect("CozyPet 启动失败");
}
