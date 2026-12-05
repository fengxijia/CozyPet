import SwiftUI
import WebKit

/// Local-only renderer: scripts and optional character model live outside the application bundle.
struct Live2DPetView: NSViewRepresentable {
    let mood: String
    let action: String
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pet/live2d")
    static var available: Bool { ["index.html", "core.js", "pixi.js", "display.js", "Doro/Doro.moc3"].allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) } }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(LocalModelFiles(), forURLScheme: "cozypet")
        let view = WKWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.load(URLRequest(url: URL(string: "cozypet://local/index.html")!))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let data = try? JSONSerialization.data(withJSONObject: ["mood": mood, "action": action])
        guard let data, let json = String(data: data, encoding: .utf8) else { return }
        // Reapply after load as well as on subsequent state changes.
        view.evaluateJavaScript("window.petState = \(json); window.applyPetState?.();", completionHandler: nil)
        view.navigationDelegate = context.coordinator
        context.coordinator.state = json
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var state = "{}"
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("window.petState = \(state); window.applyPetState?.();", completionHandler: nil)
        }
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.evaluateJavaScript("window.app?.destroy(true);", completionHandler: nil)
        view.stopLoading()
        view.navigationDelegate = nil
    }
}

private final class LocalModelFiles: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "local" else { return }
        let root = Live2DPetView.root.resolvingSymlinksInPath()
        let file = root.appendingPathComponent(url.path).resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)); return
        }
        let types = ["html":"text/html", "js":"application/javascript", "json":"application/json", "png":"image/png", "moc3":"application/octet-stream"]
        task.didReceive(URLResponse(url: url, mimeType: types[file.pathExtension] ?? "application/octet-stream", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
