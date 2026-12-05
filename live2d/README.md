# Doro local renderer

The app checks `~/Library/Application Support/Pet/live2d` for index.html, core.js, pixi.js, display.js and Doro/Doro.moc3. It uses a restricted local URL scheme and loads no network assets at runtime. Other pets continue to use images.

Host source: index.html. Copy this file into the local runtime folder when updating animation behavior.

Dependencies installed locally:
- https://cubism.live2d.com/sdk-web/cubismcore/live2dcubismcore.min.js → core.js (Live2D proprietary license in file header)
- https://cdn.jsdelivr.net/npm/pixi.js@6.5.10/dist/browser/pixi.min.js → pixi.js (MIT)
- https://cdn.jsdelivr.net/npm/pixi-live2d-display@0.4.0/dist/cubism4.min.js → display.js (MIT)
- models/Doro from MelanTech/Dororo → Doro; retain author attribution in SOURCES.txt. The local model3.json adds Idle and Walk motion groups referring to Idle.motion3.json and motions/walk.motion3.json.

Model and Cubism runtime are local optional dependencies, not redistributed in the app source or application bundle. See original model author's terms before distribution.

Verified with a native WKWebView integration harness: model loaded and rendered nontransparent pixels. Release build succeeds. Doro can be selected in the context menu. Run moves the whole pet window; dragging or switching/hiding interrupts it. Idle head angles and breathing are procedural; no new jump/wave art is claimed.

The renderer is selected only for pet ID `doro-live2d`. The original `doro` profile remains GIF-based. Local Doro styling compresses upper mesh height by 22% around the neck, preserving fresh original vertices before each Cubism update; CSS adds a dark outer stroke. The gait uses a forward sawtooth phase, with the original left-facing model mirrored only for rightward movement. Reference: ~/Pictures/doro/spending-tons.GIF.
