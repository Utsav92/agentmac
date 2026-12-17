import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum Theme {
    static let accent = Color(hex: 0x7667F8)
    static let secondary = Color(hex: 0x4295FF)
    static let success = Color(hex: 0x30D158)
    static let warning = Color(hex: 0xFF9F0A)
    static let destructive = Color(hex: 0xFF453A)
    static let ai = Color(hex: 0xB48CFF)
    static let gradient = LinearGradient(colors: [accent, secondary], startPoint: .topLeading, endPoint: .bottomTrailing)
}
