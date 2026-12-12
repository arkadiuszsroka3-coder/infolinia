/* GRAFIK DYŻURÓW INFOLINII – wspólny widok (aplikacja infolinii i narzędzie „Serwis i Przegląd”; ten sam kod w obu).
   Tydzień grafiku: poniedziałek 7:00 → następny poniedziałek 7:00, 14 bloków po 12 h: blok 2·d = dzień d 7–19, 2·d+1 = dzień d 19–7.
   Kwadrat: zielony – ta osoba może mieć dyżur (dyspozycja); „12” – ma dyżur jako pierwsza osoba (obsada zamkniętego tygodnia).
   Stan z bazy: funkcja grafik_stan (teraz, ja, rola, ust, osoby, tygodnie z obsadą, dysp, zlozone, godziny, alert). */
const GRAF = (() => {
  const DNI = ['pon', 'wt', 'śr', 'czw', 'pt', 'so', 'nd'];
  const MIES = ['styczeń', 'luty', 'marzec', 'kwiecień', 'maj', 'czerwiec', 'lipiec', 'sierpień', 'wrzesień', 'październik', 'listopad', 'grudzień'];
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
    return {t, S, tyg, plan, dys, brak, osoby, teraz, ust, zamkniety: !!teraz && teraz >= blokada(t), ja: S.ja || '',
      kier: S.rola === 'admin' || S.rola === 'moderator', start: String(ust.start || '').slice(0, 10)};
  }
  const godzObs = (M, e) => M.plan ? M.plan.filter(x => x === e).length * 12 : 0;
  const godzDys = (M, e) => { let n = 0; for (let b = 0; b < 14; b++) if (M.dys.has(e + '|' + b)) n++; return n * 12; };
  const zlozyl = (M, e) => M.brak.has(e) || godzDys(M, e) > 0;
  const mozeDys = (M, e) => M.kier || (e === M.ja && !M.zamkniety);
  function kom(M, o, b) {
    const e = o.email, tak = M.dys.has(e + '|' + b), ob = !!(M.plan && M.plan[b] === e), ed = mozeDys(M, e);
    const opis = `${nazwa(o)}, ${blokNazwa(M.t, b)}: ${tak ? 'może' : 'nie zgłoszono'}${ob ? ', dyżur' : ''}`;
    const in_ = ob ? '<b>12</b>' : '';
    return `<td class="gr-gk${tak ? ' gr-gt' : ''}${e === M.ja ? ' gr-gja' : ''}">${ed ? `<button type="button" class="gr-gkb" data-gb="${b}" data-ge="${esc(e)}" aria-pressed="${tak}" aria-label="${esc(opis)}">${in_}</button>` : `<span class="gr-gkv" title="${esc(opis)}">${in_}</span>`}</td>`;
  }
  const sumaKom = (M, o) => `<td class="gr-gs">${M.plan ? godzObs(M, o.email) : godzDys(M, o.email)}${M.brak.has(o.email) ? '<span class="gr-gnm">nie może</span>' : ''}</td>`;
  const nazwaKom = (M, o) => `<th class="gr-gn" scope="row">${esc(nazwa(o))}${o.email === M.ja ? ' <span class="exwh">(Ty)</span>' : ''}</th>`;
  const pustyNazwa = M => esc(M.ust.pusty_pierwszy || 'Arkadiusz');
  function obsSel(M, b) {
    const cur = M.plan ? M.plan[b] : '';
    const opc = [['', `${M.ust.pusty_pierwszy || 'Arkadiusz'} (bez dyspozycji)`], ...M.osoby.filter(o => o.pracownik || o.email === cur).map(o => [o.email, nazwa(o) + (M.dys.has(o.email + '|' + b) ? ' ✓' : '')])];
    return `<select class="gr-gsel" data-gob="${b}" aria-label="Obsada: ${esc(blokNazwa(M.t, b))}">${opc.map(([v, n]) => `<option value="${esc(v)}"${v === cur ? ' selected' : ''}>${esc(n)}</option>`).join('')}</select>`;
  }
  /* układ jak w arkuszu: dni w kolumnach, osoby w wierszach (komputer) */
  function poziomo(M, o) {
    const dni = [...Array(7)].map((_, i) => plus(M.t, i));
    let h = `<table class="gr-gtab"><thead><tr><th class="gr-gn" rowspan="2"></th>${dni.map((d, i) => `<th colspan="2" class="gr-gd">${dm(d)} <span class="gr-gdn">${DNI[i]}</span></th>`).join('')}<th rowspan="2" class="gr-gs">${M.plan ? 'suma godzin' : 'zgłoszone godziny'}</th></tr>`
      + `<tr>${dni.map(() => '<th class="gr-gz">7–19</th><th class="gr-gz">19–7</th>').join('')}</tr></thead><tbody>`;
    for (const x of M.osoby) h += `<tr${x.email === M.ja ? ' class="gr-gja"' : ''}>${nazwaKom(M, x)}${[...Array(14)].map((_, b) => kom(M, x, b)).join('')}${sumaKom(M, x)}</tr>`;
    if (M.plan && M.plan.includes('')) h += `<tr class="gr-gpus"><th class="gr-gn" scope="row">${pustyNazwa(M)} <span class="exwh">(bez dyspozycji)</span></th>${M.plan.map(x => `<td class="gr-gk">${x === '' ? '<b>12</b>' : ''}</td>`).join('')}<td class="gr-gs">${M.plan.filter(x => x === '').length * 12}</td></tr>`;
    if (o.obsada && M.plan) h += `<tr class="gr-gobs"><th class="gr-gn" scope="row">Obsada</th>${[...Array(14)].map((_, b) => `<td>${obsSel(M, b)}</td>`).join('')}<td></td></tr>`;
    return h + '</tbody></table>';
  }
  /* telefon: ten sam grafik obrócony – zmiany w wierszach, osoby w kolumnach */
  function pionowo(M, o) {
    const pus = !!(M.plan && M.plan.includes(''));
    let h = `<table class="gr-gtab gr-gpion"><thead><tr><th class="gr-gz">Zmiana</th>${M.osoby.map(x => `<th class="gr-gn${x.email === M.ja ? ' gr-gja' : ''}" scope="col">${esc(nazwa(x))}${x.email === M.ja ? '<span class="exwh"> (Ty)</span>' : ''}</th>`).join('')}${pus ? `<th class="gr-gn" scope="col">${pustyNazwa(M)}</th>` : ''}${o.obsada && M.plan ? '<th>Obsada</th>' : ''}</tr></thead><tbody>`;
    for (let b = 0; b < 14; b++) {
      const d = plus(M.t, Math.floor(b / 2));
      h += `<tr${b % 2 ? '' : ' class="gr-gdz"'}><th class="gr-gz" scope="row">${b % 2 ? '' : `<span class="gr-gdn">${DNI[b / 2]}</span> ${dm(d)} `}<span class="gr-gzh">${b % 2 ? '19–7' : '7–19'}</span></th>${M.osoby.map(x => kom(M, x, b)).join('')}${pus ? `<td class="gr-gk">${M.plan[b] === '' ? '<b>12</b>' : ''}</td>` : ''}${o.obsada && M.plan ? `<td>${obsSel(M, b)}</td>` : ''}</tr>`;
    }
    h += `<tr class="gr-gsum"><th class="gr-gz" scope="row">${M.plan ? 'suma godzin' : 'zgłoszone godziny'}</th>${M.osoby.map(x => sumaKom(M, x)).join('')}${pus ? `<td class="gr-gs">${M.plan.filter(x => x === '').length * 12}</td>` : ''}${o.obsada && M.plan ? '<td></td>' : ''}</tr>`;
    return h + '</tbody></table>';
  }
  /* godziny pierwszego konsultanta w miesiącach kalendarzowych (z obsady zamkniętych tygodni) */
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
    if (!M.zamkniety) return `Zaznaczanie do niedzieli ${dm(plus(M.t, -1))}, 18:00`;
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
  return {DNI, model, poziomo, pionowo, godziny, stanTyg, odcinki, tydzienDla, blokada, przypomnienie, blokStart, blokNazwa, zakres, plus, dm, kiedy, nazwa, zlozyl, mozeDys, godzDys};
})();
