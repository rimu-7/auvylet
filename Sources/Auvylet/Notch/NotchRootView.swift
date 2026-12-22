import AppKit
import SwiftUI
import ClipCore
import UniformTypeIdentifiers

struct NotchRootView: View {
    @ObservedObject var controller: NotchController
    @ObservedObject private var caffeine = CaffeineManager.shared
    @ObservedObject private var timer = NotchTimerService.shared
    @ObservedObject private var battery = BatteryViewModel.shared
    @ObservedObject private var system = NotchSystemMonitor.shared
    @ObservedObject private var progress = NotchProgressStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropping = false

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                compactHeader.frame(height: max(28, controller.geometry.topInset))
                if system.hud != nil {
                    NotchVolumeHUD().padding(.horizontal, 24).frame(height: 50)
                }
                if controller.expanded {
                    WorkspaceNavigation(selectedTab: $controller.selectedTab)
                    Divider().overlay(Color.white.opacity(0.06)).padding(.horizontal, 24)
                    content
                        .id(controller.selectedTab)
                        .transition(.opacity)
                        .frame(width: geo.size.width, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                        .padding(.top, 8)
                        .clipped()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
            .background(
                ZStack {
                    if controller.expanded {
                        WorkspaceBackdrop(notch: true)
                    } else {
                        Color.black
                    }
                    if dropping {
                        Color.indigo.opacity(0.18)
                    }
                }
            )
            .clipShape(NotchSilhouette(radius: controller.expanded ? 24 : 12))
            .overlay(
                NotchSilhouette(radius: controller.expanded ? 24 : 12)
                    .stroke(
                        LinearGradient(
                            colors: [
                                controller.expanded ? Color.white.opacity(0.27) : .white.opacity(0.10),
                                .white.opacity(0.05)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: controller.expanded ? 0.9 : 0.4
                    )
            )
            .preferredColorScheme(.dark)
            .ignoresSafeArea()
            .tint(.mint)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: controller.selectedTab)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropping) { providers in
                controller.open(.shelf)
                return NotchShelfStore.shared.receive(providers)
            }
            .onChange(of: dropping) { targeted in if targeted && !controller.expanded { controller.open(.shelf) } }
        }
    }

    private func compactProgressRightText(_ item: NotchProgressRecord) -> String {
        item.formattedCompactRight
    }

    private var compactHeader: some View {
        HStack(spacing: 0) {
            if controller.expanded || controller.hasCompactIndicators {
                HStack(spacing: 9) {
                    if controller.expanded {
                        Image(systemName: "square.stack.3d.up.fill").foregroundStyle(.mint)
                        Text("Auvylet").font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                    } else if let item = progress.items.first(where: { $0.status == "running" }) {
                        Button { controller.open(.progress, keyboard: true) } label: {
                            HStack(spacing: 6) {
                                NotchProgressRing(fraction: item.fraction, kind: item.resolvedKind, size: 18)
                                Text(item.resolvedKind == "upload" ? "Uploading" : item.resolvedKind == "airdrop" ? "AirDrop" : "Downloading")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(1)
                            }
                        }.buttonStyle(.plain).help("Open progress and transfers")
                    } else {
                        NotchMediaCompactView()
                    }
                }.frame(maxWidth: .infinity)
                Color.clear.frame(width: controller.geometry.cameraWidth + 12)
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    if system.cameraActive {
                        Circle().fill(.green).frame(width: 6, height: 6)
                            .help("Camera in use")
                            .accessibilityLabel("Camera in use")
                    }
                    if system.microphoneActive {
                        let micText = system.microphoneApps.isEmpty ? "Microphone in use" : system.microphoneApps.joined(separator: ", ")
                        Circle().fill(.orange).frame(width: 6, height: 6)
                            .help(micText)
                            .accessibilityLabel(micText)
                    }
                    if let countdown = timer.compactText {
                        Button { controller.open(.timer, keyboard: true) } label: {
                            Text(countdown).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).foregroundStyle(timer.isRinging ? .orange : .mint)
                        }.buttonStyle(.plain).help("Open timer")
                    } else if !controller.expanded, let item = progress.items.first(where: { $0.status == "running" }) {
                        let runningCount = progress.items.filter { $0.status == "running" }.count
                        Button { controller.open(.progress, keyboard: true) } label: {
                            HStack(spacing: 5) {
                                Text(compactProgressRightText(item))
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(NotchProgressRing.tint(for: item.resolvedKind))
                                    .lineLimit(1)
                                if runningCount > 1 {
                                    Text("+\(runningCount - 1)")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            }
                        }.buttonStyle(.plain).help("Open progress and transfers")
                    } else if caffeine.isActive {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Button { controller.open(.caffeine, keyboard: true) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "cup.and.saucer.fill")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.orange)
                                    Text(caffeine.compactRemainingText(at: context.date) ?? "Awake")
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.orange)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Keeping your Mac awake — click to manage")
                        }
                    }
                    if controller.expanded {
                        HStack(spacing: 5) {
                            Text("\(battery.telemetry.percentage)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                            Image(systemName: battery.telemetry.isPluggedIn ? "battery.100.bolt" : "battery.75").foregroundStyle(.mint)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Battery \(battery.telemetry.percentage) percent")

                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 1, height: 12)

                        HStack(spacing: 2) {
                            Button { controller.pinned.toggle() } label: {
                                Image(systemName: controller.pinned ? "pin.fill" : "pin")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(controller.pinned ? .mint : Color.white.opacity(0.62))
                                    .frame(width: 24, height: 22)
                                    .background(controller.pinned ? Color.mint.opacity(0.14) : .clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help(controller.pinned ? "Allow the notch to close when you leave" : "Keep the notch open")

                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                    controller.selectedTab = .settings
                                }
                            } label: {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(controller.selectedTab == .settings ? .white : Color.white.opacity(0.62))
                                    .frame(width: 24, height: 22)
                                    .background(controller.selectedTab == .settings ? Color.white.opacity(0.14) : .clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Settings")
                            .accessibilityLabel("Settings")

                            Button { controller.close() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.62))
                                    .frame(width: 24, height: 22)
                            }
                            .buttonStyle(.plain)
                            .help("Close notch (Esc)")
                            .accessibilityLabel("Close notch")
                        }
                    }
                }.frame(maxWidth: .infinity)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, (controller.expanded || controller.hasCompactIndicators) ? (controller.expanded ? 26 : 16) : 0)
        .contentShape(Rectangle())
        .onTapGesture { if !controller.expanded { controller.open(keyboard: true) } }
    }

    @ViewBuilder private var content: some View {
        switch controller.selectedTab {
        case .home: home
        case .clipboard: PopoverRootView(viewModel: .shared).onAppear {
            PasteboardService.shared.checkForChanges()
            ClipBarViewModel.shared.refreshClips()
        }
        case .network: NotchNetworkView()
        case .shelf: NotchShelfView().padding(.horizontal, 6).padding(.bottom, 6)
        case .notes: NotchNotesView().padding(.horizontal, 4).padding(.bottom, 4)
        case .timer: NotchTimerView().padding(.horizontal, 4).padding(.bottom, 4)
        case .favorites: NotchFavoritesView().padding(.horizontal, 4).padding(.bottom, 4)
        case .events: NotchEventsView().padding(.horizontal, 6).padding(.bottom, 6)
        case .progress: NotchProgressView().padding(.horizontal, 6).padding(.bottom, 6)
        case .battery: BatteryControlView()
        case .caffeine: keepAwake
        case .menu: NotchMenuExtrasView().padding(.horizontal, 6).padding(.bottom, 6)
        case .settings: NotchSettingsView()
        }
    }

    private var home: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top, spacing: 14) {
                    NotchMediaView().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    VStack(spacing: 10) {
                        NotchSystemView()
                        NotchHomeCompanionCard()
                    }
                    .frame(width: 250, alignment: .topLeading)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    Label("Quick access", systemImage: "cursorarrow").foregroundStyle(.white.opacity(0.65)).font(.system(size: 12, weight: .medium))
                    HStack(spacing: 10) { homeAction(.clipboard); homeAction(.shelf); homeAction(.notes); homeAction(.timer); homeAction(.favorites); homeAction(.events) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 16))
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.doc").foregroundStyle(.mint)
                    Text("Drop files onto the notch to keep them on your Shelf.").foregroundStyle(.secondary)
                    Spacer()
                    if ClipBarViewModel.shared.settings.shortcutKeyCode >= 0 {
                        Text("\(ShortcutRecorder.title(ClipBarViewModel.shared.settings.shortcutKeyCode, ClipBarViewModel.shared.settings.shortcutModifiers)) to open").foregroundStyle(.secondary)
                    }
                }.font(.system(size: 11))
            }.padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    private func homeAction(_ tab: NotchTab) -> some View {
        Button { controller.selectedTab = tab } label: {
            VStack(spacing: 6) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tab.accent)
                Text(tab.rawValue)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                Color.white.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
            )
        }.buttonStyle(.plain).help("Open \(tab.rawValue)")
    }

    private var keepAwake: some View {
        NotchKeepAwakeView()
    }
}

private struct NotchKeepAwakeView: View {
    @ObservedObject private var caffeine = CaffeineManager.shared
    @ObservedObject private var clipVM = ClipBarViewModel.shared
    private let presets: [Int] = [15, 30, 60, 120, 300, 0]

    private func label(for minutes: Int) -> String {
        if minutes == 0 { return "Until I stop" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let active = caffeine.isActive
            let remaining = caffeine.remainingText(at: context.date)
            let fraction = caffeine.remainingFraction(at: context.date)

            VStack(spacing: 14) {
                // Hero Liquid Glass card with glowing countdown ring
                HStack(spacing: 22) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.09), lineWidth: 9)
                        Circle()
                            .trim(from: 0, to: active ? max(0.02, fraction) : 0)
                            .stroke(
                                AngularGradient(
                                    colors: [.orange, .yellow, .orange],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 9, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.35), value: fraction)

                        VStack(spacing: 3) {
                            if active {
                                if let remaining {
                                    Text(remaining)
                                        .font(.system(size: 19, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                } else {
                                    Image(systemName: "infinity")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(.orange)
                                }
                                Text(remaining == nil ? "AWAKE" : "LEFT")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(1.1)
                                    .foregroundStyle(.orange.opacity(0.9))
                            } else {
                                Image(systemName: "cup.and.saucer")
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.45))
                                Text("OFF")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(1.1)
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                        }
                    }
                    .frame(width: 112, height: 112)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(active ? Color.orange : Color.white.opacity(0.3))
                                    .frame(width: 7, height: 7)
                                Text(active ? "Keeping awake" : "Standby")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(active ? .orange : .white.opacity(0.6))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(active ? Color.orange.opacity(0.15) : Color.white.opacity(0.06), in: Capsule())

                            Spacer(minLength: 4)

                            Toggle("Keep awake", isOn: $caffeine.isActive)
                                .toggleStyle(.switch)
                                .tint(.orange)
                                .labelsHidden()
                                .disabled(!clipVM.settings.isCaffeineEnabled)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Keep your Mac awake")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                            if active, let end = caffeine.endsAt {
                                Text("Stops at \(end.formatted(date: .omitted, time: .shortened)) · display stays on")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.orange.opacity(0.88))
                            } else if active {
                                Text("Display stays awake until you turn it off.")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.orange.opacity(0.88))
                            } else {
                                Text("Prevent sleep for presentations, downloads, or deep focus.")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                        }

                        if active {
                            HStack(spacing: 10) {
                                Button {
                                    caffeine.extend(byMinutes: 15)
                                } label: {
                                    Label("+15 min", systemImage: "plus.circle.fill")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5.5)
                                        .foregroundStyle(.orange)
                                        .background(Color.orange.opacity(0.16), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.4), lineWidth: 0.75))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    caffeine.isActive = false
                                } label: {
                                    Label("Stop", systemImage: "stop.fill")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5.5)
                                        .foregroundStyle(.white.opacity(0.88))
                                        .background(Color.white.opacity(0.1), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(
                            colors: active
                                ? [Color.orange.opacity(0.16), Color.yellow.opacity(0.05), Color.white.opacity(0.03)]
                                : [Color.white.opacity(0.07), Color.white.opacity(0.025)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(active ? Color.orange.opacity(0.32) : Color.white.opacity(0.11), lineWidth: 0.85)
                )

                // Duration presets row
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { minutes in
                        let selected = clipVM.settings.caffeineMinutes == minutes
                        Button {
                            caffeine.start(minutes: minutes)
                        } label: {
                            Text(label(for: minutes))
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .foregroundStyle(selected && active ? .black : (selected ? .orange : .white.opacity(0.8)))
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(selected && active ? Color.orange : (selected ? Color.orange.opacity(0.16) : Color.white.opacity(0.06)))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(selected ? Color.orange.opacity(0.55) : Color.white.opacity(0.1), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
        }
    }
}

private struct NotchSettingsView: View {
    @AppStorage("notch.hoverEnabled") private var hoverEnabled = true
    @ObservedObject private var clipVM = ClipBarViewModel.shared
    @State private var launchAtLogin = LaunchAtLoginHelper.isEnabled
    @State private var loginStatus = LaunchAtLoginHelper.statusDescription
    @State private var shortcutError: String?

    private func refreshLogin() {
        launchAtLogin = LaunchAtLoginHelper.isEnabled
        loginStatus = LaunchAtLoginHelper.statusDescription
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Settings").font(.title2.weight(.semibold))
                    Spacer()
                    Button {
                        ControlCenterController.shared.show(section: .modules)
                    } label: {
                        Label("Advanced settings", systemImage: "slider.horizontal.3")
                    }.buttonStyle(.bordered)
                }
                GlassPreference().padding(16).notchSurface()
                if let error = shortcutError ?? clipVM.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.caption).foregroundStyle(.white.opacity(0.9))
                        Spacer(minLength: 4)
                        Button("Dismiss") {
                            shortcutError = nil
                            clipVM.errorMessage = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Open notch on hover", isOn: $hoverEnabled)
                    Toggle("Launch Auvylet at login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { enabled in
                            loginStatus = LaunchAtLoginHelper.setEnabled(enabled)
                            launchAtLogin = LaunchAtLoginHelper.isEnabled
                        }
                    ))
                    HStack(spacing: 8) {
                        Label(loginStatus, systemImage: launchAtLogin ? "checkmark.circle.fill" : "info.circle")
                            .font(.caption)
                            .foregroundStyle(LaunchAtLoginHelper.nativeStatus == .requiresApproval ? Color.orange : .secondary)
                            .textSelection(.enabled)
                        if LaunchAtLoginHelper.nativeStatus == .requiresApproval {
                            Spacer(minLength: 4)
                            Button("Open Login Items…", action: LaunchAtLoginHelper.openLoginItems)
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                    }
                    Toggle("Show network speed in menu bar", isOn: fluxSetting(\.networkMeterVisible))
                    Toggle("Monitor network usage", isOn: fluxSetting(\.isSpeedMeterEnabled))
                    HStack {
                        Text("Global clipboard shortcut").font(.callout)
                        Spacer()
                        ShortcutRecorder(
                            keyCode: clipVM.settings.shortcutKeyCode,
                            modifiers: clipVM.settings.shortcutModifiers
                        ) { code, mods in
                            shortcutError = clipVM.saveShortcut(code: code, modifiers: mods)
                        }
                    }
                }
                .padding(14)
                .notchSurface()

                VStack(alignment: .leading, spacing: 10) {
                    Label("Clipboard history", systemImage: "doc.on.clipboard").font(.headline)
                    HStack {
                        Text("Maximum history (0 = unlimited)").font(.callout)
                        Spacer()
                        Stepper(value: Binding(
                            get: { clipVM.settings.maxHistory },
                            set: { v in var s = clipVM.settings; s.maxHistory = v; clipVM.updateSettings(s) }
                        ), in: 0...50000, step: 100) {
                            Text("\(clipVM.settings.maxHistory)").monospacedDigit()
                        }.frame(width: 140)
                    }
                    HStack {
                        Text("Age limit in days (0 = never)").font(.callout)
                        Spacer()
                        Stepper(value: Binding(
                            get: { clipVM.settings.retentionDays },
                            set: { v in var s = clipVM.settings; s.retentionDays = v; clipVM.updateSettings(s) }
                        ), in: 0...365) {
                            Text("\(clipVM.settings.retentionDays) d").monospacedDigit()
                        }.frame(width: 140)
                    }
                    HStack {
                        Text("Size limit in MB (0 = unlimited)").font(.callout)
                        Spacer()
                        Stepper(value: Binding(
                            get: { clipVM.settings.maxClipMegabytes },
                            set: { v in var s = clipVM.settings; s.maxClipMegabytes = v; clipVM.updateSettings(s) }
                        ), in: 0...1000) {
                            Text("\(clipVM.settings.maxClipMegabytes) MB").monospacedDigit()
                        }.frame(width: 140)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ignored apps (bundle IDs, comma-separated)").font(.caption).foregroundStyle(.secondary)
                        TextField("com.apple.keychainaccess,...", text: Binding(
                            get: { clipVM.settings.ignoredBundleIDs },
                            set: { v in var s = clipVM.settings; s.ignoredBundleIDs = v; clipVM.updateSettings(s) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                    }
                }
                .padding(14)
                .notchSurface()

                HStack(spacing: 12) {
                    Button("Clipboard permissions", action: ClipboardPasteTarget.openAccessibility)
                }.buttonStyle(.bordered)
                FluxUpdateCard()
                HStack {
                    Text("Auvylet \(GitHubUpdater.shared.currentVersion)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit Auvylet") { NSApp.terminate(nil) }
                }
            }.padding(.horizontal, 26).padding(.bottom, 22)
        }
        .onAppear(perform: refreshLogin)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshLogin() }
    }
}

/// Rounded lower corners and inward top shoulders join the screen's camera housing.
private struct NotchSilhouette: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: rect.maxX, y: 0))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - 8, y: 9), control: CGPoint(x: rect.maxX - 8, y: 0))
        p.addLine(to: CGPoint(x: rect.maxX - 8, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r - 8, y: rect.maxY), control: CGPoint(x: rect.maxX - 8, y: rect.maxY))
        p.addLine(to: CGPoint(x: r + 8, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: 8, y: rect.maxY - r), control: CGPoint(x: 8, y: rect.maxY))
        p.addLine(to: CGPoint(x: 8, y: 9))
        p.addQuadCurve(to: .zero, control: CGPoint(x: 8, y: 0))
        p.closeSubpath()
        return p
    }
}

/// Companion card beneath the system card on the Home tab showing live network rates and quick controls.
private struct NotchHomeCompanionCard: View {
    @ObservedObject private var speed = SpeedMeterViewModel.shared
    @ObservedObject private var caffeine = CaffeineManager.shared
    @ObservedObject private var timer = NotchTimerService.shared
    @ObservedObject private var notch = NotchController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Network", systemImage: "network")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.cyan)
                Spacer()
                Text(speed.statusText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(speed.statusText == "Live" ? Color.mint : .orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.mint.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 8) {
                speedPill(
                    icon: "arrow.down",
                    label: "Down",
                    value: Self.formatRate(speed.currentSpeed.bytesInPerSec),
                    tint: .mint
                )
                speedPill(
                    icon: "arrow.up",
                    label: "Up",
                    value: Self.formatRate(speed.currentSpeed.bytesOutPerSec),
                    tint: .cyan
                )
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button {
                    caffeine.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: caffeine.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                            .font(.system(size: 11, weight: .semibold))
                        Text(caffeine.isActive ? "Awake On" : "Keep Awake")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .padding(.horizontal, 8)
                    .foregroundStyle(caffeine.isActive ? Color.orange : Color.white.opacity(0.85))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(caffeine.isActive ? Color.orange.opacity(0.18) : Color.white.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(caffeine.isActive ? Color.orange.opacity(0.45) : Color.white.opacity(0.1), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    notch.selectedTab = .timer
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .semibold))
                        Text(timer.compactText ?? "Timer")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .lineLimit(1)
                    }
                    .padding(.vertical, 5.5)
                    .padding(.horizontal, 10)
                    .foregroundStyle(timer.compactText != nil ? Color.orange : Color.white.opacity(0.82))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(timer.compactText != nil ? Color.orange.opacity(0.16) : Color.white.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(timer.compactText != nil ? Color.orange.opacity(0.4) : Color.white.opacity(0.1), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchSurface()
    }

    private func speedPill(icon: String, label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private static func formatRate(_ bytesPerSec: UInt64) -> String {
        let value = Double(bytesPerSec)
        if value < 1024 {
            return String(format: "%.0f B/s", value)
        } else if value < 1024 * 1024 {
            return String(format: "%.0f KB/s", value / 1024)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB/s", value / (1024 * 1024))
        } else {
            return String(format: "%.2f GB/s", value / (1024 * 1024 * 1024))
        }
    }
}

struct WorkspaceNavigation: View {
    @Binding var selectedTab: NotchTab
    @Namespace private var navHighlight

    var body: some View {
        let secondary = NotchTab.secondaryTabs.contains(selectedTab)
        return ViewThatFits(in: .horizontal) {
            navigationStrip(secondary: secondary, compact: false)
            ScrollView(.horizontal, showsIndicators: false) {
                navigationStrip(secondary: secondary, compact: true)
            }
        }
        .padding(4)
        .fluxGlass(radius: 22)
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
    }

    private func navigationStrip(secondary: Bool, compact: Bool) -> some View {
        HStack(spacing: 3) {
            ForEach(NotchTab.primaryTabs) { tab in
                let active = selectedTab == tab
                Button { selectedTab = tab } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                        if !compact || active { Text(tab.rawValue) }
                    }
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                    .fixedSize()
                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.78))
                    .frame(minWidth: 32, maxWidth: .infinity, minHeight: 31)
                    .padding(.horizontal, 6)
                    .background { if active { tabSelection } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("\(tab.rawValue) (⌘← / ⌘→ to switch)")
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Divider().frame(height: 16)
            Menu {
                ForEach(NotchTab.secondaryTabs) { tab in
                    Button { selectedTab = tab } label: {
                        Label(tab.rawValue, systemImage: tab.symbol)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: secondary ? selectedTab.symbol : "ellipsis")
                    Text(secondary ? selectedTab.rawValue : "More")
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 31)
                .background { if secondary { tabSelection } }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(secondary ? "More tools, \(selectedTab.rawValue)" : "More tools")
        }
        .frame(height: 32)
    }

    private var tabSelection: some View {
        Capsule()
            .fill(Color.white.opacity(0.16))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
            .matchedGeometryEffect(id: "active-tab", in: navHighlight)
    }
}
