import { DurableObject } from "cloudflare:workers";
import wasm from "./core.wasm";

const x = new WebAssembly.Instance(wasm).exports;
const enc = new TextEncoder();
const dec = new TextDecoder();

// Ruft den Rust-Kern auf: JSON rein, {ok} oder {err} raus.
function core(req) {
  const inp = enc.encode(JSON.stringify(req));
  const p = x.quiz_alloc(inp.length) >>> 0;
  new Uint8Array(x.memory.buffer, p, inp.length).set(inp);
  const o = x.quiz_call(p, inp.length) >>> 0;
  x.quiz_free(p, inp.length);
  const n = new DataView(x.memory.buffer).getUint32(o, true);
  const out = JSON.parse(dec.decode(new Uint8Array(x.memory.buffer, o + 4, n)));
  x.quiz_free(o, n + 4);
  return out;
}

const TTL = 6 * 3600e3; // Ein Raum lebt höchstens 6 Stunden.
const text = (body, status) => new Response(body, { status });
const room = (env, pin) => env.ROOM.get(env.ROOM.idFromName(pin));

// shortcut: kein Limit für Fehlversuche, also ein langes Passwort wählen; bei Bedarf Cloudflare Rate Limiting davor.
async function isAdmin(req, env) {
  if (!env.ADMIN_USER || !env.ADMIN_PASSWORD) return false;
  const hash = (s) => crypto.subtle.digest("SHA-256", enc.encode(s));
  const [a, b] = await Promise.all([
    hash(req.headers.get("Authorization") ?? ""),
    // Beide Teile einzeln kodiert: der Doppelpunkt trennt eindeutig, Umlaute passen in den Header.
    hash(`Bearer ${encodeURIComponent(env.ADMIN_USER)}:${encodeURIComponent(env.ADMIN_PASSWORD)}`),
  ]);
  return crypto.subtle.timingSafeEqual(a, b);
}

// Team-Mitglieder melden sich mit Name und selbst gewählter PIN an. Abgelegt wird nur der gesalzene Hash, nie die PIN.
// Unter pin:<name> liegt entweder { start } (einmaliger Startcode der Leitung, auch in den Metadaten) oder { salt, hash }.
const CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // ohne 0/O und 1/I
const newStart = (env, name) => {
  const start = Array.from(crypto.getRandomValues(new Uint8Array(6)), (b) => CODE_CHARS[b % 32]).join("");
  return env.KV.put(pinKey(name), JSON.stringify({ start }), { metadata: { start } }).then(() => start);
};
const pinKey = (name) => "pin:" + name.trim().toLowerCase();
const hex = (bytes) => Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
// shortcut: eine vierstellige PIN lässt sich aus dem Hash durchprobieren, wenn jemand den Speicher lesen kann; bei Bedarf längere PIN verlangen.
async function pinHash(pin, salt) {
  const key = await crypto.subtle.importKey("raw", enc.encode(pin), "PBKDF2", false, ["deriveBits"]);
  return hex(await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt: enc.encode(salt), iterations: 100000 }, key, 256));
}
const MAX_FAILS = 5; // falsche PINs pro Name und Spiel, beim Üben pro Name und Viertelstunde
const same = (a, b) => a.length === b.length && crypto.subtle.timingSafeEqual(enc.encode(a), enc.encode(b));

// Prüft die PIN eines Team-Mitglieds (m: teamPin, beim ersten Mal dazu setPin und startCode) und legt beim ersten Mal die gewählte PIN ab.
// Stimmt alles: { salt }. Sonst { error?, newPin?, failed? }; ohne error fehlt die PIN oder ist unvollständig.
async function checkPin(env, key, m) {
  const pin = String(m.teamPin ?? "");
  // shortcut: KV kann an einem anderen Standort bis zu einer Minute den alten Stand liefern (eben gesetzte oder zurückgesetzte PIN); wenn das stört, die PINs in ein Durable Object legen.
  const saved = await env.KV.get(key, "json");
  // Erstes Anmelden: gleich nach dem Namen sagen, dass es den Startcode braucht, statt erst eine PIN zu verlangen.
  if (!saved?.hash && m.setPin !== true) {
    return { error: "Du meldest dich zum ersten Mal an. Gib den Startcode der Leitung ein und wähle deine PIN.", newPin: true };
  }
  if (!/^\d{4}$/.test(pin)) return {};
  if (saved?.hash) return same(await pinHash(pin, saved.salt), saved.hash) ? { salt: saved.salt } : { error: "Die PIN stimmt nicht.", failed: true };
  // Nur mit dem Startcode der Leitung, und erst nach der Bestätigung wird die PIN abgelegt.
  if (!saved?.start || !same(String(m.startCode ?? "").trim().toUpperCase(), saved.start)) {
    return { error: "Der Startcode stimmt nicht. Frag die Leitung danach.", newPin: true, failed: true };
  }
  const salt = hex(crypto.getRandomValues(new Uint8Array(16)));
  await env.KV.put(key, JSON.stringify({ salt, hash: await pinHash(pin, salt) }));
  return { salt };
}

// Übungsquizze enthalten die Lösungen: nur für angemeldete Team-Mitglieder.
// Der Schlüssel aus der Anmeldung gilt, bis die PIN zurückgesetzt wird oder die Person aus dem Team fällt.
async function mayPractice(req, env) {
  const token = /^Bearer ([0-9a-f]{48})$/.exec(req.headers.get("Authorization") ?? "")?.[1];
  const issued = token && (await env.KV.get("token:" + token, "json"));
  return !!issued && (await env.KV.get(issued.key, "json"))?.salt === issued.salt;
}

async function practiceLogin(req, env) {
  const deny = (error, status, more) => Response.json({ error, ...more }, { status });
  let m;
  try {
    m = (await req.json()) ?? {};
  } catch {
    return deny("Kein JSON", 400);
  }
  const key = pinKey(String(m.name ?? "").slice(0, 20));
  // shortcut: der Zähler liegt im KV und kann bei gleichzeitigen Versuchen ein paar mehr durchlassen; bei Bedarf Cloudflare Rate Limiting davor.
  const fails = Number(await env.KV.get("fails:" + key)) || 0;
  if (fails >= MAX_FAILS) return deny("Zu viele Fehlversuche. Versuch es in einer Viertelstunde wieder.", 429);
  const member = ((await env.KV.get("team", "json")) ?? []).some((x) => pinKey(x.name) === key);
  const r = member ? await checkPin(env, key, m) : {};
  if (!r.salt) {
    if (r.failed) await env.KV.put("fails:" + key, String(fails + 1), { expirationTtl: 900 });
    return deny(r.error ?? "Name oder PIN stimmt nicht.", 401, { newPin: r.newPin });
  }
  if (fails) await env.KV.delete("fails:" + key);
  const token = hex(crypto.getRandomValues(new Uint8Array(24)));
  // shortcut: nach einem halben Jahr läuft der Schlüssel ab und die App fragt neu; so sammeln sich keine alten Schlüssel an.
  await env.KV.put("token:" + token, JSON.stringify({ key, salt: r.salt }), { expirationTtl: 180 * 86400 });
  return Response.json({ token });
}

// Bereinigt die Teamliste aus dem Admin: gültige, eindeutige Namen.
function cleanTeam(input) {
  if (!Array.isArray(input) || input.length > 200) throw new Error("Ungültige Teamliste");
  const names = new Set();
  return input.map((m) => {
    const name = String(m?.name ?? "").trim();
    if (!name || name.length > 20) throw new Error("Namen brauchen 1 bis 20 Zeichen");
    if (names.has(name.toLowerCase())) throw new Error(`«${name}» gibt es doppelt`);
    names.add(name.toLowerCase());
    return { name };
  });
}

// Teamliste für den Admin: zu jedem Namen, ob die PIN gesetzt ist, sonst der Startcode fürs erste Anmelden.
// Wer noch keinen Eintrag hat (neu erfasst oder aus der Zeit der Team-Codes), bekommt hier seinen Startcode.
async function teamList(env) {
  const [team, { keys }] = await Promise.all([env.KV.get("team", "json"), env.KV.list({ prefix: "pin:" })]);
  const known = new Map(keys.map((k) => [k.name, k.metadata?.start]));
  return Promise.all(
    (team ?? []).map(async ({ name }) => {
      const key = pinKey(name);
      const start = known.has(key) ? known.get(key) : await newStart(env, name);
      return start ? { name, pin: false, start } : { name, pin: true };
    }),
  );
}

async function list(env, prefix) {
  const { keys } = await env.KV.list({ prefix });
  return keys.map((k) => ({ id: k.name.slice(prefix.length), ...k.metadata }));
}

export default {
  async fetch(req, env) {
    const [, area, kind, rawId] = new URL(req.url).pathname.split("/");
    const id = decodeURIComponent(rawId ?? "");
    const m = req.method;

    if (area === "ws" && /^\d{6}$/.test(kind) && req.headers.get("Upgrade") === "websocket") {
      return room(env, kind).fetch(req);
    }
    if (area === "img" && m === "GET") {
      const img = await env.KV.get("img:" + kind, "stream");
      if (!img) return text("Not found", 404);
      return new Response(img, {
        headers: {
          "Content-Type": "image/jpeg",
          "Cache-Control": "public, max-age=31536000, immutable",
          "X-Content-Type-Options": "nosniff",
        },
      });
    }
    if (area === "practice" && kind === "login" && m === "POST") return practiceLogin(req, env);
    // Nur Quizze, die die Leitung zum Üben freigegeben hat, und nur für angemeldete Team-Mitglieder: sie enthalten die Lösungen.
    if (area === "practice" && m === "GET") {
      if (!(await mayPractice(req, env))) return text("Unauthorized", 401);
      if (!kind) return Response.json((await list(env, "quiz:")).filter((q) => q.practice));
      const { value: quiz, metadata } = await env.KV.getWithMetadata("quiz:" + kind, "json");
      return quiz?.practice ? Response.json({ ...quiz, v: metadata?.v }) : text("Not found", 404);
    }
    if (area !== "api") return text("Not found", 404);
    if (!(await isAdmin(req, env))) return text("Unauthorized", 401);

    if (kind === "quizzes") {
      if (m === "GET" && !id) return Response.json(await list(env, "quiz:"));
      if (!/^[0-9a-f-]{36}$/.test(id)) return text("Ungültige ID", 400);
      if (m === "GET") {
        const quiz = await env.KV.get("quiz:" + id, "json");
        return quiz ? Response.json(quiz) : text("Not found", 404);
      }
      if (m === "DELETE") {
        await env.KV.delete("quiz:" + id);
        return Response.json({});
      }
      if (m === "PUT") {
        const body = await req.text();
        if (body.length > 200_000) return text("Quiz zu gross", 413);
        let quiz;
        try {
          quiz = JSON.parse(body);
        } catch {
          return text("Kein JSON", 400);
        }
        const r = core({ op: "new", quiz });
        if (r.err) return text(r.err, 400);
        quiz = r.ok.state.quiz; // nur Felder, die der Kern kennt
        await env.KV.put("quiz:" + id, JSON.stringify(quiz), {
          metadata: { title: quiz.title, count: quiz.questions.length, practice: quiz.practice, v: Date.now() }, // v: die App lädt nur geänderte Quizze neu
        });
        return Response.json({});
      }
    }

    // shortcut: Bilder gelöschter Fragen bleiben im KV liegen, aufräumen sobald der Speicher stört.
    if (kind === "images" && m === "POST") {
      if (req.headers.get("Content-Type") !== "image/jpeg") return text("Nur JPEG", 415);
      const bytes = await req.arrayBuffer();
      if (bytes.byteLength > 2_000_000) return text("Bild zu gross", 413);
      const name = crypto.randomUUID();
      await env.KV.put("img:" + name, bytes);
      return Response.json({ url: "/img/" + name });
    }

    if (kind === "team") {
      if (m === "GET") return Response.json(await teamList(env));
      if (m === "PUT") {
        let team;
        try {
          team = cleanTeam(await req.json());
        } catch (e) {
          return text(e.message, 400);
        }
        // Wer aus dem Team fällt, verliert die PIN: ein später neu erfasster Name fängt frisch an.
        const keep = new Set(team.map((x) => pinKey(x.name)));
        const { keys } = await env.KV.list({ prefix: "pin:" });
        await Promise.all(keys.filter((k) => !keep.has(k.name)).map((k) => env.KV.delete(k.name)));
        await env.KV.put("team", JSON.stringify(team));
        return Response.json(await teamList(env));
      }
      // PIN zurücksetzen: die Person bekommt einen neuen Startcode und wählt damit eine neue PIN.
      if (m === "DELETE" && id) {
        await newStart(env, id);
        return Response.json(await teamList(env));
      }
    }

    if (kind === "games" && m === "POST") {
      const { quizId, team: teamGame, exam } = await req.json();
      const quiz = await env.KV.get("quiz:" + quizId, "json");
      if (!quiz) return text("Quiz nicht gefunden", 404);
      // Team-Runde: der Raum kennt die Namen, Gäste kommen nicht hinein.
      let team = null;
      if (teamGame) {
        const members = (await env.KV.get("team", "json")) ?? [];
        if (!members.length) return text("Das Team ist noch leer", 400);
        team = members.map((x) => x.name);
      }
      // LZK: Einzelprüfung für genau eine Person aus dem Team, ohne Leitung am Bildschirm.
      if (exam !== undefined) {
        const member = ((await env.KV.get("team", "json")) ?? []).find((x) => x.name === exam);
        if (!member) return text("Diese Person ist nicht im Team", 400);
        team = [member.name];
      }
      for (let i = 0; i < 5; i++) {
        const pin = String(crypto.getRandomValues(new Uint32Array(1))[0] % 1e6).padStart(6, "0");
        const r = await room(env, pin).fetch("http://room/init", {
          method: "POST",
          body: JSON.stringify({ quiz, pin, team, solo: exam !== undefined }),
        });
        if (r.ok) return Response.json({ pin, ...(await r.json()) });
        if (r.status !== 409) return r;
      }
      return text("Kein freier Spielcode", 503);
    }

    if (kind === "results" && m === "DELETE" && id) {
      await env.KV.delete("result:" + id);
      return Response.json({});
    }
    if (kind === "results" && m === "GET") {
      if (!id) return Response.json((await list(env, "result:")).reverse());
      const result = await env.KV.get("result:" + id, "json");
      return result ? Response.json(result) : text("Not found", 404);
    }
    return text("Not found", 404);
  },
};

// Ein Spielraum pro Code. Der Zustand liegt im Speicher des Objekts, die Regeln im Rust-Kern.
export class Room extends DurableObject {
  async fetch(req) {
    const s = this.ctx.storage;
    // /init ist nur intern erreichbar: von aussen kommen ausschliesslich /ws/<code>-Anfragen an.
    if (new URL(req.url).pathname === "/init") {
      if (await s.get("state")) return text("exists", 409);
      const { quiz, pin, team, solo } = await req.json();
      const r = core({ op: "new", quiz });
      if (r.err) return text(r.err, 400);
      const hostToken = crypto.randomUUID();
      const expires = Date.now() + TTL;
      await s.put({ state: r.ok.state, hostToken, pin, expires, until: expires, team, solo });
      await s.setAlarm(expires);
      return Response.json({ hostToken });
    }
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
    if (!(await s.get("state"))) this.kick(server, "Kein Spiel mit diesem Code");
    return new Response(null, { status: 101, webSocket: client });
  }

  kick(ws, error) {
    ws.send(JSON.stringify({ error, fatal: true }));
    ws.close(4004, "closed");
  }

  async webSocketMessage(ws, raw) {
    if (typeof raw !== "string" || raw.length > 500) return;
    let m;
    try {
      m = JSON.parse(raw);
    } catch {
      return;
    }
    const who = ws.deserializeAttachment();
    if (m.type === "hello" && m.host !== undefined) {
      if (m.host !== (await this.ctx.storage.get("hostToken"))) return this.kick(ws, "Kein Zugriff auf dieses Spiel");
      ws.serializeAttachment({ host: true });
      return this.step(null, ws);
    }
    if (m.type === "hello") {
      let id = String(m.id ?? "");
      let name = String(m.name ?? "");
      const team = await this.ctx.storage.get("team");
      if (team) {
        const deny = (error, more) => ws.send(JSON.stringify({ error, team: true, ...more }));
        const key = pinKey(name);
        const member = team.find((n) => pinKey(n) === key);
        const ask = () => deny("Das ist eine Team-Runde. Melde dich mit deinem Namen und deiner PIN an.");
        if (!member) return ask();
        const s = this.ctx.storage;
        const fails = (await s.get("fails:" + key)) ?? 0;
        if (fails >= MAX_FAILS) return deny("Zu viele Fehlversuche in diesem Spiel. Wende dich an die Leitung.");
        const r = await checkPin(this.env, key, m);
        if (!r.salt) {
          if (!r.error) return ask();
          if (r.failed) await s.put("fails:" + key, fails + 1);
          return deny(r.failed && !r.newPin ? `${r.error} Noch ${MAX_FAILS - fails - 1} Versuche in diesem Spiel.` : r.error, { newPin: r.newPin });
        }
        // Der Name ist die Identität: gleiche Person, egal von welchem Gerät.
        id = "team:" + key;
        name = member;
      } else if (id.length < 16 || id.length > 64) return;
      // Zurück in der LZK: die Frist fürs Verlassen ist aufgehoben.
      const until = await this.ctx.storage.get("until");
      if (until) await this.ctx.storage.put("expires", until);
      await this.step({ type: "join", id, name }, ws, { id });
    } else if ((m.type === "start" || m.type === "next") && (who?.host || (who?.id && (await this.ctx.storage.get("solo"))))) {
      // In der Einzelprüfung startet und blättert die Person selbst.
      await this.step({ type: m.type }, ws);
    } else if (who?.host && m.type === "kick") {
      await this.step({ type: "kick", name: String(m.name ?? "") }, ws);
    } else if (who?.host && m.type === "end") {
      await this.close("Das Spiel wurde abgebrochen");
    } else if (who?.id && m.type === "answer") {
      // Die ID kommt aus der Verbindung, nie aus der Nachricht.
      await this.step({ type: "answer", id: who.id, value: m.value }, ws);
    }
  }

  // Wendet ein Ereignis an, speichert und schickt allen ihre Sicht.
  async step(event, ws, attach) {
    const s = this.ctx.storage;
    let state = await s.get("state");
    if (!state) return ws && this.kick(ws, "Das Spiel ist beendet");
    const now = Date.now();
    const solo = await s.get("solo");
    if (event) {
      let r = core({ op: "apply", state, event, now });
      if (r.err) return ws?.send(JSON.stringify({ error: r.err }));
      // LZK: keine Auflösung nach der Frage, sonst liesse sich die Lösung weitergeben. Es geht gleich zur nächsten.
      if (solo && r.ok.state.phase === "reveal") r = core({ op: "apply", state: r.ok.state, event: { type: "next" }, now });
      state = r.ok.state;
      await s.put("state", state);
      await s.setAlarm(r.ok.deadline ?? (await s.get("expires")));
      if (state.phase === "end") await this.save(state);
    }
    if (attach) ws.serializeAttachment(attach);
    for (const sock of this.ctx.getWebSockets()) {
      const who = sock.deserializeAttachment();
      if (!who) continue;
      const view = core({ op: "view", state, me: who.id ?? null, now }).ok;
      if (solo) {
        view.solo = true;
        // Bis zum Schluss verrät auch der Punktestand nicht, ob eine Antwort richtig war.
        if (state.phase !== "end") {
          for (const p of view.players) p.score = 0;
          if (view.me) Object.assign(view.me, { score: 0, hits: 0, streak: 0 });
        }
      }
      try {
        sock.send(JSON.stringify({ view }));
      } catch {} // Verbindung gerade weg, der Client meldet sich neu
    }
  }

  // LZK verlassen (App zu, Verbindung weg): nach einer kurzen Frist zum Zurückkommen läuft der Raum ab,
  // und der Alarm legt die LZK als abgebrochen ab.
  async webSocketClose(ws) {
    const s = this.ctx.storage;
    const state = await s.get("state");
    if (!(await s.get("solo")) || !state || state.phase === "lobby" || state.phase === "end") return;
    if (!ws.deserializeAttachment()?.id) return;
    if (this.ctx.getWebSockets().some((x) => x !== ws && x.deserializeAttachment()?.id)) return; // noch auf einem anderen Gerät da
    const expires = Math.min(await s.get("expires"), Date.now() + (Number(this.env.EXAM_GRACE_MS) || 5 * 60e3));
    await s.put("expires", expires);
    // Der Alarm steht sonst auf dem Ende der laufenden Frage; was früher kommt, gilt.
    await s.setAlarm(Math.min((await s.getAlarm()) ?? expires, expires));
  }

  webSocketError(ws) {
    return this.webSocketClose(ws);
  }

  // Legt das Ergebnis einmal ab. Eine LZK meldet dazu, wer sie gemacht hat und ob sie bestanden ist.
  async save(state) {
    const s = this.ctx.storage;
    if (await s.get("saved")) return;
    await s.put("saved", true);
    const date = new Date().toISOString();
    const total = state.quiz.questions.length;
    const pass = state.quiz.pass;
    const players = state.players.map(({ name, score, history, hits }) => ({ name, score, history, hits }));
    const team = !!(await s.get("team"));
    const exam = !!(await s.get("solo"));
    const done = state.phase === "end";
    const one = exam ? players[0] : null;
    const meta = exam ? { exam, done, name: one?.name, hits: one?.hits, total, pass } : {};
    await this.env.KV.put(
      `result:${date}:${await s.get("pin")}`,
      JSON.stringify({ title: state.quiz.title, date, team, exam, done, pass, questions: state.quiz.questions.map((q) => q.text), players }),
      { metadata: { title: state.quiz.title, date, team, players: players.length, ...meta } },
    );
  }

  async alarm() {
    const s = this.ctx.storage;
    if (Date.now() < (await s.get("expires"))) return this.step({ type: "tick" });
    // Eine begonnene, aber nicht beendete LZK soll die Leitung sehen.
    const state = await s.get("state");
    if ((await s.get("solo")) && state?.phase !== "lobby" && state?.players.length) await this.save(state);
    await this.close("Das Spiel ist beendet");
  }

  async close(reason) {
    for (const ws of this.ctx.getWebSockets()) this.kick(ws, reason);
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
  }
}
