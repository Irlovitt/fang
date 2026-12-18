import Combine
import SwiftUI

/// View state, used the same way as SwiftUI's `@State`.
/// Since the macOS 27 SDK, `@State` is a macro whose plugin comes with Xcode but not with the
/// command line tools. This version builds with either.
@MainActor
@propertyWrapper
struct Local<Value>: DynamicProperty {
    private final class Box: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) { _box = StateObject(wrappedValue: Box(wrappedValue)) }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        let box = self.box
        return Binding(get: { box.value }, set: { box.value = $0 })
    }
}
