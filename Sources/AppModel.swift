import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var cps: Double = 20 {
        didSet { persist() }
    }
    @Published var isRunning = false
    @Published var clickCount = 0
    @Published var status = "Stopped"
    @Published var button: ClickButton = .left {
        didSet { persist() }
    }
    @Published var target: ClickTarget = .followCursor {
        didSet { persist() }
    }
    @Published var fixedPoint = CGPoint(x: 400, y: 400) {
        didSet { persist() }
    }
    @Published var useClickLimit = false {
        didSet { persist() }
    }
    @Published var maxClicks = 100 {
        didSet { persist() }
    }
    @Published var startDelay: Double = 0 {
        didSet { persist() }
    }
    @Published var stopOnMove = false {
        didSet { persist() }
    }
    @Published var keepOnTop = false {
        didSet {
            persist()
            applyWindowLevel()
        }
    }
    @Published var isTrusted = Accessibility.isTrusted()
    @Published var scripts: [ClickScript] = []
    @Published var selectedScriptID: UUID?
    @Published var scriptDraft = ""
    @Published var scriptError: String?
    @Published var pickingPoint = false
    @Published var pickSecondsLeft = 0
    @Published var runningScriptName: String?

    let engine = ClickEngine()
    let hotkeys = HotkeyMonitor()
    let scriptRunner = ScriptRunner()
    private let store = ScriptStore()
    private var startWorkItem: DispatchWorkItem?
    private var trustTimer: Timer?
    private var accessibilityObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var didLoad = false

    var selectedScript: ClickScript? {
        scripts.first { $0.id == selectedScriptID }
    }

    var intervalMs: Double {
        1000.0 / max(cps, 1)
    }

    func bootstrap() {
        guard !didLoad else {
            refreshTrust()
            return
        }
        loadSettings()
        scripts = store.load(bundledExamples: ScriptStore.examples)
        if let first = scripts.first {
            selectedScriptID = first.id
            scriptDraft = first.body
        }
        wireCallbacks()
        watchAccessibilityChanges()
        refreshTrust()
        startTrustPolling()
        if isTrusted {
            hotkeys.start()
        } else {
            // First time the UI is up and the app needs control features:
            // AXIsProcessTrustedWithOptions(prompt: true) inserts PulseClick
            // into System Settings → Accessibility.
            Accessibility.requestAndRevealSettings()
        }
        applyWindowLevel()
        didLoad = true
    }

    private func watchAccessibilityChanges() {
        if let accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
        }
        // Fires when the user toggles PulseClick in System Settings.
        // TCC is not instant — re-check a few times after the notice.
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            for delay in [0.15, 0.6, 1.2, 2.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    self?.refreshTrust()
                }
            }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspace.removeObserver(observer)
        }
        workspaceObservers = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification
        ].map { name in
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.refreshTrust()
                }
            }
        }
    }

    func refreshTrust() {
        let trusted = Accessibility.isTrusted()
        let wasTrusted = isTrusted
        guard trusted != wasTrusted else { return }
        isTrusted = trusted
        if trusted {
            hotkeys.start()
            if !isRunning {
                status = "Allowed to control this computer"
            }
        } else {
            if isRunning {
                stopEverything(reason: "Need Accessibility permission")
            } else {
                status = "Need Accessibility permission"
            }
            hotkeys.stop()
        }
    }

    func promptAccessibility() {
        Accessibility.requestAndRevealSettings()
        startTrustPolling()
        refreshTrust()
    }

    func relaunch() {
        saveSelectedScript()
        Accessibility.relaunchApp()
    }

    private func startTrustPolling() {
        trustTimer?.invalidate()
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.refreshTrust()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trustTimer = timer
    }

    func toggleClicker() {
        if isRunning {
            stopEverything(reason: "Stopped")
        } else {
            startClicker()
        }
    }

    func startClicker() {
        guard !isRunning else { return }
        guard ensureTrusted() else { return }

        clickCount = 0
        runningScriptName = nil
        let delay = max(startDelay, 0)
        if delay > 0 {
            status = String(format: "Starting in %.1fs — Fn to cancel", delay)
            isRunning = true
            let work = DispatchWorkItem { [weak self] in
                self?.beginEngine()
            }
            startWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            isRunning = true
            beginEngine()
        }
    }

    func runSelectedScript() {
        if isRunning {
            stopEverything(reason: "Stopped")
            return
        }
        guard ensureTrusted() else { return }
        saveSelectedScript()
        do {
            let compiled = try ScriptParser.parse(scriptDraft)
            scriptError = nil
            clickCount = 0
            runningScriptName = compiled.name
            isRunning = true
            status = "Running script: \(compiled.name)"
            scriptRunner.start(compiled)
        } catch {
            scriptError = error.localizedDescription
            status = "Script error"
        }
    }

    func stopEverything(reason: String) {
        startWorkItem?.cancel()
        startWorkItem = nil
        engine.stop(reason: nil)
        scriptRunner.stop(reason: nil)
        isRunning = false
        runningScriptName = nil
        status = reason
    }

    func addScript() {
        saveSelectedScript()
        let script = ClickScript(
            id: UUID(),
            name: "New script",
            body: """
            name "New script"
            cps 20
            button left
            follow-cursor

            repeat 50
              click
            endrepeat
            """,
            isExample: false
        )
        _ = store.save(script)
        scripts.append(script)
        selectedScriptID = script.id
        scriptDraft = script.body
        scriptError = nil
    }

    func duplicateSelectedScript() {
        saveSelectedScript()
        guard var script = selectedScript else { return }
        script.id = UUID()
        script.name = script.name + " copy"
        if let compiledName = try? ScriptParser.parse(script.body).name {
            script.body = script.body.replacingOccurrences(of: "name \"\(compiledName)\"", with: "name \"\(script.name)\"")
            script.body = script.body.replacingOccurrences(of: "name \(compiledName)", with: "name \"\(script.name)\"")
        }
        _ = store.save(script)
        scripts.append(script)
        selectedScriptID = script.id
        scriptDraft = script.body
    }

    func deleteSelectedScript() {
        guard let script = selectedScript, scripts.count > 1 else { return }
        store.delete(script)
        scripts.removeAll { $0.id == script.id }
        if let first = scripts.first {
            selectedScriptID = first.id
            scriptDraft = first.body
        }
    }

    func selectScript(_ script: ClickScript) {
        saveSelectedScript()
        selectedScriptID = script.id
        scriptDraft = script.body
        scriptError = nil
    }

    func saveSelectedScript() {
        guard let id = selectedScriptID, let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[index].body = scriptDraft
        if let parsed = try? ScriptParser.parse(scriptDraft) {
            scripts[index].name = parsed.name
        }
        _ = store.save(scripts[index])
    }

    func startPickPoint() {
        guard !isRunning else { return }
        pickingPoint = true
        pickSecondsLeft = 3
        tickPick()
    }

    private func tickPick() {
        guard pickingPoint else { return }
        if pickSecondsLeft <= 0 {
            fixedPoint = Mouse.quartzLocation()
            target = .fixed
            pickingPoint = false
            status = String(format: "Point set to %.0f, %.0f", fixedPoint.x, fixedPoint.y)
            return
        }
        status = "Move the cursor — capturing in \(pickSecondsLeft)…"
        pickSecondsLeft -= 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.tickPick()
        }
    }

    private func beginEngine() {
        guard isRunning else { return }
        let config = ClickConfig(
            cps: cps,
            button: button,
            target: target,
            fixedPoint: fixedPoint,
            maxClicks: useClickLimit ? max(maxClicks, 1) : 0,
            stopOnMove: stopOnMove
        )
        status = "Running"
        engine.start(config)
    }

    private func ensureTrusted() -> Bool {
        refreshTrust()
        guard isTrusted else {
            status = "Need Accessibility permission"
            promptAccessibility()
            return false
        }
        if hotkeys.onFnStop == nil {
            wireCallbacks()
        }
        if !hotkeys.started {
            hotkeys.start()
        }
        return true
    }

    private func wireCallbacks() {
        engine.onBatchCount = { [weak self] count in
            Task { @MainActor in
                self?.clickCount = count
            }
        }
        engine.onStopped = { [weak self] reason in
            Task { @MainActor in
                self?.isRunning = false
                self?.runningScriptName = nil
                self?.status = reason
            }
        }
        scriptRunner.onCount = { [weak self] count in
            Task { @MainActor in
                self?.clickCount = count
            }
        }
        scriptRunner.onStopped = { [weak self] reason in
            Task { @MainActor in
                self?.isRunning = false
                self?.runningScriptName = nil
                self?.status = reason
            }
        }
        hotkeys.onFnStop = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.isRunning || self.pickingPoint {
                    self.pickingPoint = false
                    self.stopEverything(reason: "Stopped — Fn")
                }
            }
        }
        hotkeys.onToggle = { [weak self] in
            Task { @MainActor in
                self?.toggleClicker()
            }
        }
    }

    private func applyWindowLevel() {
        for window in NSApp.windows where window.isVisible {
            window.level = keepOnTop ? .floating : .normal
        }
    }

    private func persist() {
        guard didLoad else { return }
        let defaults = UserDefaults.standard
        defaults.set(cps, forKey: "cps")
        defaults.set(button.rawValue, forKey: "button")
        defaults.set(target.rawValue, forKey: "target")
        defaults.set(Double(fixedPoint.x), forKey: "fixedX")
        defaults.set(Double(fixedPoint.y), forKey: "fixedY")
        defaults.set(useClickLimit, forKey: "useClickLimit")
        defaults.set(maxClicks, forKey: "maxClicks")
        defaults.set(startDelay, forKey: "startDelay")
        defaults.set(stopOnMove, forKey: "stopOnMove")
        defaults.set(keepOnTop, forKey: "keepOnTop")
    }

    private func loadSettings() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "cps") != nil {
            cps = ClickEngine.clampCPS(defaults.double(forKey: "cps"))
        }
        if let raw = defaults.string(forKey: "button"), let value = ClickButton(rawValue: raw) {
            button = value
        }
        if let raw = defaults.string(forKey: "target"), let value = ClickTarget(rawValue: raw) {
            target = value
        }
        if defaults.object(forKey: "fixedX") != nil {
            fixedPoint = CGPoint(x: defaults.double(forKey: "fixedX"), y: defaults.double(forKey: "fixedY"))
        }
        useClickLimit = defaults.bool(forKey: "useClickLimit")
        if defaults.object(forKey: "maxClicks") != nil {
            maxClicks = max(defaults.integer(forKey: "maxClicks"), 1)
        }
        startDelay = defaults.double(forKey: "startDelay")
        stopOnMove = defaults.bool(forKey: "stopOnMove")
        keepOnTop = defaults.bool(forKey: "keepOnTop")
    }
}
