/* GRAFIK DYŻURÓW INFOLINII – wspólny widok (aplikacja infolinii i narzędzie „Serwis i Przegląd”; ten sam kod w obu).
   Tydzień grafiku: poniedziałek 7:00 → następny poniedziałek 7:00, 14 bloków po 12 h: blok 2·d = dzień d 7–19, 2·d+1 = dzień d 19–7.
   Kwadrat: zielony – ta osoba może mieć dyżur (dyspozycja); „12” – ma dyżur jako pierwsza osoba (obsada zamkniętego tygodnia).
   Stan z bazy: funkcja grafik_stan (teraz, ja, rola, ust, osoby, tygodnie z obsadą, dysp, zlozone, gotowe, godziny, alert).
   Tydzień zamknięty: po niedzieli 18:00 albo wcześniej, gdy administrator go rozpisał (jest obsada). „Gotowe” – pracownik na najbliższy
   tydzień: sygnał dla administratora; po „Gotowe” pracownik nie zmienia zaznaczeń, dopóki go nie cofnie.
   Kalendarz (tylko do podglądu): miesiąc w kafelkach dni – górna połowa 7–19, dolna 19–7, w każdej pierwszy konsultant
   z obsady zamkniętych tygodni (zmiana bez dyspozycji – Arkadiusz); pod spodem godziny w tym miesiącu (od 1. dnia 7:00 do 1. dnia następnego miesiąca 7:00). */
const GRAF = (() => {
  const DNI = ['pon', 'wt', 'śr', 'czw', 'pt', 'so', 'nd'];
  const MIES = ['styczeń', 'luty', 'marzec', 'kwiecień', 'maj', 'czerwiec', 'lipiec', 'sierpień', 'wrzesień', 'październik', 'listopad', 'grudzień'];
  const MIES_D = ['stycznia', 'lutego', 'marca', 'kwietnia', 'maja', 'czerwca', 'lipca', 'sierpnia', 'września', 'października', 'listopada', 'grudnia'];
  const p2 = n => String(n).padStart(2, '0');
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
  const dOf = s => { const [y, m, d] = String(s).slice(0, 10).split('-').map(Number); return new Date(y, m - 1, d); };
  const iso = d => `${d.getFullYear()}-${p2(d.getMonth() + 1)}-${p2(d.getDate())}`;
  const plus = (s, n) => { const d = dOf(s); d.setDate(d.getDate() + n); return iso(d); };
  const dm = s => { const d = dOf(s); return `${p2(d.getDate())}.${p2(d.getMonth() + 1)}`; };
  const ts = v => String(v || '').replace(' ', 'T').slice(0, 19);
  /* tydzień grafiku dla chwili (czas polski RRRR-MM-DDTGG:MM:SS): poniedziałek, od którego 7:00 trwa ten tydzień */
  const tydzienDla = v => { const s = ts(v), d = dOf(s), h = +s.slice(11, 13) || 0; if (h < 7) d.setDate(d.getDate() - 1); d.setDate(d.getDate() - (d.getDay() + 6) % 7); return iso(d); };
  const blokada = t => plus(t, -1) + 'T18:00:00';
  const przypomnienie = t => plus(t, -2) + 'T18:00:00';
  const blokStart = (t, b) => plus(t, Math.floor(b / 2)) + (b % 2 ? 'T19:00:00' : 'T07:00:00');
  const blokNazwa = (t, b) => `${DNI[Math.floor(b / 2)]} ${dm(plus(t, Math.floor(b / 2)))} ${b % 2 ? '19–7' : '7–19'}`;
  const zakres = t => `${dm(t)}–${dm(plus(t, 6))}`;
  const kiedy = v => { const s = ts(v); return s ? `${s.slice(8, 10)}.${s.slice(5, 7)} ${s.slice(11, 16)}` : ''; };
  const nazwa = o => o ? (o.info800 || String(o.imie || '').split(' ')[0] || o.email) : '';

  /* model tygodnia t ze stanu z bazy */
  function model(S, t) {
    S = S || {};
    const tyg = (S.tygodnie || []).find(w => String(w.tydzien).slice(0, 10) === t) || null;
    const plan = tyg && Array.isArray(tyg.plan) ? tyg.plan : null;
    const dys = new Set((S.dysp || []).filter(x => String(x[0]).slice(0, 10) === t).map(x => x[2] + '|' + x[1]));
    const brak = new Set((S.zlozone || []).filter(x => String(x[0]).slice(0, 10) === t).map(x => x[1]));
    const osoby = (S.osoby || []).filter(o => o.pracownik || (plan && plan.includes(o.email)) || [...dys].some(k => k.startsWith(o.email + '|')));
    const teraz = ts(S.teraz);
    const ust = S.ust || {};
    const gotowe = new Map((S.gotowe || []).filter(x => String(x[0]).slice(0, 10) === t).map(x => [x[1], x[2]]));
    return {t, S, tyg, plan, dys, brak, osoby, teraz, ust, gotowe, zamkniety: !!plan || (!!teraz && teraz >= blokada(t)), ja: S.ja || '',
      nastepny: !!teraz && t === plus(tydzienDla(teraz), 7), kier: S.rola === 'admin' || S.rola === 'moderator', start: String(ust.start || '').slice(0, 10)};
  }
  /* „Gotowe”: pracownik klika na najbliższy tydzień, dopóki nie jest rozpisany; administrator widzi, kto już kliknął */
  const pracownik = (M, e) => (M.S.osoby || []).some(o => o.email === e && o.pracownik);
  const mozeGotowe = M => pracownik(M, M.ja) && M.nastepny && !M.zamkniety;
  function gotowosc(M) {
    const prac = (M.S.osoby || []).filter(o => o.pracownik), czas = e => new Date(M.gotowe.get(e)).toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'});
    const tak = prac.filter(o => M.gotowe.has(o.email)).map(o => ({o, kiedy: kiedy(czas(o.email))})), nie = prac.filter(o => !M.gotowe.has(o.email));
    return {tak, nie, wszyscy: prac.length > 0 && !nie.length};
  }
  const godzObs = (M, e) => M.plan ? M.plan.filter(x => x === e).length * 12 : 0;
  const godzDys = (M, e) => { let n = 0; for (let b = 0; b < 14; b++) if (M.dys.has(e + '|' + b)) n++; return n * 12; };
  const zlozyl = (M, e) => M.brak.has(e) || godzDys(M, e) > 0;
  const mozeDys = (M, e) => M.kier || (e === M.ja && !M.zamkniety && !M.gotowe.has(e));
  function kom(M, o, b) {
    const e = o.email, tak = M.dys.has(e + '|' + b), ob = !!(M.plan && M.plan[b] === e), ed = mozeDys(M, e);
    const opis = `${nazwa(o)}, ${blokNazwa(M.t, b)}: ${tak ? 'może' : 'nie zgłoszono'}${ob ? ', dyżur' : ''}`;
    const in_ = ob ? '<b>12</b>' : '';
    return `<td class="gr-gk${tak ? ' gr-gt' : ''}${e === M.ja ? ' gr-gja' : ''}">${ed ? `<button type="button" class="gr-gkb" data-gb="${b}" data-ge="${esc(e)}" aria-pressed="${tak}" aria-label="${esc(opis)}">${in_}</button>` : `<span class="gr-gkv" title="${esc(opis)}">${in_}</span>`}</td>`;
  }
  const sumaKom = (M, o) => `<td class="gr-gs">${M.plan ? godzObs(M, o.email) : godzDys(M, o.email)}${M.brak.has(o.email) ? '<span class="gr-gnm">nie może</span>' : ''}</td>`;
  const nazwaKom = (M, o) => `<th class="gr-gn" scope="row">${esc(nazwa(o))}</th>`;
  const pustyNazwa = M => esc(M.ust.pusty_pierwszy || 'Arkadiusz');
  function obsSel(M, b) {
    const cur = M.plan ? M.plan[b] : '';
    const opc = [['', M.ust.pusty_pierwszy || 'Arkadiusz'], ...M.osoby.filter(o => o.pracownik || o.email === cur).map(o => [o.email, nazwa(o) + (M.dys.has(o.email + '|' + b) ? ' ✓' : '')])];
    return `<select class="gr-gsel" data-gob="${b}" aria-label="Obsada: ${esc(blokNazwa(M.t, b))}">${opc.map(([v, n]) => `<option value="${esc(v)}"${v === cur ? ' selected' : ''}>${esc(n)}</option>`).join('')}</select>`;
  }
  /* Arkadiusz nie zgłasza dyspozycji – system daje mu zmiany, na które nikt się nie zgłosił:
     tydzień z obsadą – „12” w tych zmianach; tydzień otwarty – „auto” w zmianach, na które jeszcze nikt się nie zgłosił */
  const nikt = (M, b) => ![...M.dys].some(k => k.endsWith('|' + b));
  const otwarty = M => !M.plan && !M.zamkniety && !(M.start && M.t < M.start);
  const pusKom = (M, b) => `<td class="gr-gk gr-gauto">${M.plan ? (M.plan[b] === '' ? '<b>12</b>' : '') : otwarty(M) && nikt(M, b) ? '<span class="gr-gau" title="Nikt się jeszcze nie zgłosił – zmiana przypadnie automatycznie">auto</span>' : ''}</td>`;
  const pusSuma = M => `<td class="gr-gs">${M.plan ? M.plan.filter(x => x === '').length * 12 : ''}</td>`;
  const obsKom = (M, b) => `<td class="gr-gob">${M.plan ? obsSel(M, b) : ''}</td>`;
  /* układ jak w arkuszu: dni w kolumnach, osoby w wierszach (komputer). Zawsze te same wiersze i kolumny o stałej szerokości –
     tydzień bez obsady i z obsadą wyglądają tak samo, różni je tylko wypełnienie */
  function poziomo(M, o) {
    const dni = [...Array(7)].map((_, i) => plus(M.t, i));
    let h = `<table class="gr-gtab gr-gpoz${o.obsada ? ' gr-gzob' : ''}"><colgroup><col class="gr-cn">${'<col class="gr-cb">'.repeat(14)}<col class="gr-cs"></colgroup>`
      + `<thead><tr><th class="gr-gn" rowspan="2"></th>${dni.map((d, i) => `<th colspan="2" class="gr-gd">${dm(d)} <span class="gr-gdn">${DNI[i]}</span></th>`).join('')}<th rowspan="2" class="gr-gs">${M.plan ? 'suma godzin' : 'zgłoszone godziny'}</th></tr>`
      + `<tr>${dni.map(() => '<th class="gr-gz">7–19</th><th class="gr-gz">19–7</th>').join('')}</tr></thead><tbody>`;
    for (const x of M.osoby) h += `<tr${x.email === M.ja ? ' class="gr-gja"' : ''}>${nazwaKom(M, x)}${[...Array(14)].map((_, b) => kom(M, x, b)).join('')}${sumaKom(M, x)}</tr>`;
    h += `<tr class="gr-gpus"><th class="gr-gn" scope="row">${pustyNazwa(M)} <span class="exwh">(automatycznie)</span></th>${[...Array(14)].map((_, b) => pusKom(M, b)).join('')}${pusSuma(M)}</tr>`;
    if (o.obsada) h += `<tr class="gr-gobs"><th class="gr-gn" scope="row">Obsada</th>${[...Array(14)].map((_, b) => obsKom(M, b)).join('')}<td></td></tr>`;
    return h + '</tbody></table>';
  }
  /* telefon: ten sam grafik obrócony – zmiany w wierszach, osoby w kolumnach; dzień w osobnej kolumnie, obok zmiana */
  function pionowo(M, o) {
    let h = `<table class="gr-gtab gr-gpion"><colgroup><col class="gr-cd"><col class="gr-cz">${'<col>'.repeat(M.osoby.length + 1 + (o.obsada ? 1 : 0))}</colgroup>`
      + `<thead><tr><th class="gr-gz">Dzień</th><th class="gr-gz">Zmiana</th>${M.osoby.map(x => `<th class="gr-gn${x.email === M.ja ? ' gr-gja' : ''}" scope="col">${esc(nazwa(x))}</th>`).join('')}<th class="gr-gn gr-gpn" scope="col">${pustyNazwa(M)}<span class="exwh gr-gsub">auto</span></th>${o.obsada ? '<th class="gr-gn gr-gobk">Obsada</th>' : ''}</tr></thead><tbody>`;
    for (let b = 0; b < 14; b++) {
      const d = plus(M.t, Math.floor(b / 2));
      h += `<tr${b % 2 ? '' : ' class="gr-gdz"'}>${b % 2 ? '' : `<th class="gr-gz gr-gdt" scope="rowgroup" rowspan="2"><span class="gr-gdn">${DNI[b / 2]}</span><br>${dm(d)}</th>`}<th class="gr-gz" scope="row"><span class="gr-gzh">${b % 2 ? '19–7' : '7–19'}</span></th>${M.osoby.map(x => kom(M, x, b)).join('')}${pusKom(M, b)}${o.obsada ? obsKom(M, b) : ''}</tr>`;
    }
    h += `<tr class="gr-gsum"><th class="gr-gz" scope="row" colspan="2">${M.plan ? 'suma godzin' : 'zgłoszone godziny'}</th>${M.osoby.map(x => sumaKom(M, x)).join('')}${pusSuma(M)}${o.obsada ? '<td></td>' : ''}</tr>`;
    return h + '</tbody></table>';
  }
  /* godziny pierwszego konsultanta w miesiącach rozliczeniowych (od 1. dnia 7:00 do 1. dnia następnego miesiąca 7:00; z obsady zamkniętych tygodni) */
  function godziny(M) {
    const G = (M.S.godziny || []).filter(x => +x.godz > 0);
    if (!G.length) return '<p class="hint">Brak obsady w ostatnich miesiącach.</p>';
    const mies = [...new Set(G.map(x => x.miesiac))].sort().reverse();
    const os = [...M.osoby.map(o => [o.email, nazwa(o)]), ['', `${M.ust.pusty_pierwszy || 'Arkadiusz'} (bez dyspozycji)`]].filter(([e]) => G.some(x => x.email === e) || M.osoby.some(o => o.email === e && o.pracownik));
    const v = (m, e) => { const x = G.find(y => y.miesiac === m && y.email === e); return x ? Math.round(+x.godz * 10) / 10 : 0; };
    return `<table class="tbl gr-gmies"><thead><tr><th>Miesiąc</th>${os.map(([e, n]) => `<th class="n">${esc(n)}</th>`).join('')}</tr></thead><tbody>${mies.map(m => `<tr><td>${MIES[+m.slice(5, 7) - 1]} ${m.slice(0, 4)}</td>${os.map(([e]) => `<td class="n">${v(m, e)} h</td>`).join('')}</tr>`).join('')}</tbody></table>`;
  }
  /* jedna linia stanu tygodnia */
  function stanTyg(M) {
    if (M.start && M.t < M.start && !M.plan) return 'Tydzień sprzed grafiku w aplikacji – bez dyspozycji i obsady.';
    if (!M.zamkniety) return `Zaznaczanie do niedzieli ${dm(plus(M.t, -1))}, 18:00 albo do rozpisania grafiku`;
    if (M.plan) return `Zamknięty · obsada ułożona ${kiedy(M.tyg.zamknieto && new Date(M.tyg.zamknieto).toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'}))}${M.tyg.zmieniono && M.tyg.zmieniono !== M.tyg.zamknieto ? ` · zmieniona ${kiedy(new Date(M.tyg.zmieniono).toLocaleString('sv-SE', {timeZone: 'Europe/Warsaw'}))}` : ''}`;
    return 'Zamknięty · obsada w przygotowaniu';
  }
  /* odcinki do info800: kolejne bloki tej samej osoby łączą się w jeden wpis; od = start + 1 s, do = koniec (jak w info800) */
  function odcinki(M, odBloku = 0) {
    if (!M.plan) return [];
    const nm = e => { if (!e) return M.ust.pusty_pierwszy || 'Arkadiusz'; const o = (M.S.osoby || []).find(x => x.email === e); return o && o.info800 ? o.info800 : ''; };
    const drugi = e => e ? (M.ust.drugi || 'Arkadiusz') : (M.ust.pusty_drugi || 'Kajetan');
    const out = [];
    for (let b = odBloku; b < 14; b++) {
      const e = M.plan[b], p = nm(e), d = drugi(e), l = out[out.length - 1];
      if (l && l.email === e) { l.do = blokStart(M.t, b + 1 > 13 ? 14 : b + 1); l.bloki.push(b); continue; }
      out.push({email: e, pierwszy: p, drugi: d, od: blokStart(M.t, b), do: blokStart(M.t, b + 1), bloki: [b]});
    }
    return out.map(x => ({...x, od: x.od.replace('T', ' ').replace(/:00$/, ':01'), do: x.do.replace('T', ' ')}));
  }
  /* ── KALENDARZ: miesiąc m = RRRR-MM; ewidencja od grudnia 2026 ── */
  const KAL_OD = '2026-12';
  /* miesiąc zaczyna się 1. dnia o 7:00 (1. dnia przed 7:00 trwa jeszcze poprzedni) */
  const miesiacDla = v => { const t = ts(v); return t.slice(8, 10) === '01' && t.slice(11, 13) < '07' ? miesPlus(t.slice(0, 7), -1) : t.slice(0, 7); };
  const miesPlus = (m, n) => { const d = new Date(+m.slice(0, 4), +m.slice(5, 7) - 1 + n, 1); return `${d.getFullYear()}-${p2(d.getMonth() + 1)}`; };
  const miesNazwa = m => `${MIES[+m.slice(5, 7) - 1]} ${m.slice(0, 4)}`;
  const miesOst = m => iso(new Date(+m.slice(0, 4), +m.slice(5, 7), 0));
  /* tygodnie grafiku, które obejmują dni miesiąca (do pobrania stanu z bazy) */
  const miesZakres = m => ({od: tydzienDla(m + '-01T07:00:00'), do: tydzienDla(miesOst(m) + 'T07:00:00')});
  function kalDane(S) {
    const ust = S.ust || {}, os = new Map((S.osoby || []).map(o => [o.email, o]));
    const plany = new Map((S.tygodnie || []).filter(w => Array.isArray(w.plan) && w.plan.length === 14).map(w => [String(w.tydzien).slice(0, 10), w.plan]));
    const kto = e => e === '' ? (ust.pusty_pierwszy || 'Arkadiusz') : nazwa(os.get(e)) || e;
    /* pierwszy konsultant: dzień d, zmiana 0 = 7–19, 1 = 19–7 (undefined – brak obsady) */
    const kt = (d, z) => { const t = tydzienDla(d + 'T07:00:00'), p = plany.get(t); return p ? p[Math.round((dOf(d) - dOf(t)) / 864e5) * 2 + z] : undefined; };
    return {kto, kt};
  }
  function kalendarz(S, m) {
    S = S || {};
    const {kto, kt} = kalDane(S), ja = S.ja || '', dzis = ts(S.teraz).slice(0, 10), ost = miesOst(m), d1 = m + '-01';
    const md = d => `${+d.slice(8, 10)} ${MIES_D[+d.slice(5, 7) - 1]}`;
    let h = `<table class="gr-kal"><thead><tr>${DNI.map(d => `<th scope="col">${d}</th>`).join('')}</tr></thead><tbody>`;
    for (let w = plus(d1, -((dOf(d1).getDay() + 6) % 7)); w <= ost; w = plus(w, 7)) {
      h += '<tr>';
      for (let i = 0; i < 7; i++) {
        const d = plus(w, i);
        if (d < d1 || d > ost) { h += '<td class="gr-kx"></td>'; continue; }
        const z = [kt(d, 0), kt(d, 1)], n = z.map(e => e === undefined ? '' : kto(e));
        const pol = (j, lab) => `<div class="gr-kp${z[j] !== undefined && z[j] !== '' && z[j] === ja ? ' gr-kja' : ''}"><span class="gr-kg">${lab}</span><span class="gr-kn${n[j] ? n[j].length > 7 ? ' gr-kl' : '' : ' gr-k0'}">${n[j] ? esc(n[j]) : '—'}</span></div>`;
        h += `<td class="gr-kd${+d.slice(8, 10) % 2 ? '' : ' gr-kalt'}${d === dzis ? ' gr-kdz' : ''}" aria-label="${esc(`${md(d)}: 7–19 ${n[0] || 'brak obsady'}, 19–7 ${n[1] || 'brak obsady'}`)}"><div class="gr-kdn" aria-hidden="true">${+d.slice(8, 10)}</div>${pol(0, '7–19')}${pol(1, '19–7')}</td>`;
      }
      h += '</tr>';
    }
    return h + '</tbody></table>';
  }
  /* jedna linia stanu miesiąca: do kiedy obsada jest znana */
  function kalStan(S, m) {
    const {kt} = kalDane(S || {}), ost = miesOst(m), dni = [];
    for (let d = m + '-01'; d <= ost; d = plus(d, 1)) if (kt(d, 0) !== undefined) dni.push(d);
    if (!dni.length) return 'Brak obsady w tym miesiącu.';
    const pelny = dni.length === +ost.slice(8, 10);
    return pelny ? '' : `Obsada znana: ${dm(dni[0])}–${dm(dni[dni.length - 1])}.`;
  }
  /* godziny pierwszego konsultanta w miesiącu m (od 1. dnia 7:00 do 1. dnia następnego miesiąca 7:00 – całe bloki) */
  function godzMies(S, m) {
    S = S || {};
    const {kto} = kalDane(S), ja = S.ja || '', G = (S.godziny || []).filter(x => x.miesiac === m && +x.godz > 0);
    if (!G.length) return '<p class="hint">Brak dyżurów w tym miesiącu.</p>';
    const rows = G.map(x => [kto(x.email), Math.round(+x.godz * 10) / 10, x.email !== '' && x.email === ja]).sort((a, b) => a[0].localeCompare(b[0], 'pl'));
    const suma = Math.round(rows.reduce((a, r) => a + r[1], 0) * 10) / 10;
    return `<table class="tbl gr-gmies"><thead><tr><th>Osoba</th><th class="gr-gr">Godziny</th></tr></thead><tbody>${rows.map(([n, g, my]) => `<tr><td>${esc(n)}</td><td class="n gr-gr">${g} h</td></tr>`).join('')}</tbody><tfoot><tr><td><b>Razem</b></td><td class="n gr-gr">${suma} h</td></tr></tfoot></table>`;
  }
  return {DNI, model, poziomo, pionowo, godziny, stanTyg, odcinki, tydzienDla, blokada, przypomnienie, blokStart, blokNazwa, zakres, plus, dm, kiedy, nazwa, zlozyl, mozeDys, godzDys, mozeGotowe, gotowosc,
    KAL_OD, miesiacDla, miesPlus, miesNazwa, miesZakres, kalendarz, kalStan, godzMies};
})();
