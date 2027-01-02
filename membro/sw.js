/* App do membro: abre sem internet. Rede primeiro; cache só quando a rede falha. Dados do Supabase nunca passam por aqui. */
const V = "advec-membro-8";
const FILES = ["/membro/", "/membro/ui.css?v=8", "/membro/app.css?v=8", "/membro/comum.js?v=8", "/membro/gestao.js?v=8", "/membro/cuidado.js?v=8", "/membro/cruzar.js?v=8", "/membro/ajuda.js?v=8", "/membro/app.js?v=8", "/membro/qrcode.js"];
self.addEventListener("install", (e) => { e.waitUntil(caches.open(V).then((c) => c.addAll(FILES)).catch(() => {}).then(() => self.skipWaiting())); });
self.addEventListener("activate", (e) => { e.waitUntil(caches.keys().then((k) => Promise.all(k.filter((x) => x.startsWith("advec-membro-") && x !== V).map((x) => caches.delete(x)))).then(() => self.clients.claim())); });
self.addEventListener("fetch", (e) => {
  const u = new URL(e.request.url), ok = u.origin === location.origin || /^(cdn\.jsdelivr\.net|fonts\.(googleapis|gstatic)\.com)$/.test(u.hostname);
  if (e.request.method !== "GET" || !ok) return;
  const key = e.request.mode === "navigate" ? "/membro/" : e.request;
  e.respondWith(fetch(e.request).then((r) => { if (r.ok || r.type === "opaque") { const c = r.clone(); caches.open(V).then((x) => x.put(key, c)).catch(() => {}); } return r; }).catch(async () => (await caches.match(key)) || Response.error()));
});
