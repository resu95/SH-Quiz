import { h, connect, bar, brand, countdown, kindLabel, num } from "./ui.js";
import qrcode from "./qrcode.mjs";

const root = document.getElementById("app");
const status = document.getElementById("status");
let conn;
let key;
let waitTimer;
let dirty = false; // ungespeicherte Änderungen im Editor
let tab = "quiz"; // offener Reiter der Übersicht
window.onbeforeunload = (e) => {
  if (dirty) e.preventDefault(); // nie einen Wert zurückgeben: jeder Rückgabewert löst die Rückfrage aus
};

async function api(path, opts = {}) {
  const r = await fetch("/api/" + path, {
    ...opts,
    headers: { Authorization: "Bearer " + sessionStorage.quizPw, ...opts.headers },
  });
  if (r.status === 401) {
    login("Benutzer oder Passwort stimmt nicht");
    throw new Error("401");
  }
  if (!r.ok) throw new Error(await r.text());
  return r.json();
}

// Fehler aus Knopf-Aktionen landen in der Statuszeile statt in der Konsole.
const act = (fn) => async (e) => {
  status.textContent = "";
  try {
    await fn(e);
  } catch (err) {
    if (err.message !== "401") status.textContent = err.message;
  }
};

const btn = (label, onclick, className = "quiet", props = {}) => h("button", { type: "button", className, onclick: act(onclick), ...props }, label);
const when = (iso) => new Date(iso).toLocaleString("de-CH", { dateStyle: "short", timeStyle: "short" });

function download(name, text, type) {
  const a = h("a", { href: URL.createObjectURL(new Blob([text], { type })), download: name });
  a.click();
  URL.revokeObjectURL(a.href);
}

// Unterseite der Verwaltung: eine weisse Karte auf der Bühne.
const page = (...kids) => root.replaceChildren(h("div", { className: "panel" }, kids));

// «Mehr»-Menü schliesst sich bei Klick daneben oder auf einen Eintrag.
document.addEventListener("click", (e) => {
  for (const d of document.querySelectorAll("details.menu[open]")) if (!d.contains(e.target) || e.target.closest(".menu > div")) d.open = false;
});

function login(error) {
  const user = h("input", { required: true, autocomplete: "username", autocapitalize: "none" });
  const pw = h("input", { type: "password", required: true, autocomplete: "current-password" });
  root.replaceChildren(
    brand(),
    h(
      "form",
      {
        onsubmit: act(async (e) => {
          e.preventDefault();
          sessionStorage.quizPw = `${encodeURIComponent(user.value.trim())}:${encodeURIComponent(pw.value)}`;
          await home();
        }),
      },
      h("h2", {}, "Leitung"),
      h("label", {}, "Benutzer", user),
      h("label", {}, "Passwort", pw),
      h("button", {}, "Anmelden"),
      error && h("p", { className: "error", role: "alert" }, error),
    ),
  );
  user.focus();
}

// ---- Übersicht ----

async function home() {
  conn?.close();
  conn = key = null;
  dirty = false;
  clearTimeout(waitTimer);
  sessionStorage.removeItem("quizHost");
  const [quizzes, team, results] = await Promise.all([api("quizzes"), api("team"), api("results")]);
  const saveTeam = async (next) => {
    await api("team", { method: "PUT", body: JSON.stringify(next) });
    await home();
  };
  const member = h("input", { maxLength: 20, required: true, ariaLabel: "Name des Teammitglieds", placeholder: "Name" });
  const file = h("input", {
    type: "file",
    accept: ".json,application/json",
    hidden: true,
    onchange: act(async () => editor(crypto.randomUUID(), normalise(JSON.parse(await file.files[0].text())), true)),
  });
  const tabBtn = (id, label) =>
    h("button", { ariaCurrent: tab === id ? "page" : "false", onclick: act(() => ((tab = id), home())) }, label);

  const sections = {
    quiz: () => [
      h("div", { className: "row" }, btn("Neues Quiz", () => editor(crypto.randomUUID(), { title: "", questions: [newQuestion()] }), ""), btn("Importieren", () => file.click()), file),
      quizzes.length
        ? h(
            "ul",
            { className: "cards" },
            quizzes.map((q) =>
              h(
                "li",
                { className: "card" },
                h("h3", {}, q.title),
                h("p", { className: "hint" }, q.count === 1 ? "1 Frage" : `${q.count} Fragen`, q.practice && h("span", { className: "tag" }, "Üben")),
                h(
                  "div",
                  { className: "row" },
                  btn("Spielen", () => play(q.id, false), ""),
                  btn("Team-Runde", () => play(q.id, true), "quiet", { disabled: !team.length, title: team.length ? "" : "Zuerst im Reiter «Team» Mitglieder erfassen" }),
                  h(
                    "details",
                    { className: "menu" },
                    h("summary", { ariaLabel: `Mehr zu ${q.title}` }, "Mehr"),
                    h(
                      "div",
                      {},
                      btn("LZK freischalten", () => exam(q, team), "quiet", { disabled: !team.length, title: team.length ? "" : "Zuerst im Reiter «Team» Mitglieder erfassen" }),
                      btn("Bearbeiten", async () => editor(q.id, await api("quizzes/" + q.id))),
                      btn("Duplizieren", async () => {
                        const copy = await api("quizzes/" + q.id);
                        editor(crypto.randomUUID(), { ...copy, title: `${copy.title} (Kopie)`.slice(0, 100) }, true);
                      }),
                      btn("Als Datei sichern", async () => download(`${q.title}.json`, JSON.stringify(await api("quizzes/" + q.id), null, 2), "application/json")),
                      btn(
                        "Löschen",
                        async () => {
                          if (!confirm(`«${q.title}» wirklich löschen?`)) return;
                          await api("quizzes/" + q.id, { method: "DELETE" });
                          await home();
                        },
                        "quiet danger",
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        : h("p", { className: "hint" }, "Noch kein Quiz. Leg mit «Neues Quiz» das erste an."),
    ],
    team: () => [
      h(
        "div",
        { className: "panel" },
        h("p", { className: "hint" }, "In einer Team-Runde melden sich Mitarbeitende mit ihrem Namen und einer PIN an. Die PIN wählen sie beim ersten Mal selbst, dafür brauchen sie einmalig den Startcode von hier. So gehören die Ergebnisse über alle Runden derselben Person."),
        h(
          "ul",
          { className: "list" },
          team.map((m) =>
            h(
              "li",
              {},
              h("span", {}, h("strong", {}, m.name), m.pin ? h("span", { className: "hint" }, " · PIN gesetzt") : [" · Startcode ", h("code", {}, m.start)]),
              m.pin &&
                btn(
                  "PIN zurücksetzen",
                  async () => {
                    if (!confirm(`PIN von ${m.name} zurücksetzen? ${m.name} braucht dann den neuen Startcode.`)) return;
                    await api("team/" + encodeURIComponent(m.name), { method: "DELETE" });
                    await home();
                  },
                  "quiet small",
                ),
              btn("Entfernen", () => confirm(`${m.name} aus dem Team entfernen?`) && saveTeam(team.filter((x) => x !== m)), "quiet small danger"),
            ),
          ),
        ),
        h(
          "form",
          {
            className: "row",
            onsubmit: act(async (e) => {
              e.preventDefault();
              await saveTeam([...team, { name: member.value }]);
            }),
          },
          member,
          h("button", {}, "Hinzufügen"),
        ),
        results.some((r) => r.team && !r.exam) && btn("Team-Auswertung", () => teamStats(results.filter((r) => r.team && !r.exam))),
      ),
    ],
    results: () => [
      h(
        "div",
        { className: "panel" },
        results.length
          ? h(
              "ul",
              { className: "list" },
              results.map((r) =>
                h(
                  "li",
                  {},
                  h(
                    "span",
                    {},
                    h("strong", {}, r.title),
                    r.exam ? h("span", { className: "tag" }, "LZK") : r.team && h("span", { className: "tag" }, "Team"),
                    h("br"),
                    h("span", { className: "hint" }, r.exam ? `${when(r.date)} · ${r.name} · ${verdict(r, r.hits, r.total)}` : `${when(r.date)} · ${r.players} Spieler`),
                  ),
                  btn("Ansehen", async () => result(r.id, await api("results/" + encodeURIComponent(r.id))), "quiet small"),
                ),
              ),
            )
          : h("p", { className: "hint" }, "Noch keine gespielten Runden."),
      ),
    ],
  };

  root.replaceChildren(
    h(
      "div",
      { className: "top" },
      brand(),
      h("nav", { className: "tabs", ariaLabel: "Bereiche" }, tabBtn("quiz", "Quizze"), tabBtn("team", "Team"), tabBtn("results", "Ergebnisse")),
    ),
    ...sections[tab]().filter(Boolean),
  );
}

// «Bestanden (34 von 39 richtig)»; ohne Grenze nur der Anteil. r ist ein Ergebnis oder sein Listeneintrag.
const verdict = (r, hits, total) =>
  (r.done === false ? "Abgebrochen" : r.pass ? (hits * 100 >= r.pass * total ? "Bestanden" : "Nicht bestanden") : "Ohne Bewertung") + ` (${hits} von ${total} richtig)`;

// LZK: Einzelprüfung für eine Person. Sie meldet sich mit dem Code, ihrem Namen und ihrer PIN an.
function exam(q, team) {
  page(
    h("h1", {}, "LZK freischalten"),
    h("p", { className: "hint" }, `«${q.title}» als Einzelprüfung. Die Person hat einen Versuch, den Code kann nur sie brauchen. Für wen?`),
    h(
      "div",
      { className: "row" },
      team.map((m) =>
        btn(m.name, async () => {
          const { pin } = await api("games", { method: "POST", body: JSON.stringify({ quizId: q.id, exam: m.name }) });
          page(
            h("h1", {}, `LZK für ${m.name}`),
            h("p", { className: "big" }, h("code", {}, pin)),
            h("p", { className: "hint" }, `${m.name} gibt diesen Code auf ${location.host} oder in der App ein und meldet sich mit Namen und PIN an. Der Code gilt 6 Stunden. Das Resultat steht danach im Reiter «Ergebnisse».`),
            btn("Zurück", home, ""),
          );
        }),
      ),
    ),
    btn("Abbrechen", home, "quiet"),
  );
}

// Zellen, die Excel als Formel lesen würde, werden entschärft: Namen sind fremde Eingaben.
const csvCell = (v) => `"${String(v).replace(/^[=+\-@\t]/, "'$&").replaceAll('"', '""')}"`;

function result(id, r) {
  const rows = [...r.players].sort((a, b) => b.score - a.score);
  const count = Math.max(0, ...rows.map((p) => p.history.length));
  const cols = Array.from({ length: count }, (_, i) => i);
  const csv = () =>
    "\uFEFF" +
    [["Platz", "Name", "Punkte", "Richtig", ...cols.map((i) => `F${i + 1}`)], ...rows.map((p, i) => [i + 1, p.name, p.score, p.hits ?? "", ...cols.map((c) => p.history[c] ?? 0)])]
      .map((row) => row.map(csvCell).join(";"))
      .join("\r\n");
  page(
    h("h1", {}, r.title),
    h("p", { className: "hint" }, `${when(r.date)} · ${r.exam ? "LZK" : `${rows.length} Spieler${r.team ? " · Team-Runde" : ""}`}`),
    r.exam && rows[0] && h("p", { className: "big" }, `${rows[0].name}: ${verdict(r, rows[0].hits, r.questions.length)}`),
    r.exam && r.pass && h("p", { className: "hint" }, `Nötig sind ${r.pass} % richtige Antworten.`),
    h(
      "div",
      { className: "scroll" },
      h(
        "table",
        {},
        h("thead", {}, h("tr", {}, h("th", {}, "Platz"), h("th", {}, "Name"), h("th", {}, "Punkte"), h("th", {}, "Richtig"), cols.map((i) => h("th", {}, `F${i + 1}`)))),
        h(
          "tbody",
          {},
          rows.map((p, i) => h("tr", {}, h("td", {}, i + 1), h("td", {}, p.name), h("td", {}, num(p.score)), h("td", {}, p.hits ?? ""), cols.map((c) => h("td", {}, num(p.history[c] ?? 0))))),
        ),
      ),
    ),
    h("h2", {}, "Pro Frage"),
    h(
      "ol",
      { className: "stats" },
      cols.map((i) => {
        const scored = rows.filter((p) => p.history[i] > 0).length;
        const share = rows.length ? scored / rows.length : 0;
        return h(
          "li",
          {},
          h("span", {}, r.questions?.[i] ?? `Frage ${i + 1}`),
          h("span", { className: "meter", role: "presentation" }, h("span", { style: `width:${100 * share}%` })),
          h("span", {}, `${scored} von ${rows.length} mit Punkten`),
        );
      }),
    ),
    h(
      "div",
      { className: "row" },
      btn("Zurück", home, ""),
      btn("CSV-Export", () => download(`${r.title} ${r.date.slice(0, 10)}.csv`, csv(), "text/csv")),
      btn(
        "Runde löschen",
        async () => {
          if (!confirm("Diese Runde endgültig löschen?")) return;
          await api("results/" + encodeURIComponent(id), { method: "DELETE" });
          await home();
        },
        "quiet danger",
      ),
    ),
  );
}

// shortcut: lädt jede Team-Runde einzeln; ab ein paar hundert Runden serverseitig zusammenfassen.
async function teamStats(list) {
  const rounds = await Promise.all(list.map((r) => api("results/" + encodeURIComponent(r.id))));
  const people = new Map();
  for (const r of rounds) {
    for (const p of r.players) {
      const s = people.get(p.name) ?? { name: p.name, rounds: 0, rank: 0, score: 0, wins: 0 };
      const rank = 1 + r.players.filter((x) => x.score > p.score).length;
      people.set(p.name, { ...s, rounds: s.rounds + 1, rank: s.rank + rank, score: s.score + p.score, wins: s.wins + (rank === 1) });
    }
  }
  const rows = [...people.values()].sort((a, b) => a.rank / a.rounds - b.rank / b.rounds);
  page(
    h("h1", {}, "Team-Auswertung"),
    h("p", { className: "hint" }, `Team-Runden: ${rounds.length}`),
    h(
      "div",
      { className: "scroll" },
      h(
        "table",
        {},
        h("thead", {}, h("tr", {}, ["Name", "Runden", "Siege", "Ø Rang", "Ø Punkte"].map((t) => h("th", {}, t)))),
        h(
          "tbody",
          {},
          rows.map((s) =>
            h("tr", {}, [s.name, s.rounds, s.wins, (s.rank / s.rounds).toFixed(1), num(Math.round(s.score / s.rounds))].map((t) => h("td", {}, t))),
          ),
        ),
      ),
    ),
    btn("Zurück", home, ""),
  );
}

// ---- Editor ----

const newQuestion = () => ({ type: "choice", text: "", seconds: 20, options: ["", "", "", ""], correct: 0 });
const isTrueFalse = (q) => q.type === "choice" && q.options.join() === "Wahr,Falsch";

// Macht aus einer importierten Datei etwas, das der Editor sicher zeichnen kann. Geprüft wird beim Speichern.
function normalise(quiz) {
  if (!Array.isArray(quiz?.questions)) throw new Error("Das ist keine Quiz-Datei");
  return {
    title: String(quiz.title ?? ""),
    practice: !!quiz.practice,
    pass: Number(quiz.pass) || undefined,
    questions: quiz.questions.map((q) =>
      q?.type === "estimate"
        ? { text: "", seconds: 20, unit: "", ...q, correct: Number(q.correct) || 0 }
        : { ...newQuestion(), ...q, type: "choice", options: Array.isArray(q?.options) ? q.options.map(String).slice(0, 4) : ["", ""] },
    ),
  };
}

async function upload(file) {
  // Verkleinert im Browser, damit Handyfotos nicht in voller Grösse an alle Gäste gehen.
  const bmp = await createImageBitmap(file);
  const s = Math.min(1, 1280 / Math.max(bmp.width, bmp.height));
  const c = new OffscreenCanvas(Math.round(bmp.width * s), Math.round(bmp.height * s));
  const g = c.getContext("2d");
  g.fillStyle = "#fff"; // JPEG kennt keine Transparenz
  g.fillRect(0, 0, c.width, c.height);
  g.drawImage(bmp, 0, 0, c.width, c.height);
  const body = await c.convertToBlob({ type: "image/jpeg", quality: 0.85 });
  return (await api("images", { method: "POST", body, headers: { "Content-Type": "image/jpeg" } })).url;
}

function editor(id, quiz, changed = false) {
  dirty = changed;
  const qs = quiz.questions;
  // Strukturänderung: merken und neu zeichnen. Texteingaben schreiben direkt ins Quiz-Objekt.
  const change = (fn) => () => {
    fn();
    dirty = true;
    draw();
  };
  const draw = () =>
    root.replaceChildren(
      h(
        "form",
        {
          className: "editor",
          oninput: () => (dirty = true),
          onsubmit: act(async (e) => {
            e.preventDefault();
            await api("quizzes/" + id, { method: "PUT", body: JSON.stringify(quiz) });
            await home();
          }),
        },
        h("h1", {}, "Quiz bearbeiten"),
        h("label", {}, "Titel", h("input", { value: quiz.title, required: true, maxLength: 100, oninput: (e) => (quiz.title = e.target.value) })),
        h(
          "label",
          { className: "check" },
          h("input", { type: "checkbox", checked: !!quiz.practice, onchange: (e) => (quiz.practice = e.target.checked) }),
          "Zum Üben in der App freigeben (die App lädt dann auch die Lösungen)",
        ),
        h(
          "label",
          {},
          "Bestanden ab … % richtig (leer: keine Bewertung)",
          h("input", { type: "number", min: 1, max: 100, value: quiz.pass ?? "", oninput: (e) => (quiz.pass = e.target.valueAsNumber || undefined) }),
        ),
        qs.map(questionFields),
        btn("Frage hinzufügen", change(() => qs.push(newQuestion()))),
        h(
          "div",
          { className: "row sticky" },
          h("button", {}, "Speichern"),
          btn("Abbrechen", () => (!dirty || confirm("Ungespeicherte Änderungen verwerfen?")) && home()),
          h("span", { className: "hint" }, `${qs.length} Fragen`),
        ),
      ),
    );

  const questionFields = (q, i) => {
    const kind = h(
      "select",
      {
        onchange: change(() => {
          const t = kind.value;
          delete q.options, delete q.correct, delete q.unit, delete q.min, delete q.max;
          q.type = t === "estimate" ? "estimate" : "choice";
          if (t === "estimate") Object.assign(q, { correct: 0, unit: "" });
          else Object.assign(q, { options: t === "tf" ? ["Wahr", "Falsch"] : ["", "", "", ""], correct: 0 });
        }),
      },
      h("option", { value: "choice" }, "Auswahl"),
      h("option", { value: "tf" }, "Wahr / Falsch"),
      h("option", { value: "estimate" }, "Schätzen"),
    );
    kind.value = isTrueFalse(q) ? "tf" : q.type;

    const answers =
      q.type === "estimate"
        ? h(
            "div",
            { className: "row" },
            h("label", {}, "Richtiger Wert", h("input", { type: "number", step: "any", required: true, value: q.correct, oninput: (e) => (q.correct = e.target.valueAsNumber) })),
            h("label", {}, "Einheit (optional)", h("input", { value: q.unit ?? "", maxLength: 20, oninput: (e) => (q.unit = e.target.value) })),
            // Leeres Feld heisst «kein Schieber»: das Feld muss dann ganz aus der Frage verschwinden.
            ...[["min", "Schieber von (optional)"], ["max", "Schieber bis (optional)"]].map(([k, label]) =>
              h("label", {}, label, h("input", { type: "number", step: "any", value: q[k] ?? "", oninput: (e) => (e.target.value === "" ? delete q[k] : (q[k] = e.target.valueAsNumber)) })),
            ),
          )
        : h(
            "fieldset",
            {},
            h("legend", {}, "Antworten (richtige markieren)"),
            q.options.map((o, j) =>
              h(
                "div",
                { className: "row" },
                h("input", { type: "radio", name: "correct" + i, checked: q.correct === j, ariaLabel: `Antwort ${"ABCD"[j]} ist richtig`, onchange: () => (q.correct = j) }),
                h("input", { value: o, required: true, maxLength: 100, readOnly: isTrueFalse(q), ariaLabel: `Antwort ${"ABCD"[j]}`, oninput: (e) => (q.options[j] = e.target.value) }),
                !isTrueFalse(q) &&
                  q.options.length > 2 &&
                  btn(
                    "✕",
                    change(() => {
                      q.options.splice(j, 1);
                      q.correct = Math.min(q.correct, q.options.length - 1);
                    }),
                    "quiet",
                    { ariaLabel: `Antwort ${"ABCD"[j]} entfernen` },
                  ),
              ),
            ),
            !isTrueFalse(q) && q.options.length < 4 && btn("Antwort hinzufügen", change(() => q.options.push(""))),
          );

    return h(
      "fieldset",
      { className: "question" },
      h("legend", {}, `Frage ${i + 1}`),
      h("label", {}, "Frage", h("textarea", { value: q.text, required: true, maxLength: 300, rows: 2, oninput: (e) => (q.text = e.target.value) })),
      h(
        "div",
        { className: "row" },
        h("label", {}, "Art", kind),
        h("label", {}, "Sekunden", h("input", { type: "number", min: 5, max: 300, required: true, value: q.seconds, oninput: (e) => (q.seconds = e.target.valueAsNumber) })),
        h(
          "label",
          {},
          "Bild (optional)",
          h("input", {
            type: "file",
            accept: "image/*",
            onchange: act(async (e) => {
              q.image = await upload(e.target.files[0]);
              change(() => {})();
            }),
          }),
        ),
      ),
      q.image && h("div", { className: "row" }, h("img", { src: q.image, alt: "Bild zur Frage" }), btn("Bild entfernen", change(() => delete q.image))),
      answers,
      h(
        "div",
        { className: "row tools" },
        btn("↑", change(() => qs.splice(i - 1, 2, q, qs[i - 1])), "quiet", { disabled: i === 0, ariaLabel: "Frage nach oben" }),
        btn("↓", change(() => qs.splice(i, 2, qs[i + 1], q)), "quiet", { disabled: i === qs.length - 1, ariaLabel: "Frage nach unten" }),
        btn("Duplizieren", change(() => qs.splice(i + 1, 0, structuredClone(q)))),
        btn("Löschen", change(() => qs.splice(i, 1)), "quiet danger", { disabled: qs.length === 1 }),
      ),
    );
  };
  draw();
}

// ---- Spiel leiten ----

async function play(quizId, team) {
  const game = await api("games", { method: "POST", body: JSON.stringify({ quizId, team }) });
  sessionStorage.quizHost = JSON.stringify(game);
  host(game);
}

function host({ pin, hostToken }) {
  key = null;
  root.replaceChildren(h("p", {}, "Verbinde …"));
  conn = connect(
    pin,
    { host: hostToken },
    (v) => show(v, pin),
    async (error, fatal) => {
      if (fatal) await act(home)();
      status.textContent = error;
    },
  );
}

function qr(text) {
  const code = qrcode(0, "M");
  code.addData(text);
  code.make();
  const n = code.getModuleCount();
  const c = h("canvas", { width: n + 8, height: n + 8, className: "qr", role: "img", ariaLabel: "QR-Code zum Mitspielen" });
  const g = c.getContext("2d");
  g.fillStyle = "#fff";
  g.fillRect(0, 0, c.width, c.height);
  g.fillStyle = "#000";
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (code.isDark(y, x)) g.fillRect(x + 4, y + 4, 1, 1);
  return c;
}

const answered = (v) => `${v.answered} von ${v.players.length} Antworten`;
const ranking = (players, from = 0) =>
  h("ol", { className: "ranking", style: `counter-reset: rank ${from}` }, players.map((p) => h("li", {}, h("span", {}, p.name), h("span", {}, num(p.score)))));

function show(v, pin) {
  const waiting = v.wait_ms > 0;
  const k = v.phase + v.q + waiting + (v.phase === "lobby" ? v.players.map((p) => p.name).join() : "");
  if (k === key) {
    // gleiche Szene: nur den Zähler nachführen, damit Bild und Zeitbalken nicht neu starten
    const el = document.getElementById("answered");
    if (el) el.textContent = answered(v);
    return;
  }
  key = k;
  clearTimeout(waitTimer);
  if (waiting) waitTimer = setTimeout(() => show({ ...v, wait_ms: 0 }, pin), v.wait_ms);
  const q = v.question;
  const reveal = v.phase === "reveal";
  const go = (type, label, disabled = false) => h("button", { id: "go", className: "big", disabled, onclick: () => conn.send({ type }) }, label);
  const cancel = btn("Spiel abbrechen", () => confirm("Spiel für alle abbrechen? Es wird kein Ergebnis gespeichert.") && conn.send({ type: "end" }), "quiet small");
  let body;
  if (v.phase === "lobby") {
    body = [
      h("h1", {}, v.title),
      h(
        "div",
        { className: "join card" },
        qr(`${location.origin}/?pin=${pin}`),
        h("div", {}, h("p", {}, "Scannen oder auf"), h("p", {}, h("strong", {}, location.host)), h("p", {}, "diesen Code eingeben:"), h("p", { className: "pin" }, pin)),
      ),
      h(
        "ul",
        { className: "names" },
        v.players.map((p) =>
          h("li", {}, h("button", { title: "Aus dem Spiel entfernen", onclick: () => confirm(`${p.name} entfernen?`) && conn.send({ type: "kick", name: p.name }) }, p.name)),
        ),
      ),
      h("p", { className: "hint" }, v.players.length ? `${v.players.length} dabei. Name antippen, um jemanden zu entfernen.` : "Warte auf Mitspielende …"),
      h("div", { className: "actions" }, go("start", "Quiz starten", !v.players.length), cancel),
    ];
  } else if (v.phase === "end") {
    body = [
      h("h1", {}, "Rangliste"),
      h(
        "div",
        { className: "podium" },
        v.players.slice(0, 3).map((p, i) => h("div", { className: `p${i + 1}` }, h("strong", {}, p.name), h("span", {}, num(p.score)), h("b", {}, i + 1))),
      ),
      v.players.length > 3 && h("div", { className: "card narrow" }, ranking(v.players.slice(3), 3)),
      h("div", { className: "actions" }, h("button", { id: "go", className: "big", onclick: act(home) }, "Beenden")),
    ];
  } else {
    body = [
      h(
        "div",
        { className: "meta" },
        h("span", { className: "pill" }, `Frage ${v.q + 1} von ${v.total}`),
        waiting && h("span", { className: "pill sun" }, kindLabel(q)),
        !reveal && !waiting && h("span", { className: "pill", id: "answered" }, answered(v)),
      ),
      !reveal && !waiting && bar(v),
      h("div", { className: "qcard card" }, h("h1", {}, q.text), q.image && h("img", { src: q.image, alt: "" })),
      waiting
        ? countdown(v.wait_ms, "count huge")
        : q.type === "choice"
          ? h(
              "div",
              { className: "options" },
              q.options.map((o, i) =>
                h(
                  "div",
                  { className: `opt o${i}` + (reveal && i !== q.correct ? " wrong" : "") },
                  h("b", {}, "ABCD"[i]),
                  o,
                  reveal && h("span", {}, (i === q.correct ? "✓ " : "") + q.counts[i]),
                ),
              ),
            )
          : h("p", { className: "big" }, reveal ? `Richtig: ${num(q.correct)} ${q.unit}` : `Schätzfrage${q.unit ? ` (${q.unit})` : ""}${q.min != null ? `: zwischen ${num(q.min)} und ${num(q.max)}` : ""}`),
      reveal && h("div", { className: "card narrow" }, h("h2", {}, "Spitze"), ranking(v.players.slice(0, 5))),
      h("div", { className: "actions" }, !waiting && go("next", !reveal ? "Auflösen" : v.q + 1 < v.total ? "Nächste Frage" : "Rangliste zeigen"), cancel),
    ];
  }
  root.replaceChildren(...body.flat().filter(Boolean));
  document.getElementById("go")?.focus(); // Leertaste oder Presenter schaltet weiter
}

const game = JSON.parse(sessionStorage.quizHost ?? "null");
if (!sessionStorage.quizPw) login();
else if (game) host(game);
else act(home)();
