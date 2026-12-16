/* OGŁOSZENIA – wspólny widok (aplikacja infolinii, narzędzie „Serwis i Przegląd”, strona moderatora; ten sam kod we wszystkich).
   Lista ogłoszeń, najnowsze u góry: tytuł, data dodania, opis. Kto ma prawo zmiany (administrator, moderator – decyduje baza: stan.moze),
   widzi „Dodaj ogłoszenie”, a przy każdym ogłoszeniu „Edytuj” i „Usuń”; formularz otwiera się w miejscu ogłoszenia. Pozostali tylko czytają.
   Stan z bazy: funkcja ogloszenia_stan → {moze, lista: [{id, tytul, opis, dodano, zmieniono}]}.
   OGL.mount(korzeń, {api, pytaj, moze}): api({op: 'stan' | 'zapisz' | 'usun', id, tytul, opis}) zwraca nowy stan; pytaj({t, p, ok}) – potwierdzenie
   usunięcia; moze() – czy ten widok w ogóle pozwala pisać. Zwraca {wczytaj}. Gdy formularz jest otwarty, odświeżenie nie przerysowuje widoku. */
const OGL = (() => {
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
  const blad = e => String((e && e.message) || e || 'błąd').replace(/^ERROR:\s*/, '').replace(/\s+/g, ' ').slice(0, 200);
  const dzien = v => { const d = new Date(v); return isNaN(d) ? '' : d.toLocaleDateString('pl-PL', {timeZone: 'Europe/Warsaw', day: '2-digit', month: '2-digit', year: 'numeric'}); };
  const TYT_MAX = 120, OPIS_MAX = 4000;
  const form = o => `<form class="ogl-f" data-of="${esc(o ? o.id : '')}" novalidate>
<label>Tytuł<input name="tytul" maxlength="${TYT_MAX}" autocomplete="off" value="${esc(o ? o.tytul : '')}"></label>
<label>Opis<textarea name="opis" maxlength="${OPIS_MAX}" rows="4">${esc(o ? o.opis : '')}</textarea></label>
<p class="err" role="alert"></p>
<div class="ogl-a"><button class="btn pri" type="submit">Zapisz</button><button class="btn" type="button" data-oa="anuluj">Anuluj</button></div>
</form>`;
  const karta = (o, moze) => `<article class="ogl-k" data-ok="${esc(o.id)}">
<div class="ogl-h"><h3 class="ogl-t">${esc(o.tytul)}</h3><span class="ogl-d">${esc(dzien(o.dodano))}</span></div>${o.opis ? `
<p class="ogl-o">${esc(o.opis)}</p>` : ''}${moze ? `
<div class="ogl-a"><button class="btn" type="button" data-oa="edytuj" data-oid="${esc(o.id)}">Edytuj</button><button class="btn" type="button" data-oa="usun" data-oid="${esc(o.id)}">Usuń</button></div>` : ''}
</article>`;
  /* V: {S: stan z bazy | null, ed: null | '' (nowe) | id (edycja), msg} */
  function html(V, moze) {
    const L = (V.S && V.S.lista) || [];
    const st = V.msg || (!V.S ? 'Wczytuję…' : !L.length && V.ed !== '' ? 'Brak ogłoszeń.' : '');
    return `<div class="ogl">${moze && V.ed === null ? '<div class="ogl-bar"><button class="btn pri" type="button" data-oa="nowe">Dodaj ogłoszenie</button></div>' : ''}${moze && V.ed === '' ? form(null) : ''}
<p class="status" aria-live="polite">${esc(st)}</p>
<div class="ogl-l">${L.map(o => moze && V.ed === o.id ? form(o) : karta(o, moze && V.ed === null)).join('')}</div></div>`;
  }
  function mount(root, opt) {
    const V = {S: null, ed: null, msg: ''};
    let busy = false, again = false;
    const moze = () => !!(V.S && V.S.moze) && (!opt.moze || opt.moze());
    const render = () => { root.innerHTML = html(V, moze()); };
    const zamknij = () => { V.ed = null; render(); };
    async function wczytaj() {
      if (busy) { again = true; return; }
      busy = true;
      try { V.S = await opt.api({op: 'stan'}); V.msg = ''; }
      catch (e) { V.msg = 'Nie udało się wczytać ogłoszeń: ' + blad(e); }
      finally {
        busy = false;
        if (V.ed !== null && !moze()) V.ed = null;
        if (V.ed === null || !root.querySelector('.ogl-f')) render();
        if (again) { again = false; wczytaj(); }
      }
    }
    root.addEventListener('click', async e => {
      const b = e.target.closest && e.target.closest('[data-oa]'); if (!b || !root.contains(b) || !moze()) return;
      const a = b.dataset.oa, id = b.dataset.oid || '';
      if (a === 'nowe' || a === 'edytuj') { V.ed = a === 'nowe' ? '' : id; V.msg = ''; render(); const i = root.querySelector('.ogl-f input'); if (i) i.focus(); }
      else if (a === 'anuluj') zamknij();
      else if (a === 'usun') {
        const o = ((V.S && V.S.lista) || []).find(x => x.id === id); if (!o) return;
        if (!await opt.pytaj({t: 'Usuń ogłoszenie', p: `Usunąć ogłoszenie „${o.tytul}”? Tego nie da się cofnąć.`, ok: 'Usuń'})) return;
        try { V.S = await opt.api({op: 'usun', id}); V.msg = ''; }
        catch (er) { V.msg = 'Nie usunięto: ' + blad(er); }
        render();
      }
    });
    root.addEventListener('submit', async e => {
      const f = e.target.closest && e.target.closest('.ogl-f'); if (!f) return;
      e.preventDefault();
      const err = f.querySelector('.err'), ok = f.querySelector('[type="submit"]');
      const tytul = f.elements.tytul.value.trim(), opis = f.elements.opis.value.trim();
      if (!tytul) { err.textContent = 'Wpisz tytuł ogłoszenia.'; f.elements.tytul.focus(); return; }
      if (ok.disabled) return;
      ok.disabled = true; err.textContent = '';
      try { V.S = await opt.api({op: 'zapisz', id: f.dataset.of || '', tytul, opis}); V.msg = ''; zamknij(); }
      catch (er) { err.textContent = 'Nie zapisano: ' + blad(er); ok.disabled = false; }
    });
    root.addEventListener('input', e => { const f = e.target.closest && e.target.closest('.ogl-f'); if (f) f.querySelector('.err').textContent = ''; });
    render();
    return {wczytaj};
  }
  return {mount, html, dzien};
})();
