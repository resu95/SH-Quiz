import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Bereich der Leitung: Anmeldung, dann Quizze, Team und Ergebnisse. Eine Runde leiten bleibt im Web (grosser Bildschirm).
struct AdminScreen: View {
    @Environment(\.dismiss) private var dismiss
    private let admin = Admin.shared

    var body: some View {
        NavigationStack {
            Group {
                if admin.isSignedIn { AdminHome() } else { AdminLogin() }
            }
            .background(Color.ink.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schliessen") { dismiss() }
                }
            }
        }
        .font(.clav(.body))
        .tint(Color.brass)
    }
}

private typealias Work = @MainActor () async throws -> Void

extension Binding {
    /// Für Dialoge, die an einem optionalen Wert hängen.
    func isSet<T>() -> Binding<Bool> where Value == T? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

private struct AdminLogin: View {
    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    private let admin = Admin.shared

    private var ready: Bool { !user.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !busy }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Brand()
                VStack(alignment: .leading, spacing: 14) {
                    Text("Leitung")
                        .font(.clav(.title2, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    LabeledField("Benutzer") {
                        TextField("Benutzer", text: $user)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    LabeledField("Passwort") {
                        SecureField("Passwort", text: $password)
                            .textContentType(.password)
                            .submitLabel(.go)
                            .onSubmit(signIn)
                    }
                    Button("Anmelden", action: signIn)
                        .buttonStyle(ClavButton())
                        .disabled(!ready)
                        .opacity(ready ? 1 : 0.5)
                    if let error = admin.loginError {
                        Text(error)
                            .font(.clav(.subheadline, weight: .bold))
                            .foregroundStyle(Color.bad)
                    }
                }
                .padding(18)
                .background(Color.kalk, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(Color.ink)
                .environment(\.colorScheme, .light)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func signIn() {
        guard ready else { return }
        busy = true
        Task {
            await admin.signIn(user: user, password: password)
            busy = false
        }
    }
}

private struct AdminHome: View {
    enum Tab: String, CaseIterable {
        case quiz = "Quizze", team = "Team", results = "Ergebnisse"
    }

    @State private var tab = Tab.quiz
    @State private var quizzes: [QuizInfo] = []
    @State private var team: [Member] = []
    @State private var results: [ResultInfo] = []
    @State private var error: String?
    private let admin = Admin.shared

    var body: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            switch tab {
            case .quiz: QuizTab(quizzes: quizzes, team: team, run: run, reload: reload)
            case .team: TeamTab(team: team, run: run, reload: reload)
            case .results: ResultsTab(results: results, reload: reload)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Leitung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Abmelden") { admin.signOut() }
            }
        }
        .task { run(reload) }
        .alert("Das hat nicht geklappt", isPresented: $error.isSet()) {
            Button("OK") {}
        } message: {
            Text(error ?? "")
        }
    }

    /// Fehler aus Aktionen landen in einer Meldung; nach einer Abmeldung zeigt die Anmeldeseite den Grund.
    private func run(_ work: @escaping Work) {
        Task {
            do { try await work() } catch {
                if admin.isSignedIn { self.error = error.localizedDescription }
            }
        }
    }

    private func reload() async throws {
        async let quizzes: [QuizInfo] = admin.get("quizzes")
        async let team: [Member] = admin.get("team")
        async let results: [ResultInfo] = admin.get("results")
        (self.quizzes, self.team, self.results) = try await (quizzes, team, results)
    }
}

// MARK: - Quizze

private struct Draft: Identifiable {
    let id: String
    var quiz: EditQuiz
    var isNew: Bool

    /// Der Server nimmt nur klein geschriebene UUIDs als Quiz-ID an.
    static func new(_ quiz: EditQuiz = EditQuiz()) -> Draft {
        Draft(id: UUID().uuidString.lowercased(), quiz: quiz, isNew: true)
    }
}

private struct QuizTab: View {
    let quizzes: [QuizInfo]
    let team: [Member]
    let run: (@escaping Work) -> Void
    let reload: Work

    @State private var draft: Draft?
    @State private var exam: QuizInfo?
    @State private var deleting: QuizInfo?
    @State private var importing = false
    private let admin = Admin.shared

    var body: some View {
        List {
            Section {
                Button("Neues Quiz", systemImage: "plus") { draft = .new() }
                Button("Importieren", systemImage: "square.and.arrow.down") { importing = true }
            }
            Section {
                if quizzes.isEmpty {
                    Text("Noch kein Quiz. Leg mit «Neues Quiz» das erste an.").foregroundStyle(.secondary)
                }
                ForEach(quizzes) { quiz in
                    HStack {
                        Button {
                            open(quiz)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(quiz.title).fontWeight(.semibold)
                                Text((quiz.count == 1 ? "1 Frage" : "\(quiz.count) Fragen") + (quiz.practice == true ? " · Üben" : ""))
                                    .font(.clav(.footnote))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .accessibilityHint("Bearbeiten")
                        Menu {
                            Button("LZK freischalten", systemImage: "person.badge.key") { exam = quiz }
                            Button("Bearbeiten", systemImage: "pencil") { open(quiz) }
                            Button("Duplizieren", systemImage: "plus.square.on.square") { open(quiz, copy: true) }
                            Button("Löschen", systemImage: "trash", role: .destructive) { deleting = quiz }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Mehr zu \(quiz.title)")
                    }
                    // Zwei Knöpfe in einer Zeile: sonst löst die ganze Zeile beide aus.
                    .buttonStyle(.borderless)
                }
            }
        }
        .sheet(item: $draft) { draft in
            QuizEditor(draft: draft) { run(reload) }
        }
        .sheet(item: $exam) { quiz in
            ExamSheet(quiz: quiz, team: team)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { picked in
            run {
                let file = try picked.get()
                let scoped = file.startAccessingSecurityScopedResource()
                defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                draft = .new(try JSONDecoder().decode(EditQuiz.self, from: Data(contentsOf: file)))
            }
        }
        .confirmationDialog("«\(deleting?.title ?? "")» wirklich löschen?", isPresented: $deleting.isSet(), titleVisibility: .visible, presenting: deleting) { quiz in
            Button("Löschen", role: .destructive) {
                run {
                    try await admin.send("quizzes/\(quiz.id)", method: "DELETE")
                    try await reload()
                }
            }
        }
    }

    private func open(_ info: QuizInfo, copy: Bool = false) {
        run {
            var quiz: EditQuiz = try await admin.get("quizzes/\(info.id)")
            if copy {
                quiz.title = String("\(quiz.title) (Kopie)".prefix(100))
                draft = .new(quiz)
            } else {
                draft = Draft(id: info.id, quiz: quiz, isNew: false)
            }
        }
    }
}

/// LZK: Einzelprüfung für eine Person. Sie meldet sich mit dem Code, ihrem Namen und ihrer PIN an.
private struct ExamSheet: View {
    let quiz: QuizInfo
    let team: [Member]

    @Environment(\.dismiss) private var dismiss
    @State private var name: String?
    @State private var code: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let name, let code {
                    Section {
                        Text(code)
                            .font(.system(size: 48, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .textSelection(.enabled)
                            .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
                    } footer: {
                        Text("\(name) gibt diesen Code auf \(Server.base.host() ?? "der Website") oder in der App ein und meldet sich mit Namen und PIN an. Der Code gilt 6 Stunden. Das Resultat steht danach im Reiter «Ergebnisse».")
                    }
                } else {
                    Section {
                        if team.isEmpty {
                            Text("Zuerst im Reiter «Team» Mitglieder erfassen.").foregroundStyle(.secondary)
                        }
                        ForEach(team) { member in
                            Button(member.name) { issue(member.name) }
                        }
                    } header: {
                        Text("Für wen?")
                    } footer: {
                        Text("«\(quiz.title)» als Einzelprüfung. Die Person hat einen Versuch, den Code kann nur sie brauchen.")
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle(name.map { "LZK für \($0)" } ?? "LZK freischalten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(code == nil ? "Abbrechen" : "Fertig") { dismiss() }
                }
            }
        }
        .font(.clav(.body))
        .tint(Color.brass)
    }

    private func issue(_ member: String) {
        struct Game: Decodable { let pin: String }
        Task {
            do {
                let body = try JSONSerialization.data(withJSONObject: ["quizId": quiz.id, "exam": member])
                let game = try JSONDecoder().decode(Game.self, from: await Admin.shared.send("games", method: "POST", body: body))
                (name, code, error) = (member, game.pin, nil)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Editor

private struct QuizEditor: View {
    let id: String
    let isNew: Bool
    let saved: () -> Void
    private let original: EditQuiz

    @Environment(\.dismiss) private var dismiss
    // Einmaliger Startwert: der Editor arbeitet auf seiner eigenen Kopie, bis gespeichert wird.
    @State private var quiz: EditQuiz
    @State private var error: String?
    @State private var busy = false
    @State private var confirmDiscard = false

    init(draft: Draft, saved: @escaping () -> Void) {
        id = draft.id
        isNew = draft.isNew
        original = draft.quiz
        self.saved = saved
        _quiz = State(initialValue: draft.quiz)
    }

    private var dirty: Bool { isNew || quiz != original }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Titel", text: $quiz.title).accessibilityLabel("Titel")
                    Toggle("Zum Üben in der App freigeben", isOn: $quiz.practice)
                    LabeledContent("Bestanden ab (%)") {
                        NumberField(title: "keine", value: Binding(get: { quiz.pass.map(Double.init) }, set: { quiz.pass = $0.map { Int($0) } }), whole: true)
                    }
                } footer: {
                    Text("Ein freigegebenes Quiz lädt die App samt Lösungen. Ohne Prozentzahl gibt es keine Bewertung.")
                }
                Section {
                    ForEach($quiz.questions) { $question in
                        NavigationLink {
                            QuestionEditor(question: $question)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(question.text.isEmpty ? "Neue Frage" : question.text).lineLimit(2)
                                Text("\(question.kindLabel) · \(question.seconds) Sekunden")
                                    .font(.clav(.footnote))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Duplizieren", systemImage: "plus.square.on.square") {
                                guard let index = quiz.questions.firstIndex(where: { $0.id == question.id }) else { return }
                                var copy = question
                                copy.id = UUID()
                                quiz.questions.insert(copy, at: index + 1)
                            }
                        }
                        // Ein Quiz braucht mindestens eine Frage.
                        .deleteDisabled(quiz.questions.count == 1)
                    }
                    .onMove { quiz.questions.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { quiz.questions.remove(atOffsets: $0) }
                    Button("Frage hinzufügen", systemImage: "plus") { quiz.questions.append(EditQuestion()) }
                } header: {
                    HStack {
                        Text(quiz.questions.count == 1 ? "1 Frage" : "\(quiz.questions.count) Fragen")
                        Spacer()
                        EditButton()
                    }
                }
            }
            .navigationTitle(isNew ? "Neues Quiz" : "Quiz bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { if dirty { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save).disabled(busy)
                }
            }
            .confirmationDialog("Ungespeicherte Änderungen verwerfen?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Verwerfen", role: .destructive) { dismiss() }
            }
            .alert("Nicht gespeichert", isPresented: $error.isSet()) {
                Button("OK") {}
            } message: {
                Text(error ?? "")
            }
        }
        .font(.clav(.body))
        .tint(Color.brass)
        .interactiveDismissDisabled(dirty)
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Admin.shared.send("quizzes/\(id)", method: "PUT", body: JSONEncoder().encode(quiz))
                saved()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Zahlenfeld, das bei jedem Tastendruck schreibt. Ein Feld mit `format:` schreibt erst beim Verlassen,
/// und «Speichern» in der Titelleiste verlässt das Feld nicht.
private struct NumberField: View {
    let title: String
    @Binding var value: Double?
    var whole = false

    @State private var text = ""

    var body: some View {
        TextField(title, text: $text)
            .keyboardType(whole ? .numberPad : .numbersAndPunctuation)
            .multilineTextAlignment(.trailing)
            .onAppear { text = value.map { formatted($0).replacingOccurrences(of: "’", with: "") } ?? "" }
            .onChange(of: text) { _, new in
                value = Double(new.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
            }
    }
}

private struct QuestionEditor: View {
    @Binding var question: EditQuestion

    @State private var photo: PhotosPickerItem?
    @State private var uploading = false
    @State private var error: String?

    private var kind: Binding<String> {
        Binding {
            question.isEstimate ? "estimate" : question.isTrueFalse ? "tf" : "choice"
        } set: { new in
            question.type = new == "estimate" ? "estimate" : "choice"
            question.options = new == "estimate" ? [] : new == "tf" ? ["Wahr", "Falsch"] : ["", "", "", ""]
            (question.correct, question.unit, question.min, question.max) = (0, "", nil, nil)
        }
    }

    /// Bindung auf eine Antwort, die auch dann hält, wenn die Antwort gerade entfernt wurde.
    private func option(_ index: Int) -> Binding<String> {
        Binding {
            question.options.indices.contains(index) ? question.options[index] : ""
        } set: { new in
            if question.options.indices.contains(index) { question.options[index] = String(new.prefix(100)) }
        }
    }

    var body: some View {
        Form {
            Section("Frage") {
                TextField("Frage", text: $question.text, axis: .vertical).lineLimit(2...6).accessibilityLabel("Frage")
                Picker("Art", selection: kind) {
                    Text("Auswahl").tag("choice")
                    Text("Wahr / Falsch").tag("tf")
                    Text("Schätzen").tag("estimate")
                }
                Stepper("\(question.seconds) Sekunden", value: $question.seconds, in: 5...300, step: 5)
            }
            if question.isEstimate {
                Section("Antwort") {
                    LabeledContent("Richtiger Wert") {
                        NumberField(title: "0", value: Binding(get: { question.correct }, set: { question.correct = $0 ?? 0 }))
                    }
                    LabeledContent("Einheit") {
                        TextField("optional", text: $question.unit).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Schieber von") { NumberField(title: "optional", value: $question.min) }
                    LabeledContent("Schieber bis") { NumberField(title: "optional", value: $question.max) }
                }
            } else {
                Section {
                    // Die Antworten haben keine eigene Identität, nur ihren Platz A bis D.
                    ForEach(Array(question.options.indices), id: \.self) { index in
                        HStack {
                            Button {
                                question.correct = Double(index)
                            } label: {
                                Image(systemName: Int(question.correct) == index ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("Antwort \(Tile.letters[index]) ist richtig")
                            .accessibilityAddTraits(Int(question.correct) == index ? .isSelected : [])
                            TextField("Antwort \(Tile.letters[index])", text: option(index))
                                .accessibilityLabel("Antwort \(Tile.letters[index])")
                                .disabled(question.isTrueFalse)
                            if !question.isTrueFalse, question.options.count > 2 {
                                Button {
                                    question.options.remove(at: index)
                                    question.correct = min(question.correct, Double(question.options.count - 1))
                                } label: {
                                    Image(systemName: "minus.circle").frame(minWidth: 44, minHeight: 44)
                                }
                                .tint(.red)
                                .accessibilityLabel("Antwort \(Tile.letters[index]) entfernen")
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    if !question.isTrueFalse, question.options.count < 4 {
                        Button("Antwort hinzufügen", systemImage: "plus") { question.options.append("") }
                    }
                } header: {
                    Text("Antworten")
                } footer: {
                    Text("Tippe den Kreis der richtigen Antwort an.")
                }
            }
            Section("Bild") {
                if let image = question.image {
                    AsyncImage(url: URL(string: image, relativeTo: Server.base)) { loaded in
                        loaded.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView()
                    }
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .accessibilityLabel("Bild zur Frage")
                    Button("Bild entfernen", role: .destructive) { question.image = nil }
                }
                PhotosPicker(question.image == nil ? "Bild wählen" : "Anderes Bild wählen", selection: $photo, matching: .images)
                    .disabled(uploading)
                if uploading { ProgressView() }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Frage")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photo) { _, picked in
            guard let picked else { return }
            uploading = true
            Task {
                defer { uploading = false; photo = nil }
                do {
                    guard let data = try await picked.loadTransferable(type: Data.self), let jpeg = Self.shrink(data) else {
                        throw CoreError(errorDescription: "Bild nicht lesbar")
                    }
                    struct Uploaded: Decodable { let url: String }
                    let sent = try await Admin.shared.send("images", method: "POST", body: jpeg, contentType: "image/jpeg")
                    question.image = try JSONDecoder().decode(Uploaded.self, from: sent).url
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    /// Verkleinert wie im Web auf höchstens 1280 Pixel, damit Handyfotos nicht in voller Grösse an alle Gäste gehen.
    private static func shrink(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1280 / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true // JPEG kennt keine Transparenz
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: - Team

private struct TeamTab: View {
    let team: [Member]
    let run: (@escaping Work) -> Void
    let reload: Work

    @State private var newName = ""
    @State private var removing: Member?
    @State private var resetting: Member?
    private let admin = Admin.shared

    private var trimmed: String { newName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        List {
            Section {
                ForEach(team) { member in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.name).fontWeight(.semibold)
                            if member.pin {
                                Text("PIN gesetzt").font(.clav(.footnote)).foregroundStyle(.secondary)
                            } else {
                                Text("Startcode \(member.start ?? "")")
                                    .font(.system(.subheadline, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                        Spacer()
                        Menu {
                            if member.pin {
                                Button("PIN zurücksetzen", systemImage: "arrow.counterclockwise") { resetting = member }
                            }
                            Button("Entfernen", systemImage: "trash", role: .destructive) { removing = member }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Mehr zu \(member.name)")
                    }
                }
                HStack {
                    TextField("Name", text: $newName)
                        .accessibilityLabel("Name des Teammitglieds")
                        .onChange(of: newName) { _, new in newName = String(new.prefix(20)) }
                        .onSubmit(add)
                    Button("Hinzufügen", action: add).disabled(trimmed.isEmpty)
                }
            } footer: {
                Text("In einer Team-Runde melden sich Mitarbeitende mit ihrem Namen und einer PIN an. Die PIN wählen sie beim ersten Mal selbst, dafür brauchen sie einmalig den Startcode von hier.")
            }
        }
        .confirmationDialog("\(removing?.name ?? "") aus dem Team entfernen?", isPresented: $removing.isSet(), titleVisibility: .visible, presenting: removing) { member in
            Button("Entfernen", role: .destructive) { save(team.filter { $0.name != member.name }.map(\.name)) }
        }
        .confirmationDialog("PIN von \(resetting?.name ?? "") zurücksetzen?", isPresented: $resetting.isSet(), titleVisibility: .visible, presenting: resetting) { member in
            Button("Zurücksetzen", role: .destructive) {
                run {
                    try await admin.send("team/\(Admin.encode(member.name))", method: "DELETE")
                    try await reload()
                }
            }
        } message: { member in
            Text("\(member.name) braucht dann den neuen Startcode.")
        }
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        save(team.map(\.name) + [trimmed])
        newName = ""
    }

    private func save(_ names: [String]) {
        run {
            try await admin.send("team", method: "PUT", body: JSONSerialization.data(withJSONObject: names.map { ["name": $0] }))
            try await reload()
        }
    }
}

// MARK: - Ergebnisse

private struct ResultsTab: View {
    let results: [ResultInfo]
    let reload: Work

    var body: some View {
        List {
            if results.isEmpty {
                Text("Noch keine gespielten Runden.").foregroundStyle(.secondary)
            }
            ForEach(results) { result in
                NavigationLink {
                    ResultScreen(info: result, reload: reload)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(result.title).fontWeight(.semibold)
                            if result.exam == true { Pill(text: "LZK", sun: true) } else if result.team == true { Pill(text: "Team") }
                        }
                        Text(result.exam == true
                            ? "\(when(result.date)) · \(result.name ?? "") · \(verdict(done: result.done, pass: result.pass, hits: result.hits ?? 0, total: result.total ?? 0))"
                            : "\(when(result.date)) · \(result.players ?? 0) Spieler")
                            .font(.clav(.footnote))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct ResultScreen: View {
    let info: ResultInfo
    let reload: Work

    private struct Row: Identifiable {
        let id: Int
        let player: ResultDetail.Player
    }

    @Environment(\.dismiss) private var dismiss
    @State private var detail: ResultDetail?
    @State private var error: String?
    @State private var confirmDelete = false
    private var path: String { "results/\(Admin.encode(info.id))" }

    var body: some View {
        List {
            if let detail {
                let rows = detail.players.sorted { $0.score > $1.score }.enumerated().map { Row(id: $0.offset + 1, player: $0.element) }
                let count = rows.map(\.player.history.count).max() ?? 0
                Section {
                    if detail.exam == true, let one = rows.first?.player {
                        Text("\(one.name): \(verdict(done: detail.done, pass: detail.pass, hits: one.hits ?? 0, total: detail.questions?.count ?? count))")
                            .font(.clav(.title3, weight: .bold))
                        if let pass = detail.pass { Text("Nötig sind \(pass) % richtige Antworten.").foregroundStyle(.secondary) }
                    }
                    Text("\(when(detail.date)) · " + (detail.exam == true ? "LZK" : "\(rows.count) Spieler" + (detail.team == true ? " · Team-Runde" : "")))
                        .foregroundStyle(.secondary)
                }
                Section("Rangliste") {
                    ForEach(rows) { row in
                        HStack {
                            Text("\(row.id).").monospacedDigit().foregroundStyle(.secondary)
                            Text(row.player.name)
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text("\(formatted(row.player.score)) Punkte").monospacedDigit()
                                if let hits = row.player.hits {
                                    Text("\(hits) richtig").font(.clav(.footnote)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section("Pro Frage") {
                    ForEach(0..<count, id: \.self) { index in
                        let scored = rows.filter { $0.player.history.indices.contains(index) && $0.player.history[index] > 0 }.count
                        VStack(alignment: .leading, spacing: 6) {
                            Text(detail.questions?.indices.contains(index) == true ? detail.questions![index] : "Frage \(index + 1)")
                            ProgressView(value: rows.isEmpty ? 0 : Double(scored) / Double(rows.count))
                                .accessibilityHidden(true)
                            Text("\(scored) von \(rows.count) mit Punkten").font(.clav(.footnote)).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    Button("Runde löschen", role: .destructive) { confirmDelete = true }
                }
            } else if let error {
                Text(error).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.ink.ignoresSafeArea())
        .navigationTitle(info.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { detail = try await Admin.shared.get(path) } catch { self.error = error.localizedDescription }
        }
        .confirmationDialog("Diese Runde endgültig löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                Task {
                    do {
                        try await Admin.shared.send(path, method: "DELETE")
                        try await reload()
                        dismiss()
                    } catch {
                        detail = nil
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }
}
