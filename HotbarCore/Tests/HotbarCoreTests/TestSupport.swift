import Foundation
import HotbarCore

/// SplitMix64: a seeded generator, so a property failure names a seed that reproduces it.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Every invariant a `Library` promises (Library.validate), checked from outside.
func invariantViolation(_ library: Library) -> String? {
    if library.pages.isEmpty { return "no pages" }
    if !Settings.opacityRange.contains(library.settings.opacity) { return "opacity \(library.settings.opacity)" }
    var ids: Set<PageID> = []
    var shortcuts: Set<Shortcut> = []
    if let toggle = library.toggleShortcut { shortcuts.insert(toggle) }
    for page in library.pages {
        if !ids.insert(page.id).inserted { return "page \(page.id.rawValue) twice" }
        if page.items.count > Page.capacity { return "page \(page.id.rawValue) holds \(page.items.count)" }
        if Set(page.items.map(\.path)).count != page.items.count { return "an app twice on page \(page.id.rawValue)" }
        if let shortcut = page.shortcut, !shortcuts.insert(shortcut).inserted { return "shortcut \(shortcut) twice" }
    }
    return nil
}
