import AppKit

extension Set where Element == String {
    mutating func select(_ id: String, anchor: inout String?, order: @autoclosure () -> [String],
                         modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        if modifiers.contains(.shift), let anchor, contains(anchor) {
            let ids = order()
            if let start = ids.firstIndex(of: anchor), let end = ids.firstIndex(of: id) {
                let range = ids[Swift.min(start, end)...Swift.max(start, end)]
                if !modifiers.contains(.command) { removeAll() }
                formUnion(range)
                return
            }
        }
        if modifiers.contains(.command) {
            formSymmetricDifference([id])
        } else {
            self = [id]
        }
        anchor = contains(id) ? id : nil
    }
}
