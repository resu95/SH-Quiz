// Spielt gegen den laufenden Dev-Server eine ganze Runde durch: node smoke.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const base = process.env.BASE ?? "http://localhost:8787";
const vars = readFileSync(new URL(".dev.vars", import.meta.url), "utf8");
const secret = (name) => encodeURIComponent(vars.match(new RegExp(name + "=(.*)"))[1]);
const pw = `${secret("ADMIN_USER")}:${secret("ADMIN_PASSWORD")}`;
const api = (path, opts = {}, auth = pw) =>
  fetch(`${base}/api/${path}`, { ...opts, headers: { Authorization: "Bearer " + auth } });

// Ein Client, der immer die letzte Sicht (oder den letzten Fehler) kennt.
function client(pin, hello) {
  const ws = new WebSocket(`${base.replace(/^http/, "ws")}/ws/${pin}`);
  const c = { ws, view: null, error: null, send: (m) => ws.send(JSON.stringify(m)), close: () => ws.close() };
  let wake = () => {};
  ws.onopen = () => c.send({ type: "hello", ...hello });
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    m.view ? (c.view = m.view) : (c.error = m.error);
    wake();
  };
  c.until = async (test) => {
    const end = Date.now() + 8000;
    while (!test(c)) {
      assert(Date.now() < end, "Zeitüberschreitung: " + JSON.stringify(c.view ?? c.error));
      await new Promise((r) => ((wake = r), setTimeout(r, 200)));
    }
  };
  return c;
}

const json = async (path, opts) => (await api(path, opts)).json();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Wartet, bis Frage n offen ist: Phase erreicht und Vorlauf abgelaufen.
const opened = async (c, n) => {
  await c.until((c) => c.view?.phase === "question" && c.view.q === n);
  await sleep(c.view.wait_ms + 50);
};

assert.equal((await api("quizzes", {}, "falsch")).status, 401);
assert.equal((await api("quizzes", {}, "falsch:" + secret("ADMIN_PASSWORD"))).status, 401, "richtiges Passwort, falscher Benutzer");
assert.equal((await api("quizzes", {}, secret("ADMIN_PASSWORD"))).status, 401, "Passwort allein reicht nicht mehr");
assert.equal((await fetch(`${base}/api/quizzes`)).status, 401);

const quizId = crypto.randomUUID();
const put = (quiz) => api("quizzes/" + quizId, { method: "PUT", body: JSON.stringify(quiz) });
assert.equal((await put({ title: "Kaputt", questions: [] })).status, 400);
const quiz = {
  title: "Smoke",
  questions: [
    { type: "choice", text: "2+2?", seconds: 5, options: ["3", "4"], correct: 1 },
    { type: "estimate", text: "Wie viele?", seconds: 5, correct: 100, unit: "Stk." },
  ],
};
assert.equal((await put(quiz)).status, 200);
const open = (path) => fetch(`${base}/practice${path}`);
assert.deepEqual([(await open("")).status, (await open("/" + quizId)).status], [401, 401], "Übungsquizze nur mit Anmeldung");
const ranged = (range) => put({ ...quiz, questions: [quiz.questions[0], { ...quiz.questions[1], ...range }] });
assert.equal((await ranged({ min: 0 })).status, 400, "Schieber braucht beide Grenzen");
assert.equal((await ranged({ min: 0, max: 10 })).status, 400, "richtiger Wert muss im Bereich liegen");
assert.equal((await put({ ...quiz, pass: 0 })).status, 400, "Bestanden-Grenze von 1 bis 100");
assert.equal((await put({ ...quiz, practice: true, pass: 70 })).status, 200);
assert((await (await api("quizzes")).json()).some((q) => q.id === quizId && q.count === 2));

const { pin, hostToken } = await (await api("games", { method: "POST", body: JSON.stringify({ quizId }) })).json();

const ghost = client("000000" === pin ? "000001" : "000000", { id: crypto.randomUUID(), name: "X" });
await ghost.until((c) => c.error);
const intruder = client(pin, { host: "geraten" });
await intruder.until((c) => c.error);

const host = client(pin, { host: hostToken });
const anna = client(pin, { id: crypto.randomUUID(), name: "Anna" });
const ben = client(pin, { id: crypto.randomUUID(), name: "Ben" });
await host.until((c) => c.view?.players.length === 2);
const twin = client(pin, { id: crypto.randomUUID(), name: "anna" });
await twin.until((c) => c.error?.includes("vergeben"));
const carl = client(pin, { id: crypto.randomUUID(), name: "Carl" });
await host.until((c) => c.view.players.length === 3);
anna.send({ type: "kick", name: "Ben" }); // nur die Leitung darf entfernen
host.send({ type: "kick", name: "Carl" });
await host.until((c) => c.view.players.length === 2);
await carl.until((c) => c.view && !c.view.me);
assert.deepEqual(host.view.players.map((p) => p.name), ["Anna", "Ben"]);

anna.send({ type: "start" }); // Spieler dürfen nicht starten
host.send({ type: "start" });
await ben.until((c) => c.view?.phase === "question");
ben.send({ type: "answer", value: 1 });
await ben.until((c) => c.error?.includes("noch nicht offen")); // im Vorlauf gesperrt
await opened(anna, 0);
assert.equal(anna.view.question.correct, undefined);
anna.send({ type: "answer", value: 1 });
ben.send({ type: "answer", value: 0 });
await host.until((c) => c.view.phase === "reveal"); // alle haben geantwortet
assert.deepEqual(host.view.question.counts, [1, 1]);
await anna.until((c) => c.view.me.points > 900);
await ben.until((c) => c.view.me.points === 0);

host.send({ type: "next" });
await opened(anna, 1);
anna.send({ type: "answer", value: 90 });
await host.until((c) => c.view.phase === "reveal" && c.view.q === 1); // Ben schweigt: der Alarm löst nach 5 s auf
assert.equal(host.view.question.correct, 100);

host.send({ type: "next" });
await host.until((c) => c.view.phase === "end");
// Bestanden ab 70 %: Anna hat beide Fragen richtig, Ben keine.
await anna.until((c) => c.view.phase === "end");
await ben.until((c) => c.view.phase === "end");
assert.deepEqual([anna.view.pass, anna.view.me.hits, anna.view.me.passed], [70, 2, true]);
assert.deepEqual([ben.view.me.hits, ben.view.me.passed], [0, false]);
assert.deepEqual(host.view.players.map((p) => p.name), ["Anna", "Ben"]);

const results = await (await api("results")).json();
const mine = results.find((r) => r.id.endsWith(pin));
assert(mine, "Ergebnis gespeichert");
const saved = await (await api("results/" + encodeURIComponent(mine.id))).json();
assert.equal(saved.players[0].history.length, 2);
assert(!JSON.stringify(saved).includes("id"), "keine Spieler-IDs im Ergebnis");

assert.deepEqual(saved.questions, ["2+2?", "Wie viele?"]);
assert.equal((await api("results/" + encodeURIComponent(mine.id), { method: "DELETE" })).status, 200);
assert(!(await json("results")).some((r) => r.id === mine.id), "Runde gelöscht");

// Team-Runde: nur mit Name und PIN aus der Teamliste. Die PIN wird beim ersten Mal mit dem Startcode der Leitung gewählt.
const before = await json("team");
const team = await json("team", { method: "PUT", body: JSON.stringify([...before, { name: "Smoke-Dora" }]) });
const dora = team.find((m) => m.name === "Smoke-Dora");
assert(!dora.pin);
assert.match(dora.start, /^[A-Z2-9]{6}$/);
const tg = await json("games", { method: "POST", body: JSON.stringify({ quizId, team: true }) });
// Jeder Versuch ist eine eigene Verbindung, die danach wieder schliesst.
const tries = [];
const login = async (hello, expected) => {
  const c = client(tg.pin, { id: crypto.randomUUID(), ...hello });
  tries.push(c);
  await c.until((x) => x.error?.includes(expected));
};
await login({ name: "Gast" }, "Team-Runde");
await login({ name: "Fremd", teamPin: "4711" }, "Team-Runde");
await login({ name: "constructor", teamPin: "4711" }, "Team-Runde");
await login({ name: "smoke-dora" }, "zum ersten Mal"); // schon der Name allein führt zum ersten Anmelden
await login({ name: "smoke-dora", teamPin: "4711" }, "zum ersten Mal");
await login({ name: "smoke-dora", teamPin: "4711", setPin: true }, "Startcode stimmt nicht");
await login({ name: "smoke-dora", teamPin: "4711", setPin: true, startCode: "AAAAAA" }, "Startcode stimmt nicht");
assert.equal((await json("team")).find((m) => m.name === "Smoke-Dora").start, dora.start, "ohne Startcode wird keine PIN abgelegt");
const member = client(tg.pin, { id: crypto.randomUUID(), name: " smoke-dora ", teamPin: "4711", setPin: true, startCode: dora.start.toLowerCase() });
await member.until((c) => c.view?.me?.name === "Smoke-Dora");
assert.deepEqual((await json("team")).find((m) => m.name === "Smoke-Dora"), { name: "Smoke-Dora", pin: true }, "PIN gesetzt, Startcode verbraucht");
await login({ name: "Smoke-Dora", teamPin: "47" }, "Team-Runde"); // unvollständige PIN zählt nicht als Fehlversuch
await login({ name: "Smoke-Dora", teamPin: "0000" }, "stimmt nicht");
await login({ name: "Smoke-Dora", teamPin: "0000", setPin: true, startCode: dora.start }, "PIN stimmt nicht"); // eine gesetzte PIN lässt sich nicht überschreiben
// Dieselbe Person von einem zweiten Gerät: gleiche Identität, kein zweiter Eintrag.
const second = client(tg.pin, { id: crypto.randomUUID(), name: "Smoke-Dora", teamPin: "4711" });
await second.until((c) => c.view?.me?.name === "Smoke-Dora" && c.view.players.length === 1);
// Übungsquizze: Anmeldung mit Name und PIN gibt einen Schlüssel, nur damit kommen die freigegebenen Quizze samt Lösungen.
const practiceLogin = (body) => fetch(`${base}/practice/login`, { method: "POST", body: JSON.stringify(body) });
assert.equal((await practiceLogin({ name: "Fremd", teamPin: "4711" })).status, 401);
assert.equal((await practiceLogin({ name: "Smoke-Dora", teamPin: "0000" })).status, 401);
const { token } = await (await practiceLogin({ name: " smoke-dora ", teamPin: "4711" })).json();
const practice = (path) => fetch(`${base}/practice${path}`, { headers: { Authorization: "Bearer " + token } });
assert((await (await practice("")).json()).some((q) => q.id === quizId && q.count === 2 && q.v > 0));
const practiced = await (await practice("/" + quizId)).json();
assert.equal(practiced.questions[0].correct, 1);
assert(practiced.v > 0, "Stempel der letzten Änderung reist mit dem Quiz");
assert.equal((await put({ ...quiz, pass: 70 })).status, 200);
assert.equal((await practice("/" + quizId)).status, 404, "nicht freigegeben: Lösungen bleiben zu");
assert(!(await (await practice("")).json()).some((q) => q.id === quizId));
// LZK: Einzelprüfung nur für Dora. Sie startet und blättert selbst, die Leitung sieht das Resultat.
assert.equal((await api("games", { method: "POST", body: JSON.stringify({ quizId, exam: "Niemand" }) })).status, 400);
const lzk = await json("games", { method: "POST", body: JSON.stringify({ quizId, exam: "Smoke-Dora" }) });
const outsider = client(lzk.pin, { id: crypto.randomUUID(), name: "Smoke-Emil", teamPin: "4711" });
await outsider.until((c) => c.error?.includes("Team-Runde"));
const dora2 = client(lzk.pin, { id: crypto.randomUUID(), name: "Smoke-Dora", teamPin: "4711" });
await dora2.until((c) => c.view?.solo && c.view.phase === "lobby");
dora2.send({ type: "start" });
await opened(dora2, 0);
// Keine Auflösung: nach der Antwort kommt gleich die nächste Frage, Lösung und Punkte bleiben bis zum Schluss verborgen.
const seen = [];
dora2.ws.addEventListener("message", (e) => seen.push(JSON.parse(e.data).view));
dora2.send({ type: "answer", value: 1 });
await opened(dora2, 1);
dora2.send({ type: "answer", value: 50 });
await dora2.until((c) => c.view.phase === "end");
const during = seen.filter((v) => v && v.phase !== "end");
assert(during.length && during.every((v) => v.phase === "question" && v.question.correct === undefined && !v.me.score && !v.me.hits && !v.me.points), "die LZK verrät unterwegs nichts");
assert(dora2.view.me.score > 0, "am Schluss stehen die Punkte da");
assert.deepEqual([dora2.view.me.hits, dora2.view.me.passed], [1, false], "eine von zwei richtig reicht nicht für 70 %");
const examResult = (await json("results")).find((r) => r.id.endsWith(lzk.pin));
assert.deepEqual([examResult.exam, examResult.done, examResult.name, examResult.hits, examResult.total, examResult.pass], [true, true, "Smoke-Dora", 1, 2, 70]);
assert.equal((await json("results/" + encodeURIComponent(examResult.id))).players[0].hits, 1);
await api("results/" + encodeURIComponent(examResult.id), { method: "DELETE" });
for (const c of [outsider, dora2]) c.close();
// Verlassene LZK: kurz weg und zurück zählt nicht, wegbleiben wird nach der Frist als abgebrochen abgelegt.
const grace = Number(vars.match(/EXAM_GRACE_MS=(\d+)/)?.[1]);
assert(grace <= 5000, "für diesen Test EXAM_GRACE_MS=1500 in .dev.vars setzen und den Dev-Server neu starten");
const lzk2 = await json("games", { method: "POST", body: JSON.stringify({ quizId, exam: "Smoke-Dora" }) });
const enter = () => client(lzk2.pin, { id: crypto.randomUUID(), name: "Smoke-Dora", teamPin: "4711" });
const gone = enter();
await gone.until((c) => c.view?.solo);
gone.send({ type: "start" });
await opened(gone, 0);
gone.send({ type: "answer", value: 1 });
await gone.until((c) => c.view.q === 1);
gone.close();
await sleep(grace / 2);
const back = enter();
await back.until((c) => c.view?.q === 1);
await sleep(grace * 1.5);
assert(!(await json("results")).some((r) => r.id.endsWith(lzk2.pin)), "zurückgekommen: die LZK läuft weiter");
back.close();
await sleep(grace + 1500);
const aborted = (await json("results")).find((r) => r.id.endsWith(lzk2.pin));
assert.deepEqual([aborted?.exam, aborted?.done, aborted?.name, aborted?.hits], [true, false, "Smoke-Dora", 1]);
const tooLate = enter();
await tooLate.until((c) => c.error?.includes("Kein Spiel"));
await api("results/" + encodeURIComponent(aborted.id), { method: "DELETE" });

// Zurücksetzen durch die Leitung: die alte PIN gilt nicht mehr, die Person wählt mit einem neuen Startcode neu.
const fresh = (await json("team/" + encodeURIComponent("Smoke-Dora"), { method: "DELETE" })).find((m) => m.name === "Smoke-Dora").start;
assert.notEqual(fresh, dora.start);
assert.equal((await practice("")).status, 401, "nach dem Zurücksetzen der PIN gilt der Schlüssel fürs Üben nicht mehr");
await login({ name: "Smoke-Dora", teamPin: "4711" }, "zum ersten Mal");
const renewed = client(tg.pin, { id: crypto.randomUUID(), name: "Smoke-Dora", teamPin: "4711", setPin: true, startCode: fresh });
tries.push(renewed);
await renewed.until((c) => c.view);
// Nach fünf falschen PINs ist der Name für dieses Spiel gesperrt, auch mit der richtigen PIN.
// Bisher vier Fehlversuche: zwei falsche Startcodes, zwei falsche PINs.
await login({ name: "Smoke-Dora", teamPin: "0000" }, "PIN stimmt nicht");
await login({ name: "Smoke-Dora", teamPin: "4711" }, "Zu viele");
// Abbruch: alle fliegen raus, der Raum ist weg, kein Ergebnis.
const thost = client(tg.pin, { host: tg.hostToken });
await thost.until((c) => c.view);
thost.send({ type: "end" });
await member.until((c) => c.error?.includes("abgebrochen"));
const late = client(tg.pin, { id: crypto.randomUUID(), name: "Spät" });
await late.until((c) => c.error?.includes("Kein Spiel"));
await api("team", { method: "PUT", body: JSON.stringify(before) });
// Wer aus dem Team fällt, verliert die PIN: neu erfasst fängt der Name frisch an.
const again = await json("team", { method: "PUT", body: JSON.stringify([...before, { name: "Smoke-Dora" }]) });
assert(!again.find((m) => m.name === "Smoke-Dora").pin, "PIN mit dem Mitglied gelöscht");
await api("team", { method: "PUT", body: JSON.stringify(before) });

await api("quizzes/" + quizId, { method: "DELETE" });
for (const c of [ghost, intruder, host, anna, ben, twin, carl, member, second, thost, late, ...tries]) c.close();
console.log("ok: Runde, Entfernen, Team-Runde mit PIN, LZK und Abbruch durchgespielt");
