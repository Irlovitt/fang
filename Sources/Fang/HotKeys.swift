import Carbon.HIToolbox
import FangCore

/// Listens for the key combinations the mouse sends for actions the app performs.
final class HotKeys {
    var pressed: (Trigger) -> Void = { _ in }
    var released: (Trigger) -> Void = { _ in }

    private var registered: [Trigger: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    func listen(for wanted: Set<Trigger>) {
        installHandler()
        for (trigger, ref) in registered where !wanted.contains(trigger) {
            UnregisterEventHotKey(ref)
            registered[trigger] = nil
        }
        for trigger in wanted where registered[trigger] == nil {
            guard let index = Trigger.all.firstIndex(of: trigger) else { continue }
            var modifiers = 0
            if trigger.modifiers.contains(.command) { modifiers |= cmdKey }
            if trigger.modifiers.contains(.shift) { modifiers |= shiftKey }
            if trigger.modifiers.contains(.option) { modifiers |= optionKey }
            if trigger.modifiers.contains(.control) { modifiers |= controlKey }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x46414E47, id: UInt32(index))
            if RegisterEventHotKey(UInt32(trigger.macKeyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr {
                registered[trigger] = ref
            }
        }
    }

    private func installHandler() {
        guard handler == nil else { return }
        let kinds = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, Trigger.all.indices.contains(Int(id.id)) else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            let trigger = Trigger.all[Int(id.id)]
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { me.pressed(trigger) } else { me.released(trigger) }
            return noErr
        }, 2, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
