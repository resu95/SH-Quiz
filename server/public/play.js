import { h, connect, bar, brand, countdown, kindLabel, num } from "./ui.js";

const root = document.getElementById("app");
const status = document.getElementById("status");
// Die ID ist das Geheimnis dieses Geräts: mit ihr kommt man nach einem Unterbruch zurück ins Spiel.
const id = (localStorage.quizId ??= crypto.randomUUID());
let conn;
let key;
let waitTimer;

// team: die Runde verlangt Name und PIN aus dem Team. newPin: erstes Anmelden mit Startcode, die PIN wird gewählt und bestätigt.
function form(error, team = false, pinValue, newPin = false) {
  conn?.close();
  conn = key = null;
  clearTimeout(waitTimer);
  sessionStorage.removeItem("quizGame");
  delete document.documentElement.dataset.mood;
  const pin = h("input", {
    className: "pinput",
    inputMode: "numeric",
    pattern: "\\d{6}",
    maxLength: 6,
    required: true,
    autocomplete: "off",
    value: pinValue ?? new URLSearchParams(location.search).get("pin") ?? "",
  });
  const who = h("input", { maxLength: 20, required: true, autocomplete: "nickname", value: localStorage.quizName ?? "" });
  // Die PIN wird nie auf dem Gerät gemerkt, nur für die Dauer des Spiels in diesem Tab.
  const secret = () => h("input", { className: "pinput", type: "password", inputMode: "numeric", pattern: "\\d{4}", maxLength: 4, required: true, autocomplete: "off" });
  const teamPin = team && secret();
  const again = newPin && secret();
  const start = newPin && h("input", { className: "pinput", maxLength: 6, required: true, autocomplete: "off", autocapitalize: "characters" });
  root.replaceChildren(
    brand(),
    h(
      "form",
      {
        onsubmit(e) {
          e.preventDefault();
          if (again && again.value !== teamPin.value) return form("Die beiden PINs sind nicht gleich.", true, pin.value, true);
          localStorage.quizName = who.value.trim();
          join(pin.value, who.value.trim(), teamPin?.value, start ? start.value.trim() : undefined);
        },
      },
      h("label", {}, "Spielcode", pin),
      h("label", {}, "Dein Name", who),
      start && h("label", {}, "Startcode der Leitung", start),
      teamPin && h("label", {}, newPin ? "Neue PIN (4 Ziffern)" : "Deine PIN", teamPin),
      again && h("label", {}, "PIN wiederholen", again),
      again && h("p", { className: "hint" }, "Nimm eine PIN, die du sonst nirgends brauchst."),
      h("button", {}, "Mitspielen"),
      error && h("p", { className: "error", role: "alert" }, error),
    ),
    h("a", { className: "admin", href: "/host" }, "Anmelden als Leitung"),
  );
  (!pin.value ? pin : start || (team && who.value ? teamPin : who)).focus();
}

// startCode: nur beim ersten Anmelden im Team; er wird nicht für später gemerkt.
function join(pin, name, teamPin, startCode) {
  sessionStorage.quizGame = JSON.stringify({ pin, name, teamPin });
  let joined = false;
  root.replaceChildren(h("p", {}, "Verbinde …"));
  conn = connect(
    pin,
    { id, name, teamPin, startCode, setPin: !!startCode },
    (view) => {
      joined = true;
      show(view);
    },
    (error, fatal, m) => (joined && !fatal ? (status.textContent = error) : form(error, m.team, m.team ? pin : undefined, m.newPin)),
  );
}

const places = (n) => (n === 1 ? "1 Platz" : `${n} Plätze`);

function show(v) {
  const { me, question: q } = v;
  if (!me) return form("Du bist nicht mehr im Spiel. Melde dich neu an.");
  const waiting = v.wait_ms > 0;
  const k = `${v.phase}:${v.q}:${me.answer}:${waiting}`;
  if (k === key) return; // sonst löscht jede Antwort der anderen das eigene Eingabefeld
  key = k;
  status.textContent = "";
  clearTimeout(waitTimer);
  if (waiting) waitTimer = setTimeout(() => show({ ...v, wait_ms: 0 }), v.wait_ms);
  const send = (value) => conn.send({ type: "answer", value });
  let mood = "";
  let body;
  if (v.phase === "lobby") {
    body = v.solo
      ? [
          h("h1", {}, v.title),
          h("p", { className: "big" }, me.name),
          h("p", { className: "hint" }, `${v.total} Fragen, ein Versuch. Jede Frage hat eine Zeitgrenze. Starte, wenn du bereit bist.`),
          h("button", { onclick: () => conn.send({ type: "start" }) }, "Starten"),
        ]
      : [h("h1", {}, "Du bist dabei!"), h("p", { className: "big" }, me.name), h("p", { className: "hint" }, "Gleich geht es los. Schau auf den grossen Bildschirm.")];
  } else if (waiting) {
    body = [h("p", { className: "hint" }, `Frage ${v.q + 1} von ${v.total}`), h("p", {}, h("span", { className: "pill sun" }, kindLabel(q))), h("h2", {}, q.text), countdown(v.wait_ms, "count huge")];
  } else if (v.phase === "question" && me.answer != null) {
    body = [h("h1", {}, "Antwort gesendet"), h("p", { className: "hint" }, "Warte auf die Auflösung …")];
  } else if (v.phase === "question") {
    // Mit Bereich ein Schieber, sonst freie Zahl. Ganzzahlige Bereiche rasten auf ganzen Zahlen ein.
    const slider = q.min != null;
    const whole = slider && Number.isInteger(q.min) && Number.isInteger(q.max) && q.max - q.min >= 20;
    const guess = slider
      ? h("input", { type: "range", min: q.min, max: q.max, step: whole ? 1 : (q.max - q.min) / 100, oninput: () => (shown.textContent = `${num(guess.valueAsNumber)} ${q.unit}`) })
      : h("input", { type: "number", step: "any", required: true, inputMode: "decimal" });
    if (slider) guess.value = (q.min + q.max) / 2; // sonst bleibt der Regler auf dem Browser-Standard 50 stehen
    const shown = h("output", { className: "guess" }, slider ? `${num(guess.valueAsNumber)} ${q.unit}` : "");
    body = [
      bar(v),
      h("h2", {}, q.text),
      q.image && h("img", { src: q.image, alt: "" }),
      q.type === "choice"
        ? h(
            "div",
            { className: "options" },
            q.options.map((o, i) => h("button", { className: `opt o${i}`, onclick: () => send(i) }, h("b", {}, "ABCD"[i]), o)),
          )
        : h(
            "form",
            {
              onsubmit(e) {
                e.preventDefault();
                send(guess.valueAsNumber);
              },
            },
            slider && shown,
            h("label", {}, q.unit ? `Deine Schätzung (${q.unit})` : "Deine Schätzung", guess),
            slider && h("p", { className: "ends" }, h("span", {}, num(q.min)), h("span", {}, num(q.max))),
            h("button", {}, "Senden"),
          ),
    ];
  } else if (v.phase === "reveal") {
    const exact = q.type === "choice" ? me.answer === q.correct : me.points >= 900;
    if (me.answer != null) mood = exact ? "ok" : me.points ? "" : "bad";
    const title =
      me.answer == null
        ? "Keine Antwort"
        : q.type === "estimate"
          ? `Richtig: ${num(q.correct)} ${q.unit}`
          : exact
            ? "Richtig!"
            : "Leider falsch";
    body = [
      mood && h("div", { className: "badge pop" }, mood === "ok" ? "✓" : "✗"),
      h("h1", { className: "pop" }, title),
      q.type === "estimate" && me.answer != null && h("p", {}, `Du hast ${num(me.answer)} geschätzt.`),
      h("p", { className: "big" }, `+${num(me.points)} Punkte`),
      me.streak >= 2 && h("p", { className: "tag" }, `${me.streak} Treffer in Folge: Bonus!`),
      !v.solo && h("p", {}, `Platz ${me.rank} von ${v.players.length}`),
      v.solo && h("button", { onclick: () => conn.send({ type: "next" }) }, v.q + 1 < v.total ? "Weiter" : "Ergebnis zeigen"),
      me.moved > 0 && h("p", { className: "up" }, `▲ ${places(me.moved)} gutgemacht`),
      me.moved < 0 && h("p", { className: "down" }, `▼ ${places(-me.moved)} verloren`),
    ];
  } else {
    body = [
      h("h1", { className: "pop" }, me.passed != null ? (me.passed ? "Bestanden" : "Nicht bestanden") : v.solo ? "Geschafft!" : me.rank <= 3 ? `Platz ${me.rank}: Gratulation!` : "Fertig!"),
      me.passed != null && h("p", { className: "big" }, `${me.hits} von ${v.total} richtig (${Math.floor((me.hits * 100) / v.total)} %), nötig sind ${v.pass} %`),
      !v.solo && h("p", { className: me.passed == null ? "big" : "" }, `Platz ${me.rank} von ${v.players.length}`),
      v.solo && me.passed == null && h("p", { className: "big" }, `${me.hits} von ${v.total} richtig`),
      h("p", {}, `${num(me.score)} Punkte`),
      h("button", { onclick: () => form() }, "Neues Spiel"),
    ];
  }
  root.replaceChildren(
    h("header", {}, h("span", { className: "pill" }, me.name), h("span", { className: "pill sun" }, `${num(me.score)} Punkte`)),
    h("section", {}, body),
  );
  document.documentElement.dataset.mood = mood; // färbt bei der Auflösung den ganzen Bildschirm
  root.querySelector("section input")?.focus(); // Schätzfeld: gleich lostippen
}

const saved = JSON.parse(sessionStorage.quizGame ?? "null");
saved ? join(saved.pin, saved.name, saved.teamPin) : form();
