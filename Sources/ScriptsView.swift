import SwiftUI

struct ScriptsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HSplitView {
            scriptList
                .frame(minWidth: 180, idealWidth: 210, maxWidth: 260)
            editor
                .frame(minWidth: 360)
        }
        .padding(12)
    }

    private var scriptList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Scripts")
                    .font(.headline)
                Spacer()
                Button {
                    model.addScript()
                } label: {
                    Image(systemName: "plus")
                }
                .help("New script")
            }

            List(selection: Binding(
                get: { model.selectedScriptID },
                set: { id in
                    if let id, let script = model.scripts.first(where: { $0.id == id }) {
                        model.selectScript(script)
                    }
                }
            )) {
                ForEach(model.scripts) { script in
                    Text(script.name)
                        .tag(script.id)
                }
            }
            .listStyle(.sidebar)

            HStack {
                Button("Duplicate") { model.duplicateSelectedScript() }
                    .disabled(model.selectedScript == nil)
                Button("Delete") { model.deleteSelectedScript() }
                    .disabled(model.scripts.count < 2)
            }
            .controlSize(.small)
        }
        .padding(8)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.selectedScript?.name ?? "Script")
                    .font(.headline)
                Spacer()
                Button(model.isRunning && model.runningScriptName != nil ? "Stop" : "Run Script") {
                    model.runSelectedScript()
                }
                .buttonStyle(.borderedProminent)
                .tint(model.isRunning && model.runningScriptName != nil ? .red : .accentColor)
                .disabled(model.selectedScript == nil)
                Button("Save") {
                    model.saveSelectedScript()
                }
            }

            TextEditor(text: $model.scriptDraft)
                .font(.system(.body, design: .monospaced))
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25))
                )
                .disabled(model.isRunning)

            if let error = model.scriptError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            DisclosureGroup("Script commands") {
                VStack(alignment: .leading, spacing: 4) {
                    cheat("cps 1–\(Int(ClickEngine.maxCPS))", "clicks per second, hard-capped at \(Int(ClickEngine.maxCPS))")
                    cheat("button left|right|middle|double", "click type")
                    cheat("follow-cursor", "click at the live mouse position")
                    cheat("position X Y", "default Quartz coordinates (top-left origin)")
                    cheat("click [X Y]", "single click")
                    cheat("double-click [X Y]", "double click")
                    cheat("right-click [X Y]", "right click")
                    cheat("move X Y", "move the cursor")
                    cheat("wait MS", "pause in milliseconds")
                    cheat("hold MS", "hold the button down")
                    cheat("repeat N … endrepeat", "run a block N times")
                    cheat("loop … endloop", "run until Fn / Stop")
                    cheat("burst N", "N clicks at the script CPS")
                    cheat("stop-on-move", "abort if the mouse moves")
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
        .padding(8)
    }

    private func cheat(_ command: String, _ meaning: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(command)
                .font(.caption.monospaced())
                .frame(width: 230, alignment: .leading)
            Text(meaning)
                .foregroundStyle(.secondary)
        }
    }
}

struct HelpView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("How to run it") {
                    VStack(alignment: .leading, spacing: 8) {
                        labeled("1", "PulseClick calls Apple’s Accessibility API (AXIsProcessTrustedWithOptions) so macOS shows “PulseClick would like to control this computer” and adds it under Privacy & Security → Accessibility.")
                        labeled("2", "Turn the PulseClick switch on. The header shows Allowed when it is granted. If PulseClick is missing from the list, click + and choose it from Applications.")
                        labeled("3", "If the header still says Needs Accessibility, click Relaunch PulseClick (or quit with Cmd-Q and open it again).")
                        labeled("4", "Put the cursor where you want clicks, press Start or press U twice. Fn / Globe stops immediately.")
                    }
                    .padding(8)
                }

                GroupBox("Hotkeys") {
                    VStack(alignment: .leading, spacing: 6) {
                        labeled("Fn / Globe", "Emergency stop. Works globally.")
                        labeled("U twice", "Start or stop the clicker globally.")
                        labeled("Space", "Start or stop while this window is focused.")
                        labeled("⌘R / ⌘.", "Start/stop and stop from the Clicker menu.")
                    }
                    .padding(8)
                }

                GroupBox("Limits") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Maximum rate is \(Int(ClickEngine.maxCPS)) clicks per second (about \(String(format: "%.1f", 1000.0 / ClickEngine.maxCPS)) ms between clicks). The engine can emit that; many apps start dropping or merging clicks past ~100 CPS.")
                        Text("This is a native SwiftUI + Core Graphics app, not Electron. It posts HID mouse events, which is why macOS requires Accessibility and why the app must not be sandboxed.")
                    }
                    .padding(8)
                }

                SettingsView()
            }
            .padding(18)
        }
    }

    private func labeled(_ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(width: 84, alignment: .leading)
            Text(body)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: model.isTrusted ? "checkmark.seal.fill" : "hand.raised.fill")
                        .font(.title2)
                        .foregroundStyle(model.isTrusted ? Color.green : Color.orange)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.isTrusted
                             ? "Allowed to control this computer"
                             : "Wants to control this computer")
                            .font(.headline)
                        Text("System Settings → Privacy & Security → Accessibility lists apps that can control your Mac. PulseClick needs that switch on so it can click the mouse.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                LabeledContent("Accessibility") {
                    Text(model.isTrusted ? "Allowed" : "Not allowed")
                        .fontWeight(.semibold)
                        .foregroundStyle(model.isTrusted ? Color.green : Color.orange)
                }
                Button("Open Accessibility Settings") {
                    model.promptAccessibility()
                }
                if !model.isTrusted {
                    Button("Relaunch PulseClick") {
                        model.relaunch()
                    }
                }
            } header: {
                Text("Accessibility")
            } footer: {
                Text("This is the same “control your computer” permission shown in System Settings.")
            }
            Section("Hotkeys") {
                LabeledContent("Start / stop") {
                    Text("Press U twice")
                }
                Text("Press the U key twice quickly (within 0.4s), even in another app. Fn / Globe always stops.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Window") {
                Toggle("Keep window on top", isOn: $model.keepOnTop)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
