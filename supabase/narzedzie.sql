-- WYMIANA DANYCH z narzędziem „Serwis i Przegląd” (w obie strony, po każdej zmianie).
-- Wywołuje ją wyłącznie narzędzie przez łącznik Supabase w claude.ai (rola postgres).
-- Osobny schemat „narzedzie”: aplikacja (anon, authenticated) nie ma do niego dostępu.
-- Dane wchodzą i wychodzą jako base64 z JSON – bez sklejania wartości w treść zapytania.
create schema if not exists narzedzie;
revoke all on schema narzedzie from public;
do $$ begin execute 'revoke all on schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;

-- to samo podbicie (zgłoszenie, chwila, treść) zapisuje się tylko raz
create unique index if not exists podbicia_klucz on public.podbicia (zgl_id, kiedy, md5(tekst));

-- zgłoszenie z danych narzędzia (kolumny jak w bazie aplikacji)
create or replace function narzedzie.wiersz(it jsonb) returns public.zgloszenia
language plpgsql stable set search_path = public as $$
declare n public.zgloszenia;
begin
  n.id := btrim(coalesce(it->>'id', ''));
  n.data := date_trunc('second', nullif(it->>'data', '')::timestamp);
  n.przyjal := lower(btrim(coalesce(it->>'przyjal', '')));
  n.przyjal_imie := btrim(coalesce(it->>'przyjal_imie', ''));
  n.status := coalesce(nullif(it->>'status', ''), 'Przyjęte');
  n.data_real := date_trunc('second', nullif(it->>'data_real', '')::timestamp);
  n.data_zak := date_trunc('second', nullif(it->>'data_zak', '')::timestamp);
  n.data_serw := nullif(it->>'data_serw', '')::date;
  n.ven := upper(btrim(coalesce(it->>'ven', '')));
  n.stacja := btrim(coalesce(it->>'stacja', ''));
  n.przedmiot := btrim(coalesce(it->>'przedmiot', ''));
  n.opis := btrim(coalesce(it->>'opis', ''));
  n.blad_aut := btrim(coalesce(it->>'blad_aut', ''));
  n.blad_term := btrim(coalesce(it->>'blad_term', ''));
  n.zglaszajacy := btrim(coalesce(it->>'zglaszajacy', ''));
  n.wyl := coalesce((it->>'wyl')::boolean, false);
  n.uspr := coalesce((it->>'uspr')::boolean, false);
  n.kosz_kiedy := date_trunc('second', nullif(it->>'kosz_kiedy', '')::timestamp);
  n.kosz_kto := case when n.kosz_kiedy is null then null else lower(btrim(coalesce(it->>'kosz_kto', ''))) end;
  return n;
end $$;

-- pola, które porównuje wymiana (bez dat technicznych i bez imienia przyjmującego)
create or replace function narzedzie.pola(z public.zgloszenia) returns jsonb
language sql stable as $$
  select jsonb_build_array(date_trunc('second', z.data), z.przyjal, z.status, date_trunc('second', z.data_real), date_trunc('second', z.data_zak), z.data_serw,
    z.ven, z.stacja, z.przedmiot, z.opis, z.blad_aut, z.blad_term, z.zglaszajacy, z.wyl, z.uspr,
    date_trunc('second', z.kosz_kiedy), case when z.kosz_kiedy is null then '' else coalesce(z.kosz_kto, '') end)
$$;

create or replace function narzedzie.json(z public.zgloszenia) returns jsonb
language sql stable as $$ select to_jsonb(z) - 'dodal' - 'lista' - 'utworzono' - 'obserwacja' $$;

create or replace function narzedzie.podb(zid text) returns jsonb
language sql stable set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('kiedy', p.kiedy, 'tekst', p.tekst, 'kto', p.kto, 'kto_imie', p.kto_imie) order by p.kiedy, p.id), '[]'::jsonb)
  from public.podbicia p where p.zgl_id = zid
$$;

-- zmiany w bazie od podanego miejsca (zgłoszenia wg czasu zmiany, podbicia wg numeru) i listy wyboru
create or replace function narzedzie.pobierz(od timestamptz, od_id text, od_p bigint, lim int) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object(
    'teraz', now(),
    'zgloszenia', coalesce((select jsonb_agg(narzedzie.json(q.r) || jsonb_build_object('podb', narzedzie.podb((q.r).id)) order by (q.r).zmieniono, (q.r).id) from (
        select z as r from public.zgloszenia z
        where od is null or (z.zmieniono, z.id) > (od, coalesce(od_id, ''))
        order by z.zmieniono, z.id limit lim) q), '[]'::jsonb),
    'podbicia', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'zgl_id', p.zgl_id, 'kiedy', p.kiedy, 'tekst', p.tekst, 'kto', p.kto, 'kto_imie', p.kto_imie) order by p.id) from (
        select * from public.podbicia p where p.id > coalesce(od_p, 0) order by p.id limit lim * 3) p), '[]'::jsonb),
    'listy', (select jsonb_build_object('przedmioty', l.przedmioty, 'stacje', l.stacje, 'zglaszajacy', l.zglaszajacy, 'zmieniono', l.zmieniono)
              from public.listy l where l.id = 1))
$$;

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

  -- lista automatów (VEN i stacjonarne, z oznaczeniem, czy infolinia obsługuje projekt) i automaty stacjonarne: tylko z narzędzia do aplikacji (całe listy)
  if jsonb_typeof(d->'ven_lista') = 'array' and jsonb_array_length(d->'ven_lista') > 0 then
    -- opis_projektu i uklad: starsza wersja narzędzia ich nie wysyła – wtedy zostają wartości, które już są w bazie
    insert into public.ven_lista (ven, projekt, wagon, klient, miejsce, odbior, typ, stacjonarny, infolinia, opis_projektu, uklad)
      select distinct on (upper(btrim(x.ven))) upper(btrim(x.ven)), coalesce(x.projekt, ''), coalesce(x.wagon, ''), coalesce(x.klient, ''), coalesce(x.miejsce, ''), x.odbior,
             coalesce(x.typ, ''), coalesce(x.stacjonarny, false), coalesce(x.infolinia, true),
             coalesce(x.opis_projektu, (select v.opis_projektu from public.ven_lista v where v.ven = upper(btrim(x.ven))), ''),
             coalesce(x.uklad, (select v.uklad from public.ven_lista v where v.ven = upper(btrim(x.ven))), '')
      from jsonb_to_recordset(d->'ven_lista') as x(ven text, projekt text, wagon text, klient text, miejsce text, odbior date, typ text, stacjonarny boolean, infolinia boolean, opis_projektu text, uklad text)
      where btrim(coalesce(x.ven, '')) <> ''
      order by upper(btrim(x.ven))
    on conflict (ven) do update set projekt = excluded.projekt, wagon = excluded.wagon, klient = excluded.klient, miejsce = excluded.miejsce, odbior = excluded.odbior,
                                    typ = excluded.typ, stacjonarny = excluded.stacjonarny, infolinia = excluded.infolinia, opis_projektu = excluded.opis_projektu, uklad = excluded.uklad
      where (ven_lista.projekt, ven_lista.wagon, ven_lista.klient, ven_lista.miejsce, ven_lista.odbior, ven_lista.typ, ven_lista.stacjonarny, ven_lista.infolinia, ven_lista.opis_projektu, ven_lista.uklad)
            is distinct from (excluded.projekt, excluded.wagon, excluded.klient, excluded.miejsce, excluded.odbior, excluded.typ, excluded.stacjonarny, excluded.infolinia, excluded.opis_projektu, excluded.uklad);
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

-- wejście i wyjście jako base64 z JSON (narzędzie wywołuje tylko te dwie)
create or replace function narzedzie.b64(j jsonb) returns text
language sql immutable as $$ select translate(encode(convert_to(j::text, 'UTF8'), 'base64'), E'\n', '') $$;
create or replace function narzedzie.zapisz64(t text) returns text
language sql set search_path = public as $$ select narzedzie.b64(narzedzie.zapisz(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;
create or replace function narzedzie.pobierz64(t text) returns text
language sql stable set search_path = public as $$
  select narzedzie.b64(narzedzie.pobierz(nullif(a->>'od', '')::timestamptz, coalesce(a->>'od_id', ''), coalesce((a->>'od_p')::bigint, 0),
                                         least(greatest(coalesce((a->>'lim')::int, 100), 1), 300)))
  from (select convert_from(decode(t, 'base64'), 'UTF8')::jsonb a) x
$$;

revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
