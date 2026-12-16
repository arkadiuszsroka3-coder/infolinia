-- Infolinia obsługuje projekt: lista automatów (kolejowe i stacjonarne) z oznaczeniem, czy automat można wybrać w nowym zgłoszeniu
alter table public.ven_lista add column if not exists typ         text    not null default '';
alter table public.ven_lista add column if not exists stacjonarny boolean not null default false;
alter table public.ven_lista add column if not exists infolinia   boolean not null default true;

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
    insert into public.ven_lista (ven, projekt, wagon, klient, miejsce, odbior, typ, stacjonarny, infolinia)
      select distinct on (upper(btrim(x.ven))) upper(btrim(x.ven)), coalesce(x.projekt, ''), coalesce(x.wagon, ''), coalesce(x.klient, ''), coalesce(x.miejsce, ''), x.odbior,
             coalesce(x.typ, ''), coalesce(x.stacjonarny, false), coalesce(x.infolinia, true)
      from jsonb_to_recordset(d->'ven_lista') as x(ven text, projekt text, wagon text, klient text, miejsce text, odbior date, typ text, stacjonarny boolean, infolinia boolean)
      where btrim(coalesce(x.ven, '')) <> ''
      order by upper(btrim(x.ven))
    on conflict (ven) do update set projekt = excluded.projekt, wagon = excluded.wagon, klient = excluded.klient, miejsce = excluded.miejsce, odbior = excluded.odbior,
                                    typ = excluded.typ, stacjonarny = excluded.stacjonarny, infolinia = excluded.infolinia
      where (ven_lista.projekt, ven_lista.wagon, ven_lista.klient, ven_lista.miejsce, ven_lista.odbior, ven_lista.typ, ven_lista.stacjonarny, ven_lista.infolinia)
            is distinct from (excluded.projekt, excluded.wagon, excluded.klient, excluded.miejsce, excluded.odbior, excluded.typ, excluded.stacjonarny, excluded.infolinia);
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

create or replace function public.zgl_przed() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  adm boolean := public.jest_kier();
  lp text[]; lz text[];
begin
  if public.systemowy() then new.zmieniono := now(); return new; end if;
  if tg_op = 'INSERT' then
    if not adm then
      new.id := 'n' || substr(md5(random()::text || clock_timestamp()::text), 1, 8);
      new.status := 'Przyjęte'; new.data := public.teraz_pl();
      new.data_real := null; new.data_zak := null; new.data_serw := null;
      new.kosz_kiedy := null; new.kosz_kto := null; new.obserwacja := false;
      new.przyjal := public.moj_email(); new.przyjal_imie := public.moje_imie();
    else
      if new.data is null then new.data := public.teraz_pl(); end if;
      if coalesce(new.przyjal, '') = '' then new.przyjal := public.moj_email(); new.przyjal_imie := public.moje_imie(); end if;
    end if;
    new.dodal := auth.uid(); new.utworzono := now();
  elsif not adm then
    if new.id <> old.id or new.data <> old.data or new.przyjal <> old.przyjal or new.przyjal_imie <> old.przyjal_imie
       or new.status <> old.status or new.data_real is distinct from old.data_real or new.data_zak is distinct from old.data_zak
       or new.data_serw is distinct from old.data_serw or new.kosz_kiedy is distinct from old.kosz_kiedy
       or new.kosz_kto is distinct from old.kosz_kto or new.obserwacja <> old.obserwacja
       or new.dodal is distinct from old.dodal or new.utworzono <> old.utworzono then
      raise exception 'Pracownik infolinii nie może zmieniać tych pól.' using errcode = '42501';
    end if;
  end if;
  if not adm then
    select przedmioty, zglaszajacy into lp, lz from public.listy where id = 1;
    if (tg_op = 'INSERT' or new.ven <> old.ven) and not exists (select 1 from public.ven_lista v where upper(v.ven) = upper(new.ven) and v.infolinia) then
      if exists (select 1 from public.ven_lista v where upper(v.ven) = upper(new.ven)) then
        raise exception 'Infolinia nie obsługuje projektu automatu %.', new.ven using errcode = '23514';
      end if;
      raise exception 'Nie ma VEN % na liście automatów.', new.ven using errcode = '23514';
    end if;
    if (tg_op = 'INSERT' or new.przedmiot <> old.przedmiot) and not (new.przedmiot = any (coalesce(lp, '{}'))) then
      raise exception 'Przedmiot zgłoszenia spoza listy.' using errcode = '23514';
    end if;
    if (tg_op = 'INSERT' or new.zglaszajacy <> old.zglaszajacy) and not (new.zglaszajacy = any (coalesce(lz, '{}'))) then
      raise exception '„Kto zgłasza?” spoza listy.' using errcode = '23514';
    end if;
    if btrim(new.opis) = '' or btrim(new.stacja) = '' then
      raise exception 'Wpisz stację i opis zgłoszenia.' using errcode = '23514';
    end if;
  end if;
  new.zmieniono := now();
  return new;
end $$;
