import AppKit
import SwiftUI
import FangCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window leaves Fang in the menu bar, where macros and app profiles keep working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct FangApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Fang", id: "main") {
            MainView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 600)
        }
        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            MenuLabel(power: model.mice.first { $0.status == .ready }?.power)
        }
    }
}

enum Theme {
    static let accent = Color.accentColor   // the colour chosen in System Settings
}

struct MenuLabel: View {
    let power: Power?
    var body: some View {
        HStack {
            if let power {
                // The mouse with a battery symbol, which gets a bolt while it charges.
                Image(systemName: power.symbol)
                Text("\(power.percent)%")
            } else {
                Image(systemName: "computermouse")
            }
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.mice.isEmpty { Text("No mouse connected") }
        ForEach(model.mice) { mouse in
            let family = mouse.product.family
            Text(title(mouse))
            if mouse.status == .ready, let book = model.config[family] {
                Menu("Profile: \(book.active.name)") {
                    ForEach(book.profiles) { p in
                        Button(p.name) { model.editBook(family) { $0.choose(p.id) } }
                    }
                }
                Menu("DPI: \(stage(book.active.settings))") {
                    ForEach(Array(book.active.settings.stages.enumerated()), id: \.offset) { i, dpi in
                        Button("Stage \(i + 1): \(dpi.label)") { model.edit(family) { $0.activeStage = i } }
                    }
                }
            }
            Divider()
        }
        Button("Open Fang") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quit Fang") { NSApp.terminate(nil) }
    }

    private func title(_ mouse: Mouse) -> String {
        guard mouse.status == .ready, let p = mouse.power else { return "\(mouse.name): not responding" }
        return "\(mouse.name): \(p.status)"
    }

    private func stage(_ s: MouseSettings) -> String {
        s.stages.indices.contains(s.activeStage) ? s.stages[s.activeStage].label : "–"
    }
}
