import Foundation

/// Die Sicht eines Spielers, wie sie Server und Kern liefern (`Game::view` in core/src/lib.rs).
struct GameView: Decodable, Equatable {
    enum Phase: String, Decodable { case lobby, question, reveal, end }

    struct Entry: Decodable, Equatable {
        var name: String
        var score: Int
    }

    struct Question: Decodable, Equatable {
        var text: String
        var image: String?
        var seconds: Int
        var type: String
        var options: [String]?
        var unit: String?
        var correct: Double?
        var min: Double?
        var max: Double?

        var isTrueFalse: Bool { options == ["Wahr", "Falsch"] }
        var kindLabel: String { type == "estimate" ? "Schätzfrage" : isTrueFalse ? "Wahr oder falsch" : "Multiple Choice" }
        var kindSymbol: String { type == "estimate" ? "slider.horizontal.3" : isTrueFalse ? "checkmark.circle" : "square.grid.2x2" }

        /// Gesetzt, wenn die Leitung einen Bereich vorgegeben hat: dann wird mit dem Schieber geschätzt.
        var range: ClosedRange<Double>? {
            guard let min, let max, min < max else { return nil }
            return min...max
        }

        /// Ganzzahlige Bereiche rasten auf ganzen Zahlen ein, alle anderen in hundert Schritten (wie im Web).
        var step: Double {
            guard let range else { return 1 }
            let span = range.upperBound - range.lowerBound
            let whole = range.lowerBound == range.lowerBound.rounded() && range.upperBound == range.upperBound.rounded()
            return whole && span >= 20 ? 1 : span / 100
        }

        /// Eine Antwort in Worten: «C: Gutedel» oder «240 Fl.».
        func answerText(_ value: Double) -> String {
            if let options {
                let index = Int(value)
                return options.indices.contains(index) ? "\(Tile.letters[index % 4]): \(options[index])" : ""
            }
            return [formatted(value), unit ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    struct Me: Decodable, Equatable {
        var name: String
        var score: Int
        var rank: Int
        var answer: Double?
        var streak: Int
        var hits: Int?
        /// Nur am Schluss eines Quiz mit Bestanden-Grenze gesetzt.
        var passed: Bool?
        var points: Int?
        var moved: Int?
    }

    var title: String
    var phase: Phase
    var q: Int
    var total: Int
    /// Einzelprüfung (LZK): die Person startet und blättert selbst.
    var solo: Bool?
    /// Bestanden-Grenze in Prozent, nur am Schluss.
    var pass: Int?
    var players: [Entry]
    var question: Question?
    var leftMs: Int?
    var waitMs: Int?
    var me: Me?

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}

enum Server {
    /// Im Simulator lässt sich mit der Umgebungsvariable QUIZ_SERVER der lokale Dev-Server ansprechen.
    static let base = URL(string: ProcessInfo.processInfo.environment["QUIZ_SERVER"] ?? "https://quiz.getclav.ch")!
}

func formatted(_ number: Int) -> String {
    number.formatted(.number.locale(Locale(identifier: "de_CH")))
}

func formatted(_ number: Double) -> String {
    number.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "de_CH")))
}
