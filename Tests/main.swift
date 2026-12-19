// swiftc Diskly/FileSelection.swift Tests/main.swift -o /tmp/selection-check && /tmp/selection-check
import AppKit

let order = ["d", "b", "a", "c"]
var selection = Set<String>()
var anchor: String?
selection.select("a", anchor: &anchor, order: order, modifiers: [])
selection.select("d", anchor: &anchor, order: order, modifiers: .shift)
assert(selection == ["d", "b", "a"])
selection.select("c", anchor: &anchor, order: order, modifiers: .shift)
assert(selection == ["a", "c"])
selection.select("d", anchor: &anchor, order: order, modifiers: .command)
assert(selection == ["a", "c", "d"])
selection.formIntersection(["a", "c"])
selection.select("b", anchor: &anchor, order: order, modifiers: .shift)
assert(selection == ["b"])
