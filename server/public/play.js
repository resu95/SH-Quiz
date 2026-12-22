import { h, connect, bar, brand, countdown, kindLabel, num } from "./ui.js";

const root = document.getElementById("app");
const status = document.getElementById("status");
// Die ID ist das Geheimnis dieses Geräts: mit ihr kommt man nach einem Unterbruch zurück ins Spiel.
const id = (localStorage.quizId ??= crypto.randomUUID());
let conn;
let key;
let waitTimer;

// team: die Runde verlangt den persönlichen Code statt eines freien Namens.
function form(error, team = false, pinValue) {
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
  const who = team
    ? h("input", { className: "pinput", maxLength: 6, required: true, autocomplete: "off", autocapitalize: "characters", value: localStorage.quizCode ?? "" })
    : h("input", { maxLength: 20, required: true, autocomplete: "nickname" });
  root.replaceChildren(
    brand(),
    h(
      "form",
      {
        onsubmit(e) {
          e.preventDefault();
          const value = who.value.trim();
          // Ein gemerkter Code geht immer mit: Team-Geräte kommen so ohne Umweg in Team-Runden.
          team ? join(pin.value, "", value.toUpperCase()) : join(pin.value, value, localStorage.quizCode);
        },
      },
      h("label", {}, "Spielcode", pin),
      h("label", {}, team ? "Persönlicher Code" : "Dein Name", who),
      h("button", {}, "Mitspielen"),
      error && h("p", { className: "error", role: "alert" }, error),
    ),
    h("a", { className: "admin", href: "/host" }, "Anmelden als Leitung"),
  );
  (pin.value ? who : pin).focus();
}

function join(pin, name, code) {
  sessionStorage.quizGame = JSON.stringify({ pin, name, code });
  let joined = false;
  root.replaceChildren(h("p", {}, "Verbinde …"));
  conn = connect(
    pin,
    { id, name, code },
    (view) => {
      if (!joined && code && view.me?.name !== name) localStorage.quizCode = code; // Code hat gepasst
      joined = true;
      show(view);
    },
    (error, fatal, m) => (joined && !fatal ? (status.textContent = error) : form(error, m.team, m.team ? pin : undefined)),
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
    body = [h("h1", {}, "Du bist dabei!"), h("p", { className: "big" }, me.name), h("p", { className: "hint" }, "Gleich geht es los. Schau auf den grossen Bildschirm.")];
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
      h("p", {}, `Platz ${me.rank} von ${v.players.length}`),
      me.moved > 0 && h("p", { className: "up" }, `▲ ${places(me.moved)} gutgemacht`),
      me.moved < 0 && h("p", { className: "down" }, `▼ ${places(-me.moved)} verloren`),
    ];
  } else {
    body = [
      h("h1", { className: "pop" }, me.rank <= 3 ? `Platz ${me.rank}: Gratulation!` : "Fertig!"),
      h("p", { className: "big" }, `Platz ${me.rank} von ${v.players.length}`),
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
saved ? join(saved.pin, saved.name, saved.code) : form();
