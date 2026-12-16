import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum Accessibility {
    /// Live check. `AXIsProcessTrusted()` can stay false after a rebuild
    /// if TCC still points at an old cdhash, so also try the AX API itself
    /// and CoreGraphics post-event access.
    static func isTrusted() -> Bool {
        if AXIsProcessTrusted() { return true }

        let noPrompt: NSDictionary = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString: kCFBooleanFalse as Any
        ]
        if AXIsProcessTrustedWithOptions(noPrompt) { return true }

        if CGPreflightPostEventAccess() { return true }

        return canUseAccessibilityAPI()
    }

    /// True when this process can actually read the system-wide AX tree.
    /// That is the permission System Settings labels “Allowed”.
    private static func canUseAccessibilityAPI() -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedApplicationAttribute as CFString,
            &value
        )
        return error == .success
    }

    /// Registers PulseClick with TCC and, when untrusted, shows the system
    /// dialog: “PulseClick would like to control this computer using
    /// accessibility features.” The value must be a CFBoolean or macOS
    /// ignores the prompt and never inserts the app into
    /// Privacy & Security → Accessibility.
    @discardableResult
    static func prompt() -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString
        let options: NSDictionary = [promptKey: kCFBooleanTrue as Any]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Call while the app is running (not from a helper or unsigned binary).
    /// TCC then inserts PulseClick into the Accessibility list.
    static func requestAndRevealSettings() {
        registerWithTCC()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            openSettings()
        }
    }

    static func registerWithTCC() {
        _ = prompt()

        // Touch a real AX API so TCC records this .app even if the user
        // dismisses the first alert.
        let systemWide = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedApplicationAttribute as CFString,
            &focused
        )
    }

    static func openSettings() {
        let urls: [String]
        if #available(macOS 15.0, *) {
            urls = [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            ]
        } else {
            urls = [
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            ]
        }

        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) {
                return
            }
        }

        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    static func relaunchApp() {
        let appPath = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        try? Process.run(
            URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-c", "sleep 0.8; /usr/bin/open '\(appPath)'"]
        )
        NSApp.terminate(nil)
    }
}

final class HotkeyMonitor: @unchecked Sendable {
    static let fnKeyCode: Int64 = 63
    /// kVK_ANSI_U
    static let uKeyCode: Int64 = 32
    static let doublePressWindow: CFTimeInterval = 0.4

    var onFnStop: (() -> Void)?
    var onToggle: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fnWasDown = false
    private(set) var started = false
    private var lastUPress: CFTimeInterval = 0

    func start() {
        if started, tap != nil { return }
        stop()

        let mask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, _ in
                HotkeyHub.shared.handle(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: nil
        ) else {
            return
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        runLoopSource = source
        HotkeyHub.shared.monitor = self
        started = true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        started = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        if type == .flagsChanged {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == HotkeyMonitor.fnKeyCode {
                let fnDown = event.flags.contains(.maskSecondaryFn)
                if fnDown && !fnWasDown {
                    DispatchQueue.main.async { [weak self] in
                        self?.onFnStop?()
                    }
                }
                fnWasDown = fnDown
            }
            return
        }

        guard type == .keyDown else { return }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return }

        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            return
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard keyCode == HotkeyMonitor.uKeyCode else { return }

        let now = CFAbsoluteTimeGetCurrent()
        if lastUPress > 0, now - lastUPress <= HotkeyMonitor.doublePressWindow {
            lastUPress = 0
            DispatchQueue.main.async { [weak self] in
                self?.onToggle?()
            }
        } else {
            lastUPress = now
        }
    }
}

/// C callback trampoline. CGEvent taps cannot capture Swift context.
private final class HotkeyHub {
    static let shared = HotkeyHub()
    weak var monitor: HotkeyMonitor?

    func handle(type: CGEventType, event: CGEvent) {
        monitor?.handle(type: type, event: event)
    }
}
