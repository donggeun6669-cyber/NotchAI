import AppKit
import SwiftUI

/// Hardware-black seam, midnight glass and warm starlight.
enum NotchPalette {
    static var gold: Color { Color(red: 1, green: 0.863, blue: 0.682) }
    /// Keep alerts distinct from navigation.
    nonisolated static let nsRed = NSColor(srgbRed: 0.851, green: 0.176, blue: 0.212, alpha: 1)
    static var red: Color { Color(nsColor: nsRed) }

    /// Night sky. Used below the hardware-black seam so the glass belongs to
    /// the same scene instead of reading as a separate warm or blue-black overlay.
    nonisolated static let nsGraphite = NSColor(srgbRed: 0.051, green: 0.082, blue: 0.212, alpha: 1)
    static var graphite: Color { Color(nsColor: nsGraphite) }

    /// Panel chrome: borders and fills that should not carry a hue.
    static var hairline: Color { .white.opacity(0.14) }
    static var quiet: Color { .white.opacity(0.48) }
}
