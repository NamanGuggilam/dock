import AppKit
import SwiftUI

/// Productivity widgets. Add each one to `defs`; its view and any small model it needs go in this file.
enum ProductivityWidgets {
    static let defs: [WidgetDef] = []

    /// Checks of this group's pure logic, run by `Ledge --self-test`: (what is checked, whether it holds).
    static func selfChecks() -> [(String, Bool)] { [] }
}
