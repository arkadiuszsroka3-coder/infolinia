-- MIGRACJA „wymiana na bieżąco” (12.2026): zmienione funkcje z narzedzie.sql i moderator.sql + cały wymiana.sql.
-- Tekst funkcji jest skopiowany 1:1 z tych plików (scripts/migracja_wymiana.py). Starsze wersje narzędzia działają dalej.

-- zapis zmian z narzędzia; późniejsza zmiana wygrywa:
--   z_bazy – czas zmiany w bazie przy ostatniej wymianie (brak: pierwsza wymiana), zm – czas zmiany w narzędziu
--   wynik: dodano | zapisano | bez_zmian | nadpisano (w bazie też była zmiana, ale wcześniejsza) | baza_nowsza (zostaje wersja z bazy) | blad
--   tryb „scal” (wymiana na bieżąco, wymiana.sql): gdy zgłoszenie zmieniono też w bazie, baza nie rozstrzyga – zawsze baza_nowsza
--   z wersją z bazy; narzędzie scala zmiany po polach i wysyła wynik
create or replace function narzedzie.zapisz(d jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare
  it jsonb; n public.zgloszenia; r public.zgloszenia; l public.listy;
  zb timestamptz; zm timestamptz; w text; wyn jsonb := '[]'::jsonb; out jsonb := '{}'::jsonb;
  lp text[]; ls text[]; lz text[]; scal boolean := coalesce(d->>'tryb', '') = 'scal';
begin
  for it in select value from jsonb_array_elements(coalesce(d->'zgloszenia', '[]'::jsonb)) loop
    begin
      n := narzedzie.wiersz(it);
      if n.id = '' then continue; end if;
      zb := nullif(it->>'z_bazy', '')::timestamptz;
      zm := nullif(it->>'zm', '')::timestamptz;
      select * into r from public.zgloszenia where id = n.id for update;
      if not found then
        insert into public.zgloszenia (id, data, przyjal, przyjal_imie, status, data_real, data_zak, data_serw, ven, stacja, przedmiot, opis,
                                       blad_aut, blad_term, zglaszajacy, wyl, uspr, kosz_kiedy, kosz_kto)
        values (n.id, coalesce(n.data, public.teraz_pl()), n.przyjal, n.przyjal_imie, n.status, n.data_real, n.data_zak, n.data_serw, n.ven, n.stacja, n.przedmiot, n.opis,
                n.blad_aut, n.blad_term, n.zglaszajacy, n.wyl, n.uspr, n.kosz_kiedy, n.kosz_kto)
        returning * into r;
        w := 'dodano';
      else
        n.data := coalesce(n.data, r.data);
        if narzedzie.pola(r) = narzedzie.pola(n) then w := 'bez_zmian';
        elsif zb is not null and r.zmieniono = zb then w := 'zapisano';
        elsif zm is not null and zm > r.zmieniono and not (scal and zb is not null) then w := case when zb is null then 'zapisano' else 'nadpisano' end;
        else w := 'baza_nowsza';
        end if;
        if w in ('zapisano', 'nadpisano') then
          update public.zgloszenia set data = n.data, przyjal = n.przyjal,
            przyjal_imie = case when n.przyjal_imie <> '' then n.przyjal_imie when n.przyjal <> przyjal then '' else przyjal_imie end,
            status = n.status, data_real = n.data_real, data_zak = n.data_zak, data_serw = n.data_serw, ven = n.ven, stacja = n.stacja,
            przedmiot = n.przedmiot, opis = n.opis, blad_aut = n.blad_aut, blad_term = n.blad_term, zglaszajacy = n.zglaszajacy,
            wyl = n.wyl, uspr = n.uspr, kosz_kiedy = n.kosz_kiedy, kosz_kto = n.kosz_kto
          where id = n.id returning * into r;
        end if;
      end if;
      -- podbicia: dopisuje brakujące (usuwać się ich nie da)
      insert into public.podbicia (zgl_id, kiedy, tekst, kto, kto_imie)
        select n.id, date_trunc('second', (x->>'kiedy')::timestamp), btrim(x->>'tekst'), lower(btrim(coalesce(x->>'kto', ''))), btrim(coalesce(x->>'kto_imie', ''))
        from jsonb_array_elements(coalesce(it->'podbicia', '[]'::jsonb)) x
        where nullif(x->>'kiedy', '') is not null and btrim(coalesce(x->>'tekst', '')) <> ''
        on conflict do nothing;
      wyn := wyn || jsonb_build_array(jsonb_build_object('id', n.id, 'w', w, 'z', r.zmieniono, 'podb', narzedzie.podb(n.id))
                 || case when w = 'baza_nowsza' then jsonb_build_object('row', narzedzie.json(r)) else '{}'::jsonb end);
    exception when others then
      wyn := wyn || jsonb_build_array(jsonb_build_object('id', coalesce(it->>'id', ''), 'w', 'blad', 'opis', sqlerrm));
    end;
  end loop;
  out := jsonb_build_object('zgloszenia', wyn);

  if jsonb_typeof(d->'listy') = 'object' then
    select array(select jsonb_array_elements_text(d->'listy'->'przedmioty')), array(select jsonb_array_elements_text(d->'listy'->'stacje')),
           array(select jsonb_array_elements_text(d->'listy'->'zglaszajacy')) into lp, ls, lz;
    zb := nullif(d->'listy'->>'z_bazy', '')::timestamptz;
    zm := nullif(d->'listy'->>'zm', '')::timestamptz;
    select * into l from public.listy where id = 1 for update;
    if l.przedmioty = lp and l.stacje = ls and l.zglaszajacy = lz then w := 'bez_zmian';
    elsif zb is not null and l.zmieniono = zb then w := 'zapisano';
    elsif zm is not null and zm > l.zmieniono then w := case when zb is null then 'zapisano' else 'nadpisano' end;
    else w := 'baza_nowsza';
    end if;
    if w in ('zapisano', 'nadpisano') and cardinality(lp) > 0 and cardinality(lz) > 0 then
      update public.listy set przedmioty = lp, stacje = ls, zglaszajacy = lz, zmieniono = now() where id = 1 returning * into l;
    end if;
    out := out || jsonb_build_object('listy', jsonb_build_object('w', w, 'przedmioty', l.przedmioty, 'stacje', l.stacje, 'zglaszajacy', l.zglaszajacy, 'zmieniono', l.zmieniono));
  end if;

  -- lista VEN i automaty stacjonarne: tylko z narzędzia do aplikacji (całe listy)
  if jsonb_typeof(d->'ven_lista') = 'array' and jsonb_array_length(d->'ven_lista') > 0 then
    insert into public.ven_lista (ven, projekt, wagon, klient, miejsce, odbior)
      select distinct on (upper(btrim(x.ven))) upper(btrim(x.ven)), coalesce(x.projekt, ''), coalesce(x.wagon, ''), coalesce(x.klient, ''), coalesce(x.miejsce, ''), x.odbior
      from jsonb_to_recordset(d->'ven_lista') as x(ven text, projekt text, wagon text, klient text, miejsce text, odbior date)
      where btrim(coalesce(x.ven, '')) <> ''
      order by upper(btrim(x.ven))
    on conflict (ven) do update set projekt = excluded.projekt, wagon = excluded.wagon, klient = excluded.klient, miejsce = excluded.miejsce, odbior = excluded.odbior
      where (ven_lista.projekt, ven_lista.wagon, ven_lista.klient, ven_lista.miejsce, ven_lista.odbior)
            is distinct from (excluded.projekt, excluded.wagon, excluded.klient, excluded.miejsce, excluded.odbior);
    delete from public.ven_lista v where not exists (select 1 from jsonb_array_elements(d->'ven_lista') x where upper(btrim(x->>'ven')) = v.ven);
    out := out || jsonb_build_object('ven_lista', (select count(*) from public.ven_lista));
  end if;
  if jsonb_typeof(d->'stacjonarne') = 'array' and jsonb_array_length(d->'stacjonarne') > 0 then
    insert into public.stacjonarne (kod, miejsce, klient, odbior)
      select distinct on (upper(btrim(x.kod))) upper(btrim(x.kod)), coalesce(x.miejsce, ''), coalesce(x.klient, ''), x.odbior
      from jsonb_to_recordset(d->'stacjonarne') as x(kod text, miejsce text, klient text, odbior date)
      where btrim(coalesce(x.kod, '')) <> ''
      order by upper(btrim(x.kod))
    on conflict (kod) do update set miejsce = excluded.miejsce, klient = excluded.klient, odbior = excluded.odbior
      where (stacjonarne.miejsce, stacjonarne.klient, stacjonarne.odbior) is distinct from (excluded.miejsce, excluded.klient, excluded.odbior);
    delete from public.stacjonarne s where not exists (select 1 from jsonb_array_elements(d->'stacjonarne') x where upper(btrim(x->>'kod')) = s.kod);
    out := out || jsonb_build_object('stacjonarne', (select count(*) from public.stacjonarne));
  end if;
  return out || jsonb_build_object('teraz', now());
end $$;

-- skróty pól wersji, którą ma narzędzie (podstawa scalania po polach, gdy dokument zmieniono w obu miejscach; ustawia tylko wymiana)
alter table public.dokumenty add column if not exists pola_n jsonb;

-- pobranie: dokumenty zmienione po podanym miejscu (czas zmiany, kolekcja, id); dane tylko tam, gdzie narzędzie
-- ma inną wersję (skrot ≠ skrot_n); porcja kończy się po „lim” dokumentach albo po ok. „maxb” bajtach danych
create or replace function narzedzie.dok_pobierz(od timestamptz, od_k text, od_id text, lim int, maxb int) returns jsonb
language plpgsql stable set search_path = public as $$
declare r record; wyn jsonb := '[]'::jsonb; b int := 0; n int := 0; dal boolean := false; d jsonb;
begin
  for r in select * from public.dokumenty x
           where od is null or (x.zmieniono, x.kolekcja, x.id) > (od, coalesce(od_k, ''), coalesce(od_id, ''))
           order by x.zmieniono, x.kolekcja, x.id limit lim loop
    d := null;
    if r.usuniety is null and r.skrot is distinct from r.skrot_n then
      if n > 0 and b + octet_length(r.dane::text) > maxb then dal := true; exit; end if;
      d := r.dane; b := b + octet_length(r.dane::text);
    end if;
    wyn := wyn || jsonb_build_array(jsonb_build_object('k', r.kolekcja, 'id', r.id, 's', r.skrot, 'n', r.skrot_n, 'u', r.usuniety, 'z', r.zmieniono)
                                    || case when d is null then '{}'::jsonb else jsonb_build_object('d', d, 'pn', r.pola_n) end);
    n := n + 1;
  end loop;
  return jsonb_build_object('teraz', now(), 'dok', wyn, 'dalej', dal or n >= lim);
end $$;

-- zapis z narzędzia: dok = [{k, id, s (skrót), d (dane) albo u: true (usunięcie), o (skrót w bazie znany narzędziu, null = brak wpisu),
--   ou (czy znany jako usunięty), pn (skróty pól zapisywanej wersji – podstawa scalania po polach)}]
--   wynik: dodano | zapisano | usunieto | bez_zmian (w bazie już jest ta wersja) | baza_nowsza (w bazie jest inna zmiana – zostaje;
--   wynik niesie wersję z bazy: s, n, u, z, a gdy dokument nie jest usunięty – także d i pn, żeby narzędzie scaliło zmiany) | blad
-- potw = [{k, id, s, pn, nowy}]: narzędzie ma już wersję o skrócie s (po pobraniu zmiany z bazy); pn – skróty jej pól;
--   nowy – skrót policzony przez narzędzie, gdy w bazie go brakowało (zapis ze strony moderatora scalony po polach)
create or replace function narzedzie.dok_zapisz(a jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare it jsonb; r public.dokumenty; w text; wyn jsonb := '[]'::jsonb; k text; i text; s text; np int := 0; u boolean; pn jsonb; nw text;
begin
  -- najpierw potwierdzenia (wysłanie scalonej wersji w tym samym wywołaniu opiera się na potwierdzonej)
  for it in select value from jsonb_array_elements(coalesce(a->'potw', '[]'::jsonb)) loop
    pn := case when jsonb_typeof(it->'pn') = 'object' then it->'pn' end;
    nw := coalesce(nullif(it->>'nowy', ''), it->>'s');
    update public.dokumenty set skrot = nw, skrot_n = nw, pola_n = coalesce(pn, pola_n)
      where kolekcja = it->>'k' and id = it->>'id' and skrot = it->>'s' and usuniety is null
        and (skrot is distinct from nw or skrot_n is distinct from nw or (pn is not null and pola_n is distinct from pn));
    if found then np := np + 1; end if;
  end loop;
  for it in select value from jsonb_array_elements(coalesce(a->'dok', '[]'::jsonb)) loop
    begin
      k := it->>'k'; i := it->>'id'; s := coalesce(it->>'s', ''); u := coalesce((it->>'u')::boolean, false);
      pn := case when jsonb_typeof(it->'pn') = 'object' then it->'pn' end;
      select * into r from public.dokumenty where kolekcja = k and id = i for update;
      if not found then
        if u then w := 'bez_zmian';
        elsif it->>'o' is not null then w := 'baza_nowsza';
        else
          insert into public.dokumenty (kolekcja, id, dane, skrot, skrot_n, pola_n, kto) values (k, i, it->'d', s, s, pn, 'narzędzie') returning * into r;
          w := 'dodano';
        end if;
      elsif not u and r.usuniety is null and s <> '' and r.skrot = s and r.dane = it->'d' then
        update public.dokumenty set skrot_n = s, pola_n = coalesce(pn, pola_n)
          where kolekcja = k and id = i and (skrot_n is distinct from s or (pn is not null and pola_n is distinct from pn));
        w := 'bez_zmian';
      elsif u and r.usuniety is not null then w := 'bez_zmian';
      elsif r.skrot is distinct from (it->>'o') or (r.usuniety is not null) <> coalesce((it->>'ou')::boolean, false) then
        w := 'baza_nowsza';
      elsif u then
        update public.dokumenty set usuniety = now(), skrot_n = skrot, kto = 'narzędzie' where kolekcja = k and id = i returning * into r; w := 'usunieto';
      else
        update public.dokumenty set dane = it->'d', skrot = s, skrot_n = s, pola_n = pn, usuniety = null, kto = 'narzędzie' where kolekcja = k and id = i returning * into r;
        w := 'zapisano';
      end if;
      wyn := wyn || jsonb_build_array(jsonb_build_object('k', k, 'id', i, 'w', w)
                 || case when w = 'baza_nowsza' and r.kolekcja is not null then jsonb_build_object('s', r.skrot, 'n', r.skrot_n, 'u', r.usuniety, 'z', r.zmieniono)
                           || case when r.usuniety is null then jsonb_build_object('d', r.dane, 'pn', r.pola_n) else '{}'::jsonb end
                    else '{}'::jsonb end);
    exception when others then
      wyn := wyn || jsonb_build_array(jsonb_build_object('k', coalesce(it->>'k', ''), 'id', coalesce(it->>'id', ''), 'w', 'blad', 'opis', sqlerrm));
    end;
  end loop;
  return jsonb_build_object('teraz', now(), 'dok', wyn, 'potw', np);
end $$;

-- WYMIANA NA BIEŻĄCO z narzędziem „Serwis i Przegląd” (uruchom po schema.sql, narzedzie.sql, moderator.sql i grafik.sql;
-- można uruchamiać wielokrotnie).
--   Jedno wywołanie łącznika na obieg (narzedzie.wymiana64): najpierw zapis zmian z narzędzia (zgłoszenia, listy, lista VEN,
--   automaty stacjonarne, kopia danych narzędzia, potwierdzenia), potem – gdy pyta urządzenie prowadzące wymianę – zmiany z bazy
--   od ostatniego pytania. Urządzenie prowadzące (centrala) pyta co ok. 3 s; inne urządzenie wysyła tylko swoje zmiany.
--   Gdy to samo zmieniono w obu miejscach, baza nie rozstrzyga – odsyła swoją wersję, a narzędzie scala zmiany po polach.
--   wymiana_stan: kiedy narzędzie ostatnio pytało o zmiany i do jakiego miejsca je ma – kontrolka na stronie moderatora
--   (public.wymiana_kontrola) i alarm, gdy coś czeka dłużej niż 10 s.
--   Starsze funkcje wymiany (pobierz64, zapisz64, dok_pobierz64, dok_zapisz64) zostają dla starszych wersji narzędzia.

-- podbicia: chwila zapisu w bazie (pobieranie „od ostatniego numeru” łapie też podbicia zapisane w ostatnich 10 s – mogły dostać wcześniejszy numer)
alter table public.podbicia add column if not exists dodano timestamptz not null default now();
create index if not exists podbicia_dodano on public.podbicia (dodano);

create table if not exists public.wymiana_stan (
  id    int primary key default 1 check (id = 1),
  puls  timestamptz,              -- ostatnie pytanie narzędzia o zmiany
  kto   text not null default '', -- urządzenie narzędzia, które pytało
  kz    timestamptz,              -- zgłoszenia zmienione do tej chwili narzędzie już ma
  kd    timestamptz               -- dokumenty zmienione do tej chwili narzędzie już ma
);
insert into public.wymiana_stan (id) values (1) on conflict do nothing;
alter table public.wymiana_stan enable row level security;
revoke all on public.wymiana_stan from anon, authenticated;

-- jedno wywołanie wymiany (wywołuje tylko narzędzie przez łącznik; rola postgres). a:
--   ja – urządzenie; pobierz – czy po zapisie odesłać zmiany z bazy (urządzenie prowadzące);
--   zgloszenia / listy / ven_lista / stacjonarne – jak w narzedzie.zapisz (tryb „scal”); dok / potw – jak w narzedzie.dok_zapisz;
--   od, od_id – zgłoszenia zmienione po tym miejscu; kp – ostatni znany numer podbicia; dod, dod_k, dod_id – dokumenty po tym miejscu;
--   lz – czas list wyboru znany narzędziu (listy idą tylko, gdy się zmieniły); lim, maxb – wielkość porcji
create or replace function narzedzie.wymiana(a jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare
  out jsonb := jsonb_build_object('teraz', now()); z jsonb; dk jsonb; zs jsonb; l public.listy;
  lim int := least(greatest(coalesce((a->>'lim')::int, 100), 1), 300);
  maxb int := least(greatest(coalesce((a->>'maxb')::int, 150000), 1000), 400000);
  od timestamptz := nullif(a->>'od', '')::timestamptz; od_id text := coalesce(a->>'od_id', '');
  kp bigint := coalesce(floor((a->>'kp')::numeric)::bigint, 0);
  dod timestamptz := nullif(a->>'dod', '')::timestamptz;
  lz timestamptz := nullif(a->>'lz', '')::timestamptz;
  ile_zg int := coalesce(jsonb_array_length(case when jsonb_typeof(a->'zgloszenia') = 'array' then a->'zgloszenia' end), 0);
  ile_dok int := coalesce(jsonb_array_length(case when jsonb_typeof(a->'dok') = 'array' then a->'dok' end), 0);
  ile_potw int := coalesce(jsonb_array_length(case when jsonb_typeof(a->'potw') = 'array' then a->'potw' end), 0);
  zg_dalej boolean; dok_dalej boolean;
begin
  -- 1. zapis zmian z narzędzia
  if ile_zg > 0 or jsonb_typeof(a->'listy') = 'object' or jsonb_typeof(a->'ven_lista') = 'array' or jsonb_typeof(a->'stacjonarne') = 'array' then
    z := narzedzie.zapisz(jsonb_build_object('tryb', 'scal', 'zgloszenia', case when ile_zg > 0 then a->'zgloszenia' else '[]'::jsonb end)
           || case when jsonb_typeof(a->'listy') = 'object' then jsonb_build_object('listy', a->'listy') else '{}'::jsonb end
           || case when jsonb_typeof(a->'ven_lista') = 'array' then jsonb_build_object('ven_lista', a->'ven_lista') else '{}'::jsonb end
           || case when jsonb_typeof(a->'stacjonarne') = 'array' then jsonb_build_object('stacjonarne', a->'stacjonarne') else '{}'::jsonb end);
    out := out || jsonb_build_object('zapis', z - 'teraz');
  end if;
  if ile_dok > 0 or ile_potw > 0 then
    dk := narzedzie.dok_zapisz(jsonb_build_object('dok', case when ile_dok > 0 then a->'dok' else '[]'::jsonb end,
                                                  'potw', case when ile_potw > 0 then a->'potw' else '[]'::jsonb end));
    out := out || jsonb_build_object('dok_zapis', dk->'dok', 'potw', dk->'potw');
  end if;
  if not coalesce((a->>'pobierz')::boolean, false) then return out; end if;

  -- 2. zmiany z bazy (urządzenie prowadzące wymianę)
  select coalesce(jsonb_agg(narzedzie.json(q.r) || jsonb_build_object('podb', narzedzie.podb((q.r).id)) order by (q.r).zmieniono, (q.r).id), '[]'::jsonb) into zs
  from (select z0 as r from public.zgloszenia z0
        where od is null or (z0.zmieniono, z0.id) > (od, od_id)
        order by z0.zmieniono, z0.id limit lim) q;
  zg_dalej := jsonb_array_length(zs) >= lim;
  out := out || jsonb_build_object('zgloszenia', zs, 'zg_dalej', zg_dalej,
    'podbicia', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'zgl_id', p.zgl_id, 'kiedy', p.kiedy, 'tekst', p.tekst, 'kto', p.kto, 'kto_imie', p.kto_imie) order by p.id)
                          from (select * from public.podbicia p where p.id > kp or p.dodano > now() - interval '10 seconds' order by p.id limit lim * 3) p), '[]'::jsonb));
  select * into l from public.listy where id = 1;
  if l.zmieniono is distinct from lz then
    out := out || jsonb_build_object('listy', jsonb_build_object('przedmioty', l.przedmioty, 'stacje', l.stacje, 'zglaszajacy', l.zglaszajacy, 'zmieniono', l.zmieniono));
  end if;
  dk := narzedzie.dok_pobierz(dod, coalesce(a->>'dod_k', ''), coalesce(a->>'dod_id', ''), least(lim * 5, 2000), maxb);
  dok_dalej := coalesce((dk->>'dalej')::boolean, false);
  -- do tej chwili narzędzie ma już zmiany z bazy (gdy porcja nie była ucięta) – kontrolka dla strony moderatora
  update public.wymiana_stan set puls = now(), kto = left(coalesce(a->>'ja', ''), 40),
    kz = case when zg_dalej then kz else now() end, kd = case when dok_dalej then kd else now() end
    where id = 1;
  return out || jsonb_build_object('dok', dk->'dok', 'dok_dalej', dok_dalej);
end $$;
create or replace function narzedzie.wymiana64(t text) returns text
language sql set search_path = public as $$ select narzedzie.b64(narzedzie.wymiana(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;

-- kontrolka wymiany dla strony moderatora: kiedy narzędzie ostatnio pytało o zmiany (puls) i ile zmian z bazy na nie czeka
-- (zgłoszenia i dokumenty zmienione po jego ostatnim pytaniu albo jeszcze nieprzyjęte), najstarsza w sekundach
create or replace function public.wymiana_kontrola() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w public.wymiana_stan; n int; najst timestamptz; n2 int; najst2 timestamptz;
begin
  if not public.jest_kier() then raise exception 'Brak dostępu.' using errcode = '42501'; end if;
  select * into w from public.wymiana_stan where id = 1;
  select count(*), min(zmieniono) into n, najst from public.zgloszenia where w.kz is null or zmieniono > w.kz;
  select count(*), min(zmieniono) into n2, najst2 from public.dokumenty
    where w.kd is null or zmieniono > w.kd or (usuniety is null and skrot is distinct from skrot_n);
  return jsonb_build_object('teraz', now(), 'puls', w.puls,
    'puls_s', case when w.puls is null then null else floor(extract(epoch from now() - w.puls)) end,
    'czeka', n + n2,
    'najst_s', case when n + n2 = 0 then 0 else floor(extract(epoch from now() - least(coalesce(najst, now()), coalesce(najst2, now())))) end);
end $$;
revoke all on function public.wymiana_kontrola() from public, anon;
grant execute on function public.wymiana_kontrola() to authenticated;

-- zapis dokumentu ze strony moderatora: gdy w bazie jest wersja, którą strona znała (o – jej skrót), zapisuje cały dokument;
-- gdy w międzyczasie ktoś go zmienił – na wersji z bazy tylko pola zmienione na stronie (zm) i usunięte (usun);
-- skrót scalonej wersji liczy potem narzędzie (w bazie pusty). Wynik: dokument z bazy po zapisie.
create or replace function public.dok_zapisz_mod(k text, i text, d jsonb, s text, o text, zm jsonb, usun text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.dokumenty; nd jsonb;
begin
  if not public.jest_kier() then raise exception 'Brak dostępu do danych narzędzia.' using errcode = '42501'; end if;
  if jsonb_typeof(d) <> 'object' then raise exception 'Nieprawidłowe dane.' using errcode = '22023'; end if;
  select * into r from public.dokumenty where kolekcja = k and id = i for update;
  if not found then
    insert into public.dokumenty (kolekcja, id, dane, skrot) values (k, i, d, coalesce(s, '')) returning * into r;
  elsif r.usuniety is null and r.dane = d then
    null;   -- w bazie już jest ta wersja
  elsif r.usuniety is not null or r.skrot is not distinct from o then
    update public.dokumenty set dane = d, skrot = coalesce(s, ''), usuniety = null where kolekcja = k and id = i returning * into r;
  else
    nd := (r.dane || case when jsonb_typeof(zm) = 'object' then zm else '{}'::jsonb end) - coalesce(usun, '{}'::text[]);
    update public.dokumenty set dane = nd, skrot = case when nd = d then coalesce(s, '') else '' end, usuniety = null
      where kolekcja = k and id = i returning * into r;
  end if;
  return jsonb_build_object('kolekcja', r.kolekcja, 'id', r.id, 'dane', r.dane, 'skrot', r.skrot, 'usuniety', r.usuniety, 'zmieniono', r.zmieniono);
end $$;
revoke all on function public.dok_zapisz_mod(text, text, jsonb, text, text, jsonb, text[]) from public, anon;
grant execute on function public.dok_zapisz_mod(text, text, jsonb, text, text, jsonb, text[]) to authenticated;

revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
