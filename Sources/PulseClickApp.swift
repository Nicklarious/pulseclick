import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // The trust-check must run in the live GUI process so TCC can
        // register PulseClick under Privacy & Security → Accessibility.
        if !Accessibility.isTrusted() {
            Accessibility.registerWithTCC()
        }
    }
}

@main
struct PulseClickApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onAppear { model.bootstrap() }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 760, height: 540)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Clicker") {
                Button(model.isRunning ? "Stop" : "Start") {
                    model.toggleClicker()
                }
                .keyboardShortcut("r", modifiers: [.command])
                Button("Stop (Fn)") {
                    model.stopEverything(reason: "Stopped")
                }
                .keyboardShortcut(".", modifiers: [.command])
            }
        }

        MenuBarExtra("PulseClick", systemImage: model.isRunning ? "record.circle" : "cursorarrow.click") {
            Button(model.isRunning ? "Stop" : "Start") {
                model.toggleClicker()
            }
            Text(model.status)
            Text("Clicks: \(model.clickCount)")
            Text(model.isTrusted ? "Accessibility: Allowed" : "Accessibility: Not allowed")
            Divider()
            Button("Open Accessibility Settings") {
                model.promptAccessibility()
            }
            Divider()
            Button("Quit PulseClick") {
                NSApp.terminate(nil)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .frame(width: 420)
        }
    }
}

enum MainTab: String, CaseIterable, Identifiable {
    case clicker
    case scripts
    case help

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clicker: return "Clicker"
        case .scripts: return "Scripts"
        case .help: return "Help"
        }
    }

    var icon: String {
        switch self {
        case .clicker: return "cursorarrow.click"
        case .scripts: return "doc.text"
        case .help: return "questionmark.circle"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: MainTab = .clicker

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            PermissionStatusCard()
                .padding(.horizontal, 16)
                .padding(.top, 12)
            Group {
                switch tab {
                case .clicker:
                    ClickerView()
                case .scripts:
                    ScriptsView()
                case .help:
                    HelpView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 480)
        .onReceive(Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()) { _ in
            model.refreshTrust()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshTrust()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.refreshTrust()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.saveSelectedScript()
            model.stopEverything(reason: "Stopped")
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "cursorarrow.click.2")
                    .font(.title2)
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 0) {
                    Text("PulseClick")
                        .font(.headline)
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(model.isTrusted || model.isRunning ? Color.green : Color.orange)
                }
            }

            Spacer()

            Picker("Tab", selection: $tab) {
                ForEach(MainTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 280)

            PermissionStatusChip()

            Circle()
                .fill(model.isRunning ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 10, height: 10)
                .help(model.isRunning ? "Running" : "Stopped")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var headerSubtitle: String {
        if model.isRunning { return model.status }
        return model.isTrusted ? "Allowed to control this computer" : "Needs Accessibility permission"
    }
}
