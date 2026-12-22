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
    @State private var needsTeamCode = false
    @State private var message: String?

    var body: some View {
        ZStack {
            if let session {
                GameScreen(session: session, leave: { leave(nil) })
            } else {
                StartScreen(pin: $pin, needsTeamCode: $needsTeamCode, message: $message) { session = $0 }
            }
        }
        .font(.system(.body, design: .rounded))
        // Der Server hat das Spiel beendet oder den Beitritt abgelehnt: zurück zum Start, mit Begründung.
        .onChange(of: session?.closedReason) { _, reason in
            guard let reason else { return }
            needsTeamCode = session?.needsTeamCode ?? false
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
    @Binding var needsTeamCode: Bool
    @Binding var message: String?
    let start: (Session) -> Void

    @AppStorage("name") private var name = ""
    @AppStorage("teamCode") private var teamCode = ""
    @State private var quizzes = PracticeStore.saved()

    private var canJoin: Bool {
        pin.count == 6 && (needsTeamCode ? teamCode.count == 6 : !name.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Brand()
                joinCard
                practiceList
            }
            .padding(20)
        }
        .background(Color.navy.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .task {
            // Ohne Internet bleibt einfach die gespeicherte Liste stehen.
            try? await PracticeStore.refresh()
            quizzes = PracticeStore.saved()
        }
    }

    private var joinCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Spielcode") {
                TextField("000000", text: $pin)
                    .keyboardType(.numberPad)
                    .font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .onChange(of: pin) { _, new in
                        pin = String(new.filter(\.isNumber).prefix(6))
                        needsTeamCode = false
                    }
            }
            if needsTeamCode {
                field("Persönlicher Code") {
                    TextField("ABC234", text: $teamCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(size: 26, weight: .heavy, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .onChange(of: teamCode) { _, new in teamCode = String(new.uppercased().prefix(6)) }
                }
            } else {
                field("Dein Name") {
                    TextField("Name", text: $name)
                        .textContentType(.nickname)
                        .submitLabel(.go)
                        .onSubmit { if canJoin { join() } }
                        .onChange(of: name) { _, new in name = String(new.prefix(20)) }
                }
            }
            Button("Mitspielen", action: join)
                .buttonStyle(ChunkyButton())
            .disabled(!canJoin)
            .opacity(canJoin ? 1 : 0.5)
            if let message {
                Text(message)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.bad)
            }
        }
        .padding(18)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .foregroundStyle(Color.navy)
        .environment(\.colorScheme, .light)
    }

    private func join() {
        message = nil
        // Ein gemerkter Team-Code geht immer mit, wie im Web.
        start(OnlineSession(pin: pin, name: name.trimmingCharacters(in: .whitespaces), code: teamCode))
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(.subheadline, design: .rounded, weight: .bold))
            content()
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.quietEdge, lineWidth: 2))
                .accessibilityLabel(label)
        }
    }

    private var practiceList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Üben ohne Internet")
                .font(.system(.title2, design: .rounded, weight: .heavy))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            if quizzes.isEmpty {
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
                                .font(.system(.footnote, design: .rounded, weight: .semibold))
                                .foregroundStyle(Color.cardSoft)
                        }
                        Spacer()
                        Image(systemName: "play.fill")
                    }
                }
                .buttonStyle(ChunkyButton(face: .white, edge: .quietEdge))
            }
        }
    }
}
