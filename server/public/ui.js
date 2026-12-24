// Baut DOM-Elemente ohne innerHTML: Spielernamen sind fremde Eingaben.
export function h(tag, props = {}, ...kids) {
  const el = Object.assign(document.createElement(tag), props);
  el.append(...kids.flat().filter((k) => k != null && k !== false));
  return el;
}

// Hält die Verbindung zum Spielraum und meldet sich nach Unterbrüchen neu an.
export function connect(pin, hello, onView, onError) {
  let ws;
  let done = false;
  (function open() {
    ws = new WebSocket(`${location.origin.replace(/^http/, "ws")}/ws/${pin}`);
    ws.onopen = () => ws.send(JSON.stringify({ type: "hello", ...hello }));
    ws.onmessage = (e) => {
      const m = JSON.parse(e.data);
      if (m.fatal) done = true;
      m.view ? onView(m.view) : onError(m.error, m.fatal, m);
    };
    ws.onclose = () => done || setTimeout(open, 2000);
  })();
  return {
    send: (m) => ws.readyState === 1 && ws.send(JSON.stringify(m)),
    close() {
      done = true;
      ws.close();
    },
  };
}

// Sekundenzähler, der sich selbst abräumt, sobald er nicht mehr auf der Seite ist.
export function countdown(ms, className = "count") {
  const end = performance.now() + ms;
  const el = h("span", { className });
  const tick = () => (el.textContent = Math.max(0, Math.ceil((end - performance.now()) / 1000)));
  tick();
  const t = setInterval(() => (el.isConnected ? tick() : clearInterval(t)), 200);
  return el;
}

// Art der Frage in Worten, für die Ankündigung vor der Frage.
export const kindLabel = (q) => (q.type === "estimate" ? "Schätzfrage" : q.options.join() === "Wahr,Falsch" ? "Wahr oder falsch" : "Multiple Choice");

// Zeitbalken mit Sekunden, der von der Restzeit des Servers bis null läuft.
export function bar(view) {
  const fill = h("div");
  // Verschieben statt Breite ändern: das läuft auf der Grafikkarte, ohne dass das Handy in jedem Bild neu layoutet.
  const from = (100 * view.left_ms) / (view.question.seconds * 1000);
  fill.animate([{ transform: `translateX(${from - 100}%)` }, { transform: "translateX(-100%)" }], { duration: view.left_ms, fill: "forwards" });
  return h("div", { className: "timer" }, h("div", { className: "bar", role: "presentation" }, fill), countdown(view.left_ms));
}

export const brand = () => h("h1", { className: "brand" }, h("img", { src: "/logo.svg", alt: "Clav Quiz" }));

export const num = (n) => n.toLocaleString("de-CH");
