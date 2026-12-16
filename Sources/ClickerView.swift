import SwiftUI

struct ClickerView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                rateCard
                optionsCard
            }

            statusRow
            controls
            footer
        }
        .padding(18)
    }

    private var rateCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(model.cps))")
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("CPS")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.1f ms", model.intervalMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Slider(value: $model.cps, in: ClickEngine.minCPS...ClickEngine.maxCPS, step: 1)
                    .disabled(model.isRunning)

                HStack {
                    Text("1")
                    Spacer()
                    Text("\(Int(ClickEngine.maxCPS)) max")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    ForEach([25, 50, 100, 150, 200], id: \.self) { value in
                        Button("\(value)") {
                            model.cps = Double(value)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isRunning)
                    }
                }
            }
            .padding(8)
        } label: {
            Label("Speed", systemImage: "speedometer")
        }
        .frame(maxWidth: .infinity)
    }

    private var optionsCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Target", selection: $model.target) {
                    Text("Follow cursor").tag(ClickTarget.followCursor)
                    Text("Fixed point").tag(ClickTarget.fixed)
                }
                .pickerStyle(.segmented)
                .disabled(model.isRunning)

                HStack {
                    Button(model.pickingPoint ? "Capturing…" : "Pick Point") {
                        model.startPickPoint()
                    }
                    .disabled(model.isRunning || model.pickingPoint)

                    Text(String(format: "X %.0f  Y %.0f", model.fixedPoint.x, model.fixedPoint.y))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Picker("Button", selection: $model.button) {
                    ForEach(ClickButton.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.isRunning)

                HStack {
                    Toggle("Limit clicks", isOn: $model.useClickLimit)
                        .disabled(model.isRunning)
                    Spacer()
                    Stepper(value: $model.maxClicks, in: 1...1_000_000, step: 10) {
                        Text("\(model.maxClicks)")
                            .monospacedDigit()
                    }
                    .frame(width: 140)
                    .disabled(model.isRunning || !model.useClickLimit)
                }

                HStack {
                    Text("Start delay")
                    Slider(value: $model.startDelay, in: 0...5, step: 0.5)
                        .disabled(model.isRunning)
                    Text(String(format: "%.1fs", model.startDelay))
                        .frame(width: 36, alignment: .trailing)
                        .font(.caption.monospacedDigit())
                }

                Toggle("Stop if the mouse moves", isOn: $model.stopOnMove)
                    .disabled(model.isRunning)
            }
            .padding(8)
        } label: {
            Label("Click", systemImage: "hand.tap")
        }
        .frame(maxWidth: .infinity)
    }

    private var statusRow: some View {
        HStack {
            Text(model.status)
                .foregroundStyle(model.isRunning ? Color.green : Color.secondary)
            Spacer()
            Text("Clicks this session: \(model.clickCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                model.toggleClicker()
            } label: {
                Label(model.isRunning ? "Stop" : "Start", systemImage: model.isRunning ? "stop.fill" : "play.fill")
                    .frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isRunning ? .red : .accentColor)
            .controlSize(.large)
            .keyboardShortcut(.space, modifiers: [])

            Spacer()

            Toggle("Keep on top", isOn: $model.keepOnTop)
                .toggleStyle(.checkbox)
        }
    }

    private var footer: some View {
        HStack {
            Label("Fn stops immediately", systemImage: "fn")
            Text("·")
            Text("Press U twice to start and stop")
            Spacer()
            Text("Move the cursor where you want clicks, then Start.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
    }
}

struct PermissionStatusChip: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button {
            model.promptAccessibility()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.isTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                Text(model.isTrusted ? "Allowed" : "Needs Accessibility")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(model.isTrusted ? Color.green : Color.orange)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                (model.isTrusted ? Color.green : Color.orange).opacity(0.14),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: model.isTrusted)
        .help(model.isTrusted
              ? "PulseClick is allowed to control this computer"
              : "PulseClick wants to control your computer. Open Accessibility settings to allow it.")
    }
}

struct PermissionStatusCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.isTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(model.isTrusted ? Color.green : Color.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.isTrusted
                     ? "Allowed to control this computer"
                     : "PulseClick wants to control your computer")
                    .font(.headline)
                Text(model.isTrusted
                     ? "PulseClick is turned on in System Settings → Privacy & Security → Accessibility."
                     : "macOS should show “PulseClick would like to control this computer.” If the app is missing from Privacy & Security → Accessibility, click + there and choose PulseClick from Applications, then relaunch.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Button("Open Accessibility Settings") {
                    model.promptAccessibility()
                }
                if !model.isTrusted {
                    Button("Relaunch PulseClick") {
                        model.relaunch()
                    }
                    Button("I already allowed it") {
                        model.refreshTrust()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                }
            }
        }
        .padding(12)
        .background(
            (model.isTrusted ? Color.green : Color.orange).opacity(0.12),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .animation(.easeInOut(duration: 0.2), value: model.isTrusted)
    }
}
