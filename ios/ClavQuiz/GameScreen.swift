import SwiftUI

struct GameScreen: View {
    let session: Session
    let leave: () -> Void

    /// Szene, deren Vorlauf abgelaufen ist; so bleibt eine neue Frage zu, bis ihr eigener Countdown durch ist.
    @State private var openedScene: String?
    @State private var confirmLeave = false

    var body: some View {
        let view = session.view
        let scene = view.map { "\($0.phase.rawValue)-\($0.q)" }
        VStack(spacing: 16) {
            header(view)
            if let view {
                content(view, isOpen: openedScene == scene)
            } else {
                Spacer()
                ProgressView().tint(Color.kalk)
                Text("Verbinde …")
                Spacer()
            }
            if let error = session.error {
                Text(error)
                    .font(.clav(.subheadline, weight: .bold))
                    .foregroundStyle(Color(hex: 0xffb8c1))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.kalk)
        .multilineTextAlignment(.center)
        .background(mood(view).ignoresSafeArea())
        .animation(.easeOut(duration: 0.3), value: view?.phase)
        .animation(.easeOut(duration: 0.25), value: openedScene)
        .task(id: scene) {
            let wait = session.opensAt.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if !Task.isCancelled { openedScene = scene }
        }
        // Auflösung spürbar machen: Treffer, Fehler oder neutral.
        .sensoryFeedback(trigger: view?.phase) { _, phase in
            guard phase == .reveal, let view = session.view else { return nil }
            switch hit(view) {
            case true?: return .success
            case false?: return .error
            case nil: return .impact
            }
        }
        .confirmationDialog("Spiel wirklich verlassen?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Verlassen", role: .destructive, action: leave)
        } message: {
            if session.view?.solo == true {
                Text("Die LZK gilt als abgebrochen, wenn du nicht innert 5 Minuten zurückkommst.")
            }
        }
    }

    private func header(_ view: GameView?) -> some View {
        HStack(spacing: 8) {
            if let me = view?.me {
                Pill(text: session.isPractice ? "Üben" : me.name)
                Spacer()
                // In der LZK bleibt der Punktestand bis zum Schluss verborgen: er würde verraten, ob eine Antwort richtig war.
                if view?.solo != true || view?.phase == .end {
                    Pill(text: "\(formatted(me.score)) Punkte", sun: true)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: me.score)
                }
            } else {
                Spacer()
            }
            Button {
                // Am Schluss gibt es nichts mehr zu verlieren, sonst lieber nachfragen.
                if view == nil || view?.phase == .end { leave() } else { confirmLeave = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.clav(.subheadline, weight: .bold))
                    .frame(minWidth: 44, minHeight: 44)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Spiel verlassen")
        }
    }

    /// Bei der Auflösung und beim Urteil am Schluss färbt sich der ganze Bildschirm.
    private func mood(_ view: GameView?) -> Color {
        if view?.phase == .end, let passed = view?.me?.passed { return passed ? .good : .bad }
        guard let view, view.phase == .reveal, let hit = hit(view) else { return .ink }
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
    private func content(_ view: GameView, isOpen: Bool) -> some View {
        switch view.phase {
        case .lobby:
            Spacer()
            title(view.solo == true ? view.title : "Du bist dabei!")
            Text(view.me?.name ?? "").font(.clav(.title, weight: .bold))
            Text(view.solo == true ? "\(view.total) Fragen, ein Versuch, ohne Pause. Jede Frage hat eine Zeitgrenze, das Ergebnis siehst du am Schluss. Starte, wenn du bereit bist." : "Gleich geht es los. Schau auf den grossen Bildschirm.")
                .foregroundStyle(Color.soft)
            Spacer()
            Spacer()
            if view.solo == true {
                Button("Starten") { session.start() }.buttonStyle(ClavButton())
            }
        case .question:
            if let question = view.question {
                if !isOpen {
                    Lead(question: question, number: view.q + 1, total: view.total, opensAt: session.opensAt)
                } else if let answer = view.me?.answer {
                    Spacer()
                    title("Antwort gesendet")
                    Text(question.answerText(answer)).font(.clav(.title2, weight: .bold))
                    Text(session.isPractice ? "Einen Moment …" : "Warte auf die Auflösung …").foregroundStyle(Color.soft)
                    Spacer()
                    Spacer()
                } else {
                    // Eigene Ansicht pro Frage: ihr Eingabezustand beginnt mit jeder Frage neu.
                    OpenQuestion(question: question, deadline: session.deadline, answer: session.answer)
                        .id(view.q)
                }
            }
        case .reveal:
            reveal(view)
        case .end:
            Spacer()
            if let me = view.me, let passed = me.passed, let pass = view.pass {
                let hits = me.hits ?? 0
                title(passed ? "Bestanden" : "Nicht bestanden")
                Image(systemName: passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 64))
                    .accessibilityHidden(true)
                Text("\(hits) von \(view.total) richtig (\(hits * 100 / max(view.total, 1)) %)").font(.clav(.title2, weight: .bold))
                Text("Nötig sind \(pass) %")
            } else {
                title(session.selfPaced ? "Geschafft!" : (view.me?.rank ?? 9) <= 3 ? "Platz \(view.me?.rank ?? 0): Gratulation!" : "Fertig!")
            }
            if !session.selfPaced {
                Text("Platz \(view.me?.rank ?? 0) von \(view.players.count)").font(.clav(.title, weight: .bold))
            }
            Text("\(formatted(view.me?.score ?? 0)) Punkte").font(.clav(.title2, weight: .bold))
            Spacer()
            Button("Fertig", action: leave).buttonStyle(ClavButton())
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.clav(.largeTitle, weight: .bold))
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func reveal(_ view: GameView) -> some View {
        if let me = view.me, let question = view.question {
            let hit = hit(view)
            let correct = question.correct ?? 0
            Spacer()
            if let hit {
                Image(systemName: hit ? "checkmark" : "xmark")
                    .font(.clav(size: 44, weight: .bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 96, height: 96)
                    .background(Color.kalk, in: Circle())
                    .accessibilityHidden(true)
            }
            if me.answer == nil {
                title("Keine Antwort")
            } else if question.type == "choice" {
                title(hit == true ? "Richtig!" : "Leider falsch")
            } else {
                title("Richtig: \(question.answerText(correct))")
                Text("Du hast \(formatted(me.answer ?? 0)) geschätzt.")
            }
            // Wer falsch lag oder nichts gesagt hat, sieht die richtige Antwort.
            if hit != true, question.type == "choice" || me.answer == nil {
                Text("Richtig wäre: \(question.answerText(correct))").font(.clav(.title3, weight: .bold))
            }
            Text("+\(formatted(me.points ?? 0)) Punkte").font(.clav(.title, weight: .bold))
            if me.streak >= 2 {
                Pill(text: "\(me.streak) Treffer in Folge: Bonus!", sun: true)
            }
            if !session.selfPaced {
                Text("Platz \(me.rank) von \(view.players.count)")
                if let moved = me.moved, moved != 0 {
                    let places = abs(moved) == 1 ? "1 Platz" : "\(abs(moved)) Plätze"
                    Label(moved > 0 ? "\(places) gutgemacht" : "\(places) verloren", systemImage: moved > 0 ? "arrow.up" : "arrow.down")
                        .fontWeight(.heavy)
                }
            }
            Spacer()
            Spacer()
            if session.selfPaced {
                Button(view.q + 1 < view.total ? "Weiter" : "Ergebnis zeigen") { session.next() }
                    .buttonStyle(ClavButton())
            }
        }
    }
}

/// Vorlauf: sagt an, welche Art Frage kommt, und zählt herunter.
private struct Lead: View {
    let question: GameView.Question
    let number: Int
    let total: Int
    let opensAt: Date

    var body: some View {
        Text("Frage \(number) von \(total)").foregroundStyle(Color.soft)
        Label(question.kindLabel, systemImage: question.kindSymbol)
            .font(.clav(.headline, weight: .bold))
            .padding(.vertical, 8)
            .padding(.horizontal, 16)
            .foregroundStyle(Color.ink)
            .background(Color.brass, in: RoundedRectangle(cornerRadius: 8))
        Text(question.text)
            .font(.clav(.title2, weight: .bold))
            .minimumScaleFactor(0.7)
        // Nur die Zahl hängt an der Uhr, der Rest des Bildschirms wird nicht mitgezeichnet.
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            let seconds = max(1, Int(opensAt.timeIntervalSince(context.date).rounded(.up)))
            Text("\(seconds)")
                .font(.clav(size: 130, weight: .bold).monospacedDigit())
                .foregroundStyle(Color.brass)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: seconds)
                .accessibilityLabel("Start in \(seconds) Sekunden")
        }
        Spacer()
    }
}

/// Zeitbalken mit Restsekunden. Die Uhr läuft auf dem Gerät; der Server schickt nur Start und Dauer.
private struct TimerBar: View {
    let deadline: Date
    let seconds: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            let left = max(0, deadline.timeIntervalSince(context.date))
            let whole = Int(left.rounded(.up))
            HStack(spacing: 12) {
                ProgressView(value: min(1, left / Double(seconds)))
                    .tint(left <= 5 ? Color(hex: 0xd9705a) : Color.brass)
                    .scaleEffect(y: 2.5)
                    .animation(.linear(duration: 0.2), value: left)
                    .accessibilityHidden(true)
                Text("\(whole)")
                    .font(.clav(.headline, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.ink)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.brass, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Noch \(whole) Sekunden")
            }
        }
    }
}

private struct OpenQuestion: View {
    let question: GameView.Question
    let deadline: Date
    let answer: (Double) -> Void

    @ScaledMetric(relativeTo: .title3) private var badge = 38.0
    @State private var guess = ""
    @State private var slider = 0.0
    @State private var sent = false
    @FocusState private var typing: Bool

    private struct Option: Identifiable {
        let id: Int
        let text: String
    }

    var body: some View {
        TimerBar(deadline: deadline, seconds: question.seconds)
        Text(question.text)
            .font(.clav(.title3, weight: .bold))
            .minimumScaleFactor(0.7)
        if let image = question.image {
            AsyncImage(url: URL(string: image, relativeTo: Server.base)) { loaded in
                loaded.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
            } placeholder: {
                Color.clear
            }
            .frame(maxHeight: 180)
            .accessibilityHidden(true)
        }
        Group {
            if let options = question.options {
                choices(options.enumerated().map { Option(id: $0.offset, text: $0.element) })
            } else if let range = question.range {
                sliderInput(range)
            } else {
                numberInput
            }
        }
        // Antwort abgeschickt: ein kurzer Impuls bestätigt den Tipp, bevor der Server antwortet.
        .sensoryFeedback(.impact, trigger: sent)
    }

    private func send(_ value: Double) {
        sent = true
        answer(value)
    }

    /// Passen die Antworten nicht auf den Bildschirm (grosse Schrift, lange Texte), wird gescrollt statt abgeschnitten.
    private func choices(_ options: [Option]) -> some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 16) { tiles(options, tall: true) }
            ScrollView { VStack(spacing: 16) { tiles(options, tall: false) } }
        }
    }

    private func tiles(_ options: [Option], tall: Bool) -> some View {
        ForEach(options) { option in
            let slot = option.id % 4
            Button {
                send(Double(option.id))
            } label: {
                HStack(spacing: 12) {
                    Text(Tile.letters[slot])
                        .foregroundStyle(Color.ink)
                        // Gedeckelt: bei sehr grosser Schrift bleibt die Breite beim Antworttext.
                        .frame(width: min(badge, 56), height: min(badge, 56))
                        .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 6))
                    Text(option.text).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(ClavButton(face: Tile.faces[slot], text: Tile.texts[slot], tall: tall))
            .accessibilityLabel("\(Tile.letters[slot]): \(option.text)")
        }
    }

    @ViewBuilder
    private func sliderInput(_ range: ClosedRange<Double>) -> some View {
        let step = question.step
        Spacer()
        Text(question.answerText(slider))
            .font(.clav(size: 56, weight: .bold).monospacedDigit())
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .contentTransition(.numericText(value: slider))
            .animation(.snappy(duration: 0.15), value: slider)
            .accessibilityHidden(true)
        HStack(spacing: 14) {
            nudge("minus", by: -step, in: range)
            VStack(spacing: 2) {
                Slider(value: $slider, in: range, step: step)
                    .tint(Color.brass)
                    // Eigenes Element: sonst liest VoiceOver den Anteil (0,5) statt der Schätzung vor.
                    .accessibilityElement()
                    .accessibilityLabel("Deine Schätzung")
                    .accessibilityValue(question.answerText(slider))
                    .accessibilityAdjustableAction { direction in
                        let delta = direction == .increment ? step : -step
                        slider = min(range.upperBound, max(range.lowerBound, slider + delta))
                    }
                HStack {
                    Text(formatted(range.lowerBound))
                    Spacer()
                    Text(formatted(range.upperBound))
                }
                .font(.clav(.footnote, weight: .bold))
                .foregroundStyle(Color.soft)
                .accessibilityHidden(true)
            }
            nudge("plus", by: step, in: range)
        }
        // Jeder Rastschritt tickt, wie bei einem Drehrad.
        .sensoryFeedback(.selection, trigger: slider)
        .onAppear { slider = ((range.lowerBound + range.upperBound) / 2 / step).rounded() * step }
        Spacer()
        Button("Senden") { send(slider) }
            .buttonStyle(ClavButton())
    }

    /// Feinjustierung: der Schieber allein trifft auf dem Handy selten genau.
    private func nudge(_ symbol: String, by delta: Double, in range: ClosedRange<Double>) -> some View {
        Button {
            slider = min(range.upperBound, max(range.lowerBound, slider + delta))
        } label: {
            Image(systemName: symbol)
                .font(.clav(.headline, weight: .bold))
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.14), in: Circle())
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(delta < 0 ? "Weniger" : "Mehr")
    }

    @ViewBuilder
    private var numberInput: some View {
        let value = Double(guess.replacingOccurrences(of: ",", with: "."))
        TextField(question.unit.flatMap { $0.isEmpty ? nil : "Schätzung in \($0)" } ?? "Deine Schätzung", text: $guess)
            .keyboardType(.decimalPad)
            .focused($typing)
            .font(.clav(.largeTitle, weight: .bold))
            .multilineTextAlignment(.center)
            .padding(12)
            .foregroundStyle(Color.ink)
            .background(Color.kalk, in: RoundedRectangle(cornerRadius: 10))
            .environment(\.colorScheme, .light)
            .onAppear { typing = true }
        Button("Senden") {
            if let value { send(value) }
        }
        .buttonStyle(ClavButton())
        .disabled(value == nil)
        .opacity(value == nil ? 0.5 : 1)
        Spacer()
    }
}
