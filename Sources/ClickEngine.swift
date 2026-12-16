import AppKit
import CoreGraphics
import Darwin
import Foundation

enum ClickButton: String, CaseIterable, Identifiable {
    case left
    case right
    case middle
    case doubleLeft

    var id: String { rawValue }

    var label: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .middle: return "Middle"
        case .doubleLeft: return "Double"
        }
    }
}

enum ClickTarget: String, CaseIterable, Identifiable {
    case followCursor
    case fixed

    var id: String { rawValue }
}

struct ClickConfig {
    var cps: Double
    var button: ClickButton
    var target: ClickTarget
    var fixedPoint: CGPoint
    var maxClicks: Int
    var stopOnMove: Bool
    var moveTolerance: CGFloat = 8
}

enum Mouse {
    static func quartzLocation() -> CGPoint {
        convertToQuartz(NSEvent.mouseLocation)
    }

    static func convertToQuartz(_ cocoa: NSPoint) -> CGPoint {
        let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main
        let height = primary?.frame.maxY ?? 0
        return CGPoint(x: cocoa.x, y: height - cocoa.y)
    }

    static func convertToCocoa(_ quartz: CGPoint) -> NSPoint {
        let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main
        let height = primary?.frame.maxY ?? 0
        return NSPoint(x: quartz.x, y: height - quartz.y)
    }
}

final class ClickEngine: @unchecked Sendable {
    static let maxCPS: Double = 200
    static let minCPS: Double = 1

    private let lock = NSLock()
    private var running = false
    private var generation = 0
    private var eventNumber = 1
    private var timebase = mach_timebase_info_data_t()

    var onBatchCount: ((Int) -> Void)?
    var onStopped: ((String) -> Void)?

    init() {
        mach_timebase_info(&timebase)
    }

    static func clampCPS(_ value: Double) -> Double {
        min(max(value, minCPS), maxCPS)
    }

    func start(_ config: ClickConfig) {
        lock.lock()
        generation += 1
        let myGeneration = generation
        running = true
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.run(config, generation: myGeneration)
        }
        thread.qualityOfService = .userInteractive
        thread.name = "PulseClick.ClickEngine"
        thread.start()
    }

    func stop(reason: String?) {
        stopInternal()
        if let reason {
            DispatchQueue.main.async { [weak self] in
                self?.onStopped?(reason)
            }
        }
    }

    private func stopInternal() {
        lock.lock()
        running = false
        lock.unlock()
    }

    func isRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    private func isRunning(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running && self.generation == generation
    }

    private func nanosToAbs(_ nanos: UInt64) -> UInt64 {
        nanos * UInt64(timebase.denom) / UInt64(timebase.numer)
    }

    private func run(_ config: ClickConfig, generation: Int) {
        let cps = ClickEngine.clampCPS(config.cps)
        let intervalNanos = UInt64((1_000_000_000.0 / cps).rounded())
        var next = mach_absolute_time()
        var clicks = 0
        var lastReported = 0
        let startPoint = Mouse.quartzLocation()
        let source = CGEventSource(stateID: .hidSystemState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        while isRunning(generation) {
            let cursorNow = (config.stopOnMove || config.target == .followCursor) ? Mouse.quartzLocation() : nil
            if config.stopOnMove, let now = cursorNow, hypot(now.x - startPoint.x, now.y - startPoint.y) > config.moveTolerance {
                report(clicks)
                stop(reason: "Stopped — mouse moved")
                return
            }

            let loc = config.target == .fixed ? config.fixedPoint : (cursorNow ?? Mouse.quartzLocation())
            postClick(at: loc, button: config.button, source: source)
            clicks += 1

            if clicks - lastReported >= 8 {
                lastReported = clicks
                report(clicks)
            }

            if config.maxClicks > 0, clicks >= config.maxClicks {
                report(clicks)
                stop(reason: "Finished \(clicks) clicks")
                return
            }

            next += nanosToAbs(intervalNanos)
            let nowAbs = mach_absolute_time()
            if next > nowAbs {
                mach_wait_until(next)
            } else {
                next = nowAbs
            }
        }

        if clicks != lastReported {
            report(clicks)
        }
    }

    private func report(_ clicks: Int) {
        DispatchQueue.main.async { [weak self] in
            self?.onBatchCount?(clicks)
        }
    }

    func postClick(at loc: CGPoint, button: ClickButton, source: CGEventSource?) {
        switch button {
        case .left:
            postPair(at: loc, down: .leftMouseDown, up: .leftMouseUp, nsDown: .leftMouseDown, nsUp: .leftMouseUp, button: .left, clickState: 1, source: source)
        case .right:
            postPair(at: loc, down: .rightMouseDown, up: .rightMouseUp, nsDown: .rightMouseDown, nsUp: .rightMouseUp, button: .right, clickState: 1, source: source)
        case .middle:
            postPair(at: loc, down: .otherMouseDown, up: .otherMouseUp, nsDown: .otherMouseDown, nsUp: .otherMouseUp, button: .center, clickState: 1, source: source)
        case .doubleLeft:
            postPair(at: loc, down: .leftMouseDown, up: .leftMouseUp, nsDown: .leftMouseDown, nsUp: .leftMouseUp, button: .left, clickState: 1, source: source)
            usleep(35_000)
            postPair(at: loc, down: .leftMouseDown, up: .leftMouseUp, nsDown: .leftMouseDown, nsUp: .leftMouseUp, button: .left, clickState: 2, source: source)
        }
    }

    private func postPair(
        at loc: CGPoint,
        down: CGEventType,
        up: CGEventType,
        nsDown: NSEvent.EventType,
        nsUp: NSEvent.EventType,
        button: CGMouseButton,
        clickState: Int64,
        source: CGEventSource?
    ) {
        eventNumber += 1
        let n = eventNumber
        let ts = ProcessInfo.processInfo.systemUptime

        if !postViaNSEvent(type: nsDown, location: loc, timestamp: ts, eventNumber: n, clickCount: Int(clickState)) {
            postViaCGEvent(type: down, location: loc, button: button, clickState: clickState, eventNumber: n, source: source)
        }
        if !postViaNSEvent(type: nsUp, location: loc, timestamp: ts, eventNumber: n, clickCount: Int(clickState)) {
            postViaCGEvent(type: up, location: loc, button: button, clickState: clickState, eventNumber: n, source: source)
        }
    }

    @discardableResult
    private func postViaNSEvent(
        type: NSEvent.EventType,
        location: CGPoint,
        timestamp: TimeInterval,
        eventNumber: Int,
        clickCount: Int
    ) -> Bool {
        guard let nsEvent = NSEvent.mouseEvent(
            with: type,
            location: .zero,
            modifierFlags: [],
            timestamp: timestamp,
            windowNumber: 0,
            context: nil,
            eventNumber: eventNumber,
            clickCount: clickCount,
            pressure: 1
        ), let cgEvent = nsEvent.cgEvent else {
            return false
        }
        cgEvent.location = location
        cgEvent.post(tap: .cghidEventTap)
        return true
    }

    private func postViaCGEvent(
        type: CGEventType,
        location: CGPoint,
        button: CGMouseButton,
        clickState: Int64,
        eventNumber: Int,
        source: CGEventSource?
    ) {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: location,
            mouseButton: button
        ) else { return }
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        event.setIntegerValueField(.mouseEventNumber, value: Int64(eventNumber))
        event.setIntegerValueField(.mouseEventClickState, value: clickState)
        event.post(tap: .cghidEventTap)
    }
}
