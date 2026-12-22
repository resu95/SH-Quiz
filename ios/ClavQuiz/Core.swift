import Foundation

struct CoreError: LocalizedError {
    let errorDescription: String?
}

/// Ruft den Rust-Kern auf: JSON rein, der Inhalt von `ok` raus, `err` wird zum Fehler.
enum Core {
    static func call(_ request: [String: Any]) throws -> Any {
        let input = try JSONSerialization.data(withJSONObject: request)
        let output: Data = input.withUnsafeBytes { buffer in
            let reply = quiz_call(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)!
            let length = Int(UInt32(littleEndian: UnsafeRawPointer(reply).loadUnaligned(as: UInt32.self)))
            defer { quiz_free(reply, length + 4) }
            return Data(bytes: reply + 4, count: length)
        }
        let result = try JSONSerialization.jsonObject(with: output) as? [String: Any] ?? [:]
        if let message = result["err"] as? String { throw CoreError(errorDescription: message) }
        guard let ok = result["ok"] else { throw CoreError(errorDescription: "Leere Antwort vom Kern") }
        return ok
    }
}
