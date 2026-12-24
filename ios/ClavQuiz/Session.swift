import Foundation
import Observation
import Security

/// Ein laufendes Spiel aus Sicht der Oberfläche. Online liefert der Server die Sicht,
/// beim Üben der eingebaute Kern; die Bildschirme merken den Unterschied nicht.
@MainActor @Observable
class Session {
    var view: GameView?
    /// Hinweis, der das Spiel nicht beendet (z. B. «Schon geantwortet»).
    var error: String?
    /// Gesetzt, sobald das Spiel für dieses Gerät vorbei ist; die App geht dann zum Start zurück.
    var closedReason: String?
    var needsTeamPin = false
    /// Erstes Anmelden im Team: die PIN wird gewählt und bestätigt.
    var needsNewPin = false
    /// Ab wann die aktuelle Frage offen ist und wann ihre Zeit abläuft.
    var opensAt = Date.distantPast
    var deadline = Date.distantPast

    var isPractice: Bool { false }
    /// Üben oder Einzelprüfung: kein gemeinsamer Bildschirm, die Person schaltet selbst weiter.
    var selfPaced: Bool { isPractice || view?.solo == true }
    func start() {}
    func answer(_ value: Double) {}
    func next() {}
    func close() {}

    func show(_ new: GameView) {
        // Zeiten nur beim Szenenwechsel setzen: der Server schickt bei jeder fremden Antwort eine neue Sicht.
        if new.phase != view?.phase || new.q != view?.q {
            opensAt = Date().addingTimeInterval(Double(new.waitMs ?? 0) / 1000)
            deadline = opensAt.addingTimeInterval(Double(new.leftMs ?? 0) / 1000)
        }
        view = new
        error = nil
    }
}

@MainActor
final class OnlineSession: Session {
    private struct Message: Decodable {
        var view: GameView?
        var error: String?
        var fatal: Bool?
        var team: Bool?
        var newPin: Bool?
    }

    private let pin: String
    private let hello: [String: Any]
    private var task: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private var joined = false

    /// startCode: nur beim ersten Anmelden im Team, zusammen mit der neu gewählten PIN.
    init(pin: String, name: String, teamPin: String?, startCode: String?) {
        self.pin = pin
        // Die Geräte-ID ist das Geheimnis, mit dem man nach einem Unterbruch zurück ins Spiel kommt.
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: "deviceId") ?? UUID().uuidString
        defaults.set(id, forKey: "deviceId")
        var hello: [String: Any] = ["type": "hello", "id": id, "name": name]
        if let teamPin {
            hello["teamPin"] = teamPin
            if let startCode {
                hello["startCode"] = startCode
                hello["setPin"] = true
            }
        }
        self.hello = hello
        super.init()
        loop = Task { await run() }
    }

    /// Hält die Verbindung und meldet sich nach Unterbrüchen neu an.
    private func run() async {
        var address = URLComponents(url: Server.base.appending(path: "ws/\(pin)"), resolvingAgainstBaseURL: false)!
        address.scheme = address.scheme == "http" ? "ws" : "wss"
        while !Task.isCancelled {
            let task = URLSession.shared.webSocketTask(with: address.url!)
            self.task = task
            task.resume()
            do {
                try await task.send(.string(Self.json(hello)))
                while true {
                    guard case .string(let text) = try await task.receive() else { continue }
                    if handle(text) { return }
                }
            } catch {
                if Task.isCancelled { return }
                self.error = "Keine Verbindung. Neuer Versuch …"
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Gibt `true` zurück, wenn das Spiel für dieses Gerät vorbei ist.
    private func handle(_ text: String) -> Bool {
        guard let message = try? GameView.decoder.decode(Message.self, from: Data(text.utf8)) else { return false }
        if let view = message.view {
            guard view.me != nil else {
                closedReason = "Du bist nicht mehr im Spiel."
                return true
            }
            joined = true
            show(view)
        } else if message.fatal == true || !joined {
            needsTeamPin = message.team == true
            needsNewPin = message.newPin == true
            closedReason = message.error ?? "Verbindung beendet"
            return true
        } else {
            error = message.error
        }
        return false
    }

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
    }

    private func send(_ message: [String: Any]) {
        Task { try? await task?.send(.string(Self.json(message))) }
    }

    override func answer(_ value: Double) { send(["type": "answer", "value": value]) }
    // Der Server nimmt Start und Weiter von Spielenden nur in einer Einzelprüfung an.
    override func start() { send(["type": "start"]) }
    override func next() { send(["type": "next"]) }

    override func close() {
        loop?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
    }
}

/// Einzelspiel ohne Internet: derselbe Rust-Kern wie auf dem Server wertet auf dem Gerät.
@MainActor
final class PracticeSession: Session {
    private var state: Any
    private var ticker: Task<Void, Never>?

    override var isPractice: Bool { true }

    init(quiz: Any) throws {
        guard let created = try Core.call(["op": "new", "quiz": quiz]) as? [String: Any], let state = created["state"] else {
            throw CoreError(errorDescription: "Quiz konnte nicht geladen werden")
        }
        self.state = state
        super.init()
        try apply(["type": "join", "id": "me", "name": "Du"])
        try apply(["type": "start"])
    }

    private func apply(_ event: [String: Any]) throws {
        let now = Int(Date().timeIntervalSince1970 * 1000)
        guard let result = try Core.call(["op": "apply", "state": state, "event": event, "now": now]) as? [String: Any],
              let next = result["state"] else { return }
        state = next
        let view = try Core.call(["op": "view", "state": state, "me": "me", "now": now])
        show(try GameView.decoder.decode(GameView.self, from: JSONSerialization.data(withJSONObject: view)))
        // Der Server hat dafür einen Alarm; hier löst ein Timer auf, wenn die Zeit um ist.
        ticker?.cancel()
        if let deadline = result["deadline"] as? Int {
            ticker = Task {
                try? await Task.sleep(for: .milliseconds(deadline - now + 50))
                if !Task.isCancelled { self.send(["type": "tick"]) }
            }
        }
    }

    private func send(_ event: [String: Any]) {
        do { try apply(event) } catch { self.error = error.localizedDescription }
    }

    override func answer(_ value: Double) { send(["type": "answer", "id": "me", "value": value]) }
    override func next() { send(["type": "next"]) }
    override func close() { ticker?.cancel() }
}

struct PracticeQuiz: Identifiable {
    let id: String
    let title: String
    let count: Int
    let file: URL
    /// Zeitpunkt der letzten Änderung, vom Server; fehlt bei Quizzen, die vor dessen Einführung gespeichert wurden.
    let version: Double?
}

/// Zum Üben freigegebene Quizze, auf dem Gerät gespeichert, damit sie ohne Internet laufen.
enum PracticeStore {
    private static let folder: URL = {
        let folder = URL.applicationSupportDirectory.appending(path: "practice")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// Der Server hat die Anmeldung abgelehnt (keine, abgelaufen, PIN zurückgesetzt, nicht mehr im Team).
    struct Denied: Error {}

    private static let keychain: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "ch.getclav.quiz.practice"]

    /// Schlüssel aus der Anmeldung mit Name und PIN, im Schlüsselbund. Die PIN selbst wird nie abgelegt.
    static var token: String? {
        get {
            var found: AnyObject?
            SecItemCopyMatching(keychain.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
            return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
        }
        set {
            SecItemDelete(keychain as CFDictionary)
            if let newValue {
                SecItemAdd(keychain.merging([kSecValueData: Data(newValue.utf8)]) { $1 } as CFDictionary, nil)
            }
        }
    }

    /// Meldet sich fürs Üben an. `hello` wie beim Beitritt zu einer Team-Runde: name, teamPin, beim ersten Mal startCode und setPin.
    /// Gibt bei einer Ablehnung den Grund zurück und ob zuerst eine PIN gewählt werden muss.
    static func signIn(_ hello: [String: Any]) async throws -> (error: String, newPin: Bool)? {
        struct Reply: Decodable {
            var token: String?
            var error: String?
            var newPin: Bool?
        }
        var request = URLRequest(url: Server.base.appending(path: "practice/login"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: hello)
        let reply = try JSONDecoder().decode(Reply.self, from: await URLSession.shared.data(for: request).0)
        guard let token = reply.token else { return (reply.error ?? "Anmeldung fehlgeschlagen", reply.newPin == true) }
        self.token = token
        return nil
    }

    static func load(_ file: URL) -> Any? {
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    static func saved() -> [PracticeQuiz] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard let quiz = load(file) as? [String: Any], let title = quiz["title"] as? String,
                  let questions = quiz["questions"] as? [Any] else { return nil }
            return PracticeQuiz(id: file.deletingPathExtension().lastPathComponent, title: title, count: questions.count, file: file, version: quiz["v"] as? Double)
        }
        .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    /// Gleicht mit dem Server ab: lädt neue und geänderte Quizze gleichzeitig, entfernt zurückgezogene.
    /// shortcut: Bilder werden nicht mitgespeichert und fehlen ohne Internet; bei Bedarf hier mitladen.
    static func refresh() async throws {
        struct Item: Decodable {
            let id: String
            let v: Double?
        }
        let token = token
        @Sendable func fetch(_ path: String) async throws -> (Data, Int) {
            var request = URLRequest(url: Server.base.appending(path: path))
            request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let (list, status) = try await fetch("practice")
        if status == 401 {
            // Kein Zugang mehr: auch die gespeicherten Quizze samt Lösungen verschwinden vom Gerät.
            self.token = nil
            for quiz in saved() { try? FileManager.default.removeItem(at: quiz.file) }
            throw Denied()
        }
        guard status == 200 else { throw URLError(.badServerResponse) }
        // Die ID wird zum Dateinamen, also nur echte UUIDs annehmen.
        let items = try JSONDecoder().decode([Item].self, from: list).filter { UUID(uuidString: $0.id) != nil }
        let onDevice = saved()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for item in items where item.v == nil || !onDevice.contains(where: { $0.id == item.id && $0.version == item.v }) {
                let file = folder.appending(path: "\(item.id).json")
                group.addTask {
                    let (quiz, status) = try await fetch("practice/\(item.id)")
                    if status == 200 { try quiz.write(to: file, options: .atomic) }
                }
            }
            try await group.waitForAll()
        }
        let ids = Set(items.map(\.id))
        for quiz in onDevice where !ids.contains(quiz.id) {
            try? FileManager.default.removeItem(at: quiz.file)
        }
    }
}
