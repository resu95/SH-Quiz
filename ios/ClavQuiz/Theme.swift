import SwiftUI

// Clav-Design, dieselben Farben wie im Web (server/public/style.css): Tinte als Grund, Kalk für Karten, Messing sparsam.
// Die Namen navy und sun stammen aus dem alten Look und tragen jetzt Tinte und Messing.
extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    static let navy = Color(hex: 0x15191c)
    static let sun = Color(hex: 0xc29a3e)
    static let kalk = Color(hex: 0xf4f0e8)
    static let good = Color(hex: 0x1f6b3a)
    static let bad = Color(hex: 0x8e2f2a)
    static let soft = Color(hex: 0x9aa7ab)
    static let cardSoft = Color(hex: 0x5b6367)
    static let quiet = Color(hex: 0xe6e0d4)
    static let line = Color(hex: 0x2c363b)
    static let cardLine = Color(hex: 0xc9c3b6)
}

enum Tile {
    // Messing, Bergsee, Ziegel, Schiefer. Ziegel ergänzt die Clav-Palette, weil vier Antworten vier Farben brauchen.
    static let faces = [Color.sun, Color(hex: 0x2f6f78), Color(hex: 0xa6523a), Color(hex: 0x33434a)]
    static let texts = [Color.navy, .white, .white, .white]
    static let letters = ["A", "B", "C", "D"]
}

/// Flacher Knopf, der beim Drücken sofort leicht nachgibt.
struct ClavButton: ButtonStyle {
    var face = Color.sun
    var text = Color.navy
    var tall = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.title3, weight: .semibold))
            .foregroundStyle(text)
            .padding(.vertical, 15)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: tall ? .infinity : nil)
            .background(face, in: RoundedRectangle(cornerRadius: 10))
            .brightness(configuration.isPressed ? -0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

struct Pill: View {
    let text: String
    var sun = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        Text(text)
            .font(.system(.subheadline, weight: .semibold))
            .lineLimit(1)
            .padding(.vertical, 6)
            .padding(.horizontal, 12)
            .foregroundStyle(sun ? Color.navy : Color.kalk)
            .background(sun ? Color.sun : .clear, in: shape)
            .overlay(shape.strokeBorder(sun ? Color.clear : Color.kalk.opacity(0.3)))
    }
}

struct Brand: View {
    var body: some View {
        Image("Logo")
            .resizable()
            .scaledToFit()
            .frame(height: 40)
            .accessibilityLabel("Clav Quiz")
            .accessibilityAddTraits(.isHeader)
    }
}
