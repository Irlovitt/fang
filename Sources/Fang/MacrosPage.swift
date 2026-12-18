import AppKit
import SwiftUI
import FangCore

/// Catches key presses in Fang's own window while something is being recorded.
final class KeyListener: ObservableObject {
    @Published private(set) var active = false
    private var monitor: Any?

    func start(_ handle: @escaping (NSEvent) -> Void) {
        stop()
        active = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            handle(event)
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        active = false
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}

struct KeyCapture: View {
    @Binding var modifiers: KeyModifiers
    @Binding var usage: UInt8
    @StateObject private var keys = KeyListener()

    var body: some View {
        HStack {
            Text("Shortcut")
            Spacer()
            Text(label).fontWeight(.medium)
            Button(keys.active ? "Press a key…" : "Record") { if keys.active { keys.stop() } else { record() } }
        }
        .onDisappear { keys.stop() }
    }

    private var label: String {
        usage == 0 && modifiers.isEmpty ? "None" : modifiers.symbols + (Keys.usage(usage)?.name ?? "")
    }

    private func record() {
        keys.start { event in
            guard event.type == .keyDown, let key = Keys.mac(event.keyCode) else { return }
            var m = KeyModifiers()
            if event.modifierFlags.contains(.control) { m.insert(.control) }
            if event.modifierFlags.contains(.shift) { m.insert(.shift) }
            if event.modifierFlags.contains(.option) { m.insert(.option) }
            if event.modifierFlags.contains(.command) { m.insert(.command) }
            modifiers = m
            usage = key.usage
            keys.stop()
        }
    }
}

struct MacrosPage: View {
    @EnvironmentObject private var model: AppModel
    @Local private var selected: UUID? = nil

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(model.config.macros, selection: $selected) { Text($0.name).tag($0.id) }
                HStack {
                    Button("New macro") {
                        let m = Macro(name: "Macro \(model.config.macros.count + 1)")
                        model.editConfig { $0.macros.append(m) }
                        selected = m.id
                    }
                    Spacer()
                }
                .padding(10)
            }
            .frame(width: 190)
            Divider()
            if let macro = model.config.macros.first(where: { $0.id == selected }) {
                MacroEditor(macro: macro, remove: {
                    selected = nil
                    model.editConfig { $0.macros.removeAll { $0.id == macro.id } }
                })
                .id(macro.id)
            } else {
                VStack(spacing: 8) {
                    Text(model.config.macros.isEmpty ? "No macros yet" : "Pick a macro").font(.title3)
                    Text("A macro plays keys and clicks when you press a mouse button. Give it to a button on the Buttons page.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { selected = model.config.macros.first?.id }
    }
}

struct MacroEditor: View {
    enum Mode: Hashable { case times, held, toggle }

    @EnvironmentObject private var model: AppModel
    @StateObject private var keys = KeyListener()
    let macro: Macro
    let remove: () -> Void
    @Local private var recorder = MacroRecorder()
    @Local private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                TextField("Name", text: Binding(get: { macro.name }, set: { v in edit { $0.name = v } }))
                Picker("Plays", selection: mode) {
                    Text("A number of times").tag(Mode.times)
                    Text("While the button is held").tag(Mode.held)
                    Text("Until pressed again").tag(Mode.toggle)
                }
                if case .times(let n) = macro.playback {
                    Stepper("\(n) time\(n == 1 ? "" : "s")", value: Binding(get: { n }, set: { v in edit { $0.playback = .times(v) } }), in: 1...100)
                }
                Toggle("Same delay between all steps", isOn: Binding(get: { macro.fixedDelay != nil }, set: { on in edit { $0.fixedDelay = on ? 30 : nil } }))
                if let d = macro.fixedDelay {
                    Stepper("\(d) ms", value: Binding(get: { d }, set: { v in edit { $0.fixedDelay = v } }), in: 5...1000, step: 5)
                }
                AccessibilityNotice()
            }
            Section("Steps") {
                ForEach(Array(macro.steps.enumerated()), id: \.offset) { i, step in
                    HStack {
                        Text(Macro.name(of: step)).foregroundStyle(isDelay(step) ? Color.secondary : Color.primary)
                        Spacer()
                        Button { edit { if $0.steps.indices.contains(i) { $0.steps.remove(at: i) } } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain)
                            .disabled(keys.active)
                            .accessibilityLabel("Remove step \(i + 1)")
                    }
                }
                HStack {
                    Button(keys.active ? "Stop recording" : (macro.steps.isEmpty ? "Record keys" : "Record again")) { if keys.active { keys.stop() } else { record() } }
                    Menu("Add step") {
                        Button("Left click") { add([.mouseDown(0), .delay(30), .mouseUp(0)]) }
                        Button("Right click") { add([.mouseDown(1), .delay(30), .mouseUp(1)]) }
                        Button("Middle click") { add([.mouseDown(2), .delay(30), .mouseUp(2)]) }
                        Button("Wait 100 ms") { add([.delay(100)]) }
                        Button("Wait 1 second") { add([.delay(1000)]) }
                    }
                    .frame(width: 120)
                    .disabled(keys.active)
                    Spacer()
                    Button("Delete macro", role: .destructive) { confirmDelete = true }
                }
                if keys.active { Text("Type now. Recording replaces the steps above.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .onDisappear { keys.stop() }
        .alert("Delete \(macro.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Buttons that use it will stop doing anything.") }
    }

    private var mode: Binding<Mode> {
        Binding(get: {
            switch macro.playback {
            case .times: return .times
            case .whileHeld: return .held
            case .toggle: return .toggle
            }
        }, set: { m in edit { $0.playback = m == .times ? .times(1) : (m == .held ? .whileHeld : .toggle) } })
    }

    private func isDelay(_ s: Macro.Step) -> Bool { if case .delay = s { return true } else { return false } }

    private func edit(_ change: (inout Macro) -> Void) {
        model.editConfig { c in
            if let i = c.macros.firstIndex(where: { $0.id == macro.id }) { change(&c.macros[i]) }
        }
    }

    private func add(_ steps: [Macro.Step]) { edit { $0.steps += steps } }

    private func record() {
        recorder = MacroRecorder()
        keys.start { event in
            guard let step = KeyStep.step(for: event) else { return }
            recorder.record(step, at: event.timestamp)
            let steps = recorder.steps
            edit { $0.steps = steps }
        }
    }
}

enum KeyStep {
    static func step(for event: NSEvent) -> Macro.Step? {
        switch event.type {
        case .keyDown: return event.isARepeat ? nil : .keyDown(event.keyCode)
        case .keyUp: return .keyUp(event.keyCode)
        case .flagsChanged:
            let flag: NSEvent.ModifierFlags
            switch event.keyCode {
            case 0x3B, 0x3E: flag = .control
            case 0x38, 0x3C: flag = .shift
            case 0x3A, 0x3D: flag = .option
            case 0x37, 0x36: flag = .command
            default: return nil
            }
            return event.modifierFlags.contains(flag) ? .keyDown(event.keyCode) : .keyUp(event.keyCode)
        default: return nil
        }
    }
}
