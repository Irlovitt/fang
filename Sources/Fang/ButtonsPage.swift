import SwiftUI
import FangCore

struct ButtonsPage: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    @Local private var layer = Layer.standard
    @Local private var selected: MouseButton? = nil
    @Local private var editing = false
    private var family: Family { mouse.product.family }

    var body: some View {
        let s = model.settings(family)
        HStack(alignment: .top, spacing: 0) {
            MouseDrawing(selected: selected)
                .frame(width: 230)
                .padding(24)
            Form {
                Section {
                    Picker("Layer", selection: $layer) {
                        ForEach(Layer.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if layer == .hypershift {
                        Text("These actions work while you hold a button set to HyperShift.").font(.callout).foregroundStyle(.secondary)
                    }
                    AccessibilityNotice()
                }
                Section {
                    ForEach(MouseButton.allCases, id: \.self) { b in
                        row(b, s.effective(Slot(b, layer)))
                    }
                }
            }
            .formStyle(.grouped)
        }
        .sheet(isPresented: $editing) {
            if let b = selected {
                ActionEditor(slot: Slot(b, layer), family: family, current: s.effective(Slot(b, layer)) ?? .disabled)
                    .environmentObject(model)
            }
        }
    }

    private func row(_ b: MouseButton, _ action: ButtonAction?) -> some View {
        Button { selected = b; editing = true } label: {
            HStack {
                Text(b.name)
                Spacer()
                Text(action.map { describe($0, model.config, family) } ?? "Not reported")
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .onHover { inside in if inside, !editing { selected = b } }
    }
}

func describe(_ action: ButtonAction, _ config: Configuration, _ family: Family) -> String {
    switch action {
    case .disabled: return "Off"
    case .mouse(let b): return b.outputName
    case .doubleClick: return "Double click"
    case .turbo(let b, let ms): return "Rapid \(b.outputName.lowercased()), every \(ms) ms"
    case .key(let m, let usage):
        if let s = Keys.shortcuts.first(where: { $0.modifiers == m && $0.usage == usage }) { return s.name }
        return m.symbols + (Keys.usage(usage)?.name ?? (usage == 0 ? "" : "key \(usage)"))
    case .media(let u): return Media.all.first { $0.usage == u }?.name ?? "Media key \(u)"
    case .dpi(let f): return f.name
    case .hypershift: return "HyperShift"
    case .raw: return "Set by other software"
    case .app(let a):
        switch a {
        case .macro(let id): return "Macro: " + (config.macros.first { $0.id == id }?.name ?? "deleted")
        case .launch(let path): return "Open " + URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        case .website(let url): return "Open \(url)"
        case .text: return "Type text"
        case .profile(let id): return "Profile: " + (config[family]?.profiles.first { $0.id == id }?.name ?? "deleted")
        case .nextProfile: return "Next profile"
        }
    }
}

/// A plain ambidextrous mouse seen from above, with the chosen button filled in.
struct MouseDrawing: View {
    let selected: MouseButton?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 78).fill(Color.secondary.opacity(0.10)).frame(width: 156, height: 290)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    part(.left).frame(width: 64, height: 118)
                    VStack(spacing: 4) {
                        part(.scrollUp).frame(width: 18, height: 22)
                        part(.middle).frame(width: 18, height: 30)
                        part(.scrollDown).frame(width: 18, height: 22)
                        Spacer()
                    }
                    .frame(width: 20, height: 100)
                    part(.right).frame(width: 64, height: 118)
                }
                Spacer()
                if selected == .dpi {
                    Text("Underneath").font(.caption).foregroundStyle(.secondary)
                }
                part(.dpi).frame(width: 30, height: 14)
                Spacer()
            }
            .frame(width: 156, height: 290)
            .clipShape(RoundedRectangle(cornerRadius: 78))
            VStack(spacing: 5) {
                part(.forward).frame(width: 9, height: 40)
                part(.back).frame(width: 9, height: 40)
            }
            .offset(x: -84, y: -6)
        }
        .frame(width: 190, height: 300)
        .accessibilityHidden(true)
    }

    private func part(_ b: MouseButton) -> some View {
        RoundedRectangle(cornerRadius: 6).fill(selected == b ? Theme.accent : Color.secondary.opacity(0.28))
    }
}

struct ActionEditor: View {
    enum Kind: String, CaseIterable, Identifiable {
        case mouse = "Mouse", key = "Key or shortcut", media = "Media", dpi = "DPI", hypershift = "HyperShift"
        case macro = "Macro", open = "Open app or website", text = "Type text", profile = "Switch profile", off = "Off", other = "Keep as it is"
        var id: String { rawValue }
        var needsApp: Bool { [.macro, .open, .text, .profile].contains(self) }
    }
    enum MouseChoice: Hashable { case click(MouseButton), double, rapid }
    enum DPIChoice: Hashable { case simple(DPIFunction), clutch }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let slot: Slot
    let family: Family
    let current: ButtonAction

    @Local private var kind = Kind.mouse
    @Local private var mouse = MouseChoice.click(.left)
    @Local private var rapidMs = 100
    @Local private var modifiers = KeyModifiers()
    @Local private var usage: UInt8 = 0
    @Local private var media: UInt16 = 0xCD
    @Local private var dpi = DPIChoice.simple(.cycleUp)
    @Local private var clutch = 400
    @Local private var macro: UUID? = nil
    @Local private var appPath = ""
    @Local private var website = ""
    @Local private var text = ""
    @Local private var profile: UUID? = nil
    @Local private var problem: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(slot.button.name)\(slot.layer == .hypershift ? " with HyperShift" : "")")
                .font(.title3).fontWeight(.semibold)
                .padding(16)
            Form {
                Section {
                    Picker("Action", selection: $kind) {
                        ForEach(kinds) { Text($0.rawValue).tag($0) }
                    }
                    options
                }
                Section {
                    Text(kind.needsApp ? "Works while Fang is running." : "Stored in the mouse, so it also works without Fang.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let problem { Text(problem).foregroundStyle(Color.red) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Use default") { save(slot.button == .dpi ? .dpi(.cycleUp) : .mouse(slot.button)) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { if let a = action { save(a) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(action == nil)
            }
            .padding(16)
        }
        .frame(width: 480, height: 440)
        .onAppear(perform: fill)
    }

    private var kinds: [Kind] {
        Kind.allCases.filter { k in
            if k == .hypershift { return slot.button.canHold }
            if k == .other { if case .raw = current { return true } else { return false } }
            return true
        }
    }

    @ViewBuilder private var options: some View {
        switch kind {
        case .mouse:
            Picker("Does", selection: $mouse) {
                ForEach(MouseButton.outputs, id: \.self) { Text($0.outputName).tag(MouseChoice.click($0)) }
                Text("Double click").tag(MouseChoice.double)
                if slot.button.canHold { Text("Rapid left click").tag(MouseChoice.rapid) }
            }
            if mouse == .rapid {
                Stepper("Every \(rapidMs) ms", value: $rapidMs, in: 20...1000, step: 10)
            }
        case .key:
            KeyCapture(modifiers: $modifiers, usage: $usage)
            Picker("Mac shortcuts", selection: Binding(get: { shortcutIndex }, set: { i in
                guard i >= 0 else { return }
                modifiers = Keys.shortcuts[i].modifiers; usage = Keys.shortcuts[i].usage
            })) {
                Text("None").tag(-1)
                ForEach(Keys.shortcuts.indices, id: \.self) { Text(Keys.shortcuts[$0].name).tag($0) }
            }
        case .media:
            Picker("Does", selection: $media) {
                ForEach(Media.all, id: \.usage) { Text($0.name).tag($0.usage) }
            }
        case .dpi:
            Picker("Does", selection: $dpi) {
                ForEach(dpiFunctions, id: \.self) { Text($0.name).tag(DPIChoice.simple($0)) }
                if slot.button.canHold { Text("Change DPI while held").tag(DPIChoice.clutch) }
            }
            if dpi == .clutch { DPIField(label: "", value: $clutch, family: family) }
        case .hypershift:
            Text("Hold this button to use the HyperShift layer.")
        case .macro:
            if model.config.macros.isEmpty {
                Text("Record a macro on the Macros page first.")
            } else {
                Picker("Macro", selection: $macro) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(model.config.macros) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
        case .open:
            HStack {
                Text(appPath.isEmpty ? "No app chosen" : URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent)
                Spacer()
                Button("Choose app…") { if let url = chooseApplication() { appPath = url.path; website = "" } }
            }
            TextField("Or a website", text: Binding(get: { website }, set: { website = $0; if !$0.isEmpty { appPath = "" } }))
        case .text:
            TextField("Text", text: $text, axis: .vertical).lineLimit(3...6)
            Text("It's saved unencrypted on this Mac, so don't put passwords here.").font(.callout).foregroundStyle(.secondary)
        case .profile:
            Picker("Profile", selection: $profile) {
                Text("Next profile").tag(UUID?.none)
                ForEach(model.config[family]?.profiles ?? []) { Text($0.name).tag(UUID?.some($0.id)) }
            }
        case .off:
            Text("The button does nothing.")
        case .other:
            Text("Another program set this action, and Fang doesn't know its name.")
        }
    }

    private var dpiFunctions: [DPIFunction] {
        [.cycleUp, .cycleDown, .up, .down] + model.settings(family).stages.indices.map { .stage($0 + 1) }
    }
    private var shortcutIndex: Int { Keys.shortcuts.firstIndex { $0.modifiers == modifiers && $0.usage == usage } ?? -1 }

    private var action: ButtonAction? {
        switch kind {
        case .mouse:
            switch mouse {
            case .click(let b): return .mouse(b)
            case .double: return .doubleClick
            case .rapid: return .turbo(.left, intervalMs: rapidMs)
            }
        case .key: return usage == 0 && modifiers.isEmpty ? nil : .key(modifiers, usage: usage)
        case .media: return .media(media)
        case .dpi:
            switch dpi {
            case .simple(let f): return .dpi(f)
            case .clutch: return .dpi(.clutch(DPI(clutch)))
            }
        case .hypershift: return .hypershift
        case .macro: return macro.map { .app(.macro($0)) }
        case .open:
            if !appPath.isEmpty { return .app(.launch(path: appPath)) }
            return AppModel.webURL(website) == nil ? nil : .app(.website(website))
        case .text: return text.isEmpty ? nil : .app(.text(text))
        case .profile: return .app(profile.map { .profile($0) } ?? .nextProfile)
        case .off: return .disabled
        case .other: return current
        }
    }

    private func fill() {
        switch current {
        case .disabled: kind = .off
        case .mouse(let b): kind = .mouse; mouse = .click(b)
        case .doubleClick: kind = .mouse; mouse = .double
        case .turbo(_, let ms): kind = .mouse; mouse = .rapid; rapidMs = ms
        case .key(let m, let u): kind = .key; modifiers = m; usage = u
        case .media(let u): kind = .media; media = u
        case .dpi(.clutch(let d)): kind = .dpi; dpi = .clutch; clutch = d.x
        case .dpi(let f): kind = .dpi; dpi = .simple(f)
        case .hypershift: kind = .hypershift
        case .raw: kind = .other
        case .app(let a):
            switch a {
            case .macro(let id): kind = .macro; macro = id
            case .launch(let path): kind = .open; appPath = path
            case .website(let w): kind = .open; website = w
            case .text(let t): kind = .text; text = t
            case .profile(let id): kind = .profile; profile = id
            case .nextProfile: kind = .profile; profile = nil
            }
        }
    }

    private func save(_ action: ButtonAction) {
        var next = model.settings(family)
        // While the standard layer holds HyperShift, the same button can't do anything else in HyperShift.
        if slot.layer == .hypershift, next[Slot(slot.button, .standard)] == .hypershift, action != .hypershift {
            problem = "This button turns HyperShift on, so it can't have a second action."
            return
        }
        next[slot] = action
        guard next.hasLeftClick else {
            problem = "Give another button the left click first. Without one, the mouse would be very hard to use."
            return
        }
        model.edit(family) { $0 = next }
        dismiss()
    }
}
