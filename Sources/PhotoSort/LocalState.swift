import SwiftUI

/// Замінник @State. У нових SDK @State реалізовано як макрос, плагін для якого є лише
/// в повному Xcode; з одними Command Line Tools він не компілюється. Ця обгортка
/// зберігає значення в @StateObject і працює однаково з будь-якими інструментами.
@propertyWrapper
struct LocalState<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: Box(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        let b = box
        return Binding(get: { b.value }, set: { b.value = $0 })
    }
}
