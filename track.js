/* Rastreador do Pacote de Jogos de Natal — anônimo (sem nome, e-mail ou telefone). */
(function () {
  'use strict';
  // >>> PREENCHA depois de criar o projeto no Supabase (Project Settings > API)
  var CFG = { url: 'https://aotwrwhpmcelxemdsete.supabase.co', key: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImFvdHdyd2hwbWNlbHhlbWRzZXRlIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTYwNDk2OTMsImV4cCI6MjExMTYyNTY5M30.cfOVCVdpuKes5M8I3j1JG6K9yQG_k_jZKMlYZRRUyRU', checkoutHost: 'pay.cakto.com.br' };
  if (CFG.url.indexOf('http') !== 0) return;                       // ainda não configurado: não faz nada
  if (navigator.webdriver || /bot|crawl|spider|headless|lighthouse/i.test(navigator.userAgent)) return;
  if (/[?&]notrack=1/.test(location.search)) { try { localStorage.setItem('pn_off', '1'); } catch (e) {} }
  try { if (localStorage.getItem('pn_off') === '1') return; } catch (e) {}     // seus próprios acessos: abra o site com ?notrack=1 uma vez

  function rid() { return (Date.now().toString(36) + Math.random().toString(36).slice(2, 10) + Math.random().toString(36).slice(2, 6)); }
  function store(k, v, area) { try { var s = window[area || 'localStorage']; if (v === undefined) return s.getItem(k); s.setItem(k, v); } catch (e) { return null; } }

  var visitor = store('pn_v') || rid(); store('pn_v', visitor);
  var session = store('pn_s', undefined, 'sessionStorage') || rid(); store('pn_s', session, 'sessionStorage');

  // ---- UTMs: guarda a origem do primeiro acesso e usa nas próximas páginas
  var q = new URLSearchParams(location.search), U = {};
  ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term'].forEach(function (k) { if (q.get(k)) U[k] = q.get(k).slice(0, 100); });
  if (q.get('fbclid') && !U.utm_source) U.utm_source = 'facebook';
  if (Object.keys(U).length) store('pn_utm', JSON.stringify(U)); else { try { U = JSON.parse(store('pn_utm') || '{}'); } catch (e) { U = {}; } }

  var ua = navigator.userAgent;
  var device = /Mobi|Android|iPhone/i.test(ua) ? 'celular' : (/iPad|Tablet/i.test(ua) ? 'tablet' : 'computador');
  var browser = /Edg\//.test(ua) ? 'Edge' : /OPR\//.test(ua) ? 'Opera' : /Chrome\//.test(ua) ? 'Chrome' : /Firefox\//.test(ua) ? 'Firefox' : /Safari\//.test(ua) ? 'Safari' : 'Outro';
  if (/FBAN|FBAV|Instagram/i.test(ua)) browser = 'Navegador do Instagram/Facebook';
  var os = /Android/.test(ua) ? 'Android' : /iPhone|iPad/.test(ua) ? 'iOS' : /Windows/.test(ua) ? 'Windows' : /Mac OS/.test(ua) ? 'macOS' : 'Outro';
  var ref = document.referrer && document.referrer.indexOf(location.host) < 0 ? document.referrer.slice(0, 300) : '';
  var page = location.pathname.replace(/\/index\.html$/, '/') || '/';

  // ---- fila e envio em lote
  var queue = [], sent = 0;
  function ev(type, name, value, data) {
    queue.push({ visitor_id: visitor, session_id: session, type: type, name: name || null, value: value == null ? null : value, page: page,
      utm_source: U.utm_source || null, utm_medium: U.utm_medium || null, utm_campaign: U.utm_campaign || null, utm_content: U.utm_content || null,
      utm_term: U.utm_term || null, referrer: ref || null, device: device, browser: browser, os: os, screen: screen.width + 'x' + screen.height, data: data || null });
    if (queue.length >= 8) flush();
  }
  function flush() {
    if (!queue.length || sent > 400) return;
    var body = JSON.stringify(queue); sent += queue.length; queue = [];
    try {
      fetch(CFG.url + '/rest/v1/pn_events', { method: 'POST', keepalive: true,
        headers: { 'Content-Type': 'application/json', apikey: CFG.key, Authorization: 'Bearer ' + CFG.key, Prefer: 'return=minimal' }, body: body });
    } catch (e) {}
  }
  setInterval(flush, 4000);

  // ---- tempo ativo (só conta com a aba visível)
  var active = 0, lastTick = Date.now(), maxScroll = 0, lastSection = null;
  setInterval(function () { if (!document.hidden) { active += (Date.now() - lastTick) / 1000; } lastTick = Date.now(); }, 1000);
  setInterval(function () { if (!document.hidden) ev('heartbeat', null, Math.round(active)); }, 10000);

  var isThanks = /obrigado/.test(page);
  ev(isThanks ? 'purchase' : 'pageview', isThanks ? 'obrigado' : null); flush();

  // ---- rolagem 25/50/75/100
  var marks = {};
  function onScroll() {
    var h = document.documentElement, total = h.scrollHeight - h.clientHeight; if (total <= 0) return;
    var pct = Math.min(100, Math.round((h.scrollTop || document.body.scrollTop) / total * 100));
    [25, 50, 75, 100].forEach(function (m) { if (pct >= m - (m === 100 ? 2 : 0) && !marks[m]) { marks[m] = 1; maxScroll = m; ev('scroll', null, m); } });
  }
  window.addEventListener('scroll', onScroll, { passive: true }); onScroll();

  // ---- seções vistas (onde a pessoa parou)
  var SECTIONS = [['hero', '#topo'], ['jogos', '#pacote'], ['previa', '#previa'], ['beneficios', '#beneficios'], ['ideias', '.ideas'],
                  ['oferta', '#oferta'], ['garantia', '#garantia'], ['perguntas', '#faq'], ['final', '.final']];
  if ('IntersectionObserver' in window && !isThanks) {
    var seen = {};
    var io = new IntersectionObserver(function (list) {
      list.forEach(function (en) {
        var n = en.target.getAttribute('data-pn'); if (!en.isIntersecting || seen[n]) return;
        seen[n] = 1; lastSection = n; ev('section', n, +en.target.getAttribute('data-pi'));
      });
    }, { threshold: 0.35 });
    SECTIONS.forEach(function (s, i) { var el = document.querySelector(s[1]); if (el) { el.setAttribute('data-pn', s[0]); el.setAttribute('data-pi', i); io.observe(el); } });
  }

  // ---- onde o clique aconteceu
  function where(el) {
    for (var n = el; n && n !== document.body; n = n.parentElement) {
      if (n.classList && n.classList.contains('sticky')) return 'barra fixa';
      if (n.classList && n.classList.contains('topbar')) return 'barra do topo';
      if (n.classList && n.classList.contains('offer')) return n.classList.contains('best') ? 'oferta: plano completo' : 'oferta: plano jogos';
      if (n.classList && n.classList.contains('final')) return 'final da página';
      if (n.classList && n.classList.contains('ctabox')) { var s = n.closest('section'); return 'botão após ' + (s ? (s.id || s.className || 'seção').toString().split(' ')[0] : 'seção'); }
      if (n.classList && n.classList.contains('hero')) return 'topo (hero)';
      if (n.id === 'faq') return 'perguntas';
    }
    return 'outro';
  }
  document.addEventListener('click', function (e) {
    var a = e.target.closest ? e.target.closest('a,button') : null; if (!a) return;
    var href = a.getAttribute('href') || '', txt = (a.textContent || '').trim().replace(/\s+/g, ' ').slice(0, 60), w = where(a);
    if (href.indexOf(CFG.checkoutHost) > -1) {
      var plan = a.classList.contains('cta-jogos') || /jr6qd9i/.test(href) ? 'plano jogos' : 'plano completo';
      ev('checkout', plan + ' — ' + w, null, { text: txt }); flush();
    } else if (a.tagName === 'A' || a.tagName === 'BUTTON') {
      ev('click', w + (href.charAt(0) === '#' ? ' → ' + href : ''), null, { text: txt });
    }
  }, true);

  // ---- repassa as UTMs ao checkout (para a Cakto também enxergar a origem)
  function tagLinks() {
    document.querySelectorAll('a[href*="' + CFG.checkoutHost + '"]').forEach(function (a) {
      try { var u = new URL(a.href); Object.keys(U).forEach(function (k) { u.searchParams.set(k, U[k]); }); u.searchParams.set('sck', visitor.slice(0, 20)); a.href = u.toString(); } catch (e) {}
    });
  }
  window.addEventListener('load', function () { setTimeout(tagLinks, 300); }); setTimeout(tagLinks, 1500);

  // ---- saída: quanto ficou, até onde rolou, última seção vista
  function leave() { ev('exit', lastSection, Math.round(active), { scroll: maxScroll }); flush(); }
  document.addEventListener('visibilitychange', function () { if (document.hidden) leave(); });
  window.addEventListener('pagehide', leave);
})();
