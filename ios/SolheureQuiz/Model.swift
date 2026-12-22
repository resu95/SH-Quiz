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
    }

    struct Me: Decodable, Equatable {
        var name: String
        var score: Int
        var rank: Int
        var answer: Double?
        var streak: Int
        var points: Int?
        var moved: Int?
    }

    var title: String
    var phase: Phase
    var q: Int
    var total: Int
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
    number.formatted(.number.locale(Locale(identifier: "de_CH")))
}
