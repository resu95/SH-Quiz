//! Spiellogik des Clav Quiz: reine Zustandsmaschine, JSON rein, JSON raus.
//! Der Server ist die einzige Instanz, die `apply` aufruft; Clients bekommen nur `view`.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

#[derive(Serialize, Deserialize, Clone)]
pub struct Quiz {
    pub title: String,
    pub questions: Vec<Question>,
    /// Von der Leitung freigegeben: die App darf das Quiz samt Lösungen zum Üben laden.
    #[serde(default)]
    pub practice: bool,
    /// Bestanden ab so vielen Prozent richtiger Antworten; ohne Angabe gibt es keine Bewertung.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pass: Option<u32>,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Question {
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<String>,
    pub seconds: u32,
    #[serde(flatten)]
    pub kind: Kind,
}

/// Wahr/Falsch ist eine Choice-Frage mit zwei Optionen.
#[derive(Serialize, Deserialize, Clone)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum Kind {
    Choice {
        options: Vec<String>,
        correct: usize,
    },
    Estimate {
        correct: f64,
        #[serde(default)]
        unit: String,
        /// Optionaler Bereich: sind beide gesetzt, schätzen die Spielenden mit einem Schieber.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        min: Option<f64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        max: Option<f64>,
    },
}

#[derive(Serialize, Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Lobby,
    Question,
    Reveal,
    End,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Player {
    pub id: String,
    pub name: String,
    pub score: u32,
    pub answer: Option<f64>,
    pub answered_at: u64,
    /// Punkte pro aufgelöster Frage; der letzte Eintrag gehört zur aktuellen Auflösung.
    pub history: Vec<u32>,
    /// Treffer in Folge; ab dem zweiten gibt es Bonus.
    #[serde(default)]
    pub streak: u32,
    /// Richtig beantwortete Fragen, für «Bestanden».
    #[serde(default)]
    pub hits: u32,
    /// Rang vor der letzten Auflösung, für «2 Plätze gutgemacht».
    #[serde(default)]
    pub prev_rank: usize,
}

/// Vorlauf vor jeder Frage: erst lesen, dann antworten.
pub const LEAD_MS: u64 = 3000;

#[derive(Serialize, Deserialize, Clone)]
pub struct Game {
    pub quiz: Quiz,
    pub phase: Phase,
    pub q: usize,
    pub started: u64,
    pub players: Vec<Player>,
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum Event {
    Join { id: String, name: String },
    Start,
    Answer { id: String, value: f64 },
    Next,
    Tick,
    Kick { name: String },
}

impl Quiz {
    pub fn validate(&self) -> Result<(), String> {
        let len = |s: &str| s.trim().chars().count();
        if !(1..=100).contains(&len(&self.title)) {
            return Err("Titel fehlt oder ist zu lang".into());
        }
        if !(1..=100).contains(&self.questions.len()) {
            return Err("Ein Quiz braucht 1 bis 100 Fragen".into());
        }
        if self.pass.is_some_and(|p| !(1..=100).contains(&p)) {
            return Err("Bestanden-Grenze muss 1 bis 100 Prozent sein".into());
        }
        for (i, q) in self.questions.iter().enumerate() {
            let n = i + 1;
            if !(1..=300).contains(&len(&q.text)) {
                return Err(format!("Frage {n}: Text fehlt oder ist zu lang"));
            }
            if !(5..=300).contains(&q.seconds) {
                return Err(format!("Frage {n}: Zeit muss 5 bis 300 Sekunden sein"));
            }
            if q.image.as_ref().is_some_and(|u| u.len() > 200) {
                return Err(format!("Frage {n}: Bildadresse zu lang"));
            }
            match &q.kind {
                Kind::Choice { options, correct } => {
                    if !(2..=4).contains(&options.len()) {
                        return Err(format!("Frage {n}: 2 bis 4 Antworten nötig"));
                    }
                    if options.iter().any(|o| !(1..=100).contains(&len(o))) {
                        return Err(format!("Frage {n}: Antwort fehlt oder ist zu lang"));
                    }
                    if *correct >= options.len() {
                        return Err(format!("Frage {n}: richtige Antwort fehlt"));
                    }
                }
                Kind::Estimate { correct, unit, min, max } => {
                    if !correct.is_finite() || unit.chars().count() > 20 {
                        return Err(format!("Frage {n}: Schätzwert ungültig"));
                    }
                    let range_ok = match (min, max) {
                        (None, None) => true,
                        // Der Vergleich ist bei NaN falsch, unendliche Grenzen fängt is_finite ab.
                        (Some(lo), Some(hi)) => lo.is_finite() && hi.is_finite() && lo < hi && lo <= correct && correct <= hi,
                        _ => false,
                    };
                    if !range_ok {
                        return Err(format!("Frage {n}: Schieber-Bereich ungültig (von < bis, richtiger Wert dazwischen)"));
                    }
                }
            }
        }
        Ok(())
    }
}

/// Choice: 500 fürs Richtigliegen plus bis zu 500 fürs Tempo. Schätzen: 1000 minus relativer Fehler, ohne Tempo.
pub fn points(kind: &Kind, value: f64, elapsed_ms: u64, limit_ms: u64) -> u32 {
    match kind {
        Kind::Choice { correct, .. } => {
            if value != *correct as f64 {
                return 0;
            }
            let left = 1.0 - (elapsed_ms as f64 / limit_ms.max(1) as f64).min(1.0);
            (500.0 + 500.0 * left).round() as u32
        }
        Kind::Estimate { correct, .. } => {
            let scale = if *correct == 0.0 { 1.0 } else { correct.abs() };
            (1000.0 * (1.0 - (value - correct).abs() / scale).max(0.0)).round() as u32
        }
    }
}

impl Game {
    pub fn new(quiz: Quiz) -> Result<Game, String> {
        quiz.validate()?;
        Ok(Game { quiz, phase: Phase::Lobby, q: 0, started: 0, players: vec![] })
    }

    fn limit_ms(&self) -> u64 {
        self.quiz.questions[self.q].seconds as u64 * 1000
    }

    /// Zeitpunkt, an dem der Server spätestens `Tick` schicken muss.
    pub fn deadline(&self) -> Option<u64> {
        (self.phase == Phase::Question).then(|| self.started + self.limit_ms())
    }

    /// Gleiche Punktzahl, gleicher Rang.
    fn rank(&self, score: u32) -> usize {
        1 + self.players.iter().filter(|p| p.score > score).count()
    }

    fn revealed(&self) -> usize {
        match self.phase {
            Phase::Lobby => 0,
            Phase::Question => self.q,
            Phase::Reveal | Phase::End => self.q + 1,
        }
    }

    fn ask(&mut self, now: u64) {
        self.phase = Phase::Question;
        self.started = now + LEAD_MS;
        for p in &mut self.players {
            p.answer = None;
        }
    }

    fn reveal(&mut self) {
        let (kind, limit, started) = (self.quiz.questions[self.q].kind.clone(), self.limit_ms(), self.started);
        let ranks: Vec<usize> = self.players.iter().map(|p| self.rank(p.score)).collect();
        for (p, rank) in self.players.iter_mut().zip(ranks) {
            let mut pts = p.answer.map_or(0, |v| points(&kind, v, p.answered_at.saturating_sub(started), limit));
            let hit = match kind {
                Kind::Choice { .. } => pts > 0,
                Kind::Estimate { .. } => pts >= 900,
            };
            p.streak = if hit { p.streak + 1 } else { 0 };
            p.hits += hit as u32;
            pts += 100 * p.streak.saturating_sub(1).min(5);
            p.prev_rank = rank;
            p.score += pts;
            p.history.push(pts);
        }
        self.phase = Phase::Reveal;
    }

    pub fn apply(&mut self, event: Event, now: u64) -> Result<(), String> {
        match event {
            Event::Join { id, name } => {
                if self.players.iter().any(|p| p.id == id) {
                    return Ok(()); // Wiederverbindung
                }
                let name = name.trim().to_string();
                if id.is_empty() || !(1..=20).contains(&name.chars().count()) {
                    return Err("Name muss 1 bis 20 Zeichen haben".into());
                }
                if self.players.len() >= 300 {
                    return Err("Das Spiel ist voll".into());
                }
                if self.players.iter().any(|p| p.name.to_lowercase() == name.to_lowercase()) {
                    return Err("Der Name ist schon vergeben".into());
                }
                // Wer später einsteigt, bekommt für verpasste Fragen 0 Punkte.
                let history = vec![0; self.revealed()];
                self.players.push(Player { id, name, score: 0, answer: None, answered_at: 0, history, streak: 0, hits: 0, prev_rank: 0 });
            }
            Event::Start => {
                if self.phase != Phase::Lobby {
                    return Err("Das Spiel läuft schon".into());
                }
                self.ask(now);
            }
            Event::Answer { id, value } => {
                if self.phase != Phase::Question {
                    return Err("Gerade ist keine Frage offen".into());
                }
                if now < self.started {
                    return Err("Die Frage ist noch nicht offen".into());
                }
                if now > self.started + self.limit_ms() {
                    return Err("Die Zeit ist abgelaufen".into());
                }
                let valid = match &self.quiz.questions[self.q].kind {
                    Kind::Choice { options, .. } => value >= 0.0 && value.fract() == 0.0 && value < options.len() as f64,
                    Kind::Estimate { .. } => value.is_finite(),
                };
                if !valid {
                    return Err("Ungültige Antwort".into());
                }
                let p = self.players.iter_mut().find(|p| p.id == id).ok_or("Unbekannter Spieler")?;
                if p.answer.is_some() {
                    return Err("Schon geantwortet".into());
                }
                p.answer = Some(value);
                p.answered_at = now;
                if self.players.iter().all(|p| p.answer.is_some()) {
                    self.reveal();
                }
            }
            Event::Next => match self.phase {
                Phase::Question => self.reveal(),
                Phase::Reveal if self.q + 1 < self.quiz.questions.len() => {
                    self.q += 1;
                    self.ask(now);
                }
                Phase::Reveal => self.phase = Phase::End,
                _ => return Err("Nichts weiterzuschalten".into()),
            },
            Event::Kick { name } => self.players.retain(|p| p.name != name),
            Event::Tick => {
                if self.deadline().is_some_and(|d| now >= d) {
                    self.reveal();
                }
            }
        }
        Ok(())
    }

    /// Was ein Client sehen darf. Enthält nie Spieler-IDs und vor der Auflösung nie die Lösung.
    pub fn view(&self, me: Option<&str>, now: u64) -> Value {
        let mut ranked: Vec<&Player> = self.players.iter().collect();
        ranked.sort_by(|a, b| b.score.cmp(&a.score));
        let mut v = json!({
            "title": self.quiz.title,
            "phase": self.phase,
            "q": self.q,
            "total": self.quiz.questions.len(),
            "players": ranked.iter().map(|p| json!({"name": p.name, "score": p.score})).collect::<Vec<_>>(),
        });
        if matches!(self.phase, Phase::Question | Phase::Reveal) {
            let q = &self.quiz.questions[self.q];
            let mut qv = json!({"text": q.text, "image": q.image, "seconds": q.seconds});
            match &q.kind {
                Kind::Choice { options, correct } => {
                    qv["type"] = json!("choice");
                    qv["options"] = json!(options);
                    if self.phase == Phase::Reveal {
                        qv["correct"] = json!(correct);
                        let counts: Vec<usize> = (0..options.len())
                            .map(|i| self.players.iter().filter(|p| p.answer == Some(i as f64)).count())
                            .collect();
                        qv["counts"] = json!(counts);
                    }
                }
                Kind::Estimate { correct, unit, min, max } => {
                    qv["type"] = json!("estimate");
                    qv["unit"] = json!(unit);
                    if let (Some(lo), Some(hi)) = (min, max) {
                        qv["min"] = json!(lo);
                        qv["max"] = json!(hi);
                    }
                    if self.phase == Phase::Reveal {
                        qv["correct"] = json!(correct);
                    }
                }
            }
            v["question"] = qv;
            v["answered"] = json!(self.players.iter().filter(|p| p.answer.is_some()).count());
            if let Some(d) = self.deadline() {
                // Restzeit statt Zeitstempel: Uhren der Handys gehen nicht gleich.
                v["left_ms"] = json!(d.saturating_sub(now.max(self.started)));
                v["wait_ms"] = json!(self.started.saturating_sub(now));
            }
        }
        if let Some(id) = me {
            if let Some(p) = self.players.iter().find(|p| p.id == id) {
                let (rank, reveal) = (self.rank(p.score), self.phase == Phase::Reveal);
                v["me"] = json!({
                    "name": p.name,
                    "score": p.score,
                    "rank": rank,
                    "answer": p.answer,
                    "streak": p.streak,
                    "hits": p.hits,
                    "points": if reveal { p.history.last().copied() } else { None },
                    // gewonnene Plätze; nach der ersten Frage gibt es noch keinen Vergleich
                    "moved": if reveal && self.q > 0 { Some(p.prev_rank as i64 - rank as i64) } else { None },
                });
                if let (Phase::End, Some(pass)) = (self.phase, self.quiz.pass) {
                    v["pass"] = json!(pass);
                    v["me"]["passed"] = json!(p.hits * 100 >= pass * self.quiz.questions.len() as u32);
                }
            }
        }
        v
    }
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
enum Call {
    New { quiz: Quiz },
    Apply { state: Game, event: Event, now: u64 },
    View { state: Game, me: Option<String>, now: u64 },
}

/// Einziger Einstieg für alle Plattformen. Antwort: `{"ok": …}` oder `{"err": "…"}`.
pub fn call(input: &str) -> String {
    let result: Result<Value, String> = (|| {
        Ok(match serde_json::from_str(input).map_err(|e| format!("Ungültige Anfrage: {e}"))? {
            Call::New { quiz } => {
                let game = Game::new(quiz)?;
                json!({"state": game, "deadline": game.deadline()})
            }
            Call::Apply { mut state, event, now } => {
                state.apply(event, now)?;
                json!({"deadline": state.deadline(), "state": state})
            }
            Call::View { state, me, now } => state.view(me.as_deref(), now),
        })
    })();
    match result {
        Ok(v) => json!({"ok": v}),
        Err(e) => json!({"err": e}),
    }
    .to_string()
}

// C-Schnittstelle für WASM und Swift. Antwortpuffer: 4 Byte Länge (LE), dann UTF-8.
// Der Aufrufer gibt jeden Puffer mit quiz_free(ptr, Grösse) zurück.

#[no_mangle]
pub extern "C" fn quiz_alloc(len: usize) -> *mut u8 {
    let mut v = Vec::<u8>::with_capacity(len);
    let p = v.as_mut_ptr();
    std::mem::forget(v);
    p
}

/// # Safety
/// `ptr` stammt aus `quiz_alloc(size)` oder `quiz_call` (dann `size` = 4 + Länge).
#[no_mangle]
pub unsafe extern "C" fn quiz_free(ptr: *mut u8, size: usize) {
    drop(Vec::from_raw_parts(ptr, 0, size));
}

/// # Safety
/// `ptr` zeigt auf `len` lesbare Bytes.
#[no_mangle]
pub unsafe extern "C" fn quiz_call(ptr: *const u8, len: usize) -> *mut u8 {
    let input = String::from_utf8_lossy(std::slice::from_raw_parts(ptr, len));
    let out = call(&input);
    let mut buf = Vec::with_capacity(4 + out.len());
    buf.extend_from_slice(&(out.len() as u32).to_le_bytes());
    buf.extend_from_slice(out.as_bytes());
    let p = buf.as_mut_ptr();
    std::mem::forget(buf); // Kapazität == Länge, quiz_free(ptr, 4 + len) passt
    p
}

#[cfg(test)]
mod tests {
    use super::*;

    fn quiz() -> Quiz {
        serde_json::from_value(json!({
            "title": "Test",
            "questions": [
                {"type": "choice", "text": "2+2?", "seconds": 10, "options": ["3", "4"], "correct": 1},
                {"type": "estimate", "text": "Flaschen im Keller?", "seconds": 20, "correct": 200.0, "unit": "Fl."}
            ]
        }))
        .unwrap()
    }

    fn join(g: &mut Game, id: &str, name: &str) -> Result<(), String> {
        g.apply(Event::Join { id: id.into(), name: name.into() }, 0)
    }

    fn answer(g: &mut Game, id: &str, value: f64, now: u64) -> Result<(), String> {
        g.apply(Event::Answer { id: id.into(), value }, now)
    }

    #[test]
    fn full_game() {
        let mut g = Game::new(quiz()).unwrap();
        join(&mut g, "a", "Anna").unwrap();
        join(&mut g, "b", "Ben").unwrap();
        assert!(join(&mut g, "c", " anna ").is_err(), "doppelter Name");
        join(&mut g, "a", "Egal").unwrap(); // Wiederverbindung ändert nichts
        assert_eq!(g.players.len(), 2);

        g.apply(Event::Start, 1000).unwrap();
        assert_eq!(g.deadline(), Some(14_000));
        assert!(answer(&mut g, "a", 1.0, 3999).is_err(), "im Vorlauf noch gesperrt");
        answer(&mut g, "a", 1.0, 4000).unwrap(); // sofort richtig
        assert!(answer(&mut g, "a", 0.0, 4500).is_err(), "nur eine Antwort");
        assert!(answer(&mut g, "b", 2.0, 4500).is_err(), "Option gibt es nicht");
        assert_eq!(g.phase, Phase::Question);
        answer(&mut g, "b", 1.0, 9000).unwrap(); // nach halber Zeit richtig
        assert_eq!(g.phase, Phase::Reveal, "alle haben geantwortet");
        assert_eq!((g.players[0].score, g.players[1].score), (1000, 750));

        g.apply(Event::Next, 20_000).unwrap();
        join(&mut g, "c", "Cleo").unwrap(); // Nachzügler
        answer(&mut g, "a", 150.0, 24_000).unwrap(); // 25 % daneben
        assert!(answer(&mut g, "b", 200.0, 43_001).is_err(), "zu spät");
        g.apply(Event::Tick, 42_999).unwrap();
        assert_eq!(g.phase, Phase::Question);
        g.apply(Event::Tick, 43_000).unwrap();
        assert_eq!(g.phase, Phase::Reveal);
        assert_eq!(g.players[0].history, [1000, 750]);
        assert_eq!(g.players[1].history, [750, 0]);
        assert_eq!(g.players[2].history, [0, 0]);

        g.apply(Event::Next, 50_000).unwrap();
        assert_eq!(g.phase, Phase::End);
        assert!(g.apply(Event::Next, 50_000).is_err());
    }

    #[test]
    fn pass_mark() {
        let q = json!({"type": "choice", "text": "?", "seconds": 10, "options": ["a", "b"], "correct": 0});
        let quiz = |pass: u32| serde_json::from_value::<Quiz>(json!({"title": "T", "pass": pass, "questions": [q, q, q]})).unwrap();
        assert!(Game::new(quiz(0)).is_err());
        assert!(Game::new(quiz(101)).is_err());
        // Zwei von drei richtig sind 66,7 %: reicht für 66, nicht für 67.
        for (pass, passed) in [(66, true), (67, false)] {
            let mut g = Game::new(quiz(pass)).unwrap();
            join(&mut g, "a", "Anna").unwrap();
            g.apply(Event::Start, 0).unwrap();
            let mut now = 0;
            for value in [0.0, 0.0, 1.0] {
                assert!(g.view(Some("a"), 0)["me"].get("passed").is_none(), "Urteil erst am Schluss");
                now += LEAD_MS; // jede Frage öffnet nach dem Vorlauf
                answer(&mut g, "a", value, now).unwrap();
                g.apply(Event::Next, now).unwrap();
            }
            let v = g.view(Some("a"), 0);
            assert_eq!((v["phase"].as_str(), v["me"]["hits"].as_u64(), v["pass"].as_u64()), (Some("end"), Some(2), Some(pass as u64)));
            assert_eq!(v["me"]["passed"], passed);
        }
    }

    #[test]
    fn streak_rank_and_kick() {
        let q = json!({"type": "choice", "text": "?", "seconds": 10, "options": ["a", "b"], "correct": 0});
        let quiz = serde_json::from_value(json!({"title": "T", "questions": [q, q, q]})).unwrap();
        let mut g = Game::new(quiz).unwrap();
        for (id, name) in [("a", "Anna"), ("b", "Ben"), ("c", "Cleo")] {
            join(&mut g, id, name).unwrap();
        }
        g.apply(Event::Kick { name: "Cleo".into() }, 0).unwrap();
        assert_eq!(g.players.len(), 2);

        // Runde 1: Ben trifft sofort, Anna liegt falsch.
        g.apply(Event::Start, 0).unwrap();
        answer(&mut g, "b", 0.0, 3000).unwrap();
        answer(&mut g, "a", 1.0, 3000).unwrap();
        assert_eq!(g.view(Some("a"), 0)["me"]["moved"], Value::Null, "erste Frage: kein Vergleich");
        // Runde 2 und 3: nur Anna trifft, erst am Ende der Zeit, dann sofort.
        g.apply(Event::Next, 10_000).unwrap();
        answer(&mut g, "a", 0.0, 23_000).unwrap();
        g.apply(Event::Next, 23_000).unwrap();
        assert_eq!(g.players[0].history, [0, 500], "erster Treffer ohne Bonus");
        assert_eq!(g.view(Some("b"), 0)["me"]["streak"], 0);
        g.apply(Event::Next, 30_000).unwrap();
        answer(&mut g, "a", 0.0, 33_000).unwrap();
        g.apply(Event::Next, 33_000).unwrap();
        assert_eq!(g.players[0].history, [0, 500, 1100], "zweiter Treffer in Folge: +100");
        let v = g.view(Some("a"), 0);
        assert_eq!((&v["me"]["rank"], &v["me"]["moved"]), (&json!(1), &json!(1)), "Anna überholt Ben");
        assert_eq!(g.view(Some("b"), 0)["me"]["moved"], -1);
    }

    #[test]
    fn scoring_edges() {
        let c = Kind::Choice { options: vec!["a".into(), "b".into()], correct: 0 };
        assert_eq!(points(&c, 0.0, 10_000, 10_000), 500);
        assert_eq!(points(&c, 1.0, 0, 10_000), 0);
        let e = |correct| Kind::Estimate { correct, unit: String::new(), min: None, max: None };
        assert_eq!(points(&e(200.0), 200.0, 0, 1), 1000);
        assert_eq!(points(&e(200.0), 900.0, 0, 1), 0);
        assert_eq!(points(&e(-10.0), -9.0, 0, 1), 900);
        assert_eq!(points(&e(0.0), 0.5, 0, 1), 500);
    }

    #[test]
    fn view_leaks_nothing() {
        let mut g = Game::new(quiz()).unwrap();
        join(&mut g, "geheim-a", "Anna").unwrap();
        join(&mut g, "geheim-b", "Ben").unwrap();
        g.apply(Event::Start, 0).unwrap();
        let v = g.view(None, 1000);
        assert_eq!((&v["wait_ms"], &v["left_ms"]), (&json!(2000), &json!(10_000)));
        answer(&mut g, "geheim-a", 1.0, 3000).unwrap();
        let v = g.view(Some("geheim-a"), 7000);
        let text = v.to_string();
        assert!(!text.contains("geheim"), "IDs bleiben auf dem Server");
        assert!(v["question"].get("correct").is_none(), "Lösung erst bei der Auflösung");
        assert!(v["question"].get("counts").is_none());
        assert_eq!((&v["wait_ms"], &v["left_ms"]), (&json!(0), &json!(6000)));
        assert_eq!(v["me"]["answer"], 1.0);
        assert!(g.view(Some("fremd"), 0).get("me").is_none());

        g.apply(Event::Next, 8000).unwrap();
        let v = g.view(Some("geheim-a"), 8000);
        assert_eq!(v["question"]["correct"], 1);
        assert_eq!(v["question"]["counts"], json!([0, 1]));
        assert_eq!(v["me"]["points"], 1000);
        assert_eq!(v["me"]["rank"], 1);
    }

    #[test]
    fn validation_and_call() {
        let mut q = quiz();
        q.questions[0].kind = Kind::Choice { options: vec!["x".into()], correct: 0 };
        assert!(q.validate().is_err());
        let mut q = quiz();
        q.questions[0].seconds = 0;
        assert!(q.validate().is_err());
        assert!(Game::new(Quiz { title: "x".into(), questions: vec![], practice: false, pass: None }).is_err());
        let range = |min, max| {
            let mut q = quiz();
            q.questions[1].kind = Kind::Estimate { correct: 200.0, unit: String::new(), min, max };
            q
        };
        assert!(range(Some(0.0), Some(500.0)).validate().is_ok());
        assert!(range(Some(0.0), None).validate().is_err());
        assert!(range(Some(300.0), Some(500.0)).validate().is_err());
        assert!(range(Some(500.0), Some(0.0)).validate().is_err());
        assert!(range(Some(0.0), Some(f64::INFINITY)).validate().is_err());
        let mut g = Game::new(range(Some(0.0), Some(500.0))).unwrap();
        g.q = 1;
        g.phase = Phase::Question;
        assert_eq!(g.view(None, 0)["question"]["max"], 500.0);
        assert!(g.view(None, 0)["question"].get("correct").is_none());

        assert!(call("kaputt").contains("\"err\""));
        let new: Value = serde_json::from_str(&call(&json!({"op": "new", "quiz": quiz()}).to_string())).unwrap();
        let req = json!({"op": "apply", "state": new["ok"]["state"], "event": {"type": "start"}, "now": 5});
        let out: Value = serde_json::from_str(&call(&req.to_string())).unwrap();
        assert_eq!(out["ok"]["deadline"], 13_005);
        assert_eq!(out["ok"]["state"]["phase"], "question");
    }
}
