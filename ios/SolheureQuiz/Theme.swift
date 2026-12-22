import SwiftUI

// Dieselben Farben wie im Web (server/public/style.css).
extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    static let navy = Color(hex: 0x14213d)
    static let sun = Color(hex: 0xffc233)
    static let sunEdge = Color(hex: 0xc98f00)
    static let good = Color(hex: 0x1a8a4a)
    static let bad = Color(hex: 0xb01c31)
    static let soft = Color(hex: 0xb9c3da)
    static let cardSoft = Color(hex: 0x5b6478)
    static let quiet = Color(hex: 0xe8ecf4)
    static let quietEdge = Color(hex: 0xb7c1d6)
}

enum Tile {
    static let faces = [Color(hex: 0xd7263d), Color(hex: 0x1b6ec2), Color(hex: 0xc2570c), Color(hex: 0x1a8a4a)]
    static let edges = [Color(hex: 0x98142a), Color(hex: 0x114a87), Color(hex: 0x863a05), Color(hex: 0x105c30)]
    static let letters = ["A", "B", "C", "D"]
}

/// Knopf mit Kante, der sich beim Drücken absenkt.
struct ChunkyButton: ButtonStyle {
    var face = Color.sun
    var edge = Color.sunEdge
    var text = Color.navy
    var tall = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let lift: CGFloat = configuration.isPressed ? 0 : 5
        configuration.label
            .font(.system(.title3, design: .rounded, weight: .heavy))
            .foregroundStyle(text)
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: tall ? .infinity : nil)
            .background(face, in: shape)
            .background(edge, in: shape.offset(y: lift))
            .offset(y: 5 - lift)
            .padding(.bottom, 5)
    }
}

struct Pill: View {
    let text: String
    var sun = false

    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .rounded, weight: .heavy))
            .lineLimit(1)
            .padding(.vertical, 6)
            .padding(.horizontal, 14)
            .foregroundStyle(sun ? Color.navy : .white)
            .background(sun ? Color.sun : .white.opacity(0.14), in: Capsule())
    }
}

struct Brand: View {
    var body: some View {
        (Text("Solheure ") + Text("Quiz").foregroundStyle(Color.sun))
            .font(.system(.largeTitle, design: .rounded, weight: .heavy))
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
    }
}
