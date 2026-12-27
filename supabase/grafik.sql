-- GRAFIK DYŻURÓW INFOLINII (uruchom po schema.sql, narzedzie.sql i moderator.sql; można uruchamiać wielokrotnie)
--   Tydzień grafiku: od poniedziałku 7:00 do następnego poniedziałku 7:00; 14 bloków po 12 h (7–19 i 19–7).
--   Blok 0 = poniedziałek 7–19, blok 1 = poniedziałek 19 – wtorek 7, …, blok 13 = niedziela 19 – poniedziałek 7.
--   Pracownik infolinii zaznacza swoją dyspozycję (dowolnie do przodu) do niedzieli 18:00 przed tygodniem; widzi dyspozycje innych.
--   Niedziela 18:00: tydzień się zamyka i powstaje obsada (pierwszy konsultant w każdym bloku) – jak najbardziej po równo w tygodniu;
--   gdy po równo się nie da, więcej ma ten, kto ma mniej godzin z 4 poprzednich tygodni; blok bez dyspozycji: pierwszy Arkadiusz,
--   drugi Kajetan; drugi konsultant zawsze Arkadiusz.
--   „Gotowe”: pracownik po złożeniu dyspozycji na najbliższy tydzień klika „Gotowe” (sygnał dla administratora); dopóki grafik
--   nie jest rozpisany, może je cofnąć, zmienić dyspozycję i kliknąć znowu. Administrator / moderator może rozpisać najbliższy
--   tydzień przed niedzielą 18:00 (zwykle, gdy wszyscy są gotowi); od rozpisania pracownicy nie zmieniają już dyspozycji.
--   Administrator i moderator: zmieniają dyspozycje każdego i obsadę (także zaczętego tygodnia), mogą przeliczyć obsadę.
--   Zapisy idą tylko przez funkcje grafik_* (one pilnują uprawnień i terminów); tabele są tylko do odczytu.

create table if not exists public.grafik_ust (
  id             int primary key default 1 check (id = 1),
  usluga         text not null default '224179689',   -- numer usługi w info800
  drugi          text not null default 'Arkadiusz',   -- drugi konsultant (przekierowanie) – zawsze
  pusty_pierwszy text not null default 'Arkadiusz',   -- blok bez dyspozycji: pierwszy
  pusty_drugi    text not null default 'Kajetan',     --                       drugi
  start          date not null default '2026-12-14',  -- pierwszy tydzień, którego obsadę układa grafik (wcześniejsze – przepisane z info800)
  zmieniono      timestamptz not null default now()
);
insert into public.grafik_ust (id) values (1) on conflict do nothing;

-- nazwa pracownika w info800 (lista „Konsultant”)
create table if not exists public.grafik_osoby (
  email     text primary key check (email = lower(email)),
  info800   text not null default '',
  zmieniono timestamptz not null default now()
);

create table if not exists public.grafik_dysp (
  tydzien date not null check (extract(isodow from tydzien) = 1),
  blok    smallint not null check (blok between 0 and 13),
  email   text not null,
  kto     text not null default '',
  kiedy   timestamptz not null default now(),
  primary key (tydzien, email, blok)
);
-- „W tym tygodniu nie mogę” (złożone bez żadnego bloku)
create table if not exists public.grafik_zlozone (
  tydzien date not null check (extract(isodow from tydzien) = 1),
  email   text not null,
  kiedy   timestamptz not null default now(),
  primary key (tydzien, email)
);
-- „Gotowe” pracownika na tydzień (tylko najbliższy tydzień)
create table if not exists public.grafik_gotowe (
  tydzien date not null check (extract(isodow from tydzien) = 1),
  email   text not null,
  kiedy   timestamptz not null default now(),
  primary key (tydzien, email)
);
-- obsada zamkniętego tygodnia: 14 e-maili pierwszego konsultanta ('' = blok bez dyspozycji)
create table if not exists public.grafik_tydzien (
  tydzien   date primary key check (extract(isodow from tydzien) = 1),
  plan      jsonb not null check (jsonb_typeof(plan) = 'array' and jsonb_array_length(plan) = 14),
  baza      jsonb not null default '{}'::jsonb,       -- godziny z 4 poprzednich tygodni użyte przy wyrównaniu
  zamknieto timestamptz not null default now(),
  zmieniono timestamptz not null default now(),
  kto       text not null default ''
);

-- ── czas ───────────────────────────────────────────────────────────────────────────────
create or replace function public.grafik_blokada(t date) returns timestamp
language sql immutable set search_path = '' as $$ select (t - 1) + time '18:00' $$;                  -- niedziela 18:00 przed tygodniem
create or replace function public.grafik_przypomnienie(t date) returns timestamp
language sql immutable set search_path = '' as $$ select (t - 2) + time '18:00' $$;                  -- sobota 18:00 przed tygodniem
create or replace function public.grafik_start(t date, b int) returns timestamp
language sql immutable set search_path = '' as $$ select t + time '07:00' + b * interval '12 hours' $$;
create or replace function public.grafik_tydzien_dla(ts timestamp) returns date
language sql immutable set search_path = '' as $$ select date_trunc('week', ts - interval '7 hours')::date $$;

-- ── uprawnienia ────────────────────────────────────────────────────────────────────────
create or replace function public.grafik_kier() returns boolean
language sql stable security definer set search_path = public as $$ select public.systemowy() or public.jest_kier() $$;
create or replace function public.grafik_moze(t date, em text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.grafik_kier()
      or (em = public.moj_email() and public.moja_rola() = 'infolinia' and public.teraz_pl() < public.grafik_blokada(t)
          and not exists (select 1 from public.grafik_tydzien g where g.tydzien = t))
$$;
create or replace function public.grafik_kto() returns text
language sql stable security definer set search_path = public as $$
  select case when public.systemowy() then 'narzędzie' else coalesce(nullif(public.moje_imie(), ''), public.moj_email()) end
$$;

-- ── dyspozycje ─────────────────────────────────────────────────────────────────────────
create or replace function public.grafik_zaznacz(t date, b int, em text, wart boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  em := lower(btrim(coalesce(em, '')));
  if extract(isodow from t) <> 1 or b not between 0 and 13 then raise exception 'Nieprawidłowy blok grafiku.' using errcode = '22023'; end if;
  if not public.grafik_kier() and not (public.ma_dostep() and em = public.moj_email()) then
    raise exception 'Możesz zmieniać tylko swoją dyspozycję.' using errcode = '42501';
  end if;
  if not public.grafik_moze(t, em) then
    raise exception 'Grafik na ten tydzień jest już zamknięty.' using errcode = '42501';
  end if;
  if not public.grafik_kier() and exists (select 1 from public.grafik_gotowe where tydzien = t and email = em) then
    raise exception 'Kliknięto „Gotowe” – najpierw je cofnij, żeby zmienić dyspozycję.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.dostep where email = em and rola = 'infolinia') then
    raise exception 'To nie jest pracownik infolinii.' using errcode = '22023';
  end if;
  if wart then
    insert into public.grafik_dysp (tydzien, blok, email, kto) values (t, b, em, public.grafik_kto()) on conflict do nothing;
    delete from public.grafik_zlozone where tydzien = t and email = em;
  else
    delete from public.grafik_dysp where tydzien = t and blok = b and email = em;
  end if;
end $$;

-- „W tym tygodniu nie mogę” (wart = true: czyści zaznaczone bloki tej osoby w tym tygodniu)
create or replace function public.grafik_brak(t date, em text, wart boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  em := lower(btrim(coalesce(em, '')));
  if extract(isodow from t) <> 1 then raise exception 'Nieprawidłowy tydzień.' using errcode = '22023'; end if;
  if not public.grafik_kier() and not (public.ma_dostep() and em = public.moj_email()) then
    raise exception 'Możesz zmieniać tylko swoją dyspozycję.' using errcode = '42501';
  end if;
  if not public.grafik_moze(t, em) then
    raise exception 'Grafik na ten tydzień jest już zamknięty.' using errcode = '42501';
  end if;
  if not public.grafik_kier() and exists (select 1 from public.grafik_gotowe where tydzien = t and email = em) then
    raise exception 'Kliknięto „Gotowe” – najpierw je cofnij, żeby zmienić dyspozycję.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.dostep where email = em and rola = 'infolinia') then
    raise exception 'To nie jest pracownik infolinii.' using errcode = '22023';
  end if;
  if wart then
    delete from public.grafik_dysp where tydzien = t and email = em;
    insert into public.grafik_zlozone (tydzien, email) values (t, em) on conflict (tydzien, email) do update set kiedy = now();
  else
    delete from public.grafik_zlozone where tydzien = t and email = em;
  end if;
end $$;

-- „Gotowe” zalogowanego pracownika: tylko najbliższy tydzień, tylko gdy coś złożył (zmiany albo „nie mogę”);
-- cofnąć można, dopóki grafik nie jest rozpisany
create or replace function public.grafik_gotowe(t date, wart boolean) returns void
language plpgsql security definer set search_path = public as $$
declare em text := public.moj_email();
begin
  if public.moja_rola() is distinct from 'infolinia' then raise exception '„Gotowe” klika pracownik infolinii.' using errcode = '42501'; end if;
  if t is distinct from public.grafik_tydzien_dla(public.teraz_pl()) + 7 then
    raise exception '„Gotowe” można kliknąć tylko na najbliższy tydzień.' using errcode = '22023';
  end if;
  if not public.grafik_moze(t, em) then raise exception 'Grafik na ten tydzień jest już zamknięty.' using errcode = '42501'; end if;
  if wart then
    if not exists (select 1 from public.grafik_dysp where tydzien = t and email = em)
       and not exists (select 1 from public.grafik_zlozone where tydzien = t and email = em) then
      raise exception 'Najpierw zaznacz swoje zmiany albo kliknij „W tym tygodniu nie mogę”.' using errcode = '22023';
    end if;
    insert into public.grafik_gotowe (tydzien, email) values (t, em) on conflict (tydzien, email) do update set kiedy = now();
  else
    delete from public.grafik_gotowe where tydzien = t and email = em;
  end if;
end $$;

-- ── obsada ─────────────────────────────────────────────────────────────────────────────
-- godziny pierwszego konsultanta z 4 tygodni przed t ('' = blok bez dyspozycji – nie liczy się do wyrównania)
create or replace function public.grafik_baza(t date) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(e, h), '{}'::jsonb) from (
    select x.e, count(*) * 12 as h
    from public.grafik_tydzien g, jsonb_array_elements_text(g.plan) x(e)
    where g.tydzien >= t - 28 and g.tydzien < t and x.e <> ''
    group by x.e) q
$$;

-- obsada tygodnia t z dyspozycji: każdy blok z dyspozycją dostaje jedną z osób, które ją złożyły.
-- Najważniejsze: godziny w TYM tygodniu jak najbardziej po równo (w granicach dyspozycji – nikt nie dostaje bloku, którego nie zgłosił).
-- Gdy po równo się nie da (np. 14 bloków na 3 osoby = 5, 5, 4), więcej dostaje ten, kto ma mniej godzin z 4 poprzednich tygodni.
-- Metoda: układ wstępny, potem przesunięcia łańcuchem (A oddaje blok X, X oddaje blok Y, … aż do P), dopóki poprawiają wynik.
create or replace function public.grafik_policz(t date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  baza jsonb := public.grafik_baza(t);
  k jsonb := '{}'::jsonb;                         -- blok → lista chętnych
  plan text[] := array_fill(''::text, array[14]);
  ppl text[] := '{}';                             -- osoby z dyspozycją w tym tygodniu
  cnt jsonb := '{}'::jsonb;                       -- ile bloków ma w tym tygodniu
  ile jsonb := '{}'::jsonb;                       -- ile bloków zgłosił
  b int; e text; x text; best text; bs numeric; s numeric; c text[]; kol int[]; n int := 0;
  a text; p text; u text; vis jsonb; prev jsonb; prevb jsonb; kolejka text[]; qi int; zm boolean;
  ca int; cp int; ha numeric; hp numeric;
begin
  for b in 0..13 loop
    select coalesce(array_agg(d.email order by d.email), '{}') into c
    from public.grafik_dysp d join public.dostep r on r.email = d.email and r.rola = 'infolinia'
    where d.tydzien = t and d.blok = b;
    k := k || jsonb_build_object(b::text, to_jsonb(c));
    foreach e in array c loop
      ile := ile || jsonb_build_object(e, coalesce((ile->>e)::int, 0) + 1);
      if not (e = any(ppl)) then ppl := ppl || e; cnt := cnt || jsonb_build_object(e, 0); end if;
    end loop;
  end loop;
  -- 1. układ wstępny: najpierw bloki z jednym chętnym, potem z coraz większą liczbą; w bloku – kto ma mniej w tym tygodniu,
  --    potem mniej godzin wstecz, potem sąsiedni blok już tej osoby (mniej przekazań), potem mniej zgłoszonych bloków
  select array_agg(bb order by jsonb_array_length(k->bb::text), bb) into kol from generate_series(0, 13) bb where jsonb_array_length(k->bb::text) > 0;
  foreach b in array coalesce(kol, '{}') loop
    best := null; bs := null;
    for e in select jsonb_array_elements_text(k->b::text) order by 1 loop
      s := (cnt->>e)::numeric * 1000000 + coalesce((baza->>e)::numeric, 0) * 100
           - case when (b > 0 and plan[b] = e) or (b < 13 and plan[b + 2] = e) then 50 else 0 end
           + coalesce((ile->>e)::int, 0);
      if bs is null or s < bs then best := e; bs := s; end if;
    end loop;
    plan[b + 1] := best;
    cnt := cnt || jsonb_build_object(best, (cnt->>best)::int + 1);
  end loop;
  -- 2. poprawki: z osoby A do osoby P łańcuchem bloków, gdy A ma o 2+ bloki więcej niż P,
  --    albo o 1 więcej i więcej godzin wstecz niż P
  loop
    zm := false; n := n + 1; exit when n > 500;
    for a in select q from unnest(ppl) q order by (cnt->>q)::int desc, coalesce((baza->>q)::numeric, 0) desc, q loop
      vis := jsonb_build_object(a, true); prev := '{}'::jsonb; prevb := '{}'::jsonb; kolejka := array[a]; qi := 1;
      while qi <= coalesce(array_length(kolejka, 1), 0) loop
        u := kolejka[qi]; qi := qi + 1;
        for b in 0..13 loop
          continue when plan[b + 1] <> u;
          for x in select jsonb_array_elements_text(k->b::text) loop
            if not vis ? x then
              vis := vis || jsonb_build_object(x, true); prev := prev || jsonb_build_object(x, u); prevb := prevb || jsonb_build_object(x, b);
              kolejka := kolejka || x;
            end if;
          end loop;
        end loop;
      end loop;
      ca := (cnt->>a)::int; ha := coalesce((baza->>a)::numeric, 0); best := null;
      for p in select q from unnest(kolejka) q where q <> a order by (cnt->>q)::int, coalesce((baza->>q)::numeric, 0), q loop
        cp := (cnt->>p)::int; hp := coalesce((baza->>p)::numeric, 0);
        if ca - cp >= 2 or (ca - cp = 1 and ha > hp) then best := p; exit; end if;
      end loop;
      if best is not null then
        p := best;
        while p <> a loop
          b := (prevb->>p)::int; plan[b + 1] := p; p := prev->>p;
        end loop;
        cnt := cnt || jsonb_build_object(a, ca - 1) || jsonb_build_object(best, (cnt->>best)::int + 1);
        zm := true; exit;
      end if;
    end loop;
    exit when not zm;
  end loop;
  return jsonb_build_object('plan', to_jsonb(plan), 'baza', baza);
end $$;

-- zamknięcie tygodnia: obsada liczona raz (nadpisz – na życzenie administratora / moderatora: „Przelicz obsadę”)
create or replace function public.grafik_zamknij(t date, nadpisz boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; g public.grafik_tydzien;
begin
  if extract(isodow from t) <> 1 then raise exception 'Nieprawidłowy tydzień.' using errcode = '22023'; end if;
  select * into g from public.grafik_tydzien where tydzien = t;
  if found and not nadpisz then return g.plan; end if;
  if nadpisz and not public.grafik_kier() then raise exception 'Obsadę przelicza administrator.' using errcode = '42501'; end if;
  if public.teraz_pl() < public.grafik_blokada(t) and not public.grafik_kier() then
    raise exception 'Tydzień jeszcze nie jest zamknięty.' using errcode = '42501';
  end if;
  r := public.grafik_policz(t);
  insert into public.grafik_tydzien (tydzien, plan, baza, zamknieto, zmieniono, kto)
    values (t, r->'plan', r->'baza', now(), now(), public.grafik_kto())
    on conflict (tydzien) do update set plan = excluded.plan, baza = excluded.baza, zmieniono = now(), kto = excluded.kto;
  return r->'plan';
end $$;

-- tygodnie, których termin minął, a nie mają obsady (bieżący i następny) – woła to zadanie co godzinę i każde otwarcie grafiku
create or replace function public.grafik_zamknij_nalezne() returns int
language plpgsql security definer set search_path = public as $$
declare t date; n int := 0; teraz timestamp := public.teraz_pl();
begin
  for t in select public.grafik_tydzien_dla(teraz) + d from unnest(array[0, 7]) d loop
    if teraz >= public.grafik_blokada(t) and t >= (select start from public.grafik_ust where id = 1)
       and not exists (select 1 from public.grafik_tydzien where tydzien = t) then
      insert into public.grafik_tydzien (tydzien, plan, baza, zamknieto, zmieniono, kto)
        select t, x->'plan', x->'baza', now(), now(), 'automatycznie' from (select public.grafik_policz(t) x) q
        on conflict (tydzien) do nothing;
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- zmiana obsady jednego bloku (administrator / moderator; także zaczęty tydzień); em = '' – blok bez pracownika (Arkadiusz)
create or replace function public.grafik_obsada(t date, b int, em text) returns void
language plpgsql security definer set search_path = public as $$
begin
  em := lower(btrim(coalesce(em, '')));
  if not public.grafik_kier() then raise exception 'Obsadę zmienia administrator.' using errcode = '42501'; end if;
  if b not between 0 and 13 then raise exception 'Nieprawidłowy blok grafiku.' using errcode = '22023'; end if;
  if em <> '' and not exists (select 1 from public.dostep where email = em and rola = 'infolinia') then
    raise exception 'To nie jest pracownik infolinii.' using errcode = '22023';
  end if;
  update public.grafik_tydzien set plan = jsonb_set(plan, array[b::text], to_jsonb(em)), zmieniono = now(), kto = public.grafik_kto() where tydzien = t;
  if not found then raise exception 'Ten tydzień nie ma jeszcze obsady (zamyka się w niedzielę o 18:00).' using errcode = '22023'; end if;
end $$;

-- nazwa w info800 (administrator / moderator)
create or replace function public.grafik_osoba(em text, nazwa text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.grafik_kier() then raise exception 'Nazwy w info800 ustawia administrator.' using errcode = '42501'; end if;
  em := lower(btrim(coalesce(em, '')));
  insert into public.grafik_osoby (email, info800) values (em, btrim(coalesce(nazwa, '')))
    on conflict (email) do update set info800 = excluded.info800, zmieniono = now();
end $$;

-- godziny pierwszego konsultanta w miesiącach rozliczeniowych: miesiąc trwa od 1. dnia 7:00 do 1. dnia następnego
-- miesiąca 7:00, więc każdy blok (12 h) liczy się w całości do miesiąca, w którym się zaczyna; '' = blok bez dyspozycji (Arkadiusz)
create or replace function public.grafik_godziny(od date, do_ date) returns jsonb
language sql stable security definer set search_path = public as $$
  with b as (
    select x.e, public.grafik_start(g.tydzien, (x.i - 1)::int) s
    from public.grafik_tydzien g, jsonb_array_elements_text(g.plan) with ordinality x(e, i)
    where g.tydzien between od - 7 and do_ + 31),
  m as (select generate_series(date_trunc('month', od::timestamp), date_trunc('month', do_::timestamp), interval '1 month') ms)
  select coalesce(jsonb_agg(jsonb_build_object('miesiac', to_char(ms, 'YYYY-MM'), 'email', e, 'godz', h) order by ms, e), '[]'::jsonb) from (
    select m.ms, b.e, count(*) * 12 h
    from b join m on date_trunc('month', b.s - interval '7 hours') = m.ms
    group by m.ms, b.e) q
$$;

-- czy zalogowany pracownik ma złożyć grafik (od soboty 18:00 do niedzieli 18:00 przed tygodniem, gdy nic nie złożył,
-- a tydzień nie jest jeszcze rozpisany)
create or replace function public.grafik_alert() returns jsonb
language sql stable security definer set search_path = public as $$
  with t as (select public.grafik_tydzien_dla(public.teraz_pl()) + 7 t)
  select jsonb_build_object('tydzien', t.t, 'pokaz',
    public.moja_rola() = 'infolinia'
    and public.teraz_pl() >= public.grafik_przypomnienie(t.t) and public.teraz_pl() < public.grafik_blokada(t.t)
    and not exists (select 1 from public.grafik_dysp d where d.tydzien = t.t and d.email = public.moj_email())
    and not exists (select 1 from public.grafik_zlozone z where z.tydzien = t.t and z.email = public.moj_email())
    and not exists (select 1 from public.grafik_tydzien g where g.tydzien = t.t))
  from t
$$;

-- wszystko do wyświetlenia grafiku tygodni od..do_ (poniedziałki) i godzin w miesiącach
create or replace function public.grafik_stan(od date, do_ date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare teraz timestamp := public.teraz_pl();
begin
  if not (public.systemowy() or public.ma_dostep()) then raise exception 'Brak dostępu.' using errcode = '42501'; end if;
  perform public.grafik_zamknij_nalezne();
  return jsonb_build_object(
    'teraz', teraz, 'ja', public.moj_email(), 'rola', case when public.systemowy() then 'admin' else public.moja_rola() end,
    'ust', (select to_jsonb(u) - 'id' - 'zmieniono' from public.grafik_ust u where id = 1),
    'osoby', coalesce((select jsonb_agg(jsonb_build_object('email', e.email, 'imie', coalesce(d.imie, ''), 'info800', coalesce(o.info800, ''), 'pracownik', coalesce(d.rola = 'infolinia', false))
                                order by coalesce(nullif(o.info800, ''), d.imie, e.email))
                       from (select email from public.dostep where rola = 'infolinia'
                             union select x.e from public.grafik_tydzien g, jsonb_array_elements_text(g.plan) x(e) where g.tydzien between od - 35 and do_ and x.e <> '') e
                       left join public.dostep d on d.email = e.email left join public.grafik_osoby o on o.email = e.email), '[]'::jsonb),
    'tygodnie', coalesce((select jsonb_agg(jsonb_build_object('tydzien', g.tydzien, 'plan', g.plan, 'zamknieto', g.zamknieto, 'zmieniono', g.zmieniono, 'kto', g.kto) order by g.tydzien)
                          from public.grafik_tydzien g where g.tydzien between od - 35 and do_), '[]'::jsonb),
    'dysp', coalesce((select jsonb_agg(jsonb_build_array(d.tydzien, d.blok, d.email) order by d.tydzien, d.email, d.blok)
                      from public.grafik_dysp d where d.tydzien between od and do_), '[]'::jsonb),
    'zlozone', coalesce((select jsonb_agg(jsonb_build_array(z.tydzien, z.email)) from public.grafik_zlozone z where z.tydzien between od and do_), '[]'::jsonb),
    'gotowe', coalesce((select jsonb_agg(jsonb_build_array(g.tydzien, g.email, g.kiedy) order by g.kiedy) from public.grafik_gotowe g where g.tydzien between od and do_), '[]'::jsonb),
    'godziny', public.grafik_godziny((date_trunc('month', od::timestamp) - interval '2 months')::date, do_),
    'alert', case when public.systemowy() then null else public.grafik_alert() end);
end $$;

-- ── uprawnienia do tabel i funkcji ─────────────────────────────────────────────────────
do $$ declare tb text; begin
  foreach tb in array array['grafik_ust', 'grafik_osoby', 'grafik_dysp', 'grafik_zlozone', 'grafik_gotowe', 'grafik_tydzien'] loop
    execute format('alter table public.%I enable row level security', tb);
    execute format('revoke all on public.%I from anon', tb);
    execute format('revoke insert, update, delete, truncate, references, trigger on public.%I from authenticated', tb);
    execute format('grant select on public.%I to authenticated', tb);
    execute format('drop policy if exists %I on public.%I', tb || '_czytaj', tb);
    execute format('create policy %I on public.%I for select to authenticated using (public.ma_dostep())', tb || '_czytaj', tb);
  end loop;
end $$;
do $$ declare f text; begin
  foreach f in array array['grafik_blokada(date)', 'grafik_przypomnienie(date)', 'grafik_start(date,int)', 'grafik_tydzien_dla(timestamp)',
                           'grafik_kier()', 'grafik_moze(date,text)', 'grafik_kto()', 'grafik_zaznacz(date,int,text,boolean)', 'grafik_brak(date,text,boolean)', 'grafik_gotowe(date,boolean)',
                           'grafik_baza(date)', 'grafik_policz(date)', 'grafik_zamknij(date,boolean)', 'grafik_zamknij_nalezne()', 'grafik_obsada(date,int,text)',
                           'grafik_osoba(text,text)', 'grafik_godziny(date,date)', 'grafik_alert()', 'grafik_stan(date,date)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
do $$ begin alter publication supabase_realtime add table public.grafik_dysp; exception when others then null; end $$;
do $$ begin alter publication supabase_realtime add table public.grafik_zlozone; exception when others then null; end $$;
do $$ begin alter publication supabase_realtime add table public.grafik_tydzien; exception when others then null; end $$;
do $$ begin alter publication supabase_realtime add table public.grafik_gotowe; exception when others then null; end $$;

-- obsada liczy się sama w niedzielę po 18:00 (co godzinę sprawdza, czy jest tydzień do zamknięcia)
do $$ begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'grafik-zamknij';
  perform cron.schedule('grafik-zamknij', '2 * * * *', 'select public.grafik_zamknij_nalezne()');
exception when others then raise notice 'Bez pg_cron – obsadę zamyka pierwsze otwarcie grafiku: %', sqlerrm; end $$;

-- grafik z narzędzia (przez łącznik; dane jako base64 z JSON): {op: stan|zaznacz|brak|obsada|zamknij|przelicz|osoba, …}
--   zamknij – rozpisanie tygodnia teraz (przed niedzielą 18:00), gdy nie ma jeszcze obsady
create or replace function narzedzie.grafik(a jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare op text := coalesce(a->>'op', 'stan'); t date := nullif(a->>'tydzien', '')::date;
begin
  if op = 'zaznacz' then perform public.grafik_zaznacz(t, (a->>'blok')::int, a->>'email', (a->>'wart')::boolean);
  elsif op = 'brak' then perform public.grafik_brak(t, a->>'email', (a->>'wart')::boolean);
  elsif op = 'obsada' then perform public.grafik_obsada(t, (a->>'blok')::int, a->>'email');
  elsif op = 'zamknij' then perform public.grafik_zamknij(t, false);
  elsif op = 'przelicz' then perform public.grafik_zamknij(t, true);
  elsif op = 'osoba' then perform public.grafik_osoba(a->>'email', a->>'info800');
  elsif op <> 'stan' then raise exception 'Nieznana operacja grafiku.';
  end if;
  return public.grafik_stan(coalesce(nullif(a->>'od', '')::date, t, public.grafik_tydzien_dla(public.teraz_pl())),
                            coalesce(nullif(a->>'do', '')::date, t, public.grafik_tydzien_dla(public.teraz_pl()) + 28));
end $$;
create or replace function narzedzie.grafik64(t text) returns text
language sql set search_path = public as $$ select narzedzie.b64(narzedzie.grafik(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;
revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
