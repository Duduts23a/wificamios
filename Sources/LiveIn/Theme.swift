import SwiftUI

/// Warna LiveIn, sama dengan versi Android.
extension Color {
    static let liBackground = Color(red: 11 / 255, green: 12 / 255, blue: 16 / 255)
    static let liPanel = Color(red: 20 / 255, green: 22 / 255, blue: 29 / 255).opacity(0.9)
    static let liButton = Color(red: 28 / 255, green: 31 / 255, blue: 41 / 255).opacity(0.9)
    static let liBorder = Color(red: 42 / 255, green: 46 / 255, blue: 59 / 255)
    static let liMuted = Color(red: 139 / 255, green: 144 / 255, blue: 160 / 255)
    static let liAccent = Color(red: 108 / 255, green: 92 / 255, blue: 250 / 255)
    static let liLive = Color(red: 34 / 255, green: 197 / 255, blue: 139 / 255)
    static let liWarning = Color(red: 240 / 255, green: 172 / 255, blue: 60 / 255)
    static let liStop = Color(red: 229 / 255, green: 72 / 255, blue: 77 / 255)
}

extension View {
    /// Kotak membulat dengan garis tepi tipis.
    func liCard(_ fill: Color, radius: CGFloat) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.liBorder, lineWidth: 1))
    }
}
