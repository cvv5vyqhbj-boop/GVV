/* App do membro ADVEC Curitiba. Sem build. Regras de acesso ficam no banco (church_app_*). */
(() => {
  const A = window.Advec, { html, icon } = A, $ = (s) => document.querySelector(s);
  const EMAIL = (cpf) => `${A.digits(cpf)}@membro.cadastroadveccuritiba.site`;
  const sb = supabase.createClient("https://ctchnsskqaouihvdjlhv.supabase.co", "sb_publishable_bhywhFW2ArOtysW4hBTmgg_-uMC1Op_", { auth: { storageKey: "advec-membro", detectSessionInUrl: false } });
  const rpc = A.rpc(sb), CACHE = "advec-membro-inicio", PHOTO = "advec-membro-foto";
  let H = null, media = [], tab = "inicio", mode = "entrar", unmount = null, offline = false, loadedAt = 0, mediaOpen = false, mediaStatus = "", big = {};

  /* QR do evento: /membro/?e=<evento>&c=<código>. Guarda até a pessoa entrar. */
  const qs = new URLSearchParams(location.search);
  if (qs.get("c")) { sessionStorage.setItem("checkin", JSON.stringify({ e: qs.get("e"), c: qs.get("c") })); history.replaceState(null, "", location.pathname); }

  /* ---------- Entrada ---------- */
  const auth = (err) => {
    document.body.className = "ag"; const nw = mode === "codigo";
    $("#app").innerHTML = String(html`<div class="auth"><div class="brand">ADVEC <i>Curitiba</i></div>
      ${nw ? html`<h1>Criar <i>senha</i></h1><p>Use o código que a secretaria mandou no seu WhatsApp.</p>` : html`<h1>App do <i>membro</i></h1><p>Notícias, agenda, escalas e check-in da nossa igreja.</p>`}
      <form class="ag-f" data-f="${nw ? "codigo" : "entrar"}"><label class="fl">CPF<input class="ag-in" name="cpf" inputmode="numeric" autocomplete="username" placeholder="000.000.000-00" data-i="cpf" required></label>
        ${nw && html`<label class="fl">Código<input class="ag-in" name="code" autocapitalize="characters" autocomplete="one-time-code" maxlength="12" required></label>`}
        <label class="fl">${nw ? "Crie uma senha" : "Senha"}<input class="ag-in" type="password" name="password" autocomplete="${nw ? "new-password" : "current-password"}" minlength="6" required></label>
        <label class="ag-ck"><input type="checkbox" data-c="see"><span>Mostrar senha</span></label>
        ${err && html`<p class="err" role="alert">${err}</p>`}<button class="ag-b lime" type="submit">${nw ? "Criar senha e entrar" : "Entrar"}</button></form>
      <div class="alt">${nw ? html`<button class="ag-b ghost" data-a="mode" data-m="entrar">Já tenho senha</button>` : html`<button class="ag-b ghost" data-a="mode" data-m="codigo">Tenho um código</button><button class="ag-b ghost" data-a="forgot">Esqueci a senha</button><a class="ag-b ghost" href="/?p=ficha">Ainda não fiz minha ficha</a>`}</div></div>`);
  };
  const enter = async (cpf, password) => {
    const { error } = await sb.auth.signInWithPassword({ email: EMAIL(cpf), password });
    if (error) throw new Error(/invalid/i.test(error.message) ? "CPF ou senha não confere. Se sua ficha ainda não foi aprovada, aguarde a secretaria." : /rate|many/i.test(error.message) ? "Muitas tentativas. Espere um minuto." : A.errText(error));
    tab = "inicio"; await load();
  };
  const keepAuth = async (d, fn) => { try { await fn(); } catch (e) { auth(A.errText(e)); const i = $("[name=cpf]"); if (i) i.value = d.cpf; const c = $("[name=code]"); if (c) c.value = d.code || ""; } };

  /* ---------- Dados ---------- */
  const load = async () => {
    if (!H) $("#app").innerHTML = '<p class="ag-load">Carregando…</p>';
    try { const h = await rpc("church_app_home"); if (!h.me) { await leave(); mode = "entrar"; return auth("Seu cadastro não está ativo. Fale com a secretaria."); } H = h; offline = false; loadedAt = Date.now(); try { localStorage.setItem(CACHE, JSON.stringify(h)); } catch (_) {} }
    catch (e) { if (!/internet/.test(A.errText(e))) throw e; const c = localStorage.getItem(CACHE); if (!H && !c) throw e; H = H || JSON.parse(c); offline = true; }
    draw(); loadMedia(); pending();
  };
  const boot = async () => { try { await load(); } catch (e) { $("#app").innerHTML = String(html`<div class="auth"><p class="err">${A.errText(e)}</p><div class="alt"><button class="ag-b" data-a="retry">Tentar de novo</button><button class="ag-b ghost" data-a="out">Sair</button></div></div>`); } };
  const leave = async () => { localStorage.removeItem(CACHE); localStorage.removeItem(PHOTO); big = {}; mediaOpen = false; mediaStatus = ""; sessionStorage.removeItem("checkin"); H = null; media = []; if (unmount) { unmount(); unmount = null; } await sb.auth.signOut({ scope: "local" }).catch(() => {}); };
  const pending = async () => { const s = sessionStorage.getItem("checkin"); if (!s || offline) return; sessionStorage.removeItem("checkin"); const p = JSON.parse(s); try { await doCheck(/^[0-9a-f-]{36}$/i.test(p.e || "") ? p.e : null, p.c); } catch (e) { A.toast(A.errText(e), true); } };
  const doCheck = async (e, c) => { const r = await rpc("church_app_checkin", { p_event: e, p_code: c }); A.toast(`Presença confirmada: ${r.title}`); await load(); };

  /* Escalas da mídia (mesmo banco) */
  const loadMedia = async () => {
    if (offline) return;
    try { const r = await rpc("midia_my_shifts"); media = r.shifts || []; mediaOpen = !!r.open; mediaStatus = r.status || ""; if ((tab === "escalas" || tab === "inicio" || tab === "deptos") && !document.querySelector(".ag-ov")) draw(); }
    catch (_) {} // sem a mídia o app continua normal
  };
  /* Foto grande: só baixa quando a pessoa abre o perfil, e fica guardada no aparelho */
  const bigPhoto = async () => {
    const v = H.me.photo_at; if (!v || big.v === v) return;
    try { big = JSON.parse(localStorage.getItem(PHOTO) || "{}"); if (big.v !== v) { if (offline) return; big = { v, src: await rpc("church_app_photo") }; localStorage.setItem(PHOTO, JSON.stringify(big)); } const i = $(".photo img"); if (i && big.src) i.src = big.src; } catch (_) {}
  };

  /* ---------- Pedaços ---------- */
  const ev = (e) => html`<div class="ev"><div class="dt"><b>${A.dd(e.starts_at)}</b><small>${A.mon(e.starts_at)}</small></div><div class="g"><b>${e.title}</b><small>${A.when(e.starts_at)}${e.place ? ` · ${e.place}` : ""}</small>${e.dept && html`<small><i class="ag-dot" style="--dc:${e.color};width:9px;height:9px"></i> ${e.dept}</small>`}${e.description && html`<button class="lnk" data-a="ev" data-id="${e.id}">Ver detalhes</button>`}</div>${e.checked ? html`<span class="ag-chip ok">${icon("check", 14)} Presente</span>` : e.open && html`<button class="ag-b lime sm" data-a="check" data-id="${e.id}">Check-in</button>`}</div>`;
  const scale = (s) => html`<div class="cream" style="margin-bottom:12px"><small style="font-weight:700">${A.when(s.starts_at)}${s.place ? ` · ${s.place}` : ""}</small><h2>${s.title}</h2><p><b>${s.dept}</b>${s.func ? ` · ${s.func}` : ""}</p><div class="acts">${s.status === "confirmado" ? html`<b style="display:flex;gap:6px;align-items:center;color:#0f6b3c">${icon("check", 18)} Você confirmou</b><button class="ag-b ghost sm" data-a="no" data-id="${s.id}">Não vou poder</button>` : s.status === "recusado" ? html`<b style="color:#a3172b">Você avisou que não pode</b><button class="ag-b ghost sm" data-a="yes" data-id="${s.id}">Agora posso</button>` : html`<button class="ag-b" data-a="yes" data-id="${s.id}">Vou servir</button><button class="ag-b ghost" data-a="no" data-id="${s.id}">Não posso</button>`}</div></div>`;
  const mscale = (m) => html`<div class="cream" style="margin-bottom:12px"><small style="font-weight:700">${A.date(m.events.event_date)}</small><h2>${m.events.title}</h2><p><b>Mídia</b> · ${A.MEDIA_AREAS[m.role] || A.MEDIA_AREAS[m.area] || m.role || m.area || ""}${m.volunteer_confirmed_at ? " · confirmado" : m.status === "proposto" ? " · proposta" : ""}</p><div class="acts"><a class="ag-b ghost sm" href="https://midiaadvec.site/?como=membro">Abrir na mídia</a></div></div>`;
  const post = (p) => html`<article class="card post">${p.image_url && html`<img src="${p.image_url}" alt="" loading="lazy">`}<div class="in"><div class="meta">${p.pinned && html`<span class="ag-chip wait">Fixada</span>`}<span>${p.dept || "ADVEC Curitiba"} · ${A.ago(p.created_at)}</span></div><h3>${p.title}</h3>${p.body && html`<p class="txt cut">${p.body}</p><button class="lnk" data-a="full" ${{ __h: p.body.length > 260 || p.body.split("\n").length > 6 ? "" : "hidden" }}>Ler tudo</button>`}
    <div class="bar"><button data-a="like" data-id="${p.id}" class="${p.liked ? "on" : ""}" aria-pressed="${String(p.liked)}" aria-label="Curtir">${icon("heart", 18)} ${p.likes || ""}</button>${p.comments_on && html`<button data-a="com" data-id="${p.id}" aria-label="Comentários">${icon("chat", 18)} ${p.comments || "Comentar"}</button>`}${/^https?:\/\//i.test(p.link || "") && html`<a href="${p.link}" target="_blank" rel="noopener">${icon("link", 18)} Abrir</a>`}</div></div></article>`;
  const last = (s) => (H.history.find((h) => h.side === s) || {}).day;
  const myDepts = () => H.departments.filter((d) => d.status === "ativo"), leads = () => H.departments.some((d) => d.role === "lider" && d.status === "ativo");

  /* ---------- Telas ---------- */
  const T = {
    inicio: () => { const now = H.events.filter((e) => e.open), next = H.events.filter((e) => !e.open).slice(0, 3), ask = H.scales.filter((s) => s.status === "pendente"), nserv = H.scales.find((s) => s.status === "confirmado"), g = H.gvv, bday = (H.me.birth_date || "").slice(5) === A.today().slice(5);
      return html`<h1 class="hi">Paz, ${A.first(H.me.full_name)}!</h1>${bday && html`<div class="now"><h2>Feliz aniversário!</h2><p style="margin:0">A ADVEC Curitiba celebra sua vida hoje.</p></div>`}
        ${now.map((e) => e.checked ? html`<div class="now done"><h2>${e.title}</h2><p>Presença confirmada. Que bom ter você aqui!</p></div>` : html`<div class="now"><b>Acontecendo agora</b><h2>${e.title}</h2><p>${A.when(e.starts_at)}${e.place ? ` · ${e.place}` : ""}</p><button class="ag-b" data-a="check" data-id="${e.id}">${icon("check")} Fazer check-in</button></div>`)}
        ${ask.length > 0 && html`<h2 class="h">Você foi escalado</h2>${ask.map(scale)}`}
        ${!ask.length && (nserv || media[0]) && html`<h2 class="h">Sua próxima escala</h2>${nserv && (!media[0] || A.day(nserv.starts_at) <= media[0].events.event_date) ? scale(nserv) : mscale(media[0])}`}
        <h2 class="h">Próximos eventos <button data-a="tab" data-t="agenda">Ver agenda</button></h2><div class="card">${next.length ? next.map(ev) : html`<p class="empty">Nada marcado por enquanto.</p>`}</div>
        ${!g && html`<div class="card" style="margin-top:14px"><b style="font-size:18px">Você ainda não está num GVV</b><p class="ag-p" style="margin:4px 0 12px">GVV é o grupo que se reúne nas casas toda semana. Ache um perto de você.</p><a class="ag-b" href="https://gvvadveccuritiba.online/?p=mapa" target="_blank" rel="noopener">Ver GVVs no mapa</a></div>`}
        <h2 class="h">Notícias</h2>${H.posts.length ? H.posts.map(post) : html`<div class="card"><p class="empty">Nenhuma notícia ainda.</p></div>`}`; },
    agenda: () => { const by = {}; H.events.forEach((e) => { const k = new Intl.DateTimeFormat("pt-BR", { month: "long", timeZone: "America/Sao_Paulo" }).format(new Date(e.starts_at)); (by[k] = by[k] || []).push(e); });
      return html`<h1 class="hi">Agenda</h1><button class="ag-b lime" style="width:100%;min-height:50px" data-a="check">${icon("check")} Tenho o código do check-in</button>${Object.entries(by).map(([m, l]) => html`<h2 class="h">${m}</h2><div class="card">${l.map(ev)}</div>`)}${!H.events.length && html`<div class="card" style="margin-top:16px"><p class="empty">Nenhum evento marcado.</p></div>`}`; },
    escalas: () => { const all = [...H.scales.map((s) => [A.day(s.starts_at), scale(s)]), ...media.map((m) => [m.events.event_date, mscale(m)])].sort((a, b) => a[0].localeCompare(b[0]));
      return html`<h1 class="hi">Minhas escalas</h1>${all.length ? all.map((x) => x[1]) : html`<div class="card"><p class="empty">Você não está em nenhuma escala agora. ${myDepts().length ? "" : "Entre num departamento para servir."}</p></div>`}
        <h2 class="h">Dias que não posso</h2><div class="card"><p class="ag-p">Avise antes: quem monta a escala vê e chama outra pessoa.</p><form data-f="away" style="display:flex;gap:8px"><input class="ag-in" type="date" name="day" min="${A.today()}" required aria-label="Dia"><button class="ag-b" type="submit">Avisar</button></form><div class="days">${H.unavailable.map((d) => html`<span class="ag-chip">${A.date(d)}<button data-a="unaway" data-d="${d}" aria-label="Tirar ${A.date(d)}" style="background:none;border:0;padding:5px;display:grid">${icon("x", 14)}</button></span>`)}</div></div>`; },
    deptos: () => { const row = (d) => html`<button class="ag-dept" style="--dc:${d.color}" data-a="dept" data-id="${d.id}"><b><i class="ag-dot"></i>${d.name}</b><small>${d.status === "pendente" ? "Pedido enviado, aguardando o líder" : d.role === "lider" ? "Você lidera" : d.func || (d.n === 1 ? "1 pessoa" : `${d.n} pessoas`)}</small></button>`, mine = H.departments.filter((d) => d.status), rest = H.departments.filter((d) => !d.status);
      return html`<h1 class="hi">Departamentos</h1>${leads() && html`<button class="ag-b lime" style="width:100%;min-height:50px;margin-bottom:6px" data-a="tab" data-t="gerir">Gerir meu departamento</button>`}<div class="cream" style="margin:12px 0"><h2>Mídia</h2><p>${mediaOpen ? "Escala, trocas, agenda e pedidos de arte." : mediaStatus === "pendente" ? "Seu pedido para servir está com a liderança." : "Vídeo, foto, transmissão, criação. Quer ajudar?"}</p><div class="acts"><a class="ag-b sm" href="https://midiaadvec.site/?como=membro">${mediaOpen ? "Abrir a mídia" : mediaStatus === "pendente" ? "Ver meu pedido" : "Quero servir na mídia"}</a></div></div><h2 class="h">Os meus</h2>${mine.length ? html`<div class="ag-dgrid">${mine.map(row)}</div>` : html`<div class="card"><p class="empty">Você ainda não está em nenhum. Toque num departamento abaixo e peça para entrar.</p></div>`}${rest.length > 0 && html`<h2 class="h">Onde posso servir</h2><div class="ag-dgrid">${rest.map(row)}</div>`}`; },
    perfil: () => { const m = H.me, g = H.gvv, S = (l, k) => html`<div class="${last(k) && A.diff(last(k)) <= 20 ? "y" : ""}"><b>${l}</b><small>${last(k) ? A.ago(last(k)) : "sem registro"}</small></div>`;
      return html`<button class="photo" data-a="photo" aria-label="Trocar foto">${A.avatar(m.full_name, big.v === m.photo_at && big.src || m.photo, 124)}</button><h1 class="hi" style="text-align:center;margin-bottom:4px">${m.full_name}</h1><p style="text-align:center;margin:0 0 18px"><button class="lnk" data-a="photo">${m.photo ? "Trocar foto" : "Pôr foto"}</button></p>
        <h2 class="h">Minha caminhada</h2><div class="sides">${S("Igreja", "igreja")}${S("GVV", "gvv")}${S("Departamento", "depto")}</div>
        <h2 class="h">Meu GVV</h2><div class="card">${g ? html`<b style="font-size:18px">${A.gvvName(g)}</b><p class="ag-p" style="margin:4px 0 0">${g.role === "participante" ? "" : `Você é ${g.role}. `}${[g.day, g.time].filter(Boolean).join(" às ")}${g.address ? html`<br>${g.address}` : ""}${g.leader && g.role !== "líder" ? html`<br>Líder: ${g.leader}` : ""}</p>${g.leader_phone && g.role !== "líder" && html`<a class="ag-b sm" style="margin-top:12px" target="_blank" rel="noopener" href="${A.wa(g.leader_phone, `Olá, ${A.first(g.leader)}! Sou ${m.full_name}, do seu GVV.`)}">${icon("chat", 16)} Falar com o líder</a>`}` : html`<p class="empty">Você ainda não está ligado a um GVV. Fale com a secretaria ou veja o mapa.</p><a class="ag-b sm" href="https://gvvadveccuritiba.online/?p=mapa" target="_blank" rel="noopener">Ver mapa</a>`}</div>
        <h2 class="h">Meu contato <button data-a="edit">Alterar</button></h2><div class="card">${m.mobile}<br>${m.email}<br>${[m.street, m.number, m.complement].filter(Boolean).join(", ")}<br>${[m.neighborhood, m.city, m.uf].filter(Boolean).join(", ")}</div>
        <h2 class="h">Últimas presenças</h2><div class="card">${H.history.length ? H.history.slice(0, 8).map((h) => html`<div class="ev"><div class="g"><b>${h.label}</b><small>${A.date(h.day)}</small></div></div>`) : html`<p class="empty">Suas presenças aparecem aqui depois do primeiro check-in.</p>`}</div>
        <div class="acts" style="margin-top:24px;justify-content:center"><button class="ag-b ghost" data-a="pass">Trocar senha</button><button class="ag-b ghost" data-a="out">${icon("out", 18)} Sair</button></div>`; },
    gerir: () => html`<button class="lnk" data-a="tab" data-t="deptos" style="display:inline-flex;align-items:center;gap:4px;margin-bottom:8px">${icon("back", 18)} Voltar</button><div id="gerir"></div>`,
  };
  const TABS = [["inicio", "Início", "home"], ["agenda", "Agenda", "cal"], ["escalas", "Escalas", "list"], ["deptos", "Deptos", "users"], ["perfil", "Perfil", "user"]];
  const draw = (top) => {
    if (tab === "gerir" && unmount && !top) return; if (unmount) { unmount(); unmount = null; }
    document.body.className = "ag"; const wait = H.scales.filter((s) => s.status === "pendente").length, on = tab === "gerir" ? "deptos" : tab;
    $("#app").innerHTML = String(html`<header class="top"><div><div class="brand">ADVEC <i>Curitiba</i></div><button class="me" data-a="tab" data-t="perfil" aria-label="Meu perfil">${A.avatar(H.me.full_name, H.me.photo, 40)}</button></div></header>${offline && html`<div class="off">Sem internet. Mostrando o que foi salvo.</div>`}<main class="${tab === "gerir" ? "wide" : ""}">${T[tab]()}</main>
      <nav class="tabs" aria-label="Menu"><div>${TABS.map(([k, l, i]) => html`<button data-a="tab" data-t="${k}" class="${on === k ? "on" : ""}" ${{ __h: on === k ? 'aria-current="page"' : "" }}>${icon(i, 23)}<span>${l}</span>${k === "escalas" && wait > 0 && html`<span class="dot">${wait}</span>`}</button>`)}</div></nav>`);
    if (tab === "gerir") unmount = A.gestao($("#gerir"), { sb }); if (tab === "perfil") bigPhoto(); if (top) scrollTo(0, 0);
  };

  /* ---------- Ações ---------- */
  const answer = async (id, ok, why) => { await rpc("church_app_scale_answer", { p_scale: id, p_ok: ok, p_reason: why || "" }); A.toast(ok ? "Confirmado. Obrigado por servir!" : "Avisado. A liderança vai ver."); await load(); };
  A.on(document.body, {
    retry: boot, tab: (d) => { tab = d.t; draw(true); if (Date.now() - loadedAt > 60000) load().catch(() => {}); }, mode: (d) => { mode = d.m; auth(); }, cpf: (v, i) => { i.value = A.cpfMask(v); }, see: (v) => { $("[name=password]").type = v ? "text" : "password"; },
    entrar: (d) => keepAuth(d, () => enter(d.cpf, d.password)),
    codigo: (d) => keepAuth(d, async () => { const r = await rpc("church_app_activate", { p_cpf: d.cpf, p_code: d.code, p_password: d.password }); if (!r.ok) throw new Error(r.error); await enter(d.cpf, d.password); }),
    forgot: () => A.modal("Esqueci a senha", html`<p class="ag-p">Peça um código novo à secretaria da igreja. Ela manda no seu WhatsApp. Depois toque em “Tenho um código” e crie outra senha.</p>`),
    out: async () => { await leave(); mode = "entrar"; auth(); },
    yes: (d) => answer(d.id, true),
    no: (d) => { const m = A.modal("Não vou poder", html`<form class="ag-f" data-f="go"><label class="fl">Motivo (opcional)<input class="ag-in" name="why" maxlength="200" placeholder="Ex.: viagem, trabalho"></label><button class="ag-b" type="submit">Avisar a liderança</button></form>`, { go: async (v) => { await answer(d.id, false, v.why); m.close(); } }); },
    check: (d) => { const e = H.events.find((x) => x.id === d.id); const m = A.modal("Check-in", html`<p class="ag-p">${e ? html`<b style="color:var(--fg)">${e.title}</b><br>` : ""}Digite os 4 números que estão na tela da igreja, ou aponte a câmera do celular para o QR.</p><form class="ag-f" data-f="go"><input class="ag-in codein" name="code" inputmode="numeric" pattern="[0-9]{4}" maxlength="4" required autocomplete="off" aria-label="Código de 4 números"><button class="ag-b lime" type="submit" style="min-height:50px">Confirmar presença</button></form>`, { go: async (v) => { await doCheck(d.id || null, v.code); m.close(); } }); m.el.querySelector("input").focus(); },
    ev: (d) => { const e = H.events.find((x) => x.id === d.id); A.modal(e.title, html`<p class="ag-p">${A.when(e.starts_at)}${e.place ? ` · ${e.place}` : ""}</p><p style="white-space:pre-wrap;margin:0">${e.description}</p>`); },
    away: async (d) => { await rpc("church_app_unavailable", { p_day: d.day, p_on: true }); A.toast("Dia avisado."); await load(); }, unaway: async (d) => { await rpc("church_app_unavailable", { p_day: d.d, p_on: false }); await load(); },
    full: (_, b) => { b.previousElementSibling.classList.remove("cut"); b.remove(); },
    like: async (d, b) => { const p = H.posts.find((x) => x.id === d.id); const on = !p.liked; await rpc("church_app_like", { p_post: p.id, p_on: on }); p.liked = on; p.likes += on ? 1 : -1; b.classList.toggle("on", on); b.setAttribute("aria-pressed", String(on)); b.innerHTML = String(html`${icon("heart", 18)} ${p.likes || ""}`); },
    com: (d) => A.comments(rpc, d.id, true, load),
    dept: async (d) => { const x = H.departments.find((q) => q.id === d.id), r = await rpc("church_app_dept_page", { p_dept: d.id }), es = H.events.filter((e) => e.dept_id === d.id);
      const m = A.modal(x.name, html`${x.description && html`<p class="ag-p">${x.description}</p>`}${x.status === "pendente" ? html`<p class="ag-chip wait">Pedido enviado. O líder vai responder.</p>` : !x.status && html`<button class="ag-b lime" data-a="join" style="width:100%">Quero participar</button>`}${es.length > 0 && html`<h4 class="ag-sec">Próximos</h4>${es.slice(0, 5).map((e) => html`<div class="ev"><div class="g"><b>${e.title}</b><small>${A.when(e.starts_at)}</small></div></div>`)}`}
        <h4 class="ag-sec">${r.inside && !r.only_leaders ? "Pessoas" : "Liderança"}</h4>${r.people.length ? html`<div class="ag-list">${r.people.map((p) => html`<div class="ag-row" style="padding:9px 0">${A.avatar(p.name, p.thumb, 42)}<span class="g"><b>${A.short(p.name)}</b><small>${[p.role === "lider" ? "Líder" : "", p.func].filter(Boolean).join(" · ")}</small></span></div>`)}</div>` : html`<p class="ag-p">Ainda sem líder no sistema.</p>`}${r.auto && html`<p class="ag-p">Você entrou aqui pela sua idade.</p>`}${x.status && !r.auto && html`<div class="ag-acts"><button class="ag-b ghost" data-a="quit">${x.status === "pendente" ? "Cancelar pedido" : "Sair do departamento"}</button></div>`}`, {
        join: async () => { await rpc("church_app_dept", { p_dept: d.id, p_on: true }); m.close(); A.toast("Pedido enviado ao líder."); await load(); },
        quit: async () => { if (x.status === "ativo" && !(await A.ask("Sair do departamento?", `Para voltar a ${x.name}, o líder precisa aceitar de novo.`, "Sair", true))) return; await rpc("church_app_dept", { p_dept: d.id, p_on: false }); m.close(); await load(); } }); },
    photo: () => { const m = A.modal("Sua foto", html`<p class="ag-p">Rosto de frente, sem óculos escuros nem boné.</p><div class="ag-f"><button class="ag-b lime" data-a="cam">${icon("cam")} Tirar foto agora</button><button class="ag-b ghost" data-a="gal">${icon("img")} Escolher do celular</button></div>`, { cam: () => go(true), gal: () => go(false) }); const go = async (c) => { const p = await A.pickPhoto(c); if (!p) return; await rpc("church_app_update", { p: { photo: p.photo, thumb: p.thumb } }); m.close(); A.toast("Foto salva."); await load(); }; },
    edit: () => { const f = H.me, I = (k, l, x = "") => html`<label class="fl">${l}<input class="ag-in" name="${k}" value="${f[k] || ""}" ${{ __h: x }}></label>`;
      const m = A.modal("Meu contato", html`<form class="ag-f" data-f="go">${I("mobile", "Celular (WhatsApp)", 'inputmode="tel" required')}${I("email", "E-mail", 'type="email" required')}<div class="two">${I("cep", "CEP", 'inputmode="numeric" maxlength="9" data-c="cep"')}${I("number", "Número")}</div>${I("street", "Rua")}${I("complement", "Complemento")}${I("neighborhood", "Bairro")}<div class="two">${I("city", "Cidade")}${I("uf", "Estado", 'maxlength="2"')}</div><p class="ag-p" style="margin:0">Nome, CPF e batismo só a secretaria altera.</p><button class="ag-b" type="submit">Salvar</button></form>`, {
        cep: async (v) => { const c = A.digits(v); if (c.length !== 8) return; const r = await fetch(`https://viacep.com.br/ws/${c}/json/`).then((x) => x.json()).catch(() => null); if (r && !r.erro) { const E = m.el.querySelector("form").elements; E.street.value = r.logradouro || E.street.value; E.neighborhood.value = r.bairro || E.neighborhood.value; E.city.value = r.localidade; E.uf.value = r.uf; } },
        go: async (v) => { await rpc("church_app_update", { p: v }); m.close(); A.toast("Contato salvo."); await load(); } }); },
    pass: () => { const m = A.modal("Trocar senha", html`<form class="ag-f" data-f="go"><label class="fl">Nova senha (mínimo 6)<input class="ag-in" type="password" name="p" minlength="6" autocomplete="new-password" required></label><label class="fl">Repita<input class="ag-in" type="password" name="q" minlength="6" autocomplete="new-password" required></label><button class="ag-b" type="submit">Salvar senha</button></form>`, { go: async (v) => { if (v.p !== v.q) throw new Error("As senhas não são iguais."); const { error } = await sb.auth.updateUser({ password: v.p }); if (error) throw new Error(/different|same/i.test(error.message) ? "Escolha uma senha diferente da atual." : /weak|pwned/i.test(error.message) ? "Senha fácil demais. Escolha outra." : A.errText(error)); m.close(); A.toast("Senha trocada."); } }); },
  });

  document.addEventListener("visibilitychange", () => { if (!document.hidden && H && Date.now() - loadedAt > 60000 && !document.querySelector(".ag-ov") && !/INPUT|TEXTAREA|SELECT/.test(document.activeElement.tagName)) load().catch(() => {}); });
  addEventListener("online", () => H && load().catch(() => {}));
  if ("serviceWorker" in navigator) navigator.serviceWorker.register("/membro/sw.js", { scope: "/membro/" }).catch(() => {});
  sb.auth.getSession().then(({ data }) => (data.session ? boot() : auth())).catch(() => auth());
})();
