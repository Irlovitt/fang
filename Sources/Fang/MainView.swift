import AppKit
import SwiftUI
import FangCore

enum Page: String, CaseIterable, Identifiable {
    case buttons, performance, sensor, power, profiles, macros, test
    var id: Page { self }
    var title: String {
        switch self {
        case .buttons: return "Buttons"
        case .performance: return "DPI and polling"
        case .sensor: return "Lift-off"
        case .power: return "Power"
        case .profiles: return "Profiles"
        case .macros: return "Macros"
        case .test: return "Test and match"
        }
    }
    var symbol: String {
        switch self {
        case .buttons: return "computermouse"
        case .performance: return "speedometer"
        case .sensor: return "arrow.up.and.down"
        case .power: return "battery.75"
        case .profiles: return "square.stack"
        case .macros: return "repeat"
        case .test: return "waveform.path"
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var model: AppModel
    @Local private var page: Page? = .buttons

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                MouseList()
                List(Page.allCases, selection: $page) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
            .frame(minWidth: 210)
        } detail: {
            detail
        }
        .alert("Fang", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        if let mouse = model.selected {
            if mouse.status == .ready, model.config[mouse.product.family] != nil {
                VStack(spacing: 0) {
                    Header(mouse: mouse)
                    Divider()
                    pageView(mouse).id("\(mouse.id)-\((page ?? .buttons).rawValue)")
                }
            } else {
                Waiting(status: mouse.status, name: mouse.name)
            }
        } else {
            NoMouse()
        }
    }

    @ViewBuilder private func pageView(_ mouse: Mouse) -> some View {
        switch page ?? .buttons {
        case .buttons: ButtonsPage(mouse: mouse)
        case .performance: PerformancePage(mouse: mouse)
        case .sensor: SensorPage(mouse: mouse)
        case .power: PowerPage(mouse: mouse)
        case .profiles: ProfilesPage(mouse: mouse)
        case .macros: MacrosPage()
        case .test: TestPage(mouse: mouse)
        }
    }
}

struct MouseList: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.mice) { mouse in
                Button { model.selectedID = mouse.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mouse.name).fontWeight(.semibold)
                            Text(mouse.power?.charging == true && mouse.status == .ready ? "\(mouse.product.connection), charging" : mouse.product.connection)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let p = mouse.power, mouse.status == .ready { BatteryLabel(power: p) }
                    }
                    .padding(8)
                    .background(model.selected?.id == mouse.id ? Theme.accent.opacity(0.18) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if model.demo {
                HStack {
                    Text("Demo mice").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Leave demo") { model.stopDemo() }.controlSize(.small)
                }
                .padding(8)
            }
        }
        .padding(10)
    }
}

struct BatteryLabel: View {
    let power: Power
    var body: some View {
        Label("\(power.percent)%", systemImage: power.symbol)
            .font(.callout)
            .foregroundStyle(power.charging ? Color.green : (power.percent <= 20 ? Color.red : Color.secondary))
            .help(power.status)
            .accessibilityLabel(power.status)
    }
}

extension Power {
    var symbol: String {
        if charging { return "battery.100.bolt" }
        switch percent {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
    }
}

extension Power {
    var status: String {
        if charging { return percent >= 100 ? "Fully charged" : "Charging, \(percent)%" }
        return "Battery \(percent)%"
    }
}

struct Header: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    private var family: Family { mouse.product.family }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(mouse.name).font(.title2).fontWeight(.semibold)
                Spacer()
                if let book = model.config[family] {
                    Picker("Profile", selection: Binding(get: { book.activeID }, set: { id in model.editBook(family) { $0.choose(id) } })) {
                        ForEach(book.profiles) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 260)
                }
            }
            if !mouse.issues.isEmpty {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(mouse.issues, id: \.self) { Text($0) }
                    }
                    Spacer()
                    Button("Dismiss") { model.dismissIssues(mouse.id) }.controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
    }
}

struct Waiting: View {
    @EnvironmentObject private var model: AppModel
    let status: Mouse.Status
    let name: String

    var body: some View {
        VStack(spacing: 14) {
            switch status {
            case .connecting, .ready:
                ProgressView()
                Text("Reading the \(name)…")
            case .asleep:
                Text("The \(name) isn't answering").font(.title2)
                Text("Move or click it to wake it up. If this is the dongle of a mouse you're using by cable, pick the cable connection on the left.")
                    .foregroundStyle(.secondary)
            case .needsPermission:
                Text("macOS is blocking access to the mouse").font(.title2)
                Text("Turn on Fang under Privacy & Security, Input Monitoring. macOS may ask you to reopen Fang afterwards.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Ask macOS for access") { Permissions.askInputMonitoring() }
                    Button("Open Input Monitoring") { openSettings("Privacy_ListenEvent") }
                }
            case .failed(let why):
                Text("Can't talk to the \(name)").font(.title2)
                Text(why + " Unplug it and plug it back in. Fang tries again by itself.").foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NoMouse: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "computermouse").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Connect your Viper V2 Pro or V3 Pro").font(.title2)
            Text("Use its USB dongle or cable. It shows up here within a few seconds.").foregroundStyle(.secondary)
            Button("Look around with demo mice") { model.startDemo() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

func openSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
}

/// Shown where a feature needs permission to control the Mac.
struct AccessibilityNotice: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if !model.canPost {
            HStack {
                Text("Macros and typed text need Accessibility access.")
                Spacer()
                Button("Allow…") { Player.askPermission() }
            }
        }
    }
}
