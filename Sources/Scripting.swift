import CoreGraphics
import Darwin
import Foundation

struct ClickScript: Identifiable, Hashable {
    var id: UUID
    var name: String
    var body: String
    var isExample: Bool

    var filename: String {
        let safe = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return "\(safe).click"
    }
}

enum ScriptParseError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

enum ScriptAction {
    case click(x: Double?, y: Double?, button: ClickButton?)
    case doubleClick(x: Double?, y: Double?, button: ClickButton?)
    case move(x: Double, y: Double)
    case wait(ms: Double)
    case hold(ms: Double)
    case block(count: Int, actions: [ScriptAction])
}

struct CompiledScript {
    var name: String
    var cps: Double
    var button: ClickButton
    var followCursor: Bool
    var defaultPoint: CGPoint?
    var stopOnMove: Bool
    var actions: [ScriptAction]
}

enum ScriptParser {
    static func parse(_ text: String) throws -> CompiledScript {
        var name = "Untitled"
        var cps = 20.0
        var button = ClickButton.left
        var followCursor = true
        var defaultPoint: CGPoint?
        var stopOnMove = false

        var stack: [[ScriptAction]] = [[]]
        var countStack: [Int] = []
        let lines = text.components(separatedBy: .newlines)

        func push(_ action: ScriptAction) {
            stack[stack.count - 1].append(action)
        }

        func err(_ message: String, _ line: Int) -> ScriptParseError {
            .message("Line \(line): \(message)")
        }

        func number(_ args: [String], _ line: Int, index: Int = 0) throws -> Double {
            guard args.count > index, let value = Double(args[index]) else {
                throw err("expected a number", line)
            }
            return value
        }

        func point(_ args: [String], _ line: Int) throws -> (Double, Double) {
            guard args.count >= 2, let x = Double(args[0]), let y = Double(args[1]) else {
                throw err("expected X Y coordinates", line)
            }
            return (x, y)
        }

        func parseButton(_ raw: String, _ line: Int) throws -> ClickButton {
            switch raw.lowercased() {
            case "left", "l": return .left
            case "right", "r": return .right
            case "middle", "mid", "center": return .middle
            case "double", "dbl": return .doubleLeft
            default: throw err("unknown button '\(raw)' (use left, right, middle, double)", line)
            }
        }

        for (index, raw) in lines.enumerated() {
            let lineNo = index + 1
            let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            let parts = splitArgs(line)
            guard let cmdRaw = parts.first else { continue }
            let cmd = cmdRaw.lowercased()
            let args = Array(parts.dropFirst())

            switch cmd {
            case "name":
                name = extractName(from: line, args: args)
            case "cps":
                cps = try number(args, lineNo)
                if cps > ClickEngine.maxCPS {
                    throw err("cps cannot exceed \(Int(ClickEngine.maxCPS))", lineNo)
                }
                if cps < ClickEngine.minCPS {
                    throw err("cps must be at least \(Int(ClickEngine.minCPS))", lineNo)
                }
            case "button":
                guard let first = args.first else { throw err("button needs left/right/middle/double", lineNo) }
                button = try parseButton(first, lineNo)
            case "follow-cursor", "follow_cursor", "followcursor":
                followCursor = true
            case "position":
                let (x, y) = try point(args, lineNo)
                defaultPoint = CGPoint(x: x, y: y)
                followCursor = false
            case "stop-on-move", "stop_on_move":
                stopOnMove = true
            case "click":
                if args.isEmpty {
                    push(.click(x: nil, y: nil, button: nil))
                } else {
                    let (x, y) = try point(args, lineNo)
                    push(.click(x: x, y: y, button: nil))
                }
            case "double-click", "doubleclick", "double_click":
                if args.isEmpty {
                    push(.doubleClick(x: nil, y: nil, button: nil))
                } else {
                    let (x, y) = try point(args, lineNo)
                    push(.doubleClick(x: x, y: y, button: nil))
                }
            case "right-click", "rightclick", "right_click":
                if args.isEmpty {
                    push(.click(x: nil, y: nil, button: .right))
                } else {
                    let (x, y) = try point(args, lineNo)
                    push(.click(x: x, y: y, button: .right))
                }
            case "move":
                let (x, y) = try point(args, lineNo)
                push(.move(x: x, y: y))
            case "wait":
                push(.wait(ms: try number(args, lineNo)))
            case "hold":
                push(.hold(ms: try number(args, lineNo)))
            case "repeat":
                let count = Int(try number(args, lineNo))
                if count < 1 { throw err("repeat count must be at least 1", lineNo) }
                stack.append([])
                countStack.append(count)
            case "loop":
                stack.append([])
                countStack.append(-1)
            case "endrepeat", "endloop", "end":
                guard stack.count > 1, let count = countStack.popLast() else {
                    throw err("\(cmd) without a matching repeat/loop", lineNo)
                }
                let actions = stack.removeLast()
                push(.block(count: count, actions: actions))
            case "burst":
                let count = Int(try number(args, lineNo))
                if count < 1 { throw err("burst count must be at least 1", lineNo) }
                push(.block(count: count, actions: [.click(x: nil, y: nil, button: nil)]))
            default:
                throw err("unknown command '\(cmdRaw)'", lineNo)
            }
        }

        if stack.count != 1 {
            throw ScriptParseError.message("Unclosed repeat or loop")
        }

        return CompiledScript(
            name: name,
            cps: cps,
            button: button,
            followCursor: followCursor,
            defaultPoint: defaultPoint,
            stopOnMove: stopOnMove,
            actions: stack[0]
        )
    }

    private static func stripComment(_ raw: String) -> String {
        var inQuote = false
        var out = ""
        for ch in raw {
            if ch == "\"" {
                inQuote.toggle()
                out.append(ch)
                continue
            }
            if ch == "#" && !inQuote {
                break
            }
            out.append(ch)
        }
        return out
    }

    private static func splitArgs(_ line: String) -> [String] {
        var out: [String] = []
        var current = ""
        var inQuote = false
        for ch in line {
            if ch == "\"" {
                inQuote.toggle()
                continue
            }
            if ch.isWhitespace && !inQuote {
                if !current.isEmpty {
                    out.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    private static func extractName(from line: String, args: [String]) -> String {
        if let start = line.firstIndex(of: "\""), let end = line.lastIndex(of: "\""), start < end {
            return String(line[line.index(after: start)..<end])
        }
        let prefix = "name"
        if line.lowercased().hasPrefix(prefix) {
            return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return args.joined(separator: " ")
    }
}

final class ScriptStore {
    private var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("PulseClick/Scripts", isDirectory: true)
    }

    func load(bundledExamples: [ClickScript]) -> [ClickScript] {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let existing = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let clickFiles = existing.filter { $0.pathExtension == "click" }

        var scripts: [ClickScript] = clickFiles.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let body = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let parsedName = (try? ScriptParser.parse(body).name) ?? url.deletingPathExtension().lastPathComponent
            return ClickScript(id: UUID(), name: parsedName, body: body, isExample: false)
        }

        let existingNames = Set(scripts.map { $0.name.lowercased() })
        let existingFiles = Set(clickFiles.map { $0.deletingPathExtension().lastPathComponent.lowercased() })

        for example in bundledExamples {
            let nameKey = example.name.lowercased()
            let fileKey = (example.filename as NSString).deletingPathExtension.lowercased()
            if existingNames.contains(nameKey) || existingFiles.contains(fileKey) {
                continue
            }
            _ = save(example)
            var copy = example
            copy.isExample = false
            scripts.append(copy)
        }

        return scripts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func save(_ script: ClickScript) -> URL? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(script.filename)
        do {
            try script.body.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    func delete(_ script: ClickScript) {
        let url = directory.appendingPathComponent(script.filename)
        try? FileManager.default.removeItem(at: url)
    }

    static let examples: [ClickScript] = [
        ClickScript(
            id: UUID(),
            name: "Follow cursor",
            body: """
            name "Follow cursor"
            cps 20
            button left
            follow-cursor

            # Clicks wherever the cursor is until you press Fn.
            loop
              click
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "100 CPS burst",
            body: """
            name "100 CPS burst"
            cps 100
            button left
            follow-cursor

            # 2 seconds at 100 CPS, then stops.
            burst 200
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "100 CPS sprint",
            body: """
            name "100 CPS sprint"
            cps 100
            button left
            follow-cursor

            # 5 seconds at 100 CPS, then stop.
            burst 500
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "200 CPS burst",
            body: """
            name "200 CPS burst"
            cps 200
            button left
            follow-cursor

            # 2 seconds at the cap. Many apps will drop some of these.
            burst 400
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "200 CPS sprint",
            body: """
            name "200 CPS sprint"
            cps 200
            button left
            follow-cursor

            # 5 seconds at the cap, then stop.
            burst 1000
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Limited clicks",
            body: """
            name "Limited clicks"
            cps 30
            button left
            follow-cursor

            # 100 left clicks at 30 per second, then stop.
            repeat 100
              click
            endrepeat
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Slow AFK",
            body: """
            name "Slow AFK"
            cps 2
            button left
            follow-cursor
            stop-on-move

            # One click every half-second. Stops if you move the mouse.
            loop
              click
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Delayed start",
            body: """
            name "Delayed start"
            cps 25
            button left
            follow-cursor

            # Gives you 3 seconds to park the cursor, then clicks until Fn.
            wait 3000
            loop
              click
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Burst and rest",
            body: """
            name "Burst and rest"
            cps 80
            button left
            follow-cursor

            # 40 fast clicks, pause 1 second, repeat until Fn.
            loop
              burst 40
              wait 1000
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Double clicker",
            body: """
            name "Double clicker"
            cps 8
            button double
            follow-cursor

            loop
              double-click
              wait 80
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Right click loop",
            body: """
            name "Right click loop"
            cps 6
            button right
            follow-cursor

            loop
              right-click
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Hold click",
            body: """
            name "Hold click"
            cps 10
            button left
            follow-cursor

            # Hold the button for 2 seconds, wait, repeat until Fn.
            loop
              hold 2000
              wait 400
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Two points",
            body: """
            name "Two points"
            cps 12
            button left

            # Replace these numbers with your own.
            # On the Clicker tab, use Pick Point to read X Y.
            repeat 40
              click 300 300
              wait 150
              click 700 420
              wait 150
            endrepeat
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Three points",
            body: """
            name "Three points"
            cps 10
            button left

            # Cycle three spots. Paste coordinates from Pick Point.
            loop
              click 280 240
              wait 180
              click 640 400
              wait 180
              click 980 260
              wait 180
            endloop
            """,
            isExample: true
        ),
        ClickScript(
            id: UUID(),
            name: "Stop on move",
            body: """
            name "Stop on move"
            cps 40
            button left
            follow-cursor
            stop-on-move

            # Fast follow-cursor that aborts the moment you nudge the mouse.
            loop
              click
            endloop
            """,
            isExample: true
        )
    ]
}

final class ScriptRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var generation = 0
    private let engine = ClickEngine()
    private var timebase = mach_timebase_info_data_t()

    var onCount: ((Int) -> Void)?
    var onStopped: ((String) -> Void)?

    init() {
        mach_timebase_info(&timebase)
    }

    func start(_ compiled: CompiledScript) {
        lock.lock()
        generation += 1
        let myGeneration = generation
        running = true
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.run(compiled, generation: myGeneration)
        }
        thread.qualityOfService = .userInteractive
        thread.name = "PulseClick.ScriptRunner"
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

    private func isRunning(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running && self.generation == generation
    }

    private func run(_ compiled: CompiledScript, generation: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        var clicks = 0
        var lastReported = 0
        let startPoint = Mouse.quartzLocation()
        var currentPoint = compiled.defaultPoint
        let cps = ClickEngine.clampCPS(compiled.cps)
        let clickGapNanos = UInt64((1_000_000_000.0 / cps).rounded())

        func location(x: Double?, y: Double?, cursor: CGPoint?) -> CGPoint {
            if let x, let y {
                return CGPoint(x: x, y: y)
            }
            if compiled.followCursor {
                return cursor ?? Mouse.quartzLocation()
            }
            return currentPoint ?? cursor ?? Mouse.quartzLocation()
        }

        func reportIfNeeded() {
            if clicks - lastReported >= 8 {
                lastReported = clicks
                let snapshot = clicks
                DispatchQueue.main.async { [weak self] in
                    self?.onCount?(snapshot)
                }
            }
        }

        func sampleCursor() -> CGPoint? {
            if compiled.stopOnMove || compiled.followCursor {
                return Mouse.quartzLocation()
            }
            return nil
        }

        func movedAway(_ now: CGPoint?) -> Bool {
            guard compiled.stopOnMove, let now else { return false }
            return hypot(now.x - startPoint.x, now.y - startPoint.y) > 8
        }

        func waitNanos(_ nanos: UInt64) {
            let deadline = mach_absolute_time() + nanosToAbs(nanos)
            while isRunning(generation) {
                let now = mach_absolute_time()
                if now >= deadline { break }
                let slice = min(deadline - now, nanosToAbs(20_000_000))
                mach_wait_until(now + slice)
            }
        }

        func perform(_ actions: [ScriptAction]) {
            for action in actions {
                guard isRunning(generation) else { return }
                let cursor = sampleCursor()
                if movedAway(cursor) {
                    stop(reason: "Stopped — mouse moved")
                    return
                }

                switch action {
                case .click(let x, let y, let button):
                    let loc = location(x: x, y: y, cursor: cursor)
                    currentPoint = loc
                    engine.postClick(at: loc, button: button ?? compiled.button, source: source)
                    clicks += 1
                    reportIfNeeded()
                    waitNanos(clickGapNanos)
                case .doubleClick(let x, let y, let button):
                    let loc = location(x: x, y: y, cursor: cursor)
                    currentPoint = loc
                    engine.postClick(at: loc, button: button ?? .doubleLeft, source: source)
                    clicks += 1
                    reportIfNeeded()
                    waitNanos(clickGapNanos)
                case .move(let x, let y):
                    currentPoint = CGPoint(x: x, y: y)
                    moveCursor(to: currentPoint!)
                case .wait(let ms):
                    let nanos = UInt64(max(ms, 0) * 1_000_000)
                    waitNanos(nanos)
                case .hold(let ms):
                    let loc = location(x: nil, y: nil, cursor: cursor)
                    holdClick(at: loc, button: compiled.button, ms: ms, source: source, generation: generation)
                    clicks += 1
                    reportIfNeeded()
                case .block(let count, let inner):
                    if count < 0 {
                        while isRunning(generation) {
                            perform(inner)
                        }
                    } else {
                        for _ in 0..<count {
                            guard isRunning(generation) else { return }
                            perform(inner)
                        }
                    }
                }
            }
        }

        perform(compiled.actions)
        if clicks != lastReported {
            let snapshot = clicks
            DispatchQueue.main.async { [weak self] in
                self?.onCount?(snapshot)
            }
        }
        if isRunning(generation) {
            stop(reason: clicks == 0 ? "Script finished" : "Script finished — \(clicks) clicks")
        }
    }

    private func nanosToAbs(_ nanos: UInt64) -> UInt64 {
        nanos * UInt64(timebase.denom) / UInt64(timebase.numer)
    }

    private func moveCursor(to point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
    }

    private func holdClick(at loc: CGPoint, button: ClickButton, ms: Double, source: CGEventSource?, generation: Int) {
        let downType: CGEventType
        let upType: CGEventType
        let cgButton: CGMouseButton
        switch button {
        case .right:
            downType = .rightMouseDown
            upType = .rightMouseUp
            cgButton = .right
        case .middle:
            downType = .otherMouseDown
            upType = .otherMouseUp
            cgButton = .center
        default:
            downType = .leftMouseDown
            upType = .leftMouseUp
            cgButton = .left
        }

        if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: loc, mouseButton: cgButton) {
            down.post(tap: .cghidEventTap)
        }
        let nanos = UInt64(max(ms, 0) * 1_000_000)
        let deadline = mach_absolute_time() + nanosToAbs(nanos)
        while isRunning(generation), mach_absolute_time() < deadline {
            mach_wait_until(mach_absolute_time() + nanosToAbs(10_000_000))
        }
        if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: loc, mouseButton: cgButton) {
            up.post(tap: .cghidEventTap)
        }
    }
}
