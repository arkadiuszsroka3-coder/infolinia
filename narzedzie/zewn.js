/* STRONA MODERATORA – narzędzie „Serwis i Przegląd” poza claude.ai (ten sam kod narzędzia, ten sam wygląd).
   Ten plik daje narzędziu to, co na claude.ai daje claude.ai (window.claude): bazę danych, użytkownika i zapis plików.
   Dane:  zgłoszenia infolinii – tabele aplikacji infolinii (zgloszenia, podbicia): wspólne na żywo z pracownikami infolinii;
          pozostałe dane narzędzia – tabela dokumenty: kopia, którą centrala (Surface Go) wymienia z narzędziem w obie strony.
          Kont narzędzia (login i hasło administratora) tu nie ma – nie trafiają do Supabase.
   Logowanie: to samo konto co w aplikacji infolinii (e-mail i hasło); wejść może moderator i administrator.
   Uprawnień pilnuje baza (reguły RLS), nie ta strona. */
(() => {
  const CFG = window.INFOLINIA_CFG || {};
  const sb = window.__SB_MOCK || window.supabase.createClient(CFG.url, CFG.key, {auth: {persistSession: true, autoRefreshToken: true, detectSessionInUrl: false}});
  const Sx = v => String(v ?? '').trim();
  const POMIN = new Set(['ustawienia/centrala', 'ustawienia/supabase']);   /* stan centrali i wymiany – tylko w narzędziu */
  const KOL_RE = /^[a-z][a-z0-9_]{0,39}$/;

  /* skrót danych – ten sam co w narzędziu (wymiana porównuje skróty) */
  const h53 = s => { let a = 0xdeadbeef, b = 0x41c6ce57; for (let i = 0; i < s.length; i++) { const c = s.charCodeAt(i); a = Math.imul(a ^ c, 2654435761); b = Math.imul(b ^ c, 1597334677); } a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909); b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909); return (4294967296 * (2097151 & b) + (a >>> 0)).toString(36); };
  const kan = v => v === null || typeof v !== 'object' ? JSON.stringify(v ?? null) : Array.isArray(v) ? '[' + v.map(kan).join(',') + ']'
    : '{' + Object.keys(v).filter(k => v[k] !== undefined).sort().map(k => JSON.stringify(k) + ':' + kan(v[k])).join(',') + '}';
  const skrot = d => h53(kan(d));

  const zewn = {rola: '', email: '', imie: '', imiona: new Map(), wyloguj, konta, grafik, skrot};
  const S = {dok: new Map(), zm: new Map(), inf: new Map(), podb: new Map(), pId: new Set(), sl: new Map(), kD: '', kZ: '', kP: 0};
  let gotoweR; const gotowe = new Promise(r => { gotoweR = r; });

  /* ── ekran przed wejściem ─────────────────────────────────────────────── */
  let ovl = null, ovlHtml = null;
  function pokaz() {
    if (ovlHtml === null || !document.body) return;
    if (!ovl) { ovl = document.createElement('div'); ovl.id = 'zewnOvl'; ovl.setAttribute('role', 'dialog'); ovl.style.cssText = 'position:fixed;inset:0;z-index:9999;display:grid;place-items:center;padding:24px;background:var(--bg,#f6f5f1);color:var(--ink,#111);font:16px/1.5 Barlow,system-ui,sans-serif'; document.body.appendChild(ovl); }
    ovl.innerHTML = `<div style="max-width:420px;width:100%;text-align:center"><div style="display:inline-block;font:700 22px/1 'Barlow Condensed',sans-serif;background:var(--ink,#111);color:var(--bg,#fff);padding:6px 10px;border-radius:6px;margin-bottom:16px">VEN</div>${ovlHtml}</div>`;
  }
  document.addEventListener('DOMContentLoaded', pokaz, {once: true});
  function ekran(html) { ovlHtml = html; pokaz(); }
  const ukryjEkran = () => { ovlHtml = null; if (ovl) { ovl.remove(); ovl = null; } };
  const przycisk = (t, id) => `<button type="button" id="${id}" style="min-height:44px;padding:8px 18px;margin:6px;border-radius:10px;border:2px solid var(--ink,#111);background:var(--bg,#fff);color:var(--ink,#111);font:600 16px Barlow,sans-serif;cursor:pointer">${t}</button>`;
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
  function blad(t) {
    ekran(`<p>${esc(t)}</p>${przycisk('Spróbuj ponownie', 'zwRe')}`);
    setTimeout(() => { const b = document.getElementById('zwRe'); if (b) b.onclick = () => location.reload(); }, 0);
  }

  /* ── baza: wczytanie, zmiany na żywo ──────────────────────────────────── */
  async function wszystkie(q) {
    const out = [];
    for (let i = 0; ; i += 1000) { const {data, error} = await q().range(i, i + 999); if (error) throw error; out.push(...(data || [])); if (!data || data.length < 1000) break; }
    return out;
  }
  const dt = v => v ? Sx(v).replace(' ', 'T').slice(0, 19) : '';
  const dtOr = v => /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/.test(Sx(v)) ? Sx(v).slice(0, 19) : null;
  const listaOf = x => x.kosz ? 'Kosz' : x.status === 'Archiwum' ? 'Archiwum' : x.status === 'Niepotwierdzone' ? 'Niepotwierdzone' : x.uspr === true ? 'Usprawnienia zdalne' : 'Tablica zgłoszeń';
  /* zgłoszenie z bazy aplikacji → dokument narzędzia (te same pola co w narzędziu) */
  function infDok(z, P) {
    const kosz = z.kosz_kiedy ? {kiedy: dt(z.kosz_kiedy), kto: Sx(z.kosz_kto).toLowerCase()} : null;
    const d = {data: dt(z.data), przyjal: Sx(z.przyjal).toLowerCase(), przyjalOs: '', status: Sx(z.status) || 'Przyjęte', dataReal: dt(z.data_real), dataZak: dt(z.data_zak),
      dataSerw: z.data_serw ? Sx(z.data_serw).slice(0, 10) : '', ven: Sx(z.ven).toUpperCase(), stacja: Sx(z.stacja), przedmiot: Sx(z.przedmiot), opis: String(z.opis ?? '').trim(),
      bladAut: Sx(z.blad_aut), bladTerm: Sx(z.blad_term), zglaszajacy: Sx(z.zglaszajacy), wyl: z.wyl === true, uspr: z.uspr === true, kosz,
      podbicia: (P || []).map(p => ({kiedy: dt(p.kiedy), tekst: Sx(p.tekst), kto: Sx(p.kto).toLowerCase(), os: ''})), utworzono: Sx(z.utworzono), zmieniono: Sx(z.zmieniono)};
    d.lista = listaOf(d);
    return d;
  }
  /* dokument narzędzia → kolumny tabeli zgłoszeń */
  const doWiersza = x => ({data: dtOr(x.data), przyjal: Sx(x.przyjal).toLowerCase(), status: Sx(x.status) || 'Przyjęte', data_real: dtOr(x.dataReal), data_zak: dtOr(x.dataZak),
    data_serw: /^\d{4}-\d\d-\d\d$/.test(Sx(x.dataSerw)) ? Sx(x.dataSerw) : null, ven: Sx(x.ven).toUpperCase(), stacja: Sx(x.stacja), przedmiot: Sx(x.przedmiot),
    opis: String(x.opis ?? '').trim(), blad_aut: Sx(x.bladAut), blad_term: Sx(x.bladTerm), zglaszajacy: Sx(x.zglaszajacy), wyl: x.wyl === true, uspr: x.uspr === true,
    kosz_kiedy: x.kosz && Sx(x.kosz.kiedy) ? dtOr(x.kosz.kiedy) || teraz() : null, kosz_kto: x.kosz && Sx(x.kosz.kiedy) ? Sx(x.kosz.kto).toLowerCase() : null});
  const teraz = () => { const t = new Date(), p = n => String(n).padStart(2, '0'); return `${t.getFullYear()}-${p(t.getMonth() + 1)}-${p(t.getDate())}T${p(t.getHours())}:${p(t.getMinutes())}:${p(t.getSeconds())}`; };
  const imie = (e, i) => { e = Sx(e).toLowerCase(); if (e && Sx(i)) zewn.imiona.set(e, Sx(i)); };

  function przyjmijDok(rows) {
    const zm = new Set();
    for (const r of rows) {
      const k = r.kolekcja + '/' + r.id; if (S.zm.get(k) === r.zmieniono) continue;
      S.zm.set(k, r.zmieniono); zm.add(r.kolekcja);
      const m = S.dok.get(r.kolekcja) || S.dok.set(r.kolekcja, new Map()).get(r.kolekcja);
      if (r.usuniety) m.delete(r.id); else m.set(r.id, r.dane && typeof r.dane === 'object' ? r.dane : {});
      if (r.zmieniono > S.kD) S.kD = r.zmieniono;
    }
    return zm;
  }
  function przyjmijInf(zs, ps) {
    let zm = false;
    for (const z of zs) { const o = S.inf.get(z.id); if (!o || o.zmieniono !== z.zmieniono) { S.inf.set(z.id, z); zm = true; } imie(z.przyjal, z.przyjal_imie); if (z.zmieniono > S.kZ) S.kZ = z.zmieniono; }
    for (const p of ps) {
      if (S.pId.has(p.id)) continue; S.pId.add(p.id); zm = true;
      const l = S.podb.get(p.zgl_id) || S.podb.set(p.zgl_id, []).get(p.zgl_id);
      const kl = dt(p.kiedy) + '|' + Sx(p.tekst), i = l.findIndex(x => !x.id && dt(x.kiedy) + '|' + Sx(x.tekst) === kl);   /* zastępuje własne, jeszcze niepotwierdzone */
      if (i >= 0) l.splice(i, 1, p); else l.push(p);
      l.sort((a, b) => dt(a.kiedy) < dt(b.kiedy) ? -1 : dt(a.kiedy) > dt(b.kiedy) ? 1 : 0);
      imie(p.kto, p.kto_imie); if (p.id > S.kP) S.kP = p.id;
    }
    return zm;
  }
  async function wczytaj() {
    const [D, Z, P] = await Promise.all([
      wszystkie(() => sb.from('dokumenty').select('kolekcja,id,dane,usuniety,zmieniono').order('zmieniono').order('kolekcja').order('id')),
      wszystkie(() => sb.from('zgloszenia').select('*').order('zmieniono').order('id')),
      wszystkie(() => sb.from('podbicia').select('*').order('id'))]);
    przyjmijDok(D); przyjmijInf(Z, P);
    try { const {data} = await sb.rpc('konta_lista'); for (const k of data || []) imie(k.email, k.imie); } catch (_) {}
  }
  const wstecz = (iso, s) => { const t = Date.parse(iso); return t ? new Date(t - s * 1000).toISOString() : '1970-01-01T00:00:00Z'; };
  async function nowe() {
    const [D, Z, P] = await Promise.all([
      wszystkie(() => sb.from('dokumenty').select('kolekcja,id,dane,usuniety,zmieniono').gte('zmieniono', wstecz(S.kD, 30)).order('zmieniono').order('kolekcja').order('id')),
      wszystkie(() => sb.from('zgloszenia').select('*').gte('zmieniono', wstecz(S.kZ, 30)).order('zmieniono').order('id')),
      wszystkie(() => sb.from('podbicia').select('*').gt('id', Math.max(0, S.kP - 50)).order('id'))]);
    for (const k of przyjmijDok(D)) emit(k);
    if (przyjmijInf(Z, P)) emit('infolinia');
  }
  let odT = 0, odBusy = false, odZnow = false;
  function odswiez(ms = 150) { clearTimeout(odT); odT = setTimeout(odswiezTeraz, ms); }
  async function odswiezTeraz() {
    if (odBusy) { odZnow = true; return; }
    odBusy = true;
    try { await nowe(); } catch (_) {} finally { odBusy = false; if (odZnow) { odZnow = false; odswiez(); } }
  }
  function naZywo() {
    try {
      sb.channel('narzedzie-moderator')
        .on('postgres_changes', {event: '*', schema: 'public', table: 'dokumenty'}, () => odswiez())
        .on('postgres_changes', {event: '*', schema: 'public', table: 'zgloszenia'}, () => odswiez())
        .on('postgres_changes', {event: '*', schema: 'public', table: 'podbicia'}, () => odswiez())
        .subscribe();
    } catch (_) {}
    setInterval(() => { if (document.visibilityState === 'visible') odswiez(0); }, 15000);   /* gdyby zmiany na żywo nie dochodziły */
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') odswiez(0); });
    window.addEventListener('online', () => odswiez(0));
  }

  /* ── migawki dla narzędzia (jak baza artefaktu: onSnapshot z całą kolekcją) ─────────── */
  function migawka(kol) {
    let docs;
    if (kol === 'infolinia') docs = [...S.inf.values()].map(z => [z.id, infDok(z, S.podb.get(z.id))]);
    else if (kol === 'konta') docs = [];
    else docs = [...(S.dok.get(kol) || new Map())];
    return {docs: docs.map(([id, d]) => { const c = JSON.parse(JSON.stringify(d)); return {id, data: () => c}; }), metadata: {fromCache: false}, size: docs.length, empty: !docs.length};
  }
  function emit(kol) { for (const cb of S.sl.get(kol) || []) { try { cb(migawka(kol)); } catch (e) { console.error(e); } } }

  /* ── zapis ────────────────────────────────────────────────────────────── */
  const tekstBledu = e => { const m = Sx(e && (e.message || e.details || e)); return /row-level security|permission denied|42501/i.test(m + ' ' + Sx(e && e.code)) ? 'Brak uprawnień do tej zmiany.' : Sx(e && e.code) === '23505' ? 'Taki wpis już jest.' : m || 'błąd zapisu'; };
  const odmowa = () => Object.assign(new Error('Brak dostępu.'), {code: 'permission_denied'});
  const brak = () => Object.assign(new Error('Ten dokument już nie istnieje – odśwież stronę.'), {code: 'not_found'});
  const kopia = d => JSON.parse(JSON.stringify(d ?? {}));
  async function zapisz(kol, id, d) {
    if (kol === 'konta') throw odmowa();
    if (POMIN.has(kol + '/' + id)) return;
    if (kol === 'infolinia') return infZapisz(id, kopia(d), false);
    if (!KOL_RE.test(kol) || !id || id.includes('/')) throw new Error('Nieprawidłowe miejsce zapisu.');
    d = kopia(d);
    const m = S.dok.get(kol) || S.dok.set(kol, new Map()).get(kol), stare = m.get(id);
    m.set(id, d); emit(kol);
    const {error} = await sb.from('dokumenty').upsert({kolekcja: kol, id, dane: d, skrot: skrot(d), usuniety: null}, {onConflict: 'kolekcja,id'});
    if (error) { if (stare === undefined) m.delete(id); else m.set(id, stare); emit(kol); throw new Error(tekstBledu(error)); }
  }
  async function zmien(kol, id, ch) {
    if (kol === 'konta') throw odmowa();
    if (POMIN.has(kol + '/' + id)) return;
    if (kol === 'infolinia') return infZapisz(id, kopia(ch), true);
    const cur = (S.dok.get(kol) || new Map()).get(id);
    if (cur === undefined) throw brak();
    return zapisz(kol, id, {...cur, ...kopia(ch)});
  }
  async function usun(kol, id) {
    if (kol === 'konta') throw odmowa();
    if (POMIN.has(kol + '/' + id)) return;
    if (kol === 'infolinia') throw new Error('Zgłoszeń nie usuwa się na stałe – służy do tego Kosz.');
    const m = S.dok.get(kol), stare = m && m.get(id);
    if (stare === undefined) return;
    m.delete(id); emit(kol);
    const {error} = await sb.from('dokumenty').update({usuniety: new Date().toISOString()}).eq('kolekcja', kol).eq('id', id);
    if (error) { m.set(id, stare); emit(kol); throw new Error(tekstBledu(error)); }
  }
  const nowyId = () => { const a = crypto.getRandomValues(new Uint8Array(10)); return [...a].map(x => 'abcdefghijklmnopqrstuvwxyz0123456789'[x % 36]).join(''); };
  const klPodb = p => dt(p.kiedy) + '|' + Sx(p.tekst);
  async function infZapisz(id, d, czesc) {
    const z0 = S.inf.get(id), P0 = S.podb.get(id) || [], stary = z0 ? infDok(z0, P0) : null;
    if (czesc && !stary) throw brak();
    const nowy = czesc ? {...stary, ...d} : d, w = doWiersza(nowy);
    const zm = {};
    if (stary) { const w0 = doWiersza(stary); for (const k of Object.keys(w)) if (JSON.stringify(w[k]) !== JSON.stringify(w0[k])) zm[k] = w[k]; if ('przyjal' in zm) zm.przyjal_imie = zewn.imiona.get(zm.przyjal) || ''; }
    const znane = new Set(P0.map(klPodb));
    const nowePodb = (Array.isArray(nowy.podbicia) ? nowy.podbicia : []).filter(p => p && Sx(p.tekst) && dtOr(p.kiedy) && !znane.has(klPodb(p)))
      .map(p => ({zgl_id: id, kiedy: dtOr(p.kiedy), tekst: Sx(p.tekst), kto: Sx(p.kto).toLowerCase() || zewn.email, kto_imie: zewn.imiona.get(Sx(p.kto).toLowerCase() || zewn.email) || ''}));
    /* od razu na ekranie; po zapisie w bazie przyjdzie wersja z bazy */
    const tu = teraz();
    S.inf.set(id, z0 ? {...z0, ...zm} : {id, ...w, data: w.data || tu, przyjal_imie: zewn.imiona.get(w.przyjal) || '', utworzono: tu, zmieniono: tu});
    if (nowePodb.length) S.podb.set(id, [...P0, ...nowePodb]);
    emit('infolinia');
    try {
      if (!z0) { const {error} = await sb.from('zgloszenia').insert({id, ...w, przyjal_imie: zewn.imiona.get(w.przyjal) || ''}); if (error) throw error; }
      else if (Object.keys(zm).length) { const {data, error} = await sb.from('zgloszenia').update(zm).eq('id', id).select('id'); if (error) throw error; if (!data || !data.length) throw new Error('Brak uprawnień do zmiany tego zgłoszenia.'); }
      if (nowePodb.length) { const {error} = await sb.from('podbicia').insert(nowePodb); if (error && Sx(error.code) !== '23505') throw error; }
    } catch (e) {
      if (z0) S.inf.set(id, z0); else S.inf.delete(id);
      S.podb.set(id, P0); if (!P0.length) S.podb.delete(id);
      emit('infolinia'); throw new Error(tekstBledu(e));
    }
    odswiez(0);
  }

  const db = {
    collection: kol => ({
      onSnapshot(cb) { const l = S.sl.get(kol) || S.sl.set(kol, new Set()).get(kol); l.add(cb); setTimeout(() => { if (l.has(cb)) { try { cb(migawka(kol)); } catch (e) { console.error(e); } } }, 0); return () => l.delete(cb); },
      add: async d => { const id = nowyId(); await zapisz(kol, id, d); return {id}; },
      doc: id => db.doc(kol + '/' + id)
    }),
    doc: path => { const i = String(path).indexOf('/'), kol = String(path).slice(0, i), id = String(path).slice(i + 1); return {id, path, set: d => zapisz(kol, id, d), update: d => zmien(kol, id, d), delete: () => usun(kol, id)}; }
  };

  /* ── konta aplikacji (Ustawienia → Konta) – uprawnień pilnuje baza ─────── */
  async function konta(a) {
    const op = a && a.op, email = Sx(a && a.email).toLowerCase();
    if (op === 'dodaj') { const {error} = await sb.from('dostep').insert({email, rola: a.rola, imie: Sx(a.imie)}); if (error) throw new Error(Sx(error.code) === '23505' ? 'Ten e-mail już jest na liście.' : tekstBledu(error)); }
    else if (op === 'zmien') { const {data, error} = await sb.from('dostep').update({imie: Sx(a.imie), rola: a.rola}).eq('email', email).select('email'); if (error) throw new Error(tekstBledu(error)); if (!data || !data.length) throw new Error('Brak uprawnień do tego konta.'); }
    else if (op === 'usun') { const {data, error} = await sb.from('dostep').delete().eq('email', email).select('email'); if (error) throw new Error(tekstBledu(error)); if (!data || !data.length) throw new Error('Brak uprawnień do tego konta.'); }
    const {data, error} = await sb.rpc('konta_lista');
    if (error) throw new Error(tekstBledu(error));
    for (const k of data || []) imie(k.email, k.imie);
    return {konta: data || []};
  }
  /* grafik dyżurów (Infolinia → Grafik) – te same funkcje bazy co aplikacja infolinii; uprawnień i terminów pilnuje baza */
  async function grafik(a) {
    a = a || {};
    const op = a.op || 'stan', t = a.tydzien || null;
    const call = async (fn, args) => { const {data, error} = await sb.rpc(fn, args); if (error) throw new Error(tekstBledu(error)); return data; };
    if (op === 'zaznacz') await call('grafik_zaznacz', {t, b: a.blok, em: a.email, wart: !!a.wart});
    else if (op === 'brak') await call('grafik_brak', {t, em: a.email, wart: !!a.wart});
    else if (op === 'obsada') await call('grafik_obsada', {t, b: a.blok, em: a.email || ''});
    else if (op === 'przelicz') await call('grafik_zamknij', {t, nadpisz: true});
    else if (op === 'osoba') await call('grafik_osoba', {em: a.email, nazwa: a.info800 || ''});
    else if (op !== 'stan') throw new Error('Nieznana operacja grafiku.');
    return call('grafik_stan', {od: a.od || t, do_: a.do || t});
  }
  async function wyloguj() { try { await sb.auth.signOut(); } catch (_) {} location.replace('../'); }

  const user = {can: async () => true, isOwner: async () => false};
  const downloads = {save: async o => {
    const blob = o && o.data instanceof Blob ? o.data : new Blob([String(o && o.data != null ? o.data : '')], {type: (o && o.mimeType) || 'application/octet-stream'});
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = Sx(o && o.filename) || 'plik'; document.body.appendChild(a); a.click();
    setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 2000);
    return {status: 'saved'};
  }};
  window.claude = {use: async n => n === 'db' ? gotowe : n === 'user' ? user : n === 'downloads' ? downloads : null, zewn};

  /* ── start: sesja z aplikacji infolinii, poziom konta, dane ───────────── */
  async function start() {
    ekran('<p>Łączę z bazą danych…</p>');
    let s;
    try { s = (await sb.auth.getSession()).data.session; } catch (e) { return blad('Nie udało się połączyć: ' + tekstBledu(e)); }
    if (!s || !s.user) { location.replace('../?dalej=narzedzie'); return; }
    const email = Sx(s.user.email).toLowerCase();
    const {data, error} = await sb.from('dostep').select('rola,imie').eq('email', email).maybeSingle();
    if (error) return blad('Nie udało się sprawdzić dostępu: ' + tekstBledu(error));
    if (!data || !['admin', 'moderator'].includes(data.rola)) {
      ekran(`<p>Konto <b>${esc(email)}</b> nie ma dostępu do tej strony – jest dla moderatora.</p>${przycisk('Aplikacja infolinii', 'zwApp')}${przycisk('Wyloguj', 'zwOut')}`);
      setTimeout(() => { document.getElementById('zwApp').onclick = () => location.replace('../'); document.getElementById('zwOut').onclick = () => wyloguj(); }, 0);
      return;
    }
    Object.assign(zewn, {email, rola: data.rola, imie: Sx(data.imie) || email});
    imie(email, data.imie);
    try { await wczytaj(); } catch (e) { return blad('Nie udało się wczytać danych: ' + tekstBledu(e)); }
    if (!S.dok.size) return blad('Kopia danych narzędzia nie jest jeszcze gotowa – centrala (Surface Go) prześle ją przy najbliższej wymianie. Spróbuj za kilka minut.');
    naZywo();
    ukryjEkran();
    gotoweR(db);
  }
  sb.auth.onAuthStateChange(ev => { if (ev === 'SIGNED_OUT') location.replace('../'); });
  start();
})();
