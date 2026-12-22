import SwiftUI

struct GameScreen: View {
    let session: Session
    let leave: () -> Void

    @State private var guess = ""
    @State private var confirmLeave = false

    var body: some View {
        let view = session.view
        VStack(spacing: 16) {
            header(view)
            if let view {
                content(view)
            } else {
                Spacer()
                ProgressView().tint(.white)
                Text("Verbinde …")
                Spacer()
            }
            if let error = session.error {
                Text(error)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color(hex: 0xffb8c1))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .background(mood(view).ignoresSafeArea())
        .animation(.easeOut(duration: 0.3), value: view?.phase)
        .onChange(of: view?.q) { guess = "" }
        .confirmationDialog("Spiel wirklich verlassen?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Verlassen", role: .destructive, action: leave)
        }
    }

    private func header(_ view: GameView?) -> some View {
        HStack(spacing: 8) {
            if let me = view?.me {
                Pill(text: session.isPractice ? "Üben" : me.name)
                Spacer()
                Pill(text: "\(formatted(me.score)) Punkte", sun: true)
            } else {
                Spacer()
            }
            Button {
                // Am Schluss gibt es nichts mehr zu verlieren, sonst lieber nachfragen.
                if view == nil || view?.phase == .end { leave() } else { confirmLeave = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(.subheadline, weight: .heavy))
                    .padding(9)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Spiel verlassen")
        }
    }

    /// Bei der Auflösung färbt sich der ganze Bildschirm.
    private func mood(_ view: GameView?) -> Color {
        guard let view, view.phase == .reveal, let hit = hit(view) else { return .navy }
        return hit ? .good : .bad
    }

    /// `nil`: keine Antwort oder eine Schätzung im Mittelfeld.
    private func hit(_ view: GameView) -> Bool? {
        guard let me = view.me, let question = view.question, let answer = me.answer else { return nil }
        if question.type == "choice" { return answer == question.correct }
        let points = me.points ?? 0
        return points >= 900 ? true : points == 0 ? false : nil
    }

    @ViewBuilder
    private func content(_ view: GameView) -> some View {
        switch view.phase {
        case .lobby:
            Spacer()
            title("Du bist dabei!")
            Text(view.me?.name ?? "").font(.system(.title, design: .rounded, weight: .heavy))
            Text("Gleich geht es los. Schau auf den grossen Bildschirm.").foregroundStyle(Color.soft)
            Spacer()
            Spacer()
        case .question:
            if let question = view.question {
                // Die Uhr läuft auf dem Gerät weiter; der Server schickt nur Start und Dauer.
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    VStack(spacing: 16) {
                        if context.date < session.opensAt {
                            waiting(view, question, seconds: session.opensAt.timeIntervalSince(context.date))
                        } else if view.me?.answer != nil {
                            Spacer()
                            title("Antwort gesendet")
                            Text(session.isPractice ? "Einen Moment …" : "Warte auf die Auflösung …").foregroundStyle(Color.soft)
                            Spacer()
                            Spacer()
                        } else {
                            open(question, left: session.deadline.timeIntervalSince(context.date))
                        }
                    }
                }
            }
        case .reveal:
            reveal(view)
        case .end:
            Spacer()
            title(session.isPractice ? "Geschafft!" : (view.me?.rank ?? 9) <= 3 ? "Platz \(view.me?.rank ?? 0): Gratulation!" : "Fertig!")
            if !session.isPractice {
                Text("Platz \(view.me?.rank ?? 0) von \(view.players.count)").font(.system(.title, design: .rounded, weight: .heavy))
            }
            Text("\(formatted(view.me?.score ?? 0)) Punkte").font(.system(.title2, design: .rounded, weight: .bold))
            Spacer()
            Button("Fertig", action: leave).buttonStyle(ChunkyButton())
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(.largeTitle, design: .rounded, weight: .heavy))
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func waiting(_ view: GameView, _ question: GameView.Question, seconds: TimeInterval) -> some View {
        Text("Frage \(view.q + 1) von \(view.total)").foregroundStyle(Color.soft)
        Text(question.text).font(.system(.title2, design: .rounded, weight: .heavy))
        Text("\(max(1, Int(seconds.rounded(.up))))")
            .font(.system(size: 130, weight: .heavy, design: .rounded).monospacedDigit())
            .foregroundStyle(Color.sun)
            .contentTransition(.numericText())
        Spacer()
    }

    @ViewBuilder
    private func open(_ question: GameView.Question, left: TimeInterval) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: min(1, max(0, left / Double(question.seconds))))
                .tint(Color.sun)
                .scaleEffect(y: 2.5)
            Text("\(max(0, Int(left.rounded(.up))))")
                .font(.system(.headline, design: .rounded, weight: .heavy).monospacedDigit())
                .foregroundStyle(Color.navy)
                .frame(minWidth: 44, minHeight: 44)
                .background(Color.sun, in: Circle())
                .accessibilityLabel("Noch \(max(0, Int(left.rounded(.up)))) Sekunden")
        }
        Text(question.text).font(.system(.title3, design: .rounded, weight: .heavy))
        if let image = question.image {
            AsyncImage(url: URL(string: image, relativeTo: Server.base)) { loaded in
                loaded.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
            } placeholder: {
                Color.clear
            }
            .frame(maxHeight: 180)
        }
        if let options = question.options {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button {
                    session.answer(Double(index))
                } label: {
                    HStack(spacing: 12) {
                        Text(Tile.letters[index % 4])
                            .foregroundStyle(Tile.edges[index % 4])
                            .frame(width: 38, height: 38)
                            .background(.white, in: RoundedRectangle(cornerRadius: 10))
                        Text(option).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(ChunkyButton(face: Tile.faces[index % 4], edge: Tile.edges[index % 4], text: .white, tall: true))
                .accessibilityLabel("\(Tile.letters[index % 4]): \(option)")
            }
        } else {
            let value = Double(guess.replacingOccurrences(of: ",", with: "."))
            TextField(question.unit.flatMap { $0.isEmpty ? nil : "Schätzung in \($0)" } ?? "Deine Schätzung", text: $guess)
                .keyboardType(.decimalPad)
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .multilineTextAlignment(.center)
                .padding(12)
                .foregroundStyle(Color.navy)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
                .environment(\.colorScheme, .light)
            Button("Senden") {
                if let value { session.answer(value) }
            }
            .buttonStyle(ChunkyButton())
            .disabled(value == nil)
            .opacity(value == nil ? 0.5 : 1)
            Spacer()
        }
    }

    @ViewBuilder
    private func reveal(_ view: GameView) -> some View {
        if let me = view.me, let question = view.question {
            let hit = hit(view)
            let correct = question.correct ?? 0
            Spacer()
            if let hit {
                Image(systemName: hit ? "checkmark" : "xmark")
                    .font(.system(size: 44, weight: .heavy))
                    .foregroundStyle(Color.navy)
                    .frame(width: 96, height: 96)
                    .background(.white, in: Circle())
                    .accessibilityHidden(true)
            }
            if me.answer == nil {
                title("Keine Antwort")
            } else if question.type == "choice" {
                title(hit == true ? "Richtig!" : "Leider falsch")
            } else {
                title("Richtig: \(formatted(correct)) \(question.unit ?? "")")
                Text("Du hast \(formatted(me.answer ?? 0)) geschätzt.")
            }
            // Wer falsch lag oder nichts gesagt hat, sieht die richtige Antwort.
            if question.type == "choice", hit != true, let options = question.options, options.indices.contains(Int(correct)) {
                Text("Richtig wäre: \(options[Int(correct)])").font(.system(.title3, design: .rounded, weight: .bold))
            }
            Text("+\(formatted(me.points ?? 0)) Punkte").font(.system(.title, design: .rounded, weight: .heavy))
            if me.streak >= 2 {
                Pill(text: "\(me.streak) Treffer in Folge: Bonus!", sun: true)
            }
            if !session.isPractice {
                Text("Platz \(me.rank) von \(view.players.count)")
                if let moved = me.moved, moved != 0 {
                    let places = abs(moved) == 1 ? "1 Platz" : "\(abs(moved)) Plätze"
                    Text(moved > 0 ? "▲ \(places) gutgemacht" : "▼ \(places) verloren").fontWeight(.heavy)
                }
            }
            Spacer()
            Spacer()
            if session.isPractice {
                Button(view.q + 1 < view.total ? "Weiter" : "Ergebnis zeigen") { session.next() }
                    .buttonStyle(ChunkyButton())
            }
        }
    }
}
