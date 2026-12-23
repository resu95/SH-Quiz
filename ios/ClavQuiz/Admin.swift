import Foundation
import Observation

/// Anmeldung und Server-Aufrufe der Leitung, gespiegelt vom Web (server/public/host.js).
@MainActor @Observable
final class Admin {
    static let shared = Admin()

    /// Nur im Speicher: nach einem Neustart der App meldet man sich neu an.
    private var token: String?
    var isSignedIn: Bool { token != nil }
    /// Grund für die (erneute) Anmeldung, z. B. ein falsches Passwort.
    var loginError: String?

    private nonisolated static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")

    /// Wie encodeURIComponent im Web: der Server vergleicht Benutzer und Passwort in genau dieser Form.
    nonisolated static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    func signIn(user: String, password: String) async {
        assert(Self.encode("a b:ü!") == "a%20b%3A%C3%BC!")
        loginError = nil
        token = "\(Self.encode(user.trimmingCharacters(in: .whitespaces))):\(Self.encode(password))"
        do {
            _ = try await send("quizzes")
        } catch {
            token = nil
            loginError = error.localizedDescription
        }
    }

    func signOut() {
        token = nil
        loginError = nil
    }

    @discardableResult
    func send(_ path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json") async throws -> Data {
        guard let token, let url = URL(string: "api/\(path)", relativeTo: Server.base) else {
            throw CoreError(errorDescription: "Nicht angemeldet")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 {
            self.token = nil
            loginError = "Benutzer oder Passwort stimmt nicht"
            throw CoreError(errorDescription: "Benutzer oder Passwort stimmt nicht")
        }
        guard (200..<300).contains(status) else { throw CoreError(errorDescription: String(decoding: data, as: UTF8.self)) }
        return data
    }

    func get<T: Decodable>(_ path: String) async throws -> T {
        try JSONDecoder().decode(T.self, from: await send(path))
    }
}

struct QuizInfo: Decodable, Identifiable {
    let id: String
    let title: String
    let count: Int
    let practice: Bool?
}

struct Member: Decodable, Identifiable {
    let name: String
    /// PIN gesetzt; sonst gilt der einmalige Startcode.
    let pin: Bool
    let start: String?
    var id: String { name }
}

struct ResultInfo: Decodable, Identifiable {
    let id: String
    let title: String
    let date: String
    let team: Bool?
    let players: Int?
    // Nur bei einer LZK:
    let exam: Bool?
    let done: Bool?
    let name: String?
    let hits: Int?
    let total: Int?
    let pass: Int?
}

struct ResultDetail: Decodable {
    struct Player: Decodable {
        let name: String
        let score: Int
        let history: [Int]
        let hits: Int?
    }

    let title: String
    let date: String
    let team: Bool?
    let exam: Bool?
    let done: Bool?
    let pass: Int?
    let questions: [String]?
    let players: [Player]
}

/// «Bestanden (34 von 39 richtig)»; ohne Grenze nur der Anteil. Gleich wie im Web.
func verdict(done: Bool?, pass: Int?, hits: Int, total: Int) -> String {
    let word = done == false ? "Abgebrochen" : pass.map { hits * 100 >= $0 * total ? "Bestanden" : "Nicht bestanden" } ?? "Ohne Bewertung"
    return "\(word) (\(hits) von \(total) richtig)"
}

/// Zeitpunkt aus dem Server (ISO mit Millisekunden) in Schweizer Schreibweise.
func when(_ iso: String) -> String {
    guard let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(iso) else { return iso }
    return date.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: "de_CH")))
}

/// Ein Quiz im Editor. Geprüft wird beim Speichern vom Server (dem Rust-Kern), nicht hier.
struct EditQuiz: Codable, Equatable {
    var title = ""
    var practice = false
    var pass: Int?
    var questions = [EditQuestion()]

    init() {}

    // Nachsichtig lesen: importierte Dateien dürfen Felder weglassen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        practice = (try? c.decode(Bool.self, forKey: .practice)) ?? false
        pass = try? c.decode(Int.self, forKey: .pass)
        guard let questions = try? c.decode([EditQuestion].self, forKey: .questions) else {
            throw CoreError(errorDescription: "Das ist keine Quiz-Datei")
        }
        self.questions = questions
    }
}

struct EditQuestion: Codable, Equatable, Identifiable {
    /// Nur für die Liste im Editor, wird nicht gespeichert.
    var id = UUID()
    var text = ""
    var image: String?
    var seconds = 20
    var type = "choice"
    var options = ["", "", "", ""]
    /// Auswahl: Index der richtigen Antwort. Schätzen: der richtige Wert.
    var correct = 0.0
    var unit = ""
    var min: Double?
    var max: Double?

    enum CodingKeys: String, CodingKey { case text, image, seconds, type, options, correct, unit, min, max }

    var isEstimate: Bool { type == "estimate" }
    var isTrueFalse: Bool { !isEstimate && options == ["Wahr", "Falsch"] }
    var kindLabel: String { isEstimate ? "Schätzen" : isTrueFalse ? "Wahr / Falsch" : "Auswahl" }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        image = try? c.decode(String.self, forKey: .image)
        seconds = (try? c.decode(Int.self, forKey: .seconds)) ?? 20
        type = (try? c.decode(String.self, forKey: .type)) == "estimate" ? "estimate" : "choice"
        correct = (try? c.decode(Double.self, forKey: .correct)) ?? 0
        if isEstimate {
            options = []
            unit = (try? c.decode(String.self, forKey: .unit)) ?? ""
            min = try? c.decode(Double.self, forKey: .min)
            max = try? c.decode(Double.self, forKey: .max)
        } else {
            options = Array(((try? c.decode([String].self, forKey: .options)) ?? ["", ""]).prefix(4))
        }
    }

    // Jede Art schreibt nur ihre eigenen Felder; ein leerer Schieber-Bereich verschwindet ganz.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encode(seconds, forKey: .seconds)
        try c.encode(type, forKey: .type)
        if isEstimate {
            try c.encode(correct, forKey: .correct)
            try c.encode(unit, forKey: .unit)
            try c.encodeIfPresent(min, forKey: .min)
            try c.encodeIfPresent(max, forKey: .max)
        } else {
            try c.encode(options, forKey: .options)
            try c.encode(Int(correct), forKey: .correct)
        }
    }
}
