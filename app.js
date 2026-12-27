'use strict';
/* INFOLINIA – aplikacja dla pracowników infolinii i administratora.
   Dane w bazie Supabase; uprawnień pilnuje baza (reguły RLS), strona tylko pokazuje przyciski zgodne z poziomem. */
const CFG = window.INFOLINIA_CFG || {};
/* EKRAN DOTYKOWY (telefon, tablet): strona nie ustawia sama kursora w polu do pisania, więc klawiatura ekranowa nie wyskakuje przy otwarciu
   okna, dodaniu wiersza ani przy komunikacie o błędzie – pojawia się dopiero po dotknięciu pola (to samo co w narzędziu „Serwis i Przegląd”).
   Dotyczy pól tekstowych, liczb i dat; pola wyboru, listy i przyciski działają jak dotąd. Bez ekranu dotykowego nic się nie zmienia. */
const DOTYK = navigator.maxTouchPoints > 0;
if (DOTYK) for (const P of [HTMLInputElement.prototype, HTMLTextAreaElement.prototype]) {
  const f = P.focus;
  P.focus = function (o) { if (this instanceof HTMLInputElement && /^(checkbox|radio|button|submit|reset|file|range|color)$/.test(this.type)) return f.call(this, o); };
}
const $ = id => document.getElementById(id);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
const dmy = i => /^\d{4}-\d{2}-\d{2}$/.test(i || '') ? `${i.slice(8, 10)}.${i.slice(5, 7)}.${i.slice(0, 4)}` : '';
const isoOk = s => /^\d{4}-\d{2}-\d{2}$/.test(s || '');
const norm = s => String(s ?? '').toLocaleLowerCase('pl');
const pl = (n, a, b, c) => n === 1 ? a : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)) ? b : c;
const isoToday = () => { const t = new Date(); return `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, '0')}-${String(t.getDate()).padStart(2, '0')}`; };
let todayISO = isoToday();
setInterval(() => { todayISO = isoToday(); }, 60000);
const cmpS = (x, y) => x < y ? -1 : x > y ? 1 : 0;
const Sx = v => String(v ?? '').trim();
const dt19 = s => { s = Sx(s).replace(' ', 'T').slice(0, 19); return /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/.test(s) ? s : ''; };
const isoDT = s => /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/.test(s || '');
const dmyhm = s => isoDT(s) ? `${dmy(s.slice(0, 10))} ${s.slice(11, 16)}` : isoOk(s) ? dmy(s) : '';
const nowDT = () => { const t = new Date(), p = n => String(n).padStart(2, '0'); return `${t.getFullYear()}-${p(t.getMonth() + 1)}-${p(t.getDate())}T${p(t.getHours())}:${p(t.getMinutes())}:${p(t.getSeconds())}`; };
function errText(e) {
  const m = Sx(e && (e.message || e.error_description || e));
  if (/failed to fetch|network|load failed/i.test(m)) return 'brak połączenia z bazą, spróbuj ponownie.';
  if (e && e.code === '42501' && !/[ąćęłńóśźż]/i.test(m)) return 'brak uprawnień.';
  return m || 'nieznany błąd.';
}

const sb = window.__SB_MOCK || window.supabase.createClient(CFG.url, CFG.key, {auth: {persistSession: true, autoRefreshToken: true, detectSessionInUrl: true}});
window.__sb = sb;

const INF_ST = ['Przyjęte', 'W realizacji', 'Zakończone', 'Archiwum', 'Niepotwierdzone'];
const INF_LISTY = ['Tablica zgłoszeń', 'Usprawnienia zdalne', 'Archiwum', 'Niepotwierdzone', 'Kosz'];
const INF_UL = [['przedmioty', 'Przedmiot zgłoszenia'], ['stacje', 'Stacje'], ['zglaszajacy', 'Kto zgłasza?']];
const ROLA = {admin: 'Administrator', moderator: 'Moderator', infolinia: 'Pracownik infolinii'};
const st = {session: null, me: '', rola: '', imie: '', ready: false, loaded: false, inf: [], podb: new Map(), rows: [], stac: [], listy: null, dostep: [],
  view: 'inf-tablica', infQ: '', infK: 'ven', infL: 'all', infSort: ['data', -1], infCol: 'Przyjęte', infOpen: '', infCtx: '', infPodbOn: false, infEdit: null, imVen: '', ulEdit: {}};

/* ── dane z bazy ─────────────────────────────────────────────────────────── */
const listaOf = x => x.kosz ? 'Kosz' : x.status === 'Archiwum' ? 'Archiwum' : x.status === 'Niepotwierdzone' ? 'Niepotwierdzone' : x.uspr === true ? 'Usprawnienia zdalne' : 'Tablica zgłoszeń';
const cleanInf = x => { const r = {id: Sx(x.id), data: dt19(x.data), przyjal: Sx(x.przyjal).toLowerCase(), przyjalImie: Sx(x.przyjal_imie), opis: String(x.opis ?? '').trim(), status: INF_ST.includes(x.status) ? x.status : 'Przyjęte', dataReal: dt19(x.data_real), dataZak: dt19(x.data_zak), dataSerw: isoOk(Sx(x.data_serw).slice(0, 10)) ? Sx(x.data_serw).slice(0, 10) : '', ven: Sx(x.ven).toUpperCase(), stacja: Sx(x.stacja), przedmiot: Sx(x.przedmiot), wyl: x.wyl === true, uspr: x.uspr === true, bladAut: Sx(x.blad_aut), bladTerm: Sx(x.blad_term), zglaszajacy: Sx(x.zglaszajacy), kosz: x.kosz_kiedy ? {kiedy: dt19(x.kosz_kiedy), kto: Sx(x.kosz_kto)} : null, zmieniono: Sx(x.zmieniono)}; r.lista = listaOf(r); r.podb = st.podb.get(r.id) || []; return r; };
const cleanPodb = x => ({kiedy: dt19(x.kiedy), tekst: Sx(x.tekst), kto: Sx(x.kto), ktoImie: Sx(x.kto_imie), zgl: Sx(x.zgl_id)});
async function fetchAll(t) { let out = [], from = 0; for (;;) { const {data, error} = await sb.from(t).select('*').range(from, from + 999); if (error) throw error; out = out.concat(data || []); if (!data || data.length < 1000) return out; from += 1000; } }
let loadT = 0, loadBusy = false, loadAgain = false;
async function loadAll() {
  if (!st.rola) return;
  if (loadBusy) { loadAgain = true; return; }
  loadBusy = true;
  try {
    const [z, p, v, s, l, d] = await Promise.all([fetchAll('zgloszenia'), fetchAll('podbicia'), fetchAll('ven_lista'), fetchAll('stacjonarne'), sb.from('listy').select('*').eq('id', 1).maybeSingle(), st.rola === 'admin' ? fetchAll('dostep') : Promise.resolve([])]);
    const pm = new Map(); for (const x of p.map(cleanPodb).sort((a, b) => cmpS(a.kiedy, b.kiedy))) { if (!pm.has(x.zgl)) pm.set(x.zgl, []); pm.get(x.zgl).push(x); }
    st.podb = pm; st.inf = z.map(cleanInf); st.rows = v.map(x => ({ven: Sx(x.ven).toUpperCase(), projekt: Sx(x.projekt), wagon: Sx(x.wagon), klient: Sx(x.klient), miejsce: Sx(x.miejsce), odbior: Sx(x.odbior).slice(0, 10), typ: Sx(x.typ), stac: x.stacjonarny === true, infolinia: x.infolinia !== false, opisProj: Sx(x.opis_projektu), uklad: Sx(x.uklad)}));
    st.stac = s.map(x => ({kod: Sx(x.kod).toUpperCase(), miejsce: Sx(x.miejsce), klient: Sx(x.klient), odbior: Sx(x.odbior).slice(0, 10)}));
    st.listy = l && l.data ? l.data : null; st.dostep = d; st.loaded = true; infSay('');
  } catch (e) { infSay('Nie udało się wczytać zgłoszeń: ' + errText(e)); }
  finally { loadBusy = false; renderAll(); if (loadAgain) { loadAgain = false; loadSoon(); } }
}
const loadSoon = (ms = 400) => { clearTimeout(loadT); loadT = setTimeout(loadAll, ms); };
/* ───── Zgłoszenia z poczty (tylko podgląd): dokumenty kolekcji zgl_mail z narzędzia. Jeden dokument = jedna usterka zgłoszona mailem.
   Indeks: Statystyczny od ZG_STAT_OD, wcześniejsze na zawsze Historyczne (decyzja z 23.12.2026). ───── */
const ZG_URZ = ['Kawomat', 'Snack', 'Kawomat i Snack'], ZG_IX = {hist: 'Historyczny', stat: 'Statystyczny'}, ZG_STAT_OD = '2026-12-23T20:30:00';
st.zg = []; st.zgLoaded = false; st.zgQ = ''; st.zgIx = 'all'; st.zgErr = '';
const cleanZg = (id, d) => ({id, odebrano: isoDT(Sx(d.odebrano)) ? Sx(d.odebrano) : '', ven: Sx(d.ven).toUpperCase(), lok: Sx(d.lok).trim(), urz: ZG_URZ.includes(d.urz) ? d.urz : '', sugestia: String(d.sugestia ?? '').trim(), temat: Sx(d.temat), inf: Sx(d.inf)});
const zgIdx = x => x.odebrano && x.odebrano >= ZG_STAT_OD ? 'stat' : 'hist';
async function loadZg() {
  if (st.rola !== 'admin') return;   /* pracownik infolinii nie ma podglądu Zgłoszeń (decyzja z 27.12.2026) */
  try {
    let rows = [], from = 0;
    for (;;) { const {data, error} = await sb.from('dokumenty').select('id,dane,usuniety').eq('kolekcja', 'zgl_mail').range(from, from + 999); if (error) throw error; rows = rows.concat(data || []); if (!data || data.length < 1000) break; from += 1000; }
    st.zg = rows.filter(x => !x.usuniety).map(x => cleanZg(x.id, x.dane || {})); st.zgLoaded = true; st.zgErr = '';
  } catch (e) { st.zgErr = 'Nie udało się wczytać zgłoszeń z poczty: ' + errText(e); }
  renderZg();
}
let zgT = 0; const zgSoon = (ms = 400) => { clearTimeout(zgT); zgT = setTimeout(loadZg, ms); };
/* Telefon: czy zgłoszenie jest przypisane do telefonu z Infolinii (pole inf = id zgłoszenia infolinii). Ptaszek otwiera ten telefon. */
const ZG_SVG = d => `<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false"><path d="${d}"/></svg>`;
const zgTelH = x => x.inf ? `<button class="zgt tak" type="button" data-zgt="${esc(x.inf)}" title="Jest telefon z Infolinii – pokaż go" aria-label="Jest telefon z Infolinii – pokaż go">${ZG_SVG('M5 12.5l4.5 4.5L19 7.5')}</button>`
  : `<span class="zgt nie" role="img" title="Bez telefonu na Infolinię" aria-label="Bez telefonu na Infolinię">${ZG_SVG('M6 6l12 12M18 6L6 18')}</span>`;
function zgTel(id) { infOpenD(id, 'tabela', true); }   /* okno telefonu nad listą zgłoszeń – zostajemy w Zgłoszeniach */
/* „Otwórz Infolinię”: zamknij okno (krok wstecz w historii), przejdź do Tabeli zgłoszeń i otwórz ten sam telefon tam */
function zgDoInf() {
  const id = st.infOpen, dalej = () => { showView('inf-tabela', 'push'); infOpenD(id, 'tabela'); };
  if (navDs()[navDs().length - 1] === 'id') { window.addEventListener('popstate', dalej, {once: true}); dlgClose('id'); } else { dlgClose('id'); dalej(); }
}
function renderZg() {
  const body = $('zgRows'); if (!body) return;
  $('zgStatus').textContent = st.zgErr;
  if (!st.zgLoaded) { body.innerHTML = `<tr><td class="empty" colspan="7">${st.zgErr ? 'Brak danych.' : 'Wczytuję…'}</td></tr>`; return; }
  const q = norm(st.zgQ), base = st.zg.filter(x => !q || norm([venTxt(x.ven), x.lok, x.urz, x.sugestia, dmyhm(x.odebrano)].join(' ')).includes(q)), brak = '<span class="zgb">do ustalenia</span>';
  $('zgIx').innerHTML = [['all', 'Każdy indeks'], ['hist', 'Historyczne'], ['stat', 'Statystyczne']].map(([k, n]) => `<button class="chip" type="button" data-zi="${k}" aria-pressed="${st.zgIx === k}">${n}<span class="cn">${k === 'all' ? base.length : base.filter(x => zgIdx(x) === k).length}</span></button>`).join('');
  const list = base.filter(x => st.zgIx === 'all' || zgIdx(x) === st.zgIx).sort((a, b) => b.odebrano.localeCompare(a.odebrano) || a.id.localeCompare(b.id)), nu = list.filter(x => !x.ven || !x.lok || !x.urz || !x.sugestia).length;
  $('zgCount').textContent = st.zg.length ? `${list.length} ${pl(list.length, 'zgłoszenie', 'zgłoszenia', 'zgłoszeń')}${nu ? ` · do ustalenia: ${nu}` : ''}` : '';
  body.innerHTML = list.length ? list.map(x => { const k = zgIdx(x);
    return `<tr><td class="d" data-l="Odebrano">${esc(dmyhm(x.odebrano) || '—')}</td><td class="iv" data-l="Automat">${x.ven ? esc(venTxt(x.ven)) + venOpisH(x.ven) : brak}</td><td data-l="Lokalizacja">${x.lok ? esc(x.lok) : brak}</td><td data-l="Urządzenie">${x.urz ? esc(x.urz) : brak}</td><td class="zt" data-l="Telefon">${zgTelH(x)}</td><td class="sg" data-l="Sugestia">${x.sugestia ? esc(x.sugestia) : brak}</td><td data-l="Indeks"><span class="ix ${k === 'stat' ? 's' : 'h'}">${ZG_IX[k]}</span></td></tr>`; }).join('')
    : `<tr><td class="empty" colspan="7">${st.zg.length ? 'Brak zgłoszeń dla tego filtra.' : 'Nie ma jeszcze żadnego zgłoszenia z poczty.'}</td></tr>`;
}
$('zgq').addEventListener('input', e => { st.zgQ = e.target.value; renderZg(); });
$('zgRows').addEventListener('click', e => { const t = e.target.closest('[data-zgt]'); if (t) zgTel(t.dataset.zgt); });
$('zgIx').addEventListener('click', e => { const b = e.target.closest('[data-zi]'); if (b) { st.zgIx = b.dataset.zi; renderZg(); } });
let chan = null;
function startLive() {
  if (chan || !sb.channel) return;
  try {
    chan = sb.channel('infolinia').on('postgres_changes', {event: '*', schema: 'public', table: 'zgloszenia'}, () => loadSoon()).on('postgres_changes', {event: '*', schema: 'public', table: 'podbicia'}, () => loadSoon())
      .on('postgres_changes', {event: '*', schema: 'public', table: 'grafik_dysp'}, () => gSoon()).on('postgres_changes', {event: '*', schema: 'public', table: 'grafik_zlozone'}, () => gSoon())
      .on('postgres_changes', {event: '*', schema: 'public', table: 'grafik_tydzien'}, () => gSoon())
      .on('postgres_changes', {event: '*', schema: 'public', table: 'grafik_gotowe'}, () => gSoon())
      .on('postgres_changes', {event: '*', schema: 'public', table: 'ogloszenia'}, () => loadOAlert())
      .on('postgres_changes', {event: '*', schema: 'public', table: 'dokumenty'}, () => { if (st.view === 'zgl') zgSoon(); }).subscribe();
  } catch (_) {}
}
setInterval(() => { if (st.rola && document.visibilityState === 'visible') { loadAll(); loadGAlert(); loadOAlert(); if (st.view === 'grafik') loadGrafik(); if (st.view === 'zgl') loadZg(); } }, 120000);
document.addEventListener('visibilitychange', () => { if (st.rola && document.visibilityState === 'visible') { loadSoon(100); loadOAlert(); } });

/* ── logowanie: e-mail i hasło; dostęp tylko dla e-maili z listy administratora ── */
let lgMode = 'login';
const LGM = {login: ['Zaloguj się', 'Zaloguj'], rejestracja: ['Załóż konto', 'Załóż konto'], reset: ['Nie pamiętasz hasła?', 'Wyślij link'], nowe: ['Ustaw nowe hasło', 'Zapisz hasło'], brak: ['Brak dostępu', '']};
function showLogin(mode, msg) {
  lgMode = mode; document.body.classList.add('locked'); $('login').hidden = false;
  const [t, b] = LGM[mode]; $('lgT').textContent = t; $('lgBtn').textContent = b; $('lgBtn').hidden = mode === 'brak';
  $('lgEL').hidden = mode === 'nowe' || mode === 'brak'; $('lgPL').hidden = mode === 'reset' || mode === 'brak'; $('lgP2L').hidden = !(mode === 'rejestracja' || mode === 'nowe');
  $('lg-p').autocomplete = mode === 'login' ? 'current-password' : 'new-password';
  $('lgPL').firstChild.textContent = mode === 'nowe' ? 'Nowe hasło' : 'Hasło';
  document.querySelectorAll('[data-lgm]').forEach(b2 => { b2.hidden = mode === 'brak' || mode === 'nowe' || b2.dataset.lgm === mode || (b2.dataset.lgm === 'login' && mode === 'login'); });
  $('lgOut').hidden = mode !== 'brak';
  $('lgErr').textContent = ''; $('lgMsg').textContent = msg || (mode === 'rejestracja' ? 'Wpisz e-mail, który administrator dodał do Infolinii, i wymyśl hasło (co najmniej 8 znaków).' : mode === 'reset' ? 'Wyślemy link do ustawienia nowego hasła.' : '');
}
function hideLogin() { document.body.classList.remove('locked'); $('login').hidden = true; }
const lgErrTxt = e => { const m = Sx(e && e.message); return /invalid login credentials/i.test(m) ? 'Nieprawidłowy e-mail albo hasło.' : /email not confirmed/i.test(m) ? 'E-mail nie jest potwierdzony – kliknij link w wiadomości, którą dostałeś po założeniu konta.' : /already registered|already been registered/i.test(m) ? 'To konto już istnieje – zaloguj się albo użyj „Nie pamiętasz hasła?”.' : /password should be|weak/i.test(m) ? 'Hasło jest za słabe – użyj co najmniej 8 znaków.' : /rate limit|too many/i.test(m) ? 'Za dużo prób – spróbuj za kilka minut.' : errText(e); };
document.querySelectorAll('[data-lgm]').forEach(b => b.addEventListener('click', () => showLogin(b.dataset.lgm)));
$('lgOut').addEventListener('click', () => wyloguj());
$('lgForm').addEventListener('submit', async e => {
  e.preventDefault(); const em = $('lg-e').value.trim().toLowerCase(), p1 = $('lg-p').value, p2 = $('lg-p2').value, err = t => { $('lgErr').textContent = t; };
  const back = window.location.origin + window.location.pathname;
  if (lgMode !== 'nowe' && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(em)) return err('Wpisz poprawny e-mail.');
  if ((lgMode === 'rejestracja' || lgMode === 'nowe') && p1.length < 8) return err('Hasło musi mieć co najmniej 8 znaków.');
  if ((lgMode === 'rejestracja' || lgMode === 'nowe') && p1 !== p2) return err('Hasła się różnią.');
  if (lgMode === 'login' && !p1) return err('Wpisz hasło.');
  $('lgBtn').disabled = true; err('');
  try {
    if (lgMode === 'login') { const {error} = await sb.auth.signInWithPassword({email: em, password: p1}); if (error) throw error; }
    else if (lgMode === 'rejestracja') { const {error} = await sb.auth.signUp({email: em, password: p1, options: {emailRedirectTo: back}}); if (error) throw error; $('lg-p').value = ''; $('lg-p2').value = ''; showLogin('login', 'Konto założone. Sprawdź skrzynkę i kliknij link potwierdzający, potem zaloguj się.'); }
    else if (lgMode === 'reset') { const {error} = await sb.auth.resetPasswordForEmail(em, {redirectTo: back}); if (error) throw error; showLogin('login', 'Jeśli to konto istnieje, link do ustawienia hasła jest już w skrzynce.'); }
    else if (lgMode === 'nowe') { const {error} = await sb.auth.updateUser({password: p1}); if (error) throw error; st.recovery = false; $('lg-p').value = ''; $('lg-p2').value = ''; const {data} = await sb.auth.getSession(); await setSession(data && data.session); }
  } catch (er) { err(lgErrTxt(er)); }
  finally { $('lgBtn').disabled = false; }
});
async function wyloguj() { try { await sb.auth.signOut(); } catch (_) {} st.rola = ''; st.me = ''; st.loaded = false; st.inf = []; showLogin('login'); }
$('tabOut').addEventListener('click', wyloguj);
async function setSession(s) {
  if (st.recovery) return;
  st.session = s || null;
  if (!s || !s.user) { st.rola = ''; showLogin('login'); return; }
  st.me = Sx(s.user.email).toLowerCase();
  const {data, error} = await sb.from('dostep').select('rola,imie').eq('email', st.me).maybeSingle();
  if (error) { showLogin('brak', 'Nie udało się sprawdzić dostępu: ' + errText(error)); return; }
  if (!data) { st.rola = ''; showLogin('brak', `Konto ${st.me} nie ma dostępu do Infolinii. Poproś administratora o dodanie tego e-maila.`); return; }
  /* moderator pracuje na stronie moderatora (narzędzie „Serwis i Przegląd”); administrator – gdy tam wraca po zalogowaniu */
  if (data.rola === 'moderator' || (data.rola === 'admin' && /[?&]dalej=narzedzie\b/.test(location.search))) { location.replace('narzedzie/'); return; }
  const was = st.rola; st.rola = data.rola; st.imie = data.imie || st.me;
  hideLogin(); document.body.classList.toggle('adm', st.rola === 'admin');
  $('tab-ustawienia').hidden = st.rola !== 'admin'; $('tab-zgl').hidden = st.rola !== 'admin';
  if (!was) { showView(location.hash.slice(1) || 'inf-tablica', 'replace'); loadAll(); startLive(); loadGAlert(); loadOAlert(); }
}
sb.auth.onAuthStateChange((ev, s) => {
  if (ev === 'PASSWORD_RECOVERY') { st.recovery = true; showLogin('nowe', 'Wpisz nowe hasło do swojego konta.'); return; }
  if (ev === 'SIGNED_OUT') { st.rola = ''; showLogin('login'); return; }
  if (ev === 'SIGNED_IN' || ev === 'INITIAL_SESSION' || ev === 'USER_UPDATED') setTimeout(() => setSession(s), 0);
});

/* ── widoki ──────────────────────────────────────────────────────────────── */
const VIEWS = ['inf-tablica', 'inf-tabela', 'grafik', 'ogloszenia', 'automaty', 'zgl', 'pomoc', 'ustawienia'];
const VTTL = {'inf-tablica': 'Tablica', 'inf-tabela': 'Tabela zgłoszeń', 'grafik': 'Grafik', 'ogloszenia': 'Ogłoszenia', 'automaty': 'Nasze automaty', 'zgl': 'Zgłoszenia', 'pomoc': 'Objaśnienia', 'ustawienia': 'Ustawienia'};
/* jak: 'push' – nowy krok w historii (kliknięta zakładka), 'replace' – bez nowego kroku, 'none' – historia już ustawiona (przycisk Wróć) */
function showView(v, jak = 'replace') {
  if (!VIEWS.includes(v) || ((v === 'ustawienia' || v === 'zgl') && st.rola !== 'admin')) v = 'inf-tablica';
  const by = st.view; st.view = v;
  VIEWS.forEach(x => { $(x).hidden = x !== v; });
  document.querySelectorAll('.tabs .tab').forEach(t => t.setAttribute('aria-selected', String(t.dataset.v === v)));
  $('vTtl').textContent = VTTL[v] || '';
  if (jak === 'push' && by !== v) { history.pushState({n: navN() + 1, v, ds: []}, '', '#' + v); window.scrollTo(0, 0); }
  else if (jak === 'replace') history.replaceState({n: navN(), v, ds: []}, '', '#' + v);
  navUi(); renderAll(); renderOAlert(); if (v === 'zgl') loadZg();
  if (v === 'grafik') loadGrafik();
  if (v === 'ogloszenia') ogl.wczytaj();
}
document.querySelectorAll('.tabs .tab').forEach(t => t.addEventListener('click', () => showView(t.dataset.v, 'push')));
window.addEventListener('hashchange', () => { if (location.hash.slice(1) !== st.view) showView(location.hash.slice(1), 'replace'); });

/* ── nawigacja: „Wróć” (u góry i w oknach) oraz przycisk wstecz telefonu ──
   Każda zakładka i każde otwarte okno (Szczegóły, formularz, karta automatu) to krok w historii przeglądarki;
   „Wróć” cofa o jeden krok: zamyka ostatnie okno albo wraca do poprzedniej zakładki. */
const DLG = {id: 'idOvl', if: 'ifOvl', im: 'imOvl'};
const navS = () => history.state || {}, navN = () => Number(navS().n) || 0, navDs = () => Array.isArray(navS().ds) ? navS().ds : [];
let navSkip = 0, navForce = false;
function navUi() { $('navBack').hidden = navN() < 1; }
/* telefon: okno na cały ekran zawsze w widocznej części (nad klawiaturą), a strona pod oknem stoi w miejscu */
const naTel = () => matchMedia('(max-width:760px)').matches;
function vvFit() { const v = window.visualViewport, h = document.documentElement.style; if (!v) return; h.setProperty('--vvh', Math.round(v.height) + 'px'); h.setProperty('--vvt', Math.round(v.offsetTop) + 'px'); }
let vvT = 0;
function vvPole() { const a = document.activeElement; if (naTel() && a && a.matches && a.matches('input, textarea, select') && a.closest('.ovl .dlg')) a.scrollIntoView({block: 'center'}); }
if (window.visualViewport) { visualViewport.addEventListener('resize', () => { vvFit(); clearTimeout(vvT); vvT = setTimeout(vvPole, 60); }); visualViewport.addEventListener('scroll', vvFit); }
vvFit();
let blokY = null;
function blokuj() {
  const otwarte = Object.values(DLG).some(id => !$(id).hidden);
  if (otwarte && naTel() && blokY === null) { blokY = window.scrollY; document.body.style.top = -blokY + 'px'; document.body.classList.add('dlgblok'); }
  else if ((!otwarte || !naTel()) && blokY !== null) { const y = blokY; blokY = null; document.body.classList.remove('dlgblok'); document.body.style.top = ''; window.scrollTo(0, y); }
}
document.addEventListener('focusin', e => { const t = e.target; if (!naTel() || !t.matches || !t.matches('input, textarea, select') || !t.closest('.ovl .dlg')) return; setTimeout(() => { vvFit(); t.scrollIntoView({block: 'center', behavior: 'smooth'}); }, 300); });
function dlgOpen(d) {
  if (navDs()[navDs().length - 1] !== d) history.pushState({n: navN() + 1, v: st.view, ds: [...navDs().filter(x => x !== d), d]}, '', location.hash);
  $(DLG[d]).style.zIndex = String(21 + navDs().length); navUi(); blokuj();
}
function dlgHide(d) {
  const o = $(DLG[d]); if (o.hidden) return; o.hidden = true;
  if (d === 'id') { const id = st.infOpen, zz = st.infZZgl; st.infOpen = ''; st.infZZgl = false; st.infPodbOn = false; const el = document.querySelector(zz ? `[data-zgt="${CSS.escape(id)}"]` : `[data-inf="${CSS.escape(id)}"]:not(.imr)`); if (el && el.offsetParent) el.focus({preventScroll: true}); }
  else if (d === 'if') st.infEdit = null;
  else if (d === 'im') st.imVen = '';
  blokuj();
}
/* zamknięcie przyciskiem (Zamknij, Anuluj, Wróć w oknie, Esc): okno znika od razu, w historii – krok wstecz */
function dlgClose(d) {
  if ($(DLG[d]).hidden) return;
  dlgHide(d);
  if (navDs()[navDs().length - 1] === d) { navSkip++; history.back(); }
}
const ifVals = () => JSON.stringify([$('if-ven').value, $('if-st').value, $('if-opis').value, $('if-ba').value, $('if-bt').value, segV('if-zgl'), segV('if-prz'), segV('if-wyl'), segV('if-usp')]);
const ifDirty = () => !$('ifOvl').hidden && st.ifSnap !== undefined && ifVals() !== st.ifSnap;
async function ifZamknijPytaj() {
  if (ifDirty() && !await infAsk({t: 'Zamknąć formularz?', p: 'Wpisane dane nie zostaną zapisane.', ok: 'Zamknij bez zapisu'})) return;
  dlgClose('if');
}
window.addEventListener('popstate', e => {
  if (navSkip) { navSkip--; navUi(); return; }
  if (!$('icOvl').hidden) infAskEnd(false);
  const s = e.state || {}, ds = Array.isArray(s.ds) ? s.ds : [];
  if (!$('ifOvl').hidden && !ds.includes('if') && !navForce && ifDirty()) {
    history.pushState({n: (Number(s.n) || 0) + 1, v: st.view, ds: [...ds, 'if']}, '', location.hash);
    infAsk({t: 'Zamknąć formularz?', p: 'Wpisane dane nie zostaną zapisane.', ok: 'Zamknij bez zapisu'}).then(ok => { if (ok) { navForce = true; history.back(); } });
    return;
  }
  navForce = false;
  Object.keys(DLG).forEach(d => { if (!ds.includes(d)) dlgHide(d); });
  if (s.v && s.v !== st.view) showView(s.v, 'none'); else navUi();
});
$('navBack').addEventListener('click', () => history.back());
document.addEventListener('click', e => {
  const b = e.target.closest && e.target.closest('[data-dback]'); if (!b) return;
  const o = b.closest('.ovl'); if (!o) return;
  if (o.id === 'ifOvl') ifZamknijPytaj(); else dlgClose(o.id === 'idOvl' ? 'id' : 'im');
});
/* klawiatura ekranowa: przy wpisywaniu (poza oknami) chowa dolny pasek zakładek */
document.addEventListener('focusin', e => { if (e.target.matches && e.target.matches('input:not([type=radio]):not([type=checkbox]), textarea, select') && !e.target.closest('.ovl')) document.body.classList.add('kbd'); });
document.addEventListener('focusout', () => setTimeout(() => { const a = document.activeElement; if (!(a && a.matches && a.matches('input:not([type=radio]):not([type=checkbox]), textarea, select') && !a.closest('.ovl'))) document.body.classList.remove('kbd'); }, 50));

/* ── wspólne ─────────────────────────────────────────────────────────────── */
const isKier = () => st.rola === 'admin';
const canW = () => !!st.rola;
const naTablicy = (r, ctx) => ctx === 'tablica' && r.lista === 'Tablica zgłoszeń';
const infCanAdd = () => canW();
/* zgłoszenie z listy „Usprawnienia zdalne” pracownik poprawia przez 24 godziny od daty zgłoszenia (to samo sprawdza baza – reguła zgl_prac) */
const uspr24 = r => r.lista === 'Usprawnienia zdalne' && r.status === 'Przyjęte' && !!r.data && Date.parse(new Date().toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'}).replace(' ', 'T') + 'Z') - Date.parse(String(r.data).slice(0, 19) + 'Z') < 864e5;
const infCanEd = (r, ctx) => canW() && !r.kosz && (isKier() || (naTablicy(r, ctx) && r.status === 'Przyjęte') || uspr24(r));
const infCanPodb = (r, ctx) => canW() && !r.kosz && (isKier() || naTablicy(r, ctx));
const infAdm = () => isKier();
const venRow = v => { const k = String(v || '').toUpperCase(); return k ? st.rows.find(r => r.ven === k) : null; };
const stacBy = v => st.stac.find(s => s.kod === String(v || '').toUpperCase());
const isVen = v => { const a = venRow(v); return a ? !a.stac : /^\d+$/.test(v); };   /* automat kolejowy (numer VEN); stacjonarny ma kod, np. STS5 */
const machOpis = a => [a.projekt && a.projekt + (a.opisProj ? ' (' + a.opisProj + ')' : ''), a.typ, a.stac ? a.miejsce : a.wagon && 'wagon ' + a.wagon, a.klient].filter(Boolean).join(' · ');
/* opis projektu pod numerem automatu na kafelku i w Tabeli zgłoszeń (mały szary napis; pusty, gdy projekt nie ma opisu) */
const venOpisH = v => { const k = String(v || '').trim().toUpperCase(), a = k ? st.rows.find(x => x.ven === k) : null; return a && a.opisProj ? `<span class="popis">${esc(a.opisProj)}</span>` : ''; };
const ifVenBlad = (v, a) => a ? `Infolinia nie obsługuje projektu ${a.projekt || '(brak projektu)'} – automatu ${venTxt(a.ven)} nie można wybrać.` : `Nie ma VEN ${v} na liście automatów.`;
const venTxt = v => isVen(v) ? 'VEN ' + v : v || '—';
const osoba = (e, imie) => imie || e || '—';
const istPill = s => `<span class="ist s${INF_ST.indexOf(s) + 1}">${esc(s)}</span>`;
const ynTxt = b => b ? 'Tak' : 'Nie';
let infSayT; function infSay(t) { document.querySelectorAll('.infst').forEach(p => { p.textContent = t; }); clearTimeout(infSayT); if (t) infSayT = setTimeout(() => document.querySelectorAll('.infst').forEach(p => { p.textContent = ''; }), 6000); }
const ulArr = v => Array.isArray(v) ? [...new Set(v.map(Sx).filter(Boolean))] : null;
const infListy = () => { const d = st.listy || {}; return {przedmioty: ulArr(d.przedmioty) || [], stacje: ulArr(d.stacje) || [], zglaszajacy: ulArr(d.zglaszajacy) || []}; };
const itMatch = r => { const q = norm(st.infQ.trim()); if (!q) return true; const s = stacBy(r.ven); return norm([r.ven, isVen(r.ven) ? 'VEN ' + r.ven : '', s ? s.miejsce : '', r.lista, r.status, r.stacja, r.przedmiot, r.opis, r.bladAut, r.bladTerm, r.zglaszajacy, osoba(r.przyjal, r.przyjalImie), r.przyjal, dmyhm(r.data), ...r.podb.map(p => p.tekst)].join(' ')).includes(q); };
async function zapisz(q, pusto) { const {data, error} = await q; if (error) throw error; if (pusto !== true && Array.isArray(data) && !data.length) throw new Error('Brak uprawnień albo zgłoszenie zmieniło się w międzyczasie – odśwież.'); return data; }

/* ── TABLICA ─────────────────────────────────────────────────────────────── */
/* do Archiwum i Niepotwierdzonych tylko samo – jak w narzędziu i w AppSheet, od 4:00 rano: Zakończone → Archiwum w 4. dniu po zakończeniu,
   Przyjęte bez usprawnienia → Niepotwierdzone w 11. dniu od zgłoszenia (to samo robi co godzinę baza) */
const AUTO_GODZ = 'T04:00:00', AUTO_DNI = {'Zakończone': 4, 'Przyjęte': 11}, AUTO_NA = {'Zakończone': 'Archiwum', 'Przyjęte': 'Niepotwierdzone'};
const dzienPlus = (d, n) => new Date(Date.UTC(+d.slice(0, 4), +d.slice(5, 7) - 1, +d.slice(8, 10) + n)).toISOString().slice(0, 10);
const autoTermin = r => { const n = r.lista === 'Tablica zgłoszeń' ? AUTO_DNI[r.status] : 0, d = Sx(r.status === 'Zakończone' ? r.dataZak : r.data); return n && /^\d{4}-\d\d-\d\d/.test(d) ? dzienPlus(d, n) + AUTO_GODZ : ''; };
const zakStare = r => { const t = autoTermin(r); return !!t && new Date().toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'}).replace(' ', 'T') >= t; };
const BOARD = [['Przyjęte', '📞 Przyjęte', 'c1', (a, b) => cmpS(a.data, b.data)], ['W realizacji', '⌛ W realizacji', 'c2', (a, b) => cmpS(a.dataReal, b.dataReal) || cmpS(a.data, b.data)], ['Zakończone', '✅ Zakończone', 'c3', (a, b) => cmpS(b.dataZak, a.dataZak)]];
const IA = (act, id, txt, cls, title) => `<button class="ib1${cls ? ' ' + cls : ''}" type="button" data-ia="${act}" data-id="${esc(id)}"${title ? ` title="${esc(title)}" aria-label="${esc(title)}"` : ''}>${txt}</button>`;
function infCard(r, s) {
  const a = [], top = s === 'W realizacji' ? r.dataReal : s === 'Zakończone' ? r.dataZak : r.data;
  if (infAdm()) {
    if (s === 'Przyjęte') a.push(IA('next', r.id, 'Zmień status »', 't'));
    if (s === 'W realizacji') a.push(IA('prev', r.id, '«', '', 'Cofnij status do „Przyjęte”'), IA('next', r.id, '»', 'big', 'Zmień status na „Zakończone”'));
    if (s === 'Zakończone') a.push(IA('prev', r.id, '«', '', 'Cofnij status do „W realizacji”'));
  }
  const n = r.podb.length, pb = n ? `<span class="ipbn" title="Podbite ${n}×, ostatnio ${esc(dmyhm(r.podb[n - 1].kiedy))}">podbite ${n}×</span>` : '';
  return `<article class="ic" data-inf="${esc(r.id)}" tabindex="0"><div class="ich"><span>${esc(dmyhm(top))}</span><span>${esc(osoba(r.przyjal, r.przyjalImie))}</span></div><div class="icv"><b>${esc(venTxt(r.ven))}</b><span class="ics">${esc(r.stacja)}</span>${pb}</div>${venOpisH(r.ven)}<div class="icm">${esc(r.przedmiot)}${r.wyl ? ' · maszyna wyłączona' : ''}</div><p class="ico">${esc(r.opis)}</p>${a.length ? `<div class="ica">${a.join('')}</div>` : ''}</article>`;
}
function renderBoard() {
  const sec = $('inf-tablica');
  const cols = BOARD.map(([s, h, c, f]) => [s, h, c, st.inf.filter(r => r.lista === 'Tablica zgłoszeń' && r.status === s && !zakStare(r) && itMatch(r)).sort(f)]);
  sec.querySelector('.icolsw').innerHTML = cols.map(([s, , c, rs]) => `<button class="chip ${c}" type="button" data-icol="${esc(s)}" aria-pressed="${st.infCol === s}">${esc(s)} <span class="cnt">${st.loaded ? rs.length : ''}</span></button>`).join('');
  const none = `<p class="inone">${st.infQ ? 'Brak zgłoszeń dla tego wyszukiwania.' : 'Brak zgłoszeń.'}</p>`;
  $('iBoard').innerHTML = cols.map(([s, h, c, rs]) => `<section class="icol ${c}${st.infCol === s ? ' on' : ''}" data-s="${esc(s)}"><h3>${esc(h)}<span class="cn">${st.loaded ? rs.length : ''}</span></h3><div class="icl">${!st.loaded ? '<p class="inone">Wczytuję…</p>' : rs.length ? rs.map(r => infCard(r, s)).join('') : none}</div></section>`).join('');
}
async function infAutoArch() {
  if (st.archBusy || !st.loaded || !infAdm()) return;
  const done = st.archIds || (st.archIds = new Set()), rs = st.inf.filter(r => zakStare(r) && !done.has(r.id)); if (!rs.length) return;
  st.archBusy = true;
  try { for (const r of rs) { done.add(r.id); await sb.from('zgloszenia').update({status: AUTO_NA[r.status]}).eq('id', r.id).eq('status', r.status); } loadSoon(); } catch (_) {} finally { st.archBusy = false; }
}

/* ── TABELA ZGŁOSZEŃ ─────────────────────────────────────────────────────── */
const IT_COLS = [
  ['ven', 'Automat', r => /^\d+$/.test(r.ven) ? Number(r.ven) : r.ven], ['lista', 'Lista', r => r.lista], ['status', 'Status', r => INF_ST.indexOf(r.status)],
  ['data', 'Data zgłoszenia', r => r.data], ['przyjal', 'Przyjmujący', r => osoba(r.przyjal, r.przyjalImie)],
  ['dataReal', 'Data podjęcia działania', r => r.dataReal], ['dataSerw', 'Data wykonania serwisu', r => r.dataSerw], ['dataZak', 'Data zakończenia działania', r => r.dataZak],
  ['zglaszajacy', 'Kto zgłasza?', r => r.zglaszajacy], ['stacja', 'Stacja', r => r.stacja], ['przedmiot', 'Przedmiot zgłoszenia', r => r.przedmiot], ['opis', 'Opis zgłoszenia', r => r.opis],
  ['bladAut', 'Jaki błąd automatu?', r => r.bladAut], ['bladTerm', 'Jaki błąd terminala?', r => r.bladTerm], ['wyl', 'Wyłączono maszynę?', r => r.wyl ? 1 : 0], ['uspr', 'Usprawiono maszynę?', r => r.uspr ? 1 : 0]
];
const itLists = () => INF_LISTY.filter(l => l !== 'Kosz' || isKier());
const itRows = () => { const [k, d] = st.infSort, f = (IT_COLS.find(c => c[0] === k) || IT_COLS[3])[2], L = st.infL;
  return st.inf.filter(r => (L === 'all' ? r.lista !== 'Kosz' : r.lista === L) && itMatch(r)).sort((a, b) => { const x = f(a), y = f(b); if (x === '' && y !== '') return 1; if (y === '' && x !== '') return -1; return (typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), 'pl', {numeric: true})) * d || cmpS(b.data, a.data); }); };
function itRow(r) {
  const venC = `<button class="lnkb" type="button" data-imv="${esc(r.ven)}" title="Pokaż automat i jego zgłoszenia">${esc(venTxt(r.ven))}</button>`;
  return `<tr class="ir" data-inf="${esc(r.id)}" tabindex="0"><td class="iv">${venC}${venOpisH(r.ven)}</td><td>${esc(r.lista)}</td><td>${istPill(r.status)}</td><td class="d">${esc(dmyhm(r.data))}</td><td>${esc(osoba(r.przyjal, r.przyjalImie))}</td><td class="d">${esc(dmyhm(r.dataReal))}</td><td class="d">${esc(dmy(r.dataSerw))}</td><td class="d">${esc(dmyhm(r.dataZak))}</td><td>${esc(r.zglaszajacy)}</td><td>${esc(r.stacja)}</td><td>${esc(r.przedmiot)}</td><td class="op"><div>${esc(r.opis)}</div></td><td>${esc(r.bladAut)}</td><td>${esc(r.bladTerm)}</td><td>${ynTxt(r.wyl)}</td><td>${ynTxt(r.uspr)}</td></tr>`;
}
function renderTabela() {
  const sec = $('inf-tabela');
  if (!itLists().includes(st.infL)) st.infL = 'all';
  const all = st.inf, rs = itRows(), [sk, sd] = st.infSort;
  sec.querySelector('.ilseg').innerHTML = [['all', 'Wszystkie'], ...itLists().map(l => [l, l])].map(([val, lab]) => `<button class="chip" type="button" data-il="${esc(val)}" aria-pressed="${st.infL === val}">${esc(lab)} <span class="cnt">${val === 'all' ? all.filter(r => r.lista !== 'Kosz').length : all.filter(r => r.lista === val).length}</span></button>`).join('');
  sec.querySelector('thead tr').innerHTML = IT_COLS.map(([key, lab]) => `<th data-ik="${key}"${key === sk ? ` aria-sort="${sd > 0 ? 'ascending' : 'descending'}"` : ''}><button type="button">${esc(lab)}<span class="ar">${key === sk ? (sd > 0 ? '▲' : '▼') : '↕'}</span></button></th>`).join('');
  sec.querySelector('tbody').innerHTML = !st.loaded ? `<tr><td class="empty" colspan="${IT_COLS.length}">Wczytuję…</td></tr>` : rs.length ? rs.map(itRow).join('') : `<tr><td class="empty" colspan="${IT_COLS.length}">${st.infQ ? 'Brak zgłoszeń dla tego wyszukiwania.' : 'Brak zgłoszeń.'}</td></tr>`;
  const n = st.infL === 'all' ? all.filter(r => r.lista !== 'Kosz').length : all.filter(r => r.lista === st.infL).length;
  sec.querySelector('.count').textContent = st.loaded ? (rs.length === n ? `${n} ${pl(n, 'zgłoszenie', 'zgłoszenia', 'zgłoszeń')}.` : `Pokazano ${rs.length} z ${n}.`) : '';
}

/* ── NASZE AUTOMATY: lista do podglądu – Kolejowe i Stacjonarne z projektów, które obsługuje infolinia, oraz Nieobsługiwane.
   Kolumny: automat, projekt z opisem, numer wagonu albo miejsce, typ („Zestaw” albo typ automatu), klient. To samo pokazuje narzędzie
   „Serwis i Przegląd” w Infolinia → Nasze automaty. */
st.auT = 'kol'; st.auQ = '';
const AU_T = [['kol', 'Kolejowe'], ['stac', 'Stacjonarne'], ['nie', 'Nieobsługiwane']];
const auJaki = r => !r.infolinia ? 'nie' : r.stac ? 'stac' : 'kol';
const auTyp = r => r.typ ? r.typ : r.uklad === 'zestaw' ? 'Zestaw' : '';
const auCmp = (a, b) => { const x = /^\d+$/.test(a.ven), y = /^\d+$/.test(b.ven); return x && y ? Number(a.ven) - Number(b.ven) : x ? -1 : y ? 1 : cmpS(a.ven, b.ven); };
function renderAut() {
  if (!$('auRows') || $('automaty').hidden) return;
  const all = st.rows.slice().sort(auCmp), ile = {kol: 0, stac: 0, nie: 0}; for (const r of all) ile[auJaki(r)]++;
  $('auSeg').innerHTML = AU_T.map(([k, n]) => `<button class="chip" type="button" data-au="${k}" aria-pressed="${st.auT === k}">${n} <span class="cnt">${st.loaded ? ile[k] : ''}</span></button>`).join('');
  const mh = st.auT === 'kol' ? 'Numer wagonu' : st.auT === 'stac' ? 'Miejsce' : 'Wagon / miejsce'; $('auMh').textContent = mh;
  if (!st.loaded) { $('auRows').innerHTML = '<tr><td class="empty" colspan="5">Wczytuję…</td></tr>'; $('auCount').textContent = ''; return; }
  const q = norm(st.auQ.trim()), nr = r => r.stac ? r.ven : 'VEN ' + r.ven, gdzie = r => (r.stac ? r.miejsce : r.wagon) || '';
  const rs = all.filter(r => auJaki(r) === st.auT && (!q || norm([nr(r), r.projekt, r.opisProj, gdzie(r), auTyp(r), r.klient].join(' ')).includes(q)));
  $('auRows').innerHTML = rs.length ? rs.map(r => `<tr><td class="iv" data-l="Automat">${esc(nr(r))}</td><td data-l="Projekt">${r.projekt ? `<span class="tag">${esc(r.projekt)}</span>${r.opisProj ? `<span class="popis">${esc(r.opisProj)}</span>` : ''}` : '<span class="miss">brak</span>'}</td><td data-l="${mh}">${esc(gdzie(r) || '—')}</td><td data-l="Typ">${esc(auTyp(r) || '—')}</td><td data-l="Klient">${esc(r.klient || '—')}</td></tr>`).join('')
    : `<tr><td class="empty" colspan="5">${q ? 'Brak automatów dla tego wyszukiwania.' : st.auT === 'nie' ? 'Infolinia obsługuje wszystkie automaty.' : st.auT === 'stac' ? 'Infolinia nie obsługuje żadnego automatu stacjonarnego.' : 'Infolinia nie obsługuje żadnego automatu kolejowego.'}</td></tr>`;
  $('auCount').textContent = rs.length === ile[st.auT] ? `${rs.length} ${pl(rs.length, 'automat', 'automaty', 'automatów')}.` : `Pokazano ${rs.length} z ${ile[st.auT]}.`;
}
$('auSeg').addEventListener('click', e => { const b = e.target.closest('[data-au]'); if (!b) return; st.auT = b.dataset.au; renderAut(); });
$('auq').addEventListener('input', e => { st.auQ = e.target.value; renderAut(); });
function renderAll() {
  if (!st.rola) return;
  const who = `${st.imie || st.me} · ${ROLA[st.rola] || ''}`;
  document.querySelectorAll('.iwho').forEach(e => { e.textContent = 'Ty: ' + who; }); $('vWho').textContent = who;
  document.querySelectorAll('.infq').forEach(i => { if (i.value !== st.infQ) i.value = st.infQ; });
  document.querySelectorAll('[data-inew]').forEach(b => { b.hidden = !infCanAdd(); });
  renderBoard(); renderTabela(); renderAut(); if (st.view === 'zgl') renderZg();
  if (st.infOpen && !$('idOvl').hidden) infFillD();
  if (st.imVen && !$('imOvl').hidden) imFill();
  if (st.view === 'ustawienia') { renderDostep(); if (!$('ulGrid').contains(document.activeElement)) renderUl(); }
  infAutoArch();
}
document.addEventListener('input', e => { if (e.target.classList && e.target.classList.contains('infq')) { st.infQ = e.target.value; renderBoard(); renderTabela(); } });
document.addEventListener('click', e => {
  if (!e.target.closest) return;
  if (e.target.closest('[data-inew]')) { infForm(null); return; }
  const cs = e.target.closest('[data-icol]'); if (cs) { st.infCol = cs.dataset.icol; renderBoard(); return; }
  const a = e.target.closest('[data-ia]'); if (a) { e.stopPropagation(); infDo(a.dataset.id, a.dataset.ia); return; }
  const sec = e.target.closest('#inf-tablica, #inf-tabela'); if (!sec) return;
  const lb = e.target.closest('[data-il]'); if (lb) { st.infL = lb.dataset.il; renderTabela(); return; }
  const th = e.target.closest('th[data-ik]'); if (th) { const s = st.infSort, k = th.dataset.ik; st.infSort = [k, s[0] === k ? -s[1] : (['data', 'dataReal', 'dataSerw', 'dataZak'].includes(k) ? -1 : 1)]; renderTabela(); return; }
  const vb = e.target.closest('[data-imv]'); if (vb) { e.stopPropagation(); imOpen(vb.dataset.imv); return; }
  const r = e.target.closest('[data-inf]'); if (r) infOpenD(r.dataset.inf, sec.id === 'inf-tablica' ? 'tablica' : 'tabela');
});
document.addEventListener('keydown', e => { if ((e.key === 'Enter' || e.key === ' ') && e.target.matches && e.target.matches('[data-inf]')) { e.preventDefault(); e.target.click(); } });

/* ── SZCZEGÓŁY ───────────────────────────────────────────────────────────── */
const D_ORD = ['lista', 'data', 'przyjal', 'status', 'dataReal', 'dataSerw', 'dataZak', 'ven', 'zglaszajacy', 'stacja', 'przedmiot', 'opis', 'bladAut', 'bladTerm', 'wyl', 'uspr'];
const D_LBL = {lista: 'Lista', data: 'Data zgłoszenia', przyjal: 'Przyjmujący', status: 'Status', dataReal: 'Data podjęcia działania', dataSerw: 'Data wykonania serwisu', dataZak: 'Data zakończenia działania', ven: 'Nr vendingu', zglaszajacy: 'Kto zgłasza?', stacja: 'Stacja', przedmiot: 'Przedmiot zgłoszenia', opis: 'Opis zgłoszenia', bladAut: 'Jaki błąd automatu?', bladTerm: 'Jaki błąd terminala?', wyl: 'Wyłączono maszynę?', uspr: 'Usprawiono maszynę?'};
function infOpenD(id, ctx, zZgl) { st.infOpen = id; st.infCtx = ctx || ''; st.infZZgl = !!zZgl; st.infPodbOn = false; $('ipb-t').value = ''; $('ipbErr').textContent = ''; $('idStatus').textContent = ''; infFillD(); $('idOvl').hidden = false; dlgOpen('id'); $('idOvl').querySelector('.dlg').scrollTop = 0; const c = $('idClose'); if (c) c.focus({preventScroll: true}); }
function infCloseD() { dlgClose('id'); }
function infActs(r) {
  const a = [];
  if (infCanPodb(r, st.infCtx)) a.push(['podb', 'Podbij zgłoszenie', 'pri']);
  if (infCanEd(r, st.infCtx)) a.push(['edit', 'Edytuj', '']);
  if (infAdm()) {
    if (r.kosz) a.push(['rest', 'Przywróć z kosza', '']);
    else {
      if (r.status === 'Przyjęte') a.push(['next', '» W realizacji', '']);
      if (r.status === 'W realizacji') a.push(['prev', '« Przyjęte', ''], ['next', '» Zakończone', '']);
      if (r.status === 'Zakończone') a.push(['prev', '« W realizacji', '']);
      a.push(['del', 'Usuń', 'del']);
    }
  }
  return a;
}
function infFillD() {
  const r = st.inf.find(x => x.id === st.infOpen), close = '<span class="sp"></span><button class="btn" type="button" data-idx="close" id="idClose">Zamknij</button>';
  if (!r) { $('idT').textContent = 'Szczegóły'; $('idDet').innerHTML = '<dt>Zgłoszenie</dt><dd>Tego zgłoszenia już nie ma.</dd>'; $('idPodb').innerHTML = ''; $('idPodbF').hidden = true; $('idAct').innerHTML = close; return; }
  const s = stacBy(r.ven), a = venRow(r.ven), pn = osoba(r.przyjal, r.przyjalImie), mach = a ? [a.projekt, a.stac ? a.miejsce : a.wagon && 'wagon ' + a.wagon].filter(Boolean).join(' · ') : s ? [s.miejsce, s.klient].filter(Boolean).join(' · ') : '';
  const V = {lista: esc(r.lista), data: esc(dmyhm(r.data)), przyjal: esc(pn !== r.przyjal && r.przyjal ? `${pn} (${r.przyjal})` : pn === '—' ? '' : pn), status: istPill(r.status), dataReal: esc(dmyhm(r.dataReal)), dataSerw: esc(dmy(r.dataSerw)), dataZak: esc(dmyhm(r.dataZak)),
    ven: r.ven ? (st.infZZgl ? esc(venTxt(r.ven)) : `<button class="lnkb" type="button" data-imv="${esc(r.ven)}" title="Pokaż automat i jego zgłoszenia">${esc(venTxt(r.ven))}</button>`) + (mach ? ` <span class="exwh">${esc(mach)}</span>` : '') : '',
    zglaszajacy: esc(r.zglaszajacy), stacja: esc(r.stacja), przedmiot: esc(r.przedmiot), opis: esc(r.opis), bladAut: esc(r.bladAut), bladTerm: esc(r.bladTerm), wyl: ynTxt(r.wyl), uspr: ynTxt(r.uspr)};
  $('idT').textContent = `Szczegóły · ${r.ven ? venTxt(r.ven) : 'zgłoszenie'}`;
  $('idDet').innerHTML = D_ORD.map(f => V[f] === '' ? `<dt class="pusty">${esc(D_LBL[f])}</dt><dd class="pusty"><span class="exwh">—</span></dd>` : `<dt>${esc(D_LBL[f])}</dt><dd>${V[f]}</dd>`).join('') + (r.kosz ? `<dt>W koszu</dt><dd>od ${esc(dmyhm(r.kosz.kiedy) || r.kosz.kiedy)} · ${esc(r.kosz.kto)}</dd>` : '');
  const n = r.podb.length;
  $('idPodb').innerHTML = `<h3>Podbicia <span class="cnt">${n}</span></h3>` + (n ? `<ol class="ipbl">${r.podb.slice().reverse().map(p => `<li><div class="ipbh"><span class="d">${esc(dmyhm(p.kiedy))}</span><b>${esc(osoba(p.kto, p.ktoImie))}</b></div><p>${esc(p.tekst)}</p></li>`).join('')}</ol>` : '<p class="inone">Brak podbić.</p>');
  $('idPodbF').hidden = !(st.infPodbOn && infCanPodb(r, st.infCtx)); $('idOvl').classList.toggle('podb', !$('idPodbF').hidden);
  /* okno otwarte ptaszkiem w Zgłoszeniach to sam podgląd: bez przycisków zmiany i bez linku automatu; obok „Zamknij” jest „Otwórz Infolinię” */
  $('idAct').innerHTML = (st.infPodbOn || st.infZZgl ? [] : infActs(r)).map(([x, l, c]) => `<button class="btn${c ? ' ' + c : ''}" type="button" data-idx="${x}">${esc(l)}</button>`).join('') + (st.infZZgl ? close.replace('<button class="btn" type="button" data-idx="close"', '<button class="btn" type="button" data-idx="goinf" id="idGoInf">Otwórz Infolinię</button><button class="btn" type="button" data-idx="close"') : close);
}
$('idAct').addEventListener('click', e => {
  const b = e.target.closest('[data-idx]'); if (!b) return; const x = b.dataset.idx, r = st.inf.find(i => i.id === st.infOpen);
  if (x === 'close') { infCloseD(); return; }
  if (x === 'goinf') { zgDoInf(); return; }
  if (!r || st.infZZgl) return;   /* w podglądzie ze Zgłoszeń nic się nie zmienia */
  if (x === 'edit') { infForm(r); return; }
  if (x === 'podb') { st.infPodbOn = true; $('ipbErr').textContent = ''; $('idStatus').textContent = ''; infFillD(); $('idOvl').querySelector('.dlg').scrollTop = 0; if (!naTel()) $('ipb-t').focus({preventScroll: true}); return; }
  infDo(r.id, x);
});
$('idOvl').addEventListener('click', e => { if (e.target === $('idOvl')) infCloseD(); });
$('idDet').addEventListener('click', e => { const b = e.target.closest('[data-imv]'); if (b) imOpen(b.dataset.imv); });
$('ipbNo').addEventListener('click', () => { st.infPodbOn = false; $('ipb-t').value = ''; $('ipbErr').textContent = ''; infFillD(); });
$('idPodbF').addEventListener('submit', async e => {
  e.preventDefault(); const r = st.inf.find(x => x.id === st.infOpen); if (!r || !infCanPodb(r, st.infCtx)) return;
  const t = $('ipb-t').value.trim(); if (!t) { $('ipbErr').textContent = 'Wpisz, co przekazał dzwoniący.'; $('ipb-t').focus(); return; }
  $('ipbOk').disabled = true;
  try {
    const d = await zapisz(sb.from('podbicia').insert({zgl_id: r.id, tekst: t}).select());
    const p = cleanPodb(d[0]); if (!st.podb.has(r.id)) st.podb.set(r.id, []); st.podb.get(r.id).push(p); r.podb = st.podb.get(r.id);
    $('ipb-t').value = ''; $('ipbErr').textContent = ''; st.infPodbOn = false; infFillD(); renderBoard(); $('idStatus').textContent = `Zapisano podbicie: ${dmyhm(p.kiedy)}.`; loadSoon();
  } catch (er) { $('ipbErr').textContent = 'Nie udało się zapisać: ' + errText(er); }
  finally { $('ipbOk').disabled = false; }
});

/* zmiany statusu, archiwum, kosz (administrator) */
const nextOf = r => r.status === 'Przyjęte' ? 'W realizacji' : r.status === 'W realizacji' ? 'Zakończone' : '';
const prevOf = r => r.status === 'W realizacji' ? 'Przyjęte' : r.status === 'Zakończone' ? 'W realizacji' : '';
async function infDo(id, act) {
  const r = st.inf.find(x => x.id === id); if (!r || !infAdm()) return;
  const vt = venTxt(r.ven); let ch = null, msg = '';
  if (act === 'del') {
    if (r.kosz || !await infAsk({t: 'Usuń zgłoszenie', p: `Przenieść zgłoszenie ${vt} (${dmyhm(r.data)}) do kosza? Można je przywrócić z listy „Kosz” w Tabeli zgłoszeń.`, ok: 'Usuń'})) return;
    ch = {kosz_kiedy: nowDT(), kosz_kto: st.me}; msg = `${vt}: przeniesiono do kosza.`;
  } else if (act === 'rest') {
    if (!r.kosz) return; ch = {kosz_kiedy: null, kosz_kto: null}; msg = `${vt}: przywrócono z kosza.`;
  } else if (r.kosz) return;
  else if (act === 'next') {
    const n = nextOf(r); if (!n) return;
    if (n === 'W realizacji') ch = {status: n, data_real: nowDT()};
    else { const d = await infAsk({t: 'Zakończ zgłoszenie', p: `${vt} · ${r.stacja}. Podaj, kiedy wykonano serwis.`, date: true, ok: 'Zakończ'}); if (!d) return; ch = {status: n, data_zak: nowDT(), data_serw: d}; }
    msg = `${vt}: ${n}.`;
  } else if (act === 'prev') {
    const p = prevOf(r); if (!p) return;
    ch = p === 'Przyjęte' ? {status: p, data_real: null} : {status: p, data_serw: null, data_zak: null}; msg = `${vt}: cofnięto do „${p}”.`;
  } else return;
  try { await zapisz(sb.from('zgloszenia').update(ch).eq('id', id).select('id')); infSay(msg); if (st.infOpen === id) $('idStatus').textContent = msg; await loadAll(); }
  catch (er) { infSay('Nie udało się zapisać: ' + errText(er)); if (st.infOpen === id) $('idStatus').textContent = 'Nie udało się zapisać: ' + errText(er); }
}

/* ── FORMULARZ ───────────────────────────────────────────────────────────── */
const segH = (name, vals, cur) => vals.map(v => `<label><input type="radio" name="${name}" value="${esc(v)}"${v === cur ? ' checked' : ''}> ${esc(v)}</label>`).join('');
const segV = id => { const i = document.querySelector(`#${id} input:checked`); return i ? i.value : ''; };
const ifVenVal = () => $('if-ven').value.trim().toUpperCase().replace(/^VEN\s*/, '');
function ifVenInfo() {
  const v = ifVenVal(), r = st.infEdit && st.infEdit !== 'new' ? st.inf.find(x => x.id === st.infEdit) : null, a = venRow(v), ok = !!a && a.infolinia, h = $('ifVenI');
  h.classList.toggle('bad', !!v && !ok && !(r && r.ven === v));
  h.textContent = !v ? 'Wpisz numer VEN albo kod automatu z listy.' : ok ? machOpis(a) || 'Automat z listy.' : r && r.ven === v ? 'Numer jak w zgłoszeniu.' : ifVenBlad(v, a);
}
function infForm(r) {
  if (r ? !infCanEd(r, st.infCtx) : !infCanAdd()) return;
  st.infEdit = r ? r.id : 'new'; const x = r || {}, L = infListy(), withCur = (arr, cur) => cur && !arr.includes(cur) ? [...arr, cur] : arr;
  $('ifT').textContent = r ? `Edytuj zgłoszenie · ${venTxt(r.ven)}` : 'Nowe zgłoszenie';
  $('ifWho').innerHTML = r ? `Przyjmujący: <b>${esc(osoba(r.przyjal, r.przyjalImie))}</b> · ${esc(dmyhm(r.data))} · ${istPill(r.status)}` : `Przyjmujący: <b>${esc(st.imie || st.me)}</b>`;
  $('if-ven').value = x.ven || ''; $('if-st').value = x.stacja || ''; $('if-opis').value = x.opis || ''; $('if-ba').value = x.bladAut || ''; $('if-bt').value = x.bladTerm || '';
  $('ifVenL').innerHTML = st.rows.filter(v => v.infolinia).sort((p, q) => (p.stac - q.stac) || String(p.ven).localeCompare(String(q.ven), 'pl', {numeric: true})).map(v => `<option value="${esc(v.ven)}">${esc(machOpis(v))}</option>`).join('');
  $('ifStL').innerHTML = L.stacje.map(v => `<option value="${esc(v)}">`).join('');
  $('if-zgl').innerHTML = segH('ifzgl', withCur(L.zglaszajacy, x.zglaszajacy), x.zglaszajacy || '');
  $('if-prz').innerHTML = segH('ifprz', withCur(L.przedmioty, x.przedmiot), x.przedmiot || '');
  $('if-wyl').innerHTML = segH('ifwyl', ['Tak', 'Nie'], x.wyl ? 'Tak' : 'Nie');
  $('if-usp').innerHTML = segH('ifusp', ['Tak', 'Nie'], x.uspr ? 'Tak' : 'Nie');
  ifVenInfo(); $('ifErr').textContent = ''; $('ifSave').disabled = false; $('ifOvl').hidden = false; dlgOpen('if'); st.ifSnap = ifVals(); const dl = $('ifOvl').querySelector('.dlg'); dl.scrollTop = 0; dl.focus({preventScroll: true});
}
const infCloseF = () => dlgClose('if');
$('if-ven').addEventListener('input', ifVenInfo);
$('ifCancel').addEventListener('click', infCloseF);
$('ifForm').addEventListener('submit', async e => {
  e.preventDefault(); if (!st.infEdit) return;
  const r = st.infEdit === 'new' ? null : st.inf.find(x => x.id === st.infEdit);
  if (st.infEdit !== 'new' && !r) { $('ifErr').textContent = 'To zgłoszenie zostało w międzyczasie usunięte.'; return; }
  if (r ? !infCanEd(r, st.infCtx) : !infCanAdd()) { $('ifErr').textContent = 'Nie możesz już edytować tego zgłoszenia (zmienił się jego status albo minęły 24 godziny).'; return; }
  const ven = ifVenVal(), stacja = $('if-st').value.trim().replace(/\s+/g, ' '), zgl = segV('if-zgl'), przedmiot = segV('if-prz'), opis = $('if-opis').value.trim();
  const err = (t, f) => { $('ifErr').textContent = t; if (f) $(f).focus(); };
  if (!ven) return err('Wpisz numer VEN.', 'if-ven');
  const am = venRow(ven);
  if (!(am && am.infolinia) && !(r && r.ven === ven)) return err(am ? ifVenBlad(ven, am) : `Nie ma VEN ${ven} na liście automatów. Wybierz numer z listy.`, 'if-ven');
  if (!stacja) return err('Wpisz stację.', 'if-st');
  if (!zgl) return err('Wybierz, kto zgłasza.');
  if (!przedmiot) return err('Wybierz przedmiot zgłoszenia.');
  if (!opis) return err('Wpisz opis zgłoszenia.', 'if-opis');
  const data = {ven, stacja, zglaszajacy: zgl, przedmiot, opis, blad_aut: $('if-ba').value.trim(), blad_term: $('if-bt').value.trim(), wyl: segV('if-wyl') === 'Tak', uspr: segV('if-usp') === 'Tak'};
  $('ifSave').disabled = true;
  try {
    if (r) await zapisz(sb.from('zgloszenia').update(data).eq('id', r.id).select('id'));
    else { await zapisz(sb.from('zgloszenia').insert(data).select('id')); if (!data.uspr) st.infCol = 'Przyjęte'; }
    infCloseF(); infSay(r ? `Zapisano zmiany: VEN ${ven}.` : `Dodano zgłoszenie: VEN ${ven}${data.uspr ? ' (Usprawnienia zdalne – widać je w Tabeli zgłoszeń)' : ''}.`);
    if (r && st.infOpen === r.id) $('idStatus').textContent = `Zapisano zmiany: VEN ${ven}.`;
    await loadAll();
  } catch (er) { err('Nie udało się zapisać: ' + errText(er)); }
  finally { $('ifSave').disabled = false; }
});

/* karta automatu */
function imOpen(v) { st.imVen = String(v || '').toUpperCase(); imFill(); $('imOvl').hidden = false; dlgOpen('im'); $('imOvl').querySelector('.dlg').scrollTop = 0; $('imClose').focus({preventScroll: true}); }
function imFill() {
  const v = st.imVen, a = venRow(v), s = stacBy(v);
  $('imT').textContent = isVen(v) ? `VEN ${v}` : `Automat ${v}`;
  const rows = a ? (a.stac ? [['Kod', a.ven], ['Projekt', a.projekt], ['Typ', a.typ], ['Miejsce', a.miejsce], ['Klient', a.klient], ['Data odbioru', dmy(a.odbior)]] : [['Projekt', a.projekt], ['Typ', a.typ], ['Numer wagonu', a.wagon], ['Klient', a.klient], ['Miejsce', a.miejsce], ['Data odbioru', dmy(a.odbior)]]) : s ? [['Kod', s.kod], ['Miejsce', s.miejsce], ['Klient', s.klient], ['Data odbioru', dmy(s.odbior)]] : [['Automat', 'Nie ma go na liście automatów.']];
  $('imDet').innerHTML = rows.filter(([, x]) => x).map(([k, x]) => `<dt>${esc(k)}</dt><dd>${esc(x)}</dd>`).join('');
  const zs = st.inf.filter(r => r.ven === v && (r.lista !== 'Kosz' || isKier())).sort((x, y) => cmpS(y.data, x.data));
  $('imH').textContent = `Zgłoszenia tego automatu (${zs.length})`;
  $('imList').innerHTML = zs.length ? zs.map(r => `<button class="imr" type="button" data-inf="${esc(r.id)}"><span class="d">${esc(dmyhm(r.data))}</span>${istPill(r.status)}<span>${esc(r.lista)}</span><span class="op">${esc(r.opis)}</span></button>`).join('') : '<p class="inone">Brak zgłoszeń.</p>';
}
$('imClose').addEventListener('click', () => dlgClose('im'));
$('imOvl').addEventListener('click', e => { if (e.target === $('imOvl')) { dlgClose('im'); return; } const r = e.target.closest('[data-inf]'); if (r) { e.stopPropagation(); infOpenD(r.dataset.inf, 'karta'); } });

/* pytanie: potwierdzenie albo data wykonania serwisu */
function infAsk(o) { return new Promise(res => { st.infAskRes = res; $('icT').textContent = o.t; $('icP').textContent = o.p; $('icDL').hidden = !o.date; $('ic-d').value = ''; $('ic-d').max = todayISO; $('icErr').textContent = ''; $('icOk').textContent = o.ok || 'Tak'; $('icOvl').hidden = false; (o.date ? $('ic-d') : $('icOk')).focus(); }); }
const infAskEnd = v => { $('icOvl').hidden = true; const r = st.infAskRes; st.infAskRes = null; if (r) r(v); };
$('icForm').addEventListener('submit', e => { e.preventDefault(); let v = true; if (!$('icDL').hidden) { v = $('ic-d').value; if (!isoOk(v) || v <= '1990-01-01' || v > todayISO) { $('icErr').textContent = 'Wpisz datę wykonania serwisu (nie późniejszą niż dziś).'; $('ic-d').focus(); return; } } infAskEnd(v); });
$('icNo').addEventListener('click', () => infAskEnd(false));
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape') return;
  if (!$('icOvl').hidden) { infAskEnd(false); return; }
  const top = navDs()[navDs().length - 1];
  if (top && !$(DLG[top]).hidden) { dlgClose(top); return; }
  for (const d of ['if', 'im', 'id']) if (!$(DLG[d]).hidden) { dlgClose(d); return; }
});

/* ── USTAWIENIA (administrator): dostęp i listy ──────────────────────────── */
function renderDostep() {
  const me = st.me, rs = [...st.dostep].sort((a, b) => cmpS(a.rola, b.rola) || String(a.imie || a.email).localeCompare(String(b.imie || b.email), 'pl'));
  $('dsRows').innerHTML = rs.length ? rs.map(d => `<tr><td>${esc(d.email)}</td><td>${esc(d.imie)}</td><td>${d.email === me ? esc(ROLA[d.rola]) + ' <span class="exwh">(Ty)</span>' : `<select data-dsr="${esc(d.email)}" aria-label="Poziom: ${esc(d.email)}"><option value="infolinia"${d.rola === 'infolinia' ? ' selected' : ''}>Pracownik infolinii</option><option value="moderator"${d.rola === 'moderator' ? ' selected' : ''}>Moderator</option><option value="admin"${d.rola === 'admin' ? ' selected' : ''}>Administrator</option></select>`}</td><td class="edit-ctl">${d.email === me ? '' : `<button class="eb" type="button" data-dsdel="${esc(d.email)}">Usuń</button>`}</td></tr>`).join('') : '<tr><td class="empty" colspan="4">Lista jest pusta.</td></tr>';
}
$('dsForm').addEventListener('submit', async e => {
  e.preventDefault(); if (!isKier()) return;
  const em = $('ds-e').value.trim().toLowerCase(), im = $('ds-i').value.trim().replace(/\s+/g, ' '), ro = $('ds-r').value;
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(em)) { $('dsStatus').textContent = 'Wpisz poprawny e-mail.'; $('ds-e').focus(); return; }
  if (!im) { $('dsStatus').textContent = 'Wpisz imię i nazwisko (pokazuje się jako przyjmujący).'; $('ds-i').focus(); return; }
  if (st.dostep.some(d => d.email === em)) { $('dsStatus').textContent = `${em} jest już na liście.`; return; }
  try { await zapisz(sb.from('dostep').insert({email: em, rola: ro, imie: im}).select('email')); $('ds-e').value = ''; $('ds-i').value = ''; $('dsStatus').textContent = `Dodano ${em}. Konto do logowania (ten e-mail i hasło) zakłada się w panelu Supabase.`; await loadAll(); }
  catch (er) { $('dsStatus').textContent = 'Nie udało się zapisać: ' + errText(er); }
});
$('dsRows').addEventListener('change', async e => {
  const s = e.target.closest('[data-dsr]'); if (!s || !isKier()) return;
  try { await zapisz(sb.from('dostep').update({rola: s.value}).eq('email', s.dataset.dsr).select('email')); $('dsStatus').textContent = `Zmieniono poziom: ${s.dataset.dsr} – ${ROLA[s.value]}.`; await loadAll(); }
  catch (er) { $('dsStatus').textContent = 'Nie udało się zapisać: ' + errText(er); }
});
$('dsRows').addEventListener('click', async e => {
  const b = e.target.closest('[data-dsdel]'); if (!b || !isKier()) return; const em = b.dataset.dsdel;
  if (!await infAsk({t: 'Usuń dostęp', p: `Odebrać dostęp do Infolinii kontu ${em}? Jego zgłoszenia i podbicia zostają.`, ok: 'Usuń'})) return;
  try { await zapisz(sb.from('dostep').delete().eq('email', em).select('email')); $('dsStatus').textContent = `Usunięto dostęp: ${em}.`; await loadAll(); }
  catch (er) { $('dsStatus').textContent = 'Nie udało się zapisać: ' + errText(er); }
});
const ulVals = box => [...box.querySelectorAll('[data-uli]')].map(i => i.value);
function renderUl() {
  const g = $('ulGrid'), L = infListy();
  g.innerHTML = INF_UL.map(([k, h]) => { const ed = st.ulEdit[k], arr = ed || L[k]; return `<section class="ulbox" data-ul="${k}"><h3>${esc(h)} <span class="cnt">${arr.filter(v => v.trim()).length}</span></h3><div class="ulrows">${arr.map((v, i) => `<div class="ulr"><input type="text" value="${esc(v)}" data-uli="${i}" aria-label="${esc(h)} – pozycja ${i + 1}" autocomplete="off"><button class="btn" type="button" data-uldel="${i}" title="Usuń z listy" aria-label="Usuń z listy: ${esc(v || 'pusta pozycja')}">×</button></div>`).join('')}</div><div class="dact"><button class="btn" type="button" data-uladd>+ Dodaj</button><span class="sp"></span>${ed ? '<button class="btn" type="button" data-ulundo>Cofnij zmiany</button>' : ''}<button class="btn pri" type="button" data-ulsave${ed ? '' : ' disabled'}>Zapisz</button></div></section>`; }).join('');
}
$('ulGrid').addEventListener('input', e => {
  const box = e.target.closest('[data-ul]'); if (!box || !e.target.matches('[data-uli]')) return;
  st.ulEdit[box.dataset.ul] = ulVals(box);
  const sv = box.querySelector('[data-ulsave]'); sv.disabled = false;
  if (!box.querySelector('[data-ulundo]')) sv.insertAdjacentHTML('beforebegin', '<button class="btn" type="button" data-ulundo>Cofnij zmiany</button>');
});
$('ulGrid').addEventListener('click', async e => {
  const box = e.target.closest('[data-ul]'); if (!box || !isKier()) return; const k = box.dataset.ul, h = (INF_UL.find(x => x[0] === k) || [])[1];
  const d = e.target.closest('[data-uldel]'); if (d) { const v = ulVals(box); v.splice(Number(d.dataset.uldel), 1); st.ulEdit[k] = v; renderUl(); return; }
  if (e.target.closest('[data-uladd]')) { st.ulEdit[k] = [...ulVals(box), '']; renderUl(); const ins = $('ulGrid').querySelectorAll(`[data-ul="${k}"] [data-uli]`); if (ins.length) ins[ins.length - 1].focus(); return; }
  if (e.target.closest('[data-ulundo]')) { delete st.ulEdit[k]; renderUl(); $('ulStatus').textContent = ''; return; }
  if (!e.target.closest('[data-ulsave]')) return;
  const seen = new Set(), v = ulVals(box).map(x => x.trim().replace(/\s+/g, ' ')).filter(x => x && !seen.has(norm(x)) && seen.add(norm(x)));
  if (!v.length) { $('ulStatus').textContent = `Lista „${h}” nie może być pusta.`; return; }
  if (k === 'stacje') v.sort((a, b) => a.localeCompare(b, 'pl'));
  try { await zapisz(sb.from('listy').update({[k]: v, zmieniono: new Date().toISOString()}).eq('id', 1).select('id')); delete st.ulEdit[k]; $('ulStatus').textContent = `Zapisano listę „${h}”.`; await loadAll(); renderUl(); }
  catch (er) { $('ulStatus').textContent = 'Nie udało się zapisać: ' + errText(er); }
});

/* DANE Z NARZĘDZIA „Serwis i Przegląd” (administrator): plik .json z narzędzia (Infolinia → Ustawienia → „Pobierz plik z danymi”)
   – zgłoszenia, podbicia, lista VEN, automaty stacjonarne i listy formularza; można wczytać ponownie (bez powtórek) */
let impData = null;
const podbKlucz = p => p.zgl_id + '|' + String(p.kiedy || '').replace(' ', 'T').slice(0, 19) + '|' + String(p.tekst || '').trim();
async function infImportDane(d) {
  const up = async (t, rows, k) => { for (let i = 0; i < rows.length; i += 200) { const {error} = await sb.from(t).upsert(rows.slice(i, i + 200), {onConflict: k}); if (error) throw new Error(t + ': ' + error.message); } };
  await up('ven_lista', d.ven_lista, 'ven'); await up('stacjonarne', d.stacjonarne, 'kod'); await up('zgloszenia', d.zgloszenia, 'id');
  const ids = [...new Set(d.podbicia.map(p => p.zgl_id))], jest = new Set();
  for (let i = 0; i < ids.length; i += 100) { const {data, error} = await sb.from('podbicia').select('zgl_id,kiedy,tekst').in('zgl_id', ids.slice(i, i + 100)); if (error) throw new Error('podbicia: ' + error.message); (data || []).forEach(p => jest.add(podbKlucz(p))); }
  const nowe = d.podbicia.filter(p => !jest.has(podbKlucz(p)));
  for (let i = 0; i < nowe.length; i += 200) { const {error} = await sb.from('podbicia').insert(nowe.slice(i, i + 200)); if (error) throw new Error('podbicia: ' + error.message); }
  const L = d.listy || {}, ch = {};
  ['przedmioty', 'stacje', 'zglaszajacy'].forEach(k => { if (Array.isArray(L[k]) && L[k].length) ch[k] = L[k]; });
  if (Object.keys(ch).length) { const {error} = await sb.from('listy').update(ch).eq('id', 1); if (error) throw new Error('listy: ' + error.message); }
  await loadAll();
  return `${d.zgloszenia.length} zgłoszeń, ${nowe.length} nowych podbić, ${d.ven_lista.length} VEN, ${d.stacjonarne.length} automatów stacjonarnych.`;
}
$('impFile').addEventListener('change', async e => {
  const f = e.target.files && e.target.files[0]; impData = null; $('impGo').hidden = true;
  if (!f) return;
  try {
    const d = JSON.parse(await f.text());
    if (!d || d.wersja !== 2 || !Array.isArray(d.zgloszenia) || !Array.isArray(d.podbicia) || !Array.isArray(d.ven_lista) || !Array.isArray(d.stacjonarne)) throw new Error('to nie jest plik z narzędzia „Serwis i Przegląd”');
    impData = d; $('impGo').hidden = false;
    $('impSt').textContent = `W pliku (${f.name}): ${d.zgloszenia.length} zgłoszeń, ${d.podbicia.length} podbić, ${d.ven_lista.length} VEN, ${d.stacjonarne.length} automatów stacjonarnych. Kliknij „Wczytaj do aplikacji”.`;
  } catch (er) { $('impSt').textContent = 'Nie da się odczytać pliku: ' + er.message + '.'; }
});
$('impGo').addEventListener('click', async () => {
  if (!impData || !isKier()) return;
  $('impGo').disabled = true; $('impSt').textContent = 'Wczytuję…';
  try { $('impSt').textContent = 'Wczytano: ' + await infImportDane(impData); impData = null; $('impGo').hidden = true; $('impFile').value = ''; }
  catch (er) { $('impSt').textContent = 'Nie udało się wczytać: ' + er.message; }
  finally { $('impGo').disabled = false; }
});

/* start */
if (!CFG.url && !window.__SB_MOCK) showLogin('brak', 'Aplikacja nie jest jeszcze połączona z bazą.');
else sb.auth.getSession().then(({data}) => setSession(data && data.session)).catch(() => showLogin('login'));

/* diagnostyka szerokości na telefonie: adres z ?diag pokazuje szerokość ekranu i elementy, które wystają */
if (/[?&]diag\b/.test(location.search)) setTimeout(() => {
  const W = document.documentElement.clientWidth, wy = [...document.querySelectorAll('body *')].filter(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.right > W + 1 && !e.parentElement.closest('[style*="overflow"]'); }).slice(0, 8).map(e => `${e.tagName.toLowerCase()}${e.id ? '#' + e.id : ''}.${[...e.classList].join('.')} ${Math.round(e.getBoundingClientRect().right)}`);
  const d = document.createElement('div'); d.style.cssText = 'position:fixed;left:8px;right:8px;top:8px;z-index:99;background:#ff0;color:#000;font:12px/1.35 monospace;padding:8px;border:2px solid #000;white-space:pre-wrap';
  d.textContent = `ekran ${innerWidth} · strona ${document.documentElement.scrollWidth} · widok ${W}${window.visualViewport ? ' · vv ' + Math.round(visualViewport.width) + '×' + Math.round(visualViewport.height) : ''}\n${wy.join('\n') || 'nic nie wystaje'}\n(dotknij, aby zamknąć)`;
  d.addEventListener('click', () => d.remove()); document.body.appendChild(d);
}, 2500);

/* ── OGŁOSZENIA: wspólny widok (ogloszenia_ui.js). Pracownicy tylko czytają; administrator dodaje, zmienia i usuwa – uprawnień pilnuje baza. ── */
const ogl = OGL.mount($('oglBox'), {pytaj: o => infAsk(o), api: async a => {
  const r = a.op === 'zapisz' ? await sb.rpc('ogloszenie_zapisz', {p_id: a.id || null, p_tytul: a.tytul, p_opis: a.opis})
    : a.op === 'usun' ? await sb.rpc('ogloszenie_usun', {p_id: a.id}) : await sb.rpc('ogloszenia_stan');
  if (r.error) throw new Error(errText(r.error));
  oglWidziane(r.data && r.data.lista);
  return r.data;
}});
/* „Nowe ogłoszenie”: czerwony pasek u góry ekranu dla pracownika infolinii – od dodania ogłoszenia do chwili, gdy pracownik otworzy zakładkę
   Ogłoszenia (raz dla każdego nowego ogłoszenia). Baza pamięta dla każdej osoby, do którego ogłoszenia już je widziała (ogloszenia_nowe,
   ogloszenia_przeczytane), więc pasek znika na wszystkich urządzeniach tej osoby. Zmiana treści ogłoszenia nie pokazuje paska ponownie. */
Object.assign(st, {oNowe: 0, oWidz: '', oSeq: 0});
function renderOAlert() {
  const b = $('oAlert'), n = st.rola === 'infolinia' ? st.oNowe : 0;
  b.hidden = !(n > 0) || st.view === 'ogloszenia';
  if (!b.hidden) b.textContent = n === 1 ? 'Nowe ogłoszenie' : `Nowe ogłoszenia (${n})`;
}
const oglPatrzy = () => st.rola === 'infolinia' && st.view === 'ogloszenia' && document.visibilityState === 'visible';
async function loadOAlert() {
  if (st.rola !== 'infolinia') { st.oNowe = 0; renderOAlert(); if (st.rola && st.view === 'ogloszenia') ogl.wczytaj(); return; }
  if (oglPatrzy()) { ogl.wczytaj(); return; }   /* zakładka otwarta: lista się odświeży, a po niej oglWidziane zapisze, że pracownik ją widział */
  const nr = ++st.oSeq;
  try { const {data, error} = await sb.rpc('ogloszenia_nowe'); if (!error && data && nr === st.oSeq) st.oNowe = +data.nowe || 0; } catch (_) {}
  renderOAlert();
}
/* lista ogłoszeń właśnie wczytana: jeśli pracownik ma otwartą zakładkę, zapisz, że widział ogłoszenia do najnowszego z tej listy */
async function oglWidziane(lista) {
  if (!oglPatrzy()) return;
  const d = lista && lista[0] ? String(lista[0].dodano || '') : '';
  if (!d || d === st.oWidz) { st.oSeq++; st.oNowe = 0; renderOAlert(); return; }
  const nr = ++st.oSeq;
  try { const {data, error} = await sb.rpc('ogloszenia_przeczytane', {p_do: d}); if (error) return; st.oWidz = d; if (nr === st.oSeq) st.oNowe = data ? +data.nowe || 0 : 0; } catch (_) { return; }
  renderOAlert();
}
$('oAlert').addEventListener('click', () => showView('ogloszenia', 'push'));

/* ── GRAFIK DYŻURÓW: dyspozycje pracowników (każdy zaznacza swoje kwadraty, widzi innych), obsada zamkniętego tygodnia;
   Kalendarz – kto kiedy miał dyżur (miesiąc w kafelkach, tylko do podglądu) i godziny w miesiącu;
   alert „Wprowadź grafik” od soboty 18:00 do niedzieli 18:00 przed tygodniem, gdy nic nie złożono.
   Terminów i uprawnień pilnuje baza (funkcje grafik_*). ── */
Object.assign(st, {gT: '', gS: null, gBusy: false, gAgain: false, gMsg: '', gAlert: null, gWid: 'tydzien', gK: '', gKS: null, gKBusy: false, gKAgain: false, gKMsg: ''});
const terazPL = () => new Date().toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'}).replace(' ', 'T');
async function loadGrafik() {
  if (!st.rola) return;
  if (st.gWid === 'kalendarz') return loadGKal();
  if (st.gBusy) { st.gAgain = true; return; }
  st.gBusy = true;
  if (!st.gT) st.gT = GRAF.plus(GRAF.tydzienDla(terazPL()), 7);
  const t = st.gT;
  try { const {data, error} = await sb.rpc('grafik_stan', {od: t, do_: t}); if (error) throw error; if (t === st.gT) { st.gS = data; st.gMsg = ''; } if (data && data.alert) st.gAlert = data.alert; }
  catch (e) { st.gMsg = 'Nie udało się wczytać grafiku: ' + errText(e); }
  finally { st.gBusy = false; renderGrafik(); renderGAlert(); if (st.gAgain || t !== st.gT) { st.gAgain = false; loadGrafik(); } }
}
let gT = 0; const gSoon = () => { clearTimeout(gT); gT = setTimeout(() => { loadGAlert(); if (st.view === 'grafik') loadGrafik(); }, 300); };
const gTel = () => matchMedia('(max-width:760px)').matches;
function renderGrafik() {
  if (st.view !== 'grafik') return;
  $('gTydz').hidden = st.gWid !== 'tydzien'; $('gKal').hidden = st.gWid !== 'kalendarz';
  document.querySelectorAll('[data-gwid]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.gwid === st.gWid)));
  if (st.gWid === 'kalendarz') return renderGKal();
  if (!st.gT) return;
  $('gTyt').textContent = 'Tydzień ' + GRAF.zakres(st.gT);
  const ok = st.gS && (st.gS.tygodnie || st.gS.osoby);
  if (!ok) { $('gSt').textContent = st.gMsg || 'Wczytuję…'; $('gGrid').innerHTML = ''; $('gBrak').hidden = true; $('gGot').hidden = true; return; }
  const M = GRAF.model(st.gS, st.gT), ja = M.osoby.find(o => o.email === M.ja), got = M.gotowe.has(M.ja);
  const kGot = got ? GRAF.kiedy(new Date(M.gotowe.get(M.ja)).toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'})) : '';
  $('gSt').textContent = st.gMsg || (got && !M.zamkniety ? `Kliknięto „Gotowe” (${kGot}) – administrator może rozpisać grafik. Aby coś zmienić, cofnij „Gotowe”.` : GRAF.stanTyg(M));
  $('gGrid').innerHTML = (gTel() ? GRAF.pionowo : GRAF.poziomo)(M, {obsada: false});
  const b = $('gBrak'); b.hidden = !ja || M.zamkniety; b.disabled = got;
  b.textContent = M.brak.has(M.ja) ? 'Cofnij „W tym tygodniu nie mogę”' : 'W tym tygodniu nie mogę';
  const g = $('gGot'); g.hidden = !GRAF.mozeGotowe(M); g.setAttribute('aria-pressed', String(got));
  g.textContent = got ? 'Cofnij „Gotowe”' : 'Gotowe';
}
matchMedia('(max-width:760px)').addEventListener('change', () => renderGrafik());
/* Kalendarz: miesiąc w kafelkach (tylko do podglądu) i godziny w tym miesiącu */
async function loadGKal() {
  if (!st.rola) return;
  if (st.gKBusy) { st.gKAgain = true; return; }
  st.gKBusy = true;
  if (!st.gK || st.gK < GRAF.KAL_OD) st.gK = [GRAF.miesiacDla(terazPL()), GRAF.KAL_OD].sort().pop();
  const m = st.gK, z = GRAF.miesZakres(m);
  try { const {data, error} = await sb.rpc('grafik_stan', {od: z.od, do_: z.do}); if (error) throw error; if (m === st.gK) { st.gKS = data; st.gKMsg = ''; } }
  catch (e) { st.gKMsg = 'Nie udało się wczytać kalendarza: ' + errText(e); }
  finally { st.gKBusy = false; renderGrafik(); if (st.gKAgain || m !== st.gK) { st.gKAgain = false; loadGKal(); } }
}
function renderGKal() {
  if (!st.gK || st.gK < GRAF.KAL_OD) st.gK = [GRAF.miesiacDla(terazPL()), GRAF.KAL_OD].sort().pop();
  const m = st.gK;
  document.querySelector('#gKal [data-gkm="-1"]').disabled = m <= GRAF.KAL_OD;
  $('gKTyt').textContent = GRAF.miesNazwa(m).replace(/^./, c => c.toUpperCase());
  $('gKGh').textContent = 'Godziny – ' + GRAF.miesNazwa(m);
  if (!st.gKS) { $('gKSt').textContent = st.gKMsg || 'Wczytuję…'; $('gKGrid').innerHTML = ''; $('gKGodz').innerHTML = ''; return; }
  $('gKSt').textContent = st.gKMsg || GRAF.kalStan(st.gKS, m);
  $('gKGrid').innerHTML = GRAF.kalendarz(st.gKS, m);
  $('gKGodz').innerHTML = GRAF.godzMies(st.gKS, m);
}
async function loadGAlert() {
  if (st.rola !== 'infolinia') { st.gAlert = null; renderGAlert(); return; }
  try { const {data, error} = await sb.rpc('grafik_alert'); if (!error) st.gAlert = data; } catch (_) {}
  renderGAlert();
}
function renderGAlert() {
  const a = st.gAlert, b = $('gAlert');
  b.hidden = !(a && a.pokaz && st.rola === 'infolinia');
  if (!b.hidden) b.textContent = `Wprowadź grafik na tydzień ${GRAF.zakres(String(a.tydzien).slice(0, 10))} – do niedzieli, 18:00`;
}
$('gAlert').addEventListener('click', () => { if (st.gAlert) st.gT = String(st.gAlert.tydzien).slice(0, 10); st.gWid = 'tydzien'; showView('grafik', 'push'); });
document.addEventListener('click', async e => {
  if (!e.target.closest) return;
  const wid = e.target.closest('[data-gwid]');
  if (wid) { st.gWid = wid.dataset.gwid; renderGrafik(); loadGrafik(); return; }
  const km = e.target.closest('[data-gkm]');
  if (km) { if (km.disabled || (+km.dataset.gkm < 0 && st.gK <= GRAF.KAL_OD)) return; st.gK = GRAF.miesPlus(st.gK || GRAF.miesiacDla(terazPL()), +km.dataset.gkm); st.gKS = null; renderGrafik(); loadGKal(); return; }
  const nav = e.target.closest('[data-gtyd]');
  if (nav && st.gT) { st.gT = GRAF.plus(st.gT, +nav.dataset.gtyd); st.gS = st.gS && {...st.gS}; renderGrafik(); loadGrafik(); return; }
  const k = e.target.closest('[data-gb]');
  if (k && st.gS) {
    const M = GRAF.model(st.gS, st.gT), b = +k.dataset.gb, em = k.dataset.ge, tak = !M.dys.has(em + '|' + b);
    if (!GRAF.mozeDys(M, em)) return;
    if (tak && em === st.me && st.gAlert && String(st.gAlert.tydzien).slice(0, 10) === st.gT) { st.gAlert = {...st.gAlert, pokaz: false}; renderGAlert(); }
    const dysp = (st.gS.dysp || []).filter(x => !(String(x[0]).slice(0, 10) === st.gT && x[1] === b && x[2] === em));
    st.gS = {...st.gS, dysp: tak ? [...dysp, [st.gT, b, em]] : dysp, zlozone: tak ? (st.gS.zlozone || []).filter(x => !(String(x[0]).slice(0, 10) === st.gT && x[1] === em)) : st.gS.zlozone};
    renderGrafik();
    try { const {error} = await sb.rpc('grafik_zaznacz', {t: st.gT, b, em, wart: tak}); if (error) throw error; }
    catch (er) { st.gMsg = 'Nie zapisano: ' + errText(er); }
    loadGrafik(); loadGAlert();
    return;
  }
  if (e.target.closest('#gGot') && st.gS) {
    const M = GRAF.model(st.gS, st.gT), wart = !M.gotowe.has(M.ja);
    if (!GRAF.mozeGotowe(M)) return;
    if (wart && !GRAF.zlozyl(M, M.ja)) { st.gMsg = 'Najpierw zaznacz swoje zmiany albo kliknij „W tym tygodniu nie mogę”, potem „Gotowe”.'; renderGrafik(); st.gMsg = ''; return; }
    const reszta = (st.gS.gotowe || []).filter(x => !(String(x[0]).slice(0, 10) === st.gT && x[1] === M.ja));
    st.gS = {...st.gS, gotowe: wart ? [...reszta, [st.gT, M.ja, new Date().toISOString()]] : reszta}; st.gMsg = ''; renderGrafik();
    try { const {error} = await sb.rpc('grafik_gotowe', {t: st.gT, wart}); if (error) throw error; }
    catch (er) { st.gMsg = 'Nie zapisano: ' + errText(er); }
    loadGrafik();
    return;
  }
  if (e.target.closest('#gBrak') && st.gS) {
    const M = GRAF.model(st.gS, st.gT), wart = !M.brak.has(M.ja);
    if (wart && GRAF.godzDys(M, M.ja) > 0 && !await infAsk({t: 'W tym tygodniu nie mogę', p: `Wyczyścić Twoje zaznaczone kwadraty w tygodniu ${GRAF.zakres(st.gT)}?`, ok: 'Wyczyść'})) return;
    if (wart && st.gAlert && String(st.gAlert.tydzien).slice(0, 10) === st.gT) { st.gAlert = {...st.gAlert, pokaz: false}; renderGAlert(); }
    try { const {error} = await sb.rpc('grafik_brak', {t: st.gT, em: M.ja, wart}); if (error) throw error; }
    catch (er) { st.gMsg = 'Nie zapisano: ' + errText(er); }
    loadGrafik(); loadGAlert();
  }
});
