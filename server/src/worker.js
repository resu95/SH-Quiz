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

const CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // ohne 0/O und 1/I
const newCode = () => Array.from(crypto.getRandomValues(new Uint8Array(6)), (b) => CODE_CHARS[b % 32]).join("");

// Bereinigt die Teamliste aus dem Admin: gültige, eindeutige Namen; fehlende Codes werden vergeben.
function cleanTeam(input) {
  if (!Array.isArray(input) || input.length > 200) throw new Error("Ungültige Teamliste");
  const names = new Set();
  const codes = new Set();
  return input.map((m) => {
    const name = String(m?.name ?? "").trim();
    if (!name || name.length > 20) throw new Error("Namen brauchen 1 bis 20 Zeichen");
    if (names.has(name.toLowerCase())) throw new Error(`«${name}» gibt es doppelt`);
    names.add(name.toLowerCase());
    let code = /^[A-Z2-9]{6}$/.test(m.code) && !codes.has(m.code) ? m.code : newCode();
    while (codes.has(code)) code = newCode();
    codes.add(code);
    return { name, code };
  });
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
    // Öffentlich, aber nur für Quizze, die die Leitung zum Üben freigegeben hat: sie enthalten die Lösungen.
    if (area === "practice" && m === "GET") {
      if (!kind) return Response.json((await list(env, "quiz:")).filter((q) => q.practice));
      const quiz = await env.KV.get("quiz:" + kind, "json");
      return quiz?.practice ? Response.json(quiz) : text("Not found", 404);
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
          metadata: { title: quiz.title, count: quiz.questions.length, practice: quiz.practice },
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
      if (m === "GET") return Response.json((await env.KV.get("team", "json")) ?? []);
      if (m === "PUT") {
        let team;
        try {
          team = cleanTeam(await req.json());
        } catch (e) {
          return text(e.message, 400);
        }
        await env.KV.put("team", JSON.stringify(team));
        return Response.json(team);
      }
    }

    if (kind === "games" && m === "POST") {
      const { quizId, team: teamGame } = await req.json();
      const quiz = await env.KV.get("quiz:" + quizId, "json");
      if (!quiz) return text("Quiz nicht gefunden", 404);
      // Team-Runde: der Raum kennt nur Code -> Name, Gäste kommen nicht hinein.
      let team = null;
      if (teamGame) {
        const members = (await env.KV.get("team", "json")) ?? [];
        if (!members.length) return text("Das Team ist noch leer", 400);
        team = Object.fromEntries(members.map((x) => [x.code, x.name]));
      }
      for (let i = 0; i < 5; i++) {
        const pin = String(crypto.getRandomValues(new Uint32Array(1))[0] % 1e6).padStart(6, "0");
        const r = await room(env, pin).fetch("http://room/init", {
          method: "POST",
          body: JSON.stringify({ quiz, pin, team }),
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
      const { quiz, pin, team } = await req.json();
      const r = core({ op: "new", quiz });
      if (r.err) return text(r.err, 400);
      const hostToken = crypto.randomUUID();
      const expires = Date.now() + TTL;
      await s.put({ state: r.ok.state, hostToken, pin, expires, team });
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
        const code = String(m.code ?? "").trim().toUpperCase();
        if (!Object.hasOwn(team, code)) {
          return ws.send(JSON.stringify({ error: "Das ist eine Team-Runde. Gib deinen persönlichen Code ein.", team: true }));
        }
        // Der Code ist die Identität: gleiche Person, egal von welchem Gerät.
        id = "team:" + code;
        name = team[code];
      } else if (id.length < 16 || id.length > 64) return;
      await this.step({ type: "join", id, name }, ws, { id });
    } else if (who?.host && (m.type === "start" || m.type === "next")) {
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
    if (event) {
      const r = core({ op: "apply", state, event, now });
      if (r.err) return ws?.send(JSON.stringify({ error: r.err }));
      state = r.ok.state;
      await s.put("state", state);
      await s.setAlarm(r.ok.deadline ?? (await s.get("expires")));
      if (state.phase === "end" && !(await s.get("saved"))) {
        await s.put("saved", true);
        const date = new Date().toISOString();
        const players = state.players.map(({ name, score, history }) => ({ name, score, history }));
        const team = !!(await s.get("team"));
        const questions = state.quiz.questions.map((q) => q.text);
        await this.env.KV.put(
          `result:${date}:${await s.get("pin")}`,
          JSON.stringify({ title: state.quiz.title, date, team, questions, players }),
          { metadata: { title: state.quiz.title, date, team, players: players.length } },
        );
      }
    }
    if (attach) ws.serializeAttachment(attach);
    for (const sock of this.ctx.getWebSockets()) {
      const who = sock.deserializeAttachment();
      if (!who) continue;
      const view = core({ op: "view", state, me: who.id ?? null, now }).ok;
      try {
        sock.send(JSON.stringify({ view }));
      } catch {} // Verbindung gerade weg, der Client meldet sich neu
    }
  }

  async alarm() {
    const s = this.ctx.storage;
    if (Date.now() < (await s.get("expires"))) return this.step({ type: "tick" });
    await this.close("Das Spiel ist beendet");
  }

  async close(reason) {
    for (const ws of this.ctx.getWebSockets()) this.kick(ws, reason);
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
  }
}
