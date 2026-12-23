import SwiftUI

@main
struct QuizApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @State private var session: Session?
    @State private var pin = ""
    @State private var needsTeamPin = false
    @State private var needsNewPin = false
    @State private var message: String?

    var body: some View {
        ZStack {
            if let session {
                GameScreen(session: session, leave: { leave(nil) })
            } else {
                StartScreen(pin: $pin, needsTeamPin: $needsTeamPin, needsNewPin: $needsNewPin, message: $message) { session = $0 }
            }
        }
        .font(.clav(.body))
        // Der Server hat das Spiel beendet oder den Beitritt abgelehnt: zurück zum Start, mit Begründung.
        .onChange(of: session?.closedReason) { _, reason in
            guard let reason else { return }
            needsTeamPin = session?.needsTeamPin ?? false
            needsNewPin = session?.needsNewPin ?? false
            leave(reason)
        }
    }

    private func leave(_ reason: String?) {
        session?.close()
        session = nil
        message = reason
    }
}

struct StartScreen: View {
    @Binding var pin: String
    @Binding var needsTeamPin: Bool
    @Binding var needsNewPin: Bool
    @Binding var message: String?
    let start: (Session) -> Void

    @AppStorage("name") private var name = ""
    // Die PIN wird nie auf dem Gerät gemerkt.
    @State private var teamPin = ""
    @State private var pinAgain = ""
    @State private var startCode = ""
    // Erst beim Erscheinen geladen: ein Startwert hier würde bei jedem Tastendruck im Spielcode alle Quizdateien neu lesen.
    @State private var quizzes: [PracticeQuiz] = []
    @State private var showAdmin = false
    /// Fürs Üben angemeldet (Schlüssel im Schlüsselbund). Erst beim Erscheinen gelesen.
    @State private var mayPractice = true

    private var canJoin: Bool {
        pin.count == 6 && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (!needsTeamPin || teamPin.count == 4) && (!needsNewPin || (pinAgain == teamPin && startCode.count == 6))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Brand()
                joinCard
                // Gleich unter der Karte wie im Web, nicht erst nach der Liste der Übungsquizze.
                Button("Anmelden als Leitung") { showAdmin = true }
                    .font(.clav(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.soft)
                    .frame(maxWidth: .infinity, minHeight: 44)
                practiceList
            }
            .padding(20)
        }
        .background(Color.ink.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            mayPractice = PracticeStore.token != nil
            quizzes = PracticeStore.saved()
        }
        .task { await refresh() }
        // Die Leitung kann Quizze zum Üben freigeben oder zurückziehen: danach neu abgleichen.
        .fullScreenCover(isPresented: $showAdmin, onDismiss: { Task { await refresh() } }) {
            AdminScreen()
        }
    }

    private func refresh() async {
        do {
            try await PracticeStore.refresh()
        } catch is PracticeStore.Denied {
            mayPractice = false
        } catch {} // Ohne Internet bleibt einfach die gespeicherte Liste stehen.
        quizzes = PracticeStore.saved()
    }

    private var joinCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Spielcode") {
                TextField("000000", text: $pin)
                    .keyboardType(.numberPad)
                    .font(.clav(size: 30, weight: .bold).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .onChange(of: pin) { _, new in
                        pin = String(new.filter(\.isNumber).prefix(6))
                        needsTeamPin = false
                        needsNewPin = false
                    }
            }
            field("Dein Name") {
                TextField("Name", text: $name)
                    .textContentType(.nickname)
                    .submitLabel(.go)
                    .onSubmit { if canJoin { join() } }
                    .onChange(of: name) { _, new in name = String(new.prefix(20)) }
            }
            if needsNewPin {
                field("Startcode der Leitung") {
                    TextField("ABC234", text: $startCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(size: 26, weight: .bold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .onChange(of: startCode) { _, new in startCode = String(new.uppercased().prefix(6)) }
                }
            }
            if needsTeamPin {
                pinField(needsNewPin ? "Neue PIN (4 Ziffern)" : "Deine PIN", text: $teamPin)
            }
            if needsNewPin {
                pinField("PIN wiederholen", text: $pinAgain)
                Text("Nimm eine PIN, die du sonst nirgends brauchst.")
                    .font(.clav(.footnote))
                    .foregroundStyle(Color.cardSoft)
            }
            Button("Mitspielen", action: join)
                .buttonStyle(ClavButton())
            .disabled(!canJoin)
            .opacity(canJoin ? 1 : 0.5)
            if let message {
                Text(message)
                    .font(.clav(.subheadline, weight: .bold))
                    .foregroundStyle(Color.bad)
            }
        }
        .padding(18)
        .background(Color.kalk, in: RoundedRectangle(cornerRadius: 12))
        .foregroundStyle(Color.ink)
        .environment(\.colorScheme, .light)
    }

    private func join() {
        message = nil
        start(OnlineSession(pin: pin, name: name.trimmingCharacters(in: .whitespaces), teamPin: needsTeamPin ? teamPin : nil, startCode: needsNewPin ? startCode : nil))
        teamPin = ""
        pinAgain = ""
        startCode = ""
    }

    private func pinField(_ label: String, text: Binding<String>) -> some View {
        field(label) {
            SecureField("••••", text: text)
                .keyboardType(.numberPad)
                .font(.clav(size: 26, weight: .bold))
                .multilineTextAlignment(.center)
                .onChange(of: text.wrappedValue) { _, new in text.wrappedValue = String(new.filter(\.isNumber).prefix(4)) }
        }
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        LabeledField(label, content: content)
    }

    private var practiceList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Üben ohne Internet")
                .font(.clav(.title2, weight: .bold))
                .foregroundStyle(Color.kalk)
                .accessibilityAddTraits(.isHeader)
            if !mayPractice {
                PracticeLogin {
                    mayPractice = true
                    Task { await refresh() }
                }
            } else if quizzes.isEmpty {
                Text("Noch keine Übungsquizze. Sobald die Leitung eines freigibt, erscheint es hier.")
                    .foregroundStyle(Color.soft)
            }
            ForEach(quizzes) { quiz in
                Button {
                    do {
                        guard let content = PracticeStore.load(quiz.file) else { throw CoreError(errorDescription: "Quiz nicht lesbar") }
                        message = nil
                        start(try PracticeSession(quiz: content))
                    } catch {
                        message = error.localizedDescription
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(quiz.title)
                            Text(quiz.count == 1 ? "1 Frage" : "\(quiz.count) Fragen")
                                .font(.clav(.footnote, weight: .semibold))
                                .foregroundStyle(Color.cardSoft)
                        }
                        Spacer()
                        Image(systemName: "play.fill")
                    }
                }
                .buttonStyle(ClavButton(face: .quiet))
            }
        }
    }
}

/// Einmalige Anmeldung fürs Üben mit Name und PIN aus dem Team: die Übungsquizze enthalten die Lösungen.
private struct PracticeLogin: View {
    let done: () -> Void

    @AppStorage("name") private var name = ""
    // Die PIN wird nie auf dem Gerät gemerkt, nur der Schlüssel, den der Server dafür gibt.
    @State private var pin = ""
    @State private var pinAgain = ""
    @State private var startCode = ""
    @State private var newPin = false
    @State private var message: String?
    @State private var busy = false

    private var ready: Bool {
        !busy && !name.trimmingCharacters(in: .whitespaces).isEmpty && pin.count == 4 && (!newPin || (pinAgain == pin && startCode.count == 6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Melde dich einmal mit deinem Namen und deiner PIN aus dem Team an. Danach lädt die App die Übungsquizze.")
                .font(.clav(.subheadline))
            // Oben in der Karte: weiter unten läge die Meldung hinter dem Ziffernblock.
            if let message {
                Text(message)
                    .font(.clav(.subheadline, weight: .bold))
                    .foregroundStyle(Color.bad)
            }
            LabeledField("Dein Name") {
                TextField("Name", text: $name).textContentType(.nickname)
            }
            if newPin {
                LabeledField("Startcode der Leitung") {
                    TextField("ABC234", text: $startCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .onChange(of: startCode) { _, new in startCode = String(new.uppercased().prefix(6)) }
                }
            }
            pinField(newPin ? "Neue PIN (4 Ziffern)" : "Deine PIN", text: $pin)
                // Der Ziffernblock verdeckt den Knopf und hat keine Eingabetaste: mit der vierten Ziffer geht es von selbst los.
                .onChange(of: pin) { if !newPin, ready { signIn() } }
            if newPin {
                pinField("PIN wiederholen", text: $pinAgain)
                    .onChange(of: pinAgain) { if ready { signIn() } }
            }
            Button("Anmelden", action: signIn)
                .buttonStyle(ClavButton())
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
            if !newPin {
                Button("Ich habe noch keine PIN") { newPin = true }
                    .font(.clav(.subheadline, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(18)
        .background(Color.kalk, in: RoundedRectangle(cornerRadius: 12))
        .foregroundStyle(Color.ink)
        .environment(\.colorScheme, .light)
    }

    private func pinField(_ label: String, text: Binding<String>) -> some View {
        LabeledField(label) {
            SecureField("••••", text: text)
                .keyboardType(.numberPad)
                .onChange(of: text.wrappedValue) { _, new in text.wrappedValue = String(new.filter(\.isNumber).prefix(4)) }
        }
    }

    private func signIn() {
        var hello: [String: Any] = ["name": name.trimmingCharacters(in: .whitespaces), "teamPin": pin]
        if newPin {
            hello["startCode"] = startCode
            hello["setPin"] = true
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                guard let refused = try await PracticeStore.signIn(hello) else { return done() }
                message = refused.error
                newPin = refused.newPin
            } catch {
                message = "Keine Verbindung. Versuch es später nochmals."
            }
            (pin, pinAgain) = ("", "")
        }
    }
}
