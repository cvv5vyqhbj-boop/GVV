/* Peças comuns: usadas pelo app do membro (/membro), pela gestão e pelo painel (app.html). Sem build. */
(() => {
  const A = (window.Advec = window.Advec || {});
  const TZ = "America/Sao_Paulo";

  /* html`...` escapa tudo sozinho. Só entra HTML cru o que veio de outro html`...` */
  const esc = (t) => String(t ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const part = (v) => (v == null || v === false || v === true ? "" : Array.isArray(v) ? v.map(part).join("") : v.__h !== undefined ? v.__h : esc(v));
  A.html = (s, ...v) => ({ __h: s.reduce((o, x, i) => o + x + (i < v.length ? part(v[i]) : ""), ""), toString() { return this.__h; } });
  const html = A.html;
  A.esc = esc;

  /* Ícones (traço) */
  const P = {
    home: "M3 10.5 12 3l9 7.5V21h-6v-6H9v6H3z", cal: "M4 5h16v16H4zM4 10h16M8 3v4M16 3v4", list: "M9 6h12M9 12h12M9 18h12M4 6h.01M4 12h.01M4 18h.01",
    users: "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8M22 21v-2a4 4 0 0 0-3-3.9M16 3.1a4 4 0 0 1 0 7.8",
    user: "M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2M12 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8", check: "M20 6 9 17l-5-5", x: "M18 6 6 18M6 6l12 12", plus: "M12 5v14M5 12h14",
    heart: "M20.8 4.6a5.5 5.5 0 0 0-7.8 0l-1 1-1-1a5.5 5.5 0 0 0-7.8 7.8l1 1L12 21l7.8-7.6 1-1a5.5 5.5 0 0 0 0-7.8z", chat: "M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z",
    pin: "M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0zM12 13a3 3 0 1 0 0-6 3 3 0 0 0 0 6", clock: "M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20M12 6v6l4 2",
    qr: "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h3v3h-3zM20 14v7M14 20h3", back: "M15 18l-6-6 6-6", next: "M9 18l6-6-6-6", cam: "M23 19a2 2 0 0 1-2 2H3a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4l2-3h6l2 3h4a2 2 0 0 1 2 2zM12 17a4 4 0 1 0 0-8 4 4 0 0 0 0 8",
    out: "M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9", edit: "M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z", trash: "M3 6h18M8 6V4h8v2M19 6l-1 14H6L5 6", star: "M12 2l3.1 6.3 6.9 1-5 4.9 1.2 6.8L12 17.8 5.8 21 7 14.2 2 9.3l6.9-1z",
    grow: "M12 21V11M12 11c0-4 3-7 8-7 0 5-3 8-8 7zM12 14c0-3-3-6-8-6 0 4 3 7 8 6z", book: "M2 4h6a4 4 0 0 1 4 4v12a3 3 0 0 0-3-3H2zM22 4h-6a4 4 0 0 0-4 4v12a3 3 0 0 1 3-3h7z", help: "M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20M9.1 9a3 3 0 0 1 5.8 1c0 2-3 2.5-3 4M12 17.5h.01", print: "M6 9V3h12v6M6 18H3v-7a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v7h-3M6 14h12v7H6z",
    img: "M3 3h18v18H3zM8.5 10a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3M21 15l-5-5L5 21", link: "M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7", phone: "M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3 19.5 19.5 0 0 1-6-6 19.8 19.8 0 0 1-3-8.7A2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L8.1 9.9a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2z",
  };
  A.icon = (k, s = 20) => ({ __h: `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${P[k] || ""}"/></svg>` });

  /* Datas sempre no horário de Curitiba */
  const F = (o) => new Intl.DateTimeFormat("pt-BR", { timeZone: TZ, ...o });
  const fDay = F({ day: "2-digit" }), fMon = F({ month: "short" }), fWk = F({ weekday: "long" }), fWks = F({ weekday: "short" }), fT = F({ hour: "2-digit", minute: "2-digit" }), fD = F({ day: "2-digit", month: "2-digit", year: "numeric" });
  const iso = new Intl.DateTimeFormat("en-CA", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit" });
  A.day = (d) => iso.format(new Date(d));
  A.today = () => A.day(Date.now());
  const noon = (d) => new Date(d + "T12:00:00-03:00");
  A.diff = (d) => Math.round((noon(A.today()) - noon(String(d).slice(0, 10))) / 864e5); // dias atrás
  A.time = (d) => fT.format(new Date(d)).replace(":00", "h").replace(":", "h");
  A.dd = (d) => fDay.format(new Date(d));
  A.mon = (d) => fMon.format(new Date(d)).replace(".", "");
  A.date = (d) => (d ? fD.format(String(d).length === 10 ? noon(d) : new Date(d)) : "—");
  A.when = (d) => { const n = -A.diff(A.day(d)); const w = n === 0 ? "Hoje" : n === 1 ? "Amanhã" : n > 1 && n < 7 ? cap(fWk.format(new Date(d))) : `${cap(fWks.format(new Date(d)).replace(".", ""))}, ${A.dd(d)} ${A.mon(d)}`; return `${w} às ${A.time(d)}`; };
  A.ago = (d) => { if (!d) return "nunca"; const n = A.diff(String(d).length === 10 ? d : A.day(d)); return n <= 0 ? "hoje" : n === 1 ? "ontem" : n < 60 ? `há ${n} dias` : `há ${Math.floor(n / 30)} meses`; };
  A.toInput = (d) => (d ? A.day(d) + "T" + new Intl.DateTimeFormat("en-GB", { timeZone: TZ, hour: "2-digit", minute: "2-digit" }).format(new Date(d)) : "");
  A.fromInput = (v) => (v ? v + ":00-03:00" : "");
  const cap = (t) => t.charAt(0).toUpperCase() + t.slice(1);
  A.first = (n) => String(n || "").trim().split(/\s+/)[0] || "";
  A.short = (n) => { const p = String(n || "").trim().split(/\s+/); return p.length > 1 ? `${p[0]} ${p[p.length - 1]}` : p[0] || ""; };
  A.norm = (t) => String(t || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
  A.digits = (t) => String(t || "").replace(/\D/g, "");
  A.phoneMask = (v) => { const d = A.digits(v).slice(0, 11); return d.length <= 2 ? (d ? "(" + d : "") : d.length <= 6 ? `(${d.slice(0, 2)}) ${d.slice(2)}` : d.length <= 10 ? `(${d.slice(0, 2)}) ${d.slice(2, 6)}-${d.slice(6)}` : `(${d.slice(0, 2)}) ${d.slice(2, 7)}-${d.slice(7)}`; };
  A.cpfMask = (v) => A.digits(v).slice(0, 11).replace(/(\d{3})(\d)/, "$1.$2").replace(/(\d{3})(\d)/, "$1.$2").replace(/(\d{3})(\d{1,2})$/, "$1-$2");
  A.wa = (phone, text) => { let d = A.digits(phone); if (d.length <= 11) d = "55" + d; return `https://wa.me/${d}?text=${encodeURIComponent(text || "")}`; };
  A.gvvName = (g) => (g ? `GVV ${String(g.network || "misto").toUpperCase()} ${String(g.network_no ?? "?").padStart(2, "0")}` : ""); // mesmo nome do painel (gvvIdOf)

  A.TAGS = {
    verde: { n: "Firme", c: "#1FAE66", tip: "Está vindo. Celebre!" }, amarelo: { n: "Atenção", c: "#EAB308", tip: "Mande uma mensagem" },
    laranja: { n: "Esfriando", c: "#F97316", tip: "Ligue para a pessoa" }, vermelho: { n: "Ausente", c: "#E5344A", tip: "Marque uma visita" },
    azul: { n: "Sem registro", c: "#2B77E4", tip: "Ainda sem presença lançada. Inclua num GVV ou departamento" },
  };
  A.avatar = (name, thumb, size = 40) => {
    const ok = /^data:image\/(webp|jpeg);base64,/.test(thumb || "");
    const p = String(name || "?").trim().split(/\s+/); const i = (p[0]?.[0] || "") + (p.length > 1 ? p[p.length - 1][0] : "");
    return html`<span class="ag-av" style="width:${size}px;height:${size}px;font-size:${Math.round(size * 0.38)}px">${ok ? html`<img src="${thumb}" alt="" loading="lazy">` : i.toUpperCase()}</span>`;
  };

  A.toast = (msg, bad) => {
    let b = document.querySelector(".ag-toasts"); if (!b) { b = document.createElement("div"); b.className = "ag-toasts"; b.setAttribute("role", "status"); document.body.appendChild(b); }
    const t = document.createElement("div"); t.className = "ag-toast" + (bad ? " bad" : ""); t.textContent = msg; b.appendChild(t); setTimeout(() => t.remove(), bad ? 5500 : 3200);
  };
  A.errText = (e) => { const m = (e && e.message) || String(e || ""); return /fetch|network|load failed/i.test(m) ? "Sem internet agora. Tente de novo." : /schema cache|could not find the function/i.test(m) ? `Falta rodar no Supabase o arquivo ${/church_(cross|visit|family|gvv_options|app_crescer|app_visit)|visita_enviar/.test(m) ? "cruzamento-visitantes-2027-01-02.sql" : /church_(care|disc|train|app_grow|app_disc|app_course|app_lesson|member_journey)/.test(m) ? "cuidado-2027-01-02.sql" : "app-membro-2026-12-28.sql"}.` : m || "Não deu certo. Tente de novo."; };

  /* Cliques e formulários: <button data-a="nome" data-id="..."> chama H.nome(dataset, elemento) */
  A.on = (root, H) => {
    const run = async (fn, ...a) => { try { await fn(...a); } catch (e) { A.toast(A.errText(e), true); } };
    const click = (e) => { const b = e.target.closest("[data-a]"); if (!b || !root.contains(b) || b.disabled) return; const fn = H[b.dataset.a]; if (fn) { e.stopPropagation(); run(fn, b.dataset, b, e); } };
    const submit = async (e) => { const f = e.target.closest("form[data-f]"); if (!f) return; e.preventDefault(); const fn = H[f.dataset.f]; if (!fn) return; const b = f.querySelector("[type=submit]"); if (b) { if (b.disabled) return; b.disabled = true; } const d = {}; [...f.elements].forEach((x) => { if (x.name) { if (x.type === "radio") { if (x.checked) d[x.name] = x.value; } else d[x.name] = x.type === "checkbox" ? x.checked : x.value; } }); await run(fn, d, f); if (b && b.isConnected) b.disabled = false; };
    const change = (e) => { const c = e.target.closest("[data-c]"); if (c && H[c.dataset.c]) run(H[c.dataset.c], c.type === "checkbox" ? c.checked : c.value, c, e); };
    const input = (e) => { const c = e.target.closest("[data-i]"); if (c && H[c.dataset.i]) run(H[c.dataset.i], c.value, c); };
    root.addEventListener("click", click); root.addEventListener("submit", submit); root.addEventListener("change", change); root.addEventListener("input", input);
    return () => { root.removeEventListener("click", click); root.removeEventListener("submit", submit); root.removeEventListener("change", change); root.removeEventListener("input", input); };
  };
  A.modal = (title, body, H = {}, opt = {}) => {
    const w = document.createElement("div"); w.className = "ag ag-ov"; const back = document.activeElement;
    w.innerHTML = String(html`<div class="ag-modal ${opt.wide ? "wide" : ""}" role="dialog" aria-modal="true" aria-label="${title}" tabindex="-1"><header><h3>${title}</h3><button class="ag-ic" data-a="_x" aria-label="Fechar">${A.icon("x")}</button></header><div class="ag-mb">${body}</div></div>`);
    const key = (e) => { if (e.key === "Escape" && w === [...document.querySelectorAll(".ag-ov")].pop()) { e.stopPropagation(); m.close(); } };
    const m = { el: w, body: w.querySelector(".ag-mb"), set(b) { m.body.innerHTML = String(b); }, close() { if (!w.isConnected) return; w.remove(); document.removeEventListener("keydown", key, true); back && back.focus && back.focus(); opt.onClose && opt.onClose(); } };
    A.on(w, { ...H, _x: () => m.close() });
    w.addEventListener("mousedown", (e) => { if (e.target === w && !opt.sticky) m.close(); });
    document.addEventListener("keydown", key, true); document.body.appendChild(w); w.querySelector(".ag-modal").focus(); return m;
  };
  A.ask = (title, text, ok = "Confirmar", danger) => new Promise((res) => {
    let r = false; const m = A.modal(title, html`<p class="ag-p">${text}</p><div class="ag-acts"><button class="ag-b ghost" data-a="_x">Cancelar</button><button class="ag-b ${danger ? "red" : ""}" data-a="ok">${ok}</button></div>`, { ok: () => { r = true; m.close(); } }, { onClose: () => res(r) });
  });

  /* ---------- Foto: recorta quadrado e comprime ao máximo no próprio aparelho ---------- */
  const loadImg = (file) => new Promise((ok, no) => { const u = URL.createObjectURL(file), i = new Image(); i.onload = () => ok(i); i.onerror = () => { URL.revokeObjectURL(u); no(new Error("Não consegui abrir esta foto. Tente outra.")); }; i.src = u; });
  const toUrl = (c, type, q) => c.toDataURL(type, q);
  const bytes = (u) => Math.round((u.length - u.indexOf(",") - 1) * 0.75);
  const squeeze = (c, max) => { // WebP quando o aparelho sabe gravar; senão JPEG
    const type = toUrl(c, "image/webp", 0.5).startsWith("data:image/webp") ? "image/webp" : "image/jpeg";
    let u; for (const q of [0.72, 0.6, 0.5, 0.4, 0.3, 0.2]) { u = toUrl(c, type, q); if (bytes(u) <= max) break; } return u;
  };
  const crop = (img, x, y, s, size) => { const c = document.createElement("canvas"); c.width = c.height = size; const g = c.getContext("2d"); g.imageSmoothingQuality = "high"; g.fillStyle = "#fff"; g.fillRect(0, 0, size, size); g.drawImage(img, x, y, s, s, 0, 0, size, size); return c; };
  A.photo = async (file) => {
    if (!file) return null;
    const img = await loadImg(file), W = img.naturalWidth, H = img.naturalHeight, min = Math.min(W, H);
    if (min < 120) throw new Error("Foto pequena demais. Escolha uma maior.");
    let z = 1, cx = W / 2, cy = H > W ? H * 0.42 : H / 2; // retrato: rosto costuma ficar acima do meio
    return new Promise((res) => {
      let out = null;
      const m = A.modal("Ajuste a foto", html`<p class="ag-p">Arraste e aproxime até o rosto preencher o círculo.</p><div class="ag-crop"><canvas width="560" height="560"></canvas></div>
        <label class="ag-zoom">Aproximar<input type="range" min="1" max="4" step="0.02" value="1" data-i="zoom" aria-label="Aproximar a foto"></label>
        <div class="ag-acts"><button class="ag-b ghost" data-a="_x">Cancelar</button><button class="ag-b" data-a="use">Usar esta foto</button></div>`, {
        zoom: (v) => { z = +v; draw(); },
        use: () => { const [x, y, s] = box(); const photo = squeeze(crop(img, x, y, s, 360), 20000), thumb = squeeze(crop(img, x, y, s, 96), 3500); out = { photo, thumb, bytes: bytes(photo) }; m.close(); },
      }, { sticky: true, onClose: () => { URL.revokeObjectURL(img.src); res(out); } });
      const cv = m.el.querySelector("canvas"), g = cv.getContext("2d");
      const box = () => { const s = min / z; cx = Math.max(s / 2, Math.min(W - s / 2, cx)); cy = Math.max(s / 2, Math.min(H - s / 2, cy)); return [cx - s / 2, cy - s / 2, s]; };
      const draw = () => { const [x, y, s] = box(); g.fillStyle = "#fff"; g.fillRect(0, 0, 560, 560); g.drawImage(img, x, y, s, s, 0, 0, 560, 560); };
      let last = null;
      cv.addEventListener("pointerdown", (e) => { cv.setPointerCapture(e.pointerId); last = [e.clientX, e.clientY]; });
      cv.addEventListener("pointermove", (e) => { if (!last) return; const k = min / z / cv.clientWidth; cx -= (e.clientX - last[0]) * k; cy -= (e.clientY - last[1]) * k; last = [e.clientX, e.clientY]; draw(); });
      ["pointerup", "pointercancel"].forEach((k) => cv.addEventListener(k, () => { last = null; }));
      draw();
    });
  };
  /* Tirar foto na hora ou escolher do aparelho */
  A.pickPhoto = (camera) => new Promise((res, no) => {
    const i = document.createElement("input"); i.type = "file"; i.accept = "image/*"; if (camera) i.setAttribute("capture", "user"); i.style.display = "none"; document.body.appendChild(i);
    i.onchange = () => { const f = i.files[0]; i.remove(); A.photo(f).then(res, no); }; i.oncancel = () => { i.remove(); res(null); }; i.click();
  });
  /* Imagem da notícia: até 1080 px e ~150 KB */
  A.newsImage = async (file) => {
    const img = await loadImg(file), k = Math.min(1, 1080 / Math.max(img.naturalWidth, img.naturalHeight)), c = document.createElement("canvas");
    c.width = Math.round(img.naturalWidth * k); c.height = Math.round(img.naturalHeight * k); const g = c.getContext("2d"); g.fillStyle = "#fff"; g.fillRect(0, 0, c.width, c.height); g.drawImage(img, 0, 0, c.width, c.height); URL.revokeObjectURL(img.src);
    const u = squeeze(c, 150000), bin = atob(u.split(",")[1]), a = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) a[i] = bin.charCodeAt(i);
    const type = u.slice(5, u.indexOf(";")); return { blob: new Blob([a], { type }), type, ext: type === "image/webp" ? "webp" : "jpg" };
  };

  const base = (document.currentScript && document.currentScript.src) || location.origin + "/membro/comum.js";
  const scripts = {};
  A.script = (src) => (scripts[src] = scripts[src] || new Promise((ok, no) => { const s = document.createElement("script"); s.src = src; s.onload = ok; s.onerror = () => { delete scripts[src]; no(new Error("Não consegui carregar.")); }; document.head.appendChild(s); }));
  A.qr = async (text) => { if (!window.qrcode) await A.script(new URL("qrcode.js", base).href); const q = window.qrcode(0, "M"); q.addData(text); q.make(); return { __h: q.createSvgTag({ cellSize: 8, margin: 2, scalable: true }) }; };

  A.MEDIA_AREAS = { video: "Vídeo", edicao: "Edição", fotografia: "Fotografia", storys: "Storys", criacao: "Criação", telao: "Telão", corte: "Corte", transmissao: "Transmissão", letra: "Letra", camera1: "Câmera 1", camera2: "Câmera 2", camera3: "Câmera 3", grua: "Grua" };
  A.APP_URL = "https://cadastroadveccuritiba.site/membro/";
  A.rpc = (sb) => async (fn, args) => { const { data, error } = await sb.rpc(fn, args || {}); if (error) throw error; return data; };
})();
