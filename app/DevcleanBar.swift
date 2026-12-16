// DevcleanBar: menu bar item that shows swap usage and opens app/panel.html in a popover.
// All logic stays in bin/devclean; this file only hosts the page and turns its buttons into devclean commands.
// Build: install.sh (swiftc + a minimal .app bundle so macOS permission prompts name "DevcleanBar").
import Cocoa
import WebKit

let home = FileManager.default.homeDirectoryForCurrentUser.path
// ~/.local/bin/devclean is a symlink into the repo; the panel page sits next to it in the repo.
let devclean = URL(fileURLWithPath: home + "/.local/bin/devclean").resolvingSymlinksInPath()
let appDir = devclean.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("app")
let panelURL = appDir.appendingPathComponent("panel.html")
let cacheURL = URL(fileURLWithPath: home + "/.cache/devclean-panel.json")

final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    var pressedAt = 0.0, closedAt = 0.0  // seconds since boot, as NSEvent.timestamp
    var web: WKWebView!
    var pageLoaded = false
    var pausedWin: NSWindow?  // "顯示全部" opens the same page as #paused in a resizable window
    var loaded = Set<ObjectIdentifier>()
    var lang = UserDefaults.standard.string(forKey: "lang") ?? "zh-Hant"  // the panel's 繁/简/EN switch
    var refreshing = false
    var json: String?

    // devclean://stop-ws?ws=<id>,<id> from the cmux custom sidebar (cmux/sidebars/devclean.js): an interpreted
    // sidebar cannot start processes, but it can open a URL, and this app owns the devclean:// scheme.
    func applicationWillFinishLaunching(_ note: Notification) {
        // One icon only: a second launch (e.g. `open` while launchd's copy runs) exits at once. Exit 0, so
        // launchd's KeepAlive (SuccessfulExit=false) does not restart it.
        let me = ProcessInfo.processInfo.processIdentifier
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains(where: { $0.processIdentifier != me }) { exit(0) }
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let u = URLComponents(string: s) else { return }
        let line = "\(Date()) \(s)\n"
        if let h = FileHandle(forWritingAtPath: home + "/Library/Logs/devclean-url.log") {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
        } else { try? line.write(toFile: home + "/Library/Logs/devclean-url.log", atomically: true, encoding: .utf8) }
        let ws = u.queryItems?.first(where: { $0.name == "ws" })?.value ?? ""
        if u.host == "stop-ws", !ws.isEmpty { run(["--stop-ws", ws], done: { _ in self.refresh() }) }
        if u.host == "close-ws", !ws.isEmpty { run(["--close-ws", ws], done: { _ in self.refresh() }) }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        web = makeWeb(NSRect(x: 0, y: 0, width: 400, height: 580))
        // ponytail: opaque web view; a transparent one renders blurrier text on 1x external displays.
        let vc = NSViewController()
        vc.view = web
        popover.contentViewController = vc
        popover.contentSize = NSSize(width: 400, height: 580)
        popover.behavior = .transient
        popover.delegate = self
        // ponytail: private KVC key, no public API hides the arrow; if Apple drops it, the arrow just comes back.
        if popover.responds(to: NSSelectorFromString("shouldHideAnchor")) {
            popover.setValue(true, forKey: "shouldHideAnchor")
        }
        web.loadFileURL(panelURL, allowingReadAccessTo: appDir)
        reloadIfChanged()  // records the loaded version

        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        // .transient alone misses clicks on other apps' menu bar items: an agent app (no Dock icon) is often
        // not deactivated by them, so the panel stayed open under the other menu. Close on any outside click
        // and whenever the app loses focus.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.popover.performClose(nil)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.popover.performClose(nil) }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            self?.pressedAt = e.timestamp
            return e
        }
        if let data = try? Data(contentsOf: cacheURL) { apply(String(decoding: data, as: UTF8.self)) }
        else { setTitle("…", hot: false) }
        refresh()
        if let k = ProcessInfo.processInfo.environment["DEVCLEANBAR_OPEN"] { openList(k) }
        Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.refresh() }
        // While the panel or the sessions window is open, keep session states (等你回覆, 運行中) close to the
        // cmux sidebar's 3 s. One refresh takes ~4 s; `refreshing` skips a tick that would overlap.
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self = self, self.popover.isShown || self.pausedWin?.isVisible == true else { return }
            self.refresh()
        }
    }

    func makeWeb(_ frame: NSRect) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "devclean")
        let w = WKWebView(frame: frame, configuration: cfg)
        w.navigationDelegate = self
        return w
    }

    /// Runs JS in every loaded page (popover and, if open, the paused window).
    func eval(_ js: String) {
        for w in [web, pausedWin?.contentView as? WKWebView].compactMap({ $0 }) where loaded.contains(ObjectIdentifier(w)) {
            w.evaluateJavaScript(js)
        }
    }

    /// Opens the session manager window on `kind` ("running" or "paused"), or switches it there if already open.
    func openList(_ kind: String) {
        popover.performClose(nil)
        reloadIfChanged()
        if pausedWin == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Claude sessions"
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 420, height: 400)
            let v = makeWeb(w.contentRect(forFrameRect: w.frame))
            w.contentView = v
            v.loadFileURL(URL(string: panelURL.absoluteString + "#" + kind)!, allowingReadAccessTo: appDir)
            w.center()
            pausedWin = w
        } else if let v = pausedWin?.contentView as? WKWebView {
            v.evaluateJavaScript("showList('\(kind)')")
        }
        NSApp.activate(ignoringOtherApps: true)
        pausedWin?.makeKeyAndOrderFront(nil)
        refresh()
    }

    var pageStamp: Date?  // panel.html mtime the open pages were loaded from

    /// Reload the pages when panel.html changed since they loaded. Without this a long-running app kept old
    /// JS: it let one-session panes be ticked after the page learned to hide them, and every pause failed.
    func reloadIfChanged() {
        let m = (try? FileManager.default.attributesOfItem(atPath: panelURL.path))?[.modificationDate] as? Date
        if pageStamp == nil { pageStamp = m; return }
        guard m != pageStamp else { return }
        pageStamp = m
        for w in [web, pausedWin?.contentView as? WKWebView].compactMap({ $0 }) {
            loaded.remove(ObjectIdentifier(w))
            w.reload()
        }
    }

    func popoverWillClose(_ note: Notification) { closedAt = ProcessInfo.processInfo.systemUptime }

    @objc func toggle() {
        // Right click (or control-click): a small menu with Quit. A clean exit is not relaunched by launchd
        // (KeepAlive SuccessfulExit=false); the app comes back at next login.
        if let e = NSApp.currentEvent, e.type == .rightMouseUp || e.modifierFlags.contains(.control),
           let button = item.button {
            popover.performClose(nil)
            let menu = NSMenu()
            menu.addItem(withTitle: "Quit DevcleanBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        // Pressed while the panel was open: this click is what closed it. macOS closes the transient popover
        // up to ~70 ms before the press's own timestamp (log 2026-12-10), so allow 0.3 s either way.
        if NSApp.currentEvent?.type == .leftMouseUp, pressedAt - closedAt < 0.3 { return }
        reloadIfChanged()
        guard let button = item.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        refresh()
    }

    func setTitle(_ text: String, hot: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: hot ? NSColor.systemOrange : NSColor.labelColor,
        ]
        item.button?.attributedTitle = NSAttributedString(string: text, attributes: attrs)
    }

    func apply(_ text: String) {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        json = text
        let swap = (obj["swap_gb"] as? Double).map { String(format: "%.1fG", $0) } ?? "?"
        setTitle(swap, hot: (obj["hot"] as? Bool) ?? false)
        push()
    }

    func push() {
        guard let j = json else { return }
        eval("render(\(j))")  // the JSON is a valid JS object literal
        if let plan = try? String(contentsOfFile: home + "/.cache/devclean-plan.json", encoding: .utf8) {
            eval("renderPlan(\(plan))")  // last result, so the disk tab is never empty
        }
    }

    func runPlan() {
        eval("renderPlan(null)")  // shows the "checking" state
        run(["--plan-json"]) { out in if !out.isEmpty { self.eval("renderPlan(\(out))") } }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        loaded.insert(ObjectIdentifier(webView))
        webView.evaluateJavaScript("setLang('\(lang)', true)")
        push()
        if refreshing { eval("setBusy(true)") }
        // Self-check without screen-recording permission: DEVCLEANBAR_SNAPSHOT=<png> renders the panel to a file.
        let env = ProcessInfo.processInfo.environment  // DEVCLEANBAR_OPEN=paused snapshots the paused window instead
        if webView === (env["DEVCLEANBAR_OPEN"] != nil ? pausedWin?.contentView : web), let out = env["DEVCLEANBAR_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                webView.takeSnapshot(with: nil) { img, _ in
                    if let tiff = img?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                       let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: out))
                    }
                }
            }
        }
    }

    func refresh() {
        if refreshing { return }
        refreshing = true
        eval("setBusy(true)")
        run(["--panel-json"]) { out in
            self.refreshing = false
            self.eval("setBusy(false)")
            guard !out.isEmpty else { return }
            try? out.write(to: cacheURL, atomically: true, encoding: .utf8)
            self.apply(out)
        }
    }

    /// Runs `devclean <args>` off the main thread; `done` gets its stdout on the main thread.
    func run(_ args: [String], done: ((String) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = [devclean.path] + args
            var env = ProcessInfo.processInfo.environment
            env["DEVCLEAN_LANG"] = self.lang
            p.environment = env
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            var text = ""
            if (try? p.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            DispatchQueue.main.async { done?(text) }
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        let arg = body["arg"] as? String ?? ""
        let thenRefresh: (String) -> Void = { _ in self.refresh() }
        // ends the page's "pausing…/reopening…" state, then reloads the data
        let thenDone: (String) -> Void = { _ in self.eval("actionDone()"); self.refresh() }
        switch action {
        case "refresh": refresh()
        case "jump": popover.performClose(nil); run(["--jump", arg])
        // Confirm natively: an osascript dialog from a background process takes seconds to come forward.
        // stop, batch-stop and apply are confirmed inside the page (native alerts always show an icon slot)
        case "stop": run(["--stop", arg, "--yes"], done: thenDone)
        case "batch-stop": run(["--stop-many", arg, "--yes"], done: thenDone)
        case "batch-reopen": popover.performClose(nil); run(["--reopen-many", arg], done: thenDone)
        case "restart-dev": run(["--restart-dev", arg], done: thenRefresh)
        case "kill-orphan": run(["--kill-orphan", arg], done: thenDone)
        case "agent-pause": run(["--agent-pause", arg], done: thenDone)
        case "agent-resume": run(["--agent-resume", arg], done: thenDone)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(arg, forType: .string)
        case "plan": runPlan()
        case "lang":
            lang = arg
            UserDefaults.standard.set(arg, forKey: "lang")
            eval("setLang('\(arg)', true)")  // keep the popover and the paused window in step
        case "open-paused": openList("paused")
        case "open-running": openList("running")
        case "free-deps": popover.performClose(nil); run(["--free-deps"]) { _ in self.runPlan() }  // devclean confirms with the size
        case "reveal": popover.performClose(nil); NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: arg)])
        case "apply": run(["--apply"]) { _ in self.refresh(); self.runPlan() }
        case "memfile": popover.performClose(nil); run(["--show", home + "/.claude/devclean-memory.txt"])
        default: break
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
app.run()
