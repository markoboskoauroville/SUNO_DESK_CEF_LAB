import AppKit

final class LabDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, CEFWebViewDelegate, NSTextFieldDelegate {
    var window: NSWindow!
    let pane = CEFWebPane()
    var web: CEFWebView { pane.web }
    let urlField = NSTextField()
    let resultField = NSTextField(labelWithString: "")
    var autoTestDone = false

    static let start = ProcessInfo.processInfo.environment["SGD_LAB_URL"] ?? "https://suno.com/create"
    static let evalTest = "JSON.stringify({title: document.title, href: location.href})"
    let outDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Suno Groq Desk/CEF-lab")

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "SGD CEF Lab v\(VERSION)"
        window.isReleasedWhenClosed = false
        window.delegate = self

        func button(_ t: String, _ s: Selector) -> NSButton {
            let b = NSButton(title: t, target: self, action: s); b.bezelStyle = .rounded; return b
        }
        urlField.stringValue = Self.start
        urlField.delegate = self
        urlField.target = self
        urlField.action = #selector(go)
        resultField.isSelectable = true
        resultField.lineBreakMode = .byTruncatingTail
        resultField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        resultField.stringValue = CEFRuntime.versionString

        let bar = NSStackView(views: [button("Back", #selector(back)), button("Reload", #selector(reload)), urlField,
                                      button("Eval test", #selector(evalTest)),
                                      button("Chrome window", #selector(chromeWindow)),
                                      button("DevTools", #selector(devTools))])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 2, right: 8)
        urlField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // Long URLs and results must never widen the window.
        for f in [urlField, resultField] {
            f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            f.cell?.usesSingleLineMode = true
            f.cell?.lineBreakMode = .byTruncatingTail
        }
        window.contentMinSize = NSSize(width: 640, height: 400)
        let resultBar = NSStackView(views: [resultField])
        resultBar.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 4, right: 10)

        web.delegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        let root = NSStackView(views: [bar, resultBar, web])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 0
        for v in [bar, resultBar, web] as [NSView] { v.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true }
        window.contentView = root
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pane.load(url: URL(string: Self.start)!)

        // Lab test hook: another process posts a distributed notification whose object is JS;
        // the result goes to ~/Library/Application Support/Suno Groq Desk/CEF-lab/last.json.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(remoteJS(_:)),
            name: Notification.Name("org.mantra.sgdceflab.js"), object: nil, suspensionBehavior: .deliverImmediately)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool { web.tryClose() }

    // MARK: toolbar
    @objc func go() {
        var s = urlField.stringValue.trimmingCharacters(in: .whitespaces)
        if !s.contains("://") { s = "https://" + s }
        web.load(s)
    }
    @objc func back() { web.goBack() }
    @objc func reload() { web.reload() }
    @objc func devTools() { web.showDevTools() }
    @objc func chromeWindow() { CEFRuntime.openChromeStyleWindow(withURL: web.currentURL ?? Self.start) }
    @objc func evalTest() { run(Self.evalTest, tag: "eval-test") }

    @objc func remoteJS(_ n: Notification) {
        guard let js = n.object as? String else { return }
        run(js, tag: "remote")
    }

    func run(_ js: String, tag: String) {
        web.evaluateJavaScript(js, detailedCompletion: { [weak self] json, error in
            guard let self = self else { return }
            var shown = json ?? "ERROR: \(error ?? "?")"
            // A JS string result arrives JSON-encoded; show the inner text for readability.
            if let j = json, j.hasPrefix("\""), let d = j.data(using: .utf8),
               let s = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) as? String { shown = s }
            self.resultField.stringValue = shown
            self.write(["tag": tag, "js": js, "json": json ?? NSNull(), "error": error ?? NSNull(),
                        "url": self.web.currentURL ?? "", "title": self.web.title ?? "",
                        "at": ISO8601DateFormatter().string(from: Date()), "cef": CEFRuntime.versionString])
        })
    }

    func write(_ o: [String: Any]) {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: outDir.appendingPathComponent("last.json"))
        }
    }

    // MARK: CEFWebViewDelegate
    func cefWebView(_ v: CEFWebView, didChangeURL url: String) { urlField.stringValue = url }
    func cefWebView(_ v: CEFWebView, didChangeTitle title: String) { window.title = "SGD CEF Lab v\(VERSION): \(title)" }
    func cefWebView(_ v: CEFWebView, didFinishLoadWithStatus s: Int) {
        if !autoTestDone, let u = v.currentURL, u.hasPrefix("http") {
            autoTestDone = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.evalTest() }
        }
    }
    func cefWebView(_ v: CEFWebView, didFailLoadURL url: String, code: Int, text: String) {
        resultField.stringValue = "load error \(code) \(text): \(url)"
    }

    // MARK: menu
    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit SGD CEF Lab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
}
