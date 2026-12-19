import Cocoa
import WebKit
import Vision
import UniformTypeIdentifiers

// MARK: - 原生离线看板应用：Antigravity Quota
// 安全红线：
// 1. WebView 禁止访问任何外网 URL，只加载 Bundle 内本地 ui.html
// 2. 绝不读取 Antigravity App 的内部数据库、Token 或 Keychain
// 3. 绝不启动任何后台定时器轮询 agy CLI
// 4. agy usage 仅在启动/切回窗口（60 秒冷却）或用户主动点击（20 秒冷却）时执行 1 次

final class LocalDashboardController: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private var window: NSWindow!
    private var webView: WKWebView!

    private let defaults = UserDefaults.standard
    private let kBoundJsonPath = "boundJsonPath"
    private let kCustomAgyPath = "customAgyPath"
    private let kLastAgySyncEpoch = "lastAgySyncEpoch"
    private let kWindowFrame = "mainWindowFrame"

    // 原生层强制冷却锁：手动 20 秒，启动/切回窗口自动同步 60 秒，严禁后台轮询
    private let agyManualCooldownSeconds: TimeInterval = 20.0
    private let agyAutoCooldownSeconds: TimeInterval = 60.0
    private var lastAgySyncDate: Date?
    private var isAgySyncRunning = false
    private var didFinishLaunchAt: Date = Date()

    private let fileIOQueue = DispatchQueue(label: "local.antigravity-quota.fileio", qos: .userInitiated)
    private let ocrQueue = DispatchQueue(label: "local.antigravity-quota.ocr", qos: .userInitiated)
    private let cliQueue = DispatchQueue(label: "local.antigravity-quota.cli", qos: .userInitiated)

    // MARK: - 生命周期
    func applicationDidFinishLaunching(_ notification: Notification) {
        didFinishLaunchAt = Date()
        if let savedEpoch = defaults.object(forKey: kLastAgySyncEpoch) as? TimeInterval, savedEpoch > 0 {
            lastAgySyncDate = Date(timeIntervalSince1970: savedEpoch)
        }

        setupMenuBar()
        setupWindow()
        loadLocalUI()
    }

    // 切回 App 前台时仅派发通知（避开启动瞬间 2.0 秒，防止与初始化同步重复触发）
    func applicationDidBecomeActive(_ notification: Notification) {
        guard Date().timeIntervalSince(didFinishLaunchAt) > 2.0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.dispatchUIEvent(name: "app-became-active")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func windowDidResize(_ notification: Notification) {
        saveWindowFrame()
    }

    func windowDidMove(_ notification: Notification) {
        saveWindowFrame()
    }

    private func saveWindowFrame() {
        defaults.set(NSStringFromRect(window.frame), forKey: kWindowFrame)
    }

    // MARK: - 菜单栏（包含标准 Edit 菜单以保证 WKWebView 内 ⌘C/⌘V/⌘A 正常工作）
    private func setupMenuBar() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 Antigravity Quota", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 Antigravity Quota", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 Antigravity Quota", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 编辑菜单
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 同步菜单
        let syncMenuItem = NSMenuItem()
        let syncMenu = NSMenu(title: "同步")
        let agyItem = syncMenu.addItem(withTitle: "从官方 CLI 同步 (agy usage)", action: #selector(triggerAgySyncFromMenu), keyEquivalent: "r")
        agyItem.target = self
        let ocrItem = syncMenu.addItem(withTitle: "从剪贴板识别 (OCR / 文本)", action: #selector(triggerClipboardOcrFromMenu), keyEquivalent: "v")
        ocrItem.keyEquivalentModifierMask = [.command, .shift]
        ocrItem.target = self
        syncMenu.addItem(NSMenuItem.separator())
        let chooseJsonItem = syncMenu.addItem(withTitle: "更换绑定的本地 JSON…", action: #selector(triggerChooseJsonFromMenu), keyEquivalent: "o")
        chooseJsonItem.target = self
        let revealJsonItem = syncMenu.addItem(withTitle: "在访达中显示数据文件", action: #selector(triggerRevealJsonFromMenu), keyEquivalent: "")
        revealJsonItem.target = self
        let chooseAgyItem = syncMenu.addItem(withTitle: "指定 agy CLI 路径…", action: #selector(triggerChooseAgyFromMenu), keyEquivalent: "")
        chooseAgyItem.target = self
        syncMenuItem.submenu = syncMenu
        mainMenu.addItem(syncMenuItem)

        // 窗口菜单
        let winMenuItem = NSMenuItem()
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winMenu.addItem(NSMenuItem.separator())
        winMenu.addItem(withTitle: "前置全部窗口", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        winMenuItem.submenu = winMenu
        mainMenu.addItem(winMenuItem)
        NSApp.windowsMenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "Antigravity Quota"
        alert.informativeText = "本地多账号配额看板与调度策略工具 (v1.0.0)\n\n• 界面纯离线运行，零外网请求\n• 支持 Apple Vision 本地离线截图识别\n• 启动及切回窗口自动同步官方 agy usage（60 秒冷却，手动 20 秒冷却）\n• 绝不后台定时轮询，绝不读取客户端凭证或数据库"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func triggerAgySyncFromMenu() {
        dispatchUIEvent(name: "menu-sync-agy")
    }

    @objc private func triggerClipboardOcrFromMenu() {
        dispatchUIEvent(name: "menu-sync-clipboard")
    }

    @objc private func triggerChooseJsonFromMenu() {
        dispatchUIEvent(name: "menu-choose-json")
    }

    @objc private func triggerRevealJsonFromMenu() {
        let path = resolveJsonPath()
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    @objc private func triggerChooseAgyFromMenu() {
        dispatchUIEvent(name: "menu-choose-agy")
    }

    private func dispatchUIEvent(name: String) {
        let js = "window.__nativeEvent && window.__nativeEvent(\(jsonStringLiteral(name)));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - 窗口与 WKWebView（原生融合标题栏 + 严格离线隔离）
    private func setupWindow() {
        let defaultRect = NSRect(x: 120, y: 80, width: 1160, height: 780)
        var initialRect = defaultRect
        if let saved = defaults.string(forKey: kWindowFrame) {
            let parsed = NSRectFromString(saved)
            if parsed.width >= 920 && parsed.height >= 600 {
                initialRect = parsed
            }
        }

        window = NSWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Antigravity Quota"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 920, height: 600)
        window.delegate = self
        window.backgroundColor = NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0)
        if defaults.string(forKey: kWindowFrame) == nil {
            window.center()
        }

        let contentController = WKUserContentController()
        contentController.add(self, name: "nativeBridge")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        webView = WKWebView(frame: window.contentView!.bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        window.contentView?.addSubview(webView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applyWindowAppearance(theme: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if theme == "dark" {
                self.window.appearance = NSAppearance(named: .darkAqua)
                self.window.backgroundColor = NSColor(srgbRed: 0.051, green: 0.063, blue: 0.090, alpha: 1.0)
            } else {
                self.window.appearance = NSAppearance(named: .aqua)
                self.window.backgroundColor = NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0)
            }
        }
    }

    private func loadLocalUI() {
        guard let resURL = Bundle.main.resourceURL else { return }
        let htmlURL = resURL.appendingPathComponent("ui.html")
        webView.loadFileURL(htmlURL, allowingReadAccessTo: resURL)
    }

    // 禁止 WebView 访问任何非本地文件 URL；外链交由系统浏览器打开
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.isFileURL || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" {
            decisionHandler(.allow)
            return
        }
        if url.scheme == "https" || url.scheme == "http" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, (url.scheme == "https" || url.scheme == "http") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    // MARK: - JS Bridge
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nativeBridge",
              let body = message.body as? [String: Any],
              let reqId = body["reqId"] as? String,
              let method = body["method"] as? String else {
            return
        }
        let params = body["params"] as? [String: Any] ?? [:]

        switch method {
        case "initState":
            handleInitState(reqId: reqId)
        case "saveState":
            handleSaveState(reqId: reqId, params: params)
        case "chooseJsonFile":
            handleChooseJsonFile(reqId: reqId, mode: params["mode"] as? String ?? "open")
        case "revealJsonFile":
            triggerRevealJsonFromMenu()
            resolve(reqId: reqId, payload: ["ok": true])
        case "exportBackup":
            handleExportBackup(reqId: reqId, params: params)
        case "checkAgyStatus":
            handleCheckAgyStatus(reqId: reqId)
        case "chooseAgyBinary":
            handleChooseAgyBinary(reqId: reqId)
        case "syncFromAgy":
            handleSyncFromAgy(reqId: reqId, isAuto: (params["isAuto"] as? Bool) ?? false)
        case "setWindowAppearance":
            let theme = (params["theme"] as? String) ?? "light"
            applyWindowAppearance(theme: theme)
            resolve(reqId: reqId, payload: ["ok": true])
        case "performWindowDrag":
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let ev = NSApp.currentEvent else { return }
                self.window.performDrag(with: ev)
            }
            resolve(reqId: reqId, payload: ["ok": true])
        case "readClipboardForSync":
            handleReadClipboardForSync(reqId: reqId)
        case "ocrImageFile":
            handleOcrChooseImageFile(reqId: reqId)
        case "ocrImageDataUrl":
            handleOcrImageDataUrl(reqId: reqId, params: params)
        case "openExternal":
            if let urlStr = params["url"] as? String, let url = URL(string: urlStr),
               (url.scheme == "https" || url.scheme == "http") {
                NSWorkspace.shared.open(url)
            }
            resolve(reqId: reqId, payload: ["ok": true])
        default:
            resolve(reqId: reqId, payload: ["ok": false, "error": "未知原生方法: \(method)"])
        }
    }

    private func resolve(reqId: String, payload: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
                  let json = String(data: data, encoding: .utf8) else {
                return
            }
            let js = "window.__nativeResolve && window.__nativeResolve(\(self.jsonStringLiteral(reqId)), \(json));"
            self.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else {
            return "\"\""
        }
        return String(arr.dropFirst().dropLast())
    }

    // MARK: - 本地 JSON 持久化与滚动备份
    private func resolveJsonPath() -> String {
        if let saved = defaults.string(forKey: kBoundJsonPath), !saved.isEmpty {
            return saved
        }
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("AntigravityQuota", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("antigravity-accounts.json").path
    }

    private func handleInitState(reqId: String) {
        let jsonPath = resolveJsonPath()
        let agyPath = resolveAgyPath()
        let cooldownLeft = remainingCooldownSeconds()

        fileIOQueue.async { [weak self] in
            guard let self = self else { return }
            var loadedState: Any = NSNull()
            var readError: String?

            if FileManager.default.fileExists(atPath: jsonPath) {
                do {
                    let data = try Data(contentsOf: URL(fileURLWithPath: jsonPath))
                    loadedState = try JSONSerialization.jsonObject(with: data, options: [])
                } catch {
                    readError = "读取本地 JSON 失败: \(error.localizedDescription)"
                }
            }

            var payload: [String: Any] = [
                "ok": true,
                "jsonPath": jsonPath,
                "fileExists": FileManager.default.fileExists(atPath: jsonPath),
                "state": loadedState,
                "agyPath": agyPath ?? NSNull(),
                "agyAvailable": agyPath != nil,
                "cooldownRemaining": cooldownLeft,
                "appVersion": "1.0.0"
            ]
            if let err = readError {
                payload["readError"] = err
            }
            self.resolve(reqId: reqId, payload: payload)
        }
    }

    private func handleSaveState(reqId: String, params: [String: Any]) {
        guard let stateObj = params["state"] else {
            resolve(reqId: reqId, payload: ["ok": false, "error": "缺少 state 数据"])
            return
        }
        let jsonPath = resolveJsonPath()

        fileIOQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let targetURL = URL(fileURLWithPath: jsonPath)
                let parentDir = targetURL.deletingLastPathComponent()
                let fm = FileManager.default
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

                // 如果已有旧版本文件，首次升级前保底一份 v4 备份；并执行每日滚动备份
                self.backupIfNeeded(existingFile: targetURL, parentDir: parentDir)

                let data = try JSONSerialization.data(withJSONObject: stateObj, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: targetURL, options: .atomic)

                self.resolve(reqId: reqId, payload: [
                    "ok": true,
                    "jsonPath": jsonPath,
                    "savedAt": ISO8601DateFormatter().string(from: Date())
                ])
            } catch {
                self.resolve(reqId: reqId, payload: [
                    "ok": false,
                    "error": "写入本地 JSON 失败: \(error.localizedDescription)"
                ])
            }
        }
    }

    private func backupIfNeeded(existingFile: URL, parentDir: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: existingFile.path) else { return }

        let backupDir = parentDir.appendingPathComponent("backups", isDirectory: true)
        do {
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            let existingData = try Data(contentsOf: existingFile)

            // 首次发现 v4 文件时额外留存一份 v4-auto 备份
            if let obj = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any],
               let ver = obj["version"] as? Int, ver < 5 {
                let v4Bak = backupDir.appendingPathComponent("antigravity-accounts-v\(ver)-auto.json")
                if !fm.fileExists(atPath: v4Bak.path) {
                    try existingData.write(to: v4Bak, options: .atomic)
                }
            }

            // 按日滚动备份
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let dayStr = df.string(from: Date())
            let dailyBak = backupDir.appendingPathComponent("antigravity-accounts-\(dayStr).json")
            if !fm.fileExists(atPath: dailyBak.path) {
                try existingData.write(to: dailyBak, options: .atomic)
            }

            // 清理超过 30 天的每日备份（不删除 *-initial.json 或 *-auto.json）
            let expireDate = Date().addingTimeInterval(-30 * 86400)
            let items = try fm.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
            let regex = try NSRegularExpression(pattern: #"^antigravity-accounts-\d{4}-\d{2}-\d{2}\.json$"#)
            for url in items {
                let name = url.lastPathComponent
                let range = NSRange(location: 0, length: name.utf16.count)
                guard regex.firstMatch(in: name, range: range) != nil else { continue }
                if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                   let mtime = vals.contentModificationDate,
                   mtime < expireDate {
                    try? fm.removeItem(at: url)
                }
            }
        } catch {
            // 备份失败不阻塞主保存流程
        }
    }

    private func handleChooseJsonFile(reqId: String, mode: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if mode == "save" {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.json]
                panel.nameFieldStringValue = "antigravity-accounts.json"
                panel.title = "新建并绑定本地 JSON 存档"
                panel.beginSheetModal(for: self.window) { resp in
                    guard resp == .OK, let url = panel.url else {
                        self.resolve(reqId: reqId, payload: ["ok": false, "cancelled": true])
                        return
                    }
                    self.defaults.set(url.path, forKey: self.kBoundJsonPath)
                    self.resolve(reqId: reqId, payload: ["ok": true, "mode": "save", "jsonPath": url.path])
                }
            } else {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.json]
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                panel.title = "选择本地 JSON 存档"
                panel.beginSheetModal(for: self.window) { resp in
                    guard resp == .OK, let url = panel.url else {
                        self.resolve(reqId: reqId, payload: ["ok": false, "cancelled": true])
                        return
                    }
                    do {
                        let data = try Data(contentsOf: url)
                        let obj = try JSONSerialization.jsonObject(with: data, options: [])
                        self.defaults.set(url.path, forKey: self.kBoundJsonPath)
                        self.resolve(reqId: reqId, payload: ["ok": true, "mode": "open", "jsonPath": url.path, "state": obj])
                    } catch {
                        self.resolve(reqId: reqId, payload: ["ok": false, "error": "读取所选 JSON 失败: \(error.localizedDescription)"])
                    }
                }
            }
        }
    }

    private func handleExportBackup(reqId: String, params: [String: Any]) {
        guard let stateObj = params["state"] else {
            resolve(reqId: reqId, payload: ["ok": false, "error": "缺少导出数据"])
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            panel.nameFieldStringValue = "antigravity-accounts-\(df.string(from: Date())).json"
            panel.title = "导出 JSON 备份"
            panel.beginSheetModal(for: self.window) { resp in
                guard resp == .OK, let url = panel.url else {
                    self.resolve(reqId: reqId, payload: ["ok": false, "cancelled": true])
                    return
                }
                do {
                    let data = try JSONSerialization.data(withJSONObject: stateObj, options: [.prettyPrinted, .sortedKeys])
                    try data.write(to: url, options: .atomic)
                    self.resolve(reqId: reqId, payload: ["ok": true, "path": url.path])
                } catch {
                    self.resolve(reqId: reqId, payload: ["ok": false, "error": "导出失败: \(error.localizedDescription)"])
                }
            }
        }
    }

    // MARK: - 官方 agy CLI 按需调用（手动 20 秒 / 自动 60 秒冷却锁）
    private func resolveAgyPath() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let custom = defaults.string(forKey: kCustomAgyPath), !custom.isEmpty {
            candidates.append(custom)
        }
        if let envBin = ProcessInfo.processInfo.environment["AGY_BIN"], !envBin.isEmpty {
            candidates.append(envBin)
        }
        let home = fm.homeDirectoryForCurrentUser.path
        candidates.append(contentsOf: [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/usr/bin/agy"
        ])
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"], !pathEnv.isEmpty {
            for dir in pathEnv.split(separator: ":") {
                let p = URL(fileURLWithPath: String(dir)).appendingPathComponent("agy").path
                if !candidates.contains(p) {
                    candidates.append(p)
                }
            }
        }
        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    private func remainingCooldownSeconds(isAuto: Bool = false) -> Int {
        guard let last = lastAgySyncDate else { return 0 }
        let limit = isAuto ? agyAutoCooldownSeconds : agyManualCooldownSeconds
        let elapsed = Date().timeIntervalSince(last)
        let rem = Int(ceil(limit - elapsed))
        return max(0, rem)
    }

    private func handleCheckAgyStatus(reqId: String) {
        let agyPath = resolveAgyPath()
        resolve(reqId: reqId, payload: [
            "ok": true,
            "agyAvailable": agyPath != nil,
            "agyPath": agyPath ?? NSNull(),
            "cooldownRemaining": remainingCooldownSeconds()
        ])
    }

    private func handleChooseAgyBinary(reqId: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.showsHiddenFiles = true
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            panel.title = "选择官方 agy CLI 可执行文件"
            panel.beginSheetModal(for: self.window) { resp in
                guard resp == .OK, let url = panel.url else {
                    self.resolve(reqId: reqId, payload: ["ok": false, "cancelled": true])
                    return
                }
                guard FileManager.default.isExecutableFile(atPath: url.path) else {
                    self.resolve(reqId: reqId, payload: ["ok": false, "error": "所选文件不可执行，请选择 agy 二进制文件"])
                    return
                }
                self.defaults.set(url.path, forKey: self.kCustomAgyPath)
                self.resolve(reqId: reqId, payload: ["ok": true, "agyPath": url.path, "agyAvailable": true])
            }
        }
    }

    private func handleSyncFromAgy(reqId: String, isAuto: Bool = false) {
        guard let agyPath = resolveAgyPath() else {
            resolve(reqId: reqId, payload: [
                "ok": false,
                "reason": "not_found",
                "error": "未检测到官方 agy CLI，请先运行 bash scripts/install_agy_cli.sh 安装（默认 ~/.local/bin/agy），或在菜单栏「同步 → 指定 agy CLI 路径…」中手动选择"
            ])
            return
        }

        let rem = remainingCooldownSeconds(isAuto: isAuto)
        if rem > 0 {
            resolve(reqId: reqId, payload: [
                "ok": false,
                "reason": isAuto ? "skipped_cooldown" : "cooldown",
                "cooldownRemaining": remainingCooldownSeconds(isAuto: false),
                "autoCooldownRemaining": rem,
                "error": isAuto ? "切回自动同步冷却中（剩余 \(rem) 秒）" : "冷却保护中，请等待 \(rem) 秒后再手动同步"
            ])
            return
        }

        if isAgySyncRunning {
            resolve(reqId: reqId, payload: [
                "ok": false,
                "reason": "busy",
                "error": "正在执行一次同步，请稍候"
            ])
            return
        }

        isAgySyncRunning = true
        let now = Date()
        lastAgySyncDate = now
        defaults.set(now.timeIntervalSince1970, forKey: kLastAgySyncEpoch)

        cliQueue.async { [weak self] in
            guard let self = self else { return }
            defer { self.isAgySyncRunning = false }

            // 1. 检查登录状态
            let statusRes = self.runCLI(executable: agyPath, args: ["login", "--status"], timeout: 12)
            let isLoggedIn = statusRes.exitCode == 0

            if !isLoggedIn {
                self.resolve(reqId: reqId, payload: [
                    "ok": false,
                    "reason": "not_logged_in",
                    "cooldownRemaining": Int(self.agyManualCooldownSeconds),
                    "agyPath": agyPath,
                    "statusOutput": statusRes.combined,
                    "error": "agy 当前未登录（exit \(statusRes.exitCode)）。请先确认桌面 App 已登录；若 CLI 尚未共享登录态，可在终端运行 agy login 完成登录，或改用剪贴板识别。"
                ])
                return
            }

            // 2. 调用官方公开命令 agy usage --json（失败时回退到 agy usage 文本）
            var format = "json"
            var usageRes = self.runCLI(executable: agyPath, args: ["usage", "--json"], timeout: 18)
            if usageRes.exitCode != 0 || usageRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let textRes = self.runCLI(executable: agyPath, args: ["usage"], timeout: 18)
                if textRes.exitCode == 0 && !textRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    format = "text"
                    usageRes = textRes
                } else {
                    self.resolve(reqId: reqId, payload: [
                        "ok": false,
                        "reason": "usage_failed",
                        "cooldownRemaining": Int(self.agyManualCooldownSeconds),
                        "agyPath": agyPath,
                        "raw": usageRes.combined.isEmpty ? textRes.combined : usageRes.combined,
                        "error": "agy usage 执行失败（exit \(usageRes.exitCode)）：\(usageRes.combined.prefix(240))"
                    ])
                    return
                }
            }

            self.resolve(reqId: reqId, payload: [
                "ok": true,
                "isAuto": isAuto,
                "format": format,
                "raw": usageRes.stdout,
                "stderr": usageRes.stderr,
                "statusOutput": statusRes.combined,
                "agyPath": agyPath,
                "syncedAt": ISO8601DateFormatter().string(from: Date()),
                "cooldownRemaining": Int(self.agyManualCooldownSeconds)
            ])
        }
    }

    private struct CLIResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
        var combined: String {
            [stdout, stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private func runCLI(executable: String, args: [String], timeout: TimeInterval) -> CLIResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args

        // 传入最小化必要环境变量，不注入额外敏感信息
        var env = ProcessInfo.processInfo.environment
        let agyDir = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        let curPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(agyDir):\(curPath)"
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice

        let sema = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sema.signal() }

        do {
            try proc.run()
        } catch {
            return CLIResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        let waitResult = sema.wait(timeout: .now() + timeout)
        let timedOut = waitResult == .timedOut
        if timedOut {
            proc.terminate()
            _ = sema.wait(timeout: .now() + 2)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return CLIResult(
            exitCode: timedOut ? -2 : proc.terminationStatus,
            stdout: stdout,
            stderr: timedOut ? "命令执行超时（\(Int(timeout)) 秒）" : stderr,
            timedOut: timedOut
        )
    }

    // MARK: - 纯离线 Apple Vision OCR
    private func handleReadClipboardForSync(reqId: String) {
        let pb = NSPasteboard.general

        // 1. 优先检查剪贴板图片数据（截图 ⌘⌃⇧4 直接识别）
        if let image = NSImage(pasteboard: pb), let cg = cgImageFromNSImage(image) {
            runVisionOCR(on: cg, source: "clipboard-image", reqId: reqId)
            return
        }

        // 2. 检查剪贴板中复制的图片文件 URL
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let imgURL = urls.first(where: { isImageURL($0) }),
           let image = NSImage(contentsOf: imgURL),
           let cg = cgImageFromNSImage(image) {
            runVisionOCR(on: cg, source: "clipboard-file", reqId: reqId)
            return
        }

        // 3. 纯文本直接返回
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            resolve(reqId: reqId, payload: [
                "ok": true,
                "source": "clipboard-text",
                "text": text,
                "lines": text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            ])
            return
        }

        resolve(reqId: reqId, payload: [
            "ok": false,
            "error": "剪贴板里没有检测到截图或文字。请在 Antigravity App 中打开 Settings > Models & Usage，按 ⌘⌃⇧4 截图或复制文字后再试。"
        ])
    }

    private func handleOcrChooseImageFile(reqId: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.title = "选择配额截图进行离线 OCR 识别"
            panel.beginSheetModal(for: self.window) { resp in
                guard resp == .OK, let url = panel.url else {
                    self.resolve(reqId: reqId, payload: ["ok": false, "cancelled": true])
                    return
                }
                guard let image = NSImage(contentsOf: url), let cg = self.cgImageFromNSImage(image) else {
                    self.resolve(reqId: reqId, payload: ["ok": false, "error": "无法读取图片文件"])
                    return
                }
                self.runVisionOCR(on: cg, source: "file-image", reqId: reqId)
            }
        }
    }

    private func handleOcrImageDataUrl(reqId: String, params: [String: Any]) {
        guard let dataUrl = params["dataUrl"] as? String,
              let commaRange = dataUrl.range(of: ","),
              let data = Data(base64Encoded: String(dataUrl[commaRange.upperBound...])),
              let image = NSImage(data: data),
              let cg = cgImageFromNSImage(image) else {
            resolve(reqId: reqId, payload: ["ok": false, "error": "无法解析拖放的图片数据"])
            return
        }
        runVisionOCR(on: cg, source: "drop-image", reqId: reqId)
    }

    private func isImageURL(_ url: URL) -> Bool {
        let exts = Set(["png", "jpg", "jpeg", "webp", "tiff", "tif", "heic", "bmp", "gif"])
        return exts.contains(url.pathExtension.lowercased())
    }

    private func cgImageFromNSImage(_ image: NSImage) -> CGImage? {
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func runVisionOCR(on cgImage: CGImage, source: String, reqId: String) {
        ocrQueue.async { [weak self] in
            guard let self = self else { return }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                // 按阅读顺序从上到下、同列从左到右整理行文本
                let sorted = observations.sorted { a, b in
                    let dy = a.boundingBox.midY - b.boundingBox.midY
                    if abs(dy) > 0.015 {
                        return dy > 0 // Vision 原点在左下角，Y 越大越靠上
                    }
                    return a.boundingBox.minX < b.boundingBox.minX
                }
                let lines = sorted.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let text = lines.joined(separator: "\n")
                if text.isEmpty {
                    self.resolve(reqId: reqId, payload: [
                        "ok": false,
                        "error": "图片中未识别出有效文字，请截清晰一点的 Models & Usage 区域重试。"
                    ])
                    return
                }
                self.resolve(reqId: reqId, payload: [
                    "ok": true,
                    "source": source,
                    "text": text,
                    "lines": lines
                ])
            } catch {
                self.resolve(reqId: reqId, payload: [
                    "ok": false,
                    "error": "离线 OCR 识别失败: \(error.localizedDescription)"
                ])
            }
        }
    }
}

// MARK: - 入口
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = LocalDashboardController()
app.delegate = delegate
app.run()
