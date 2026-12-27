-- WYMIANA NA BIEŻĄCO z narzędziem „Serwis i Przegląd” (uruchom po schema.sql, narzedzie.sql, moderator.sql i grafik.sql;
-- można uruchamiać wielokrotnie).
--   Jedno wywołanie łącznika na obieg (narzedzie.wymiana64): najpierw zapis zmian z narzędzia (zgłoszenia, listy, lista VEN,
--   automaty stacjonarne, kopia danych narzędzia, potwierdzenia), potem – gdy pyta urządzenie prowadzące wymianę – zmiany z bazy
--   od ostatniego pytania. Urządzenie prowadzące (centrala) pyta co ok. 3 s; inne urządzenie wysyła tylko swoje zmiany.
--   Od 21.12.2026 wymianę prowadzi WYŁĄCZNIE centrala: baza odrzuca pytanie o zmiany (pobierz) od urządzenia innego niż
--   wpisane w wymiana_stan.centrala. Tego wpisu nie zmienia żadna funkcja – tylko polecenie SQL (rola postgres):
--   update public.wymiana_stan set centrala = '<identyfikator urządzenia>' where id = 1;
--   Gdy to samo zmieniono w obu miejscach, baza nie rozstrzyga – odsyła swoją wersję, a narzędzie scala zmiany po polach.
--   wymiana_stan: kiedy narzędzie ostatnio pytało o zmiany i do jakiego miejsca je ma – kontrolka na stronie moderatora
--   (public.wymiana_kontrola) i alarm, gdy coś czeka dłużej niż 10 s.
--   Starsze funkcje wymiany (pobierz64, zapisz64, dok_pobierz64, dok_zapisz64) usunięte 27.12.2026 – nic ich nie wywoływało.
--   Monitor wymiany (wymiana_monitor): co minutę wiek sygnału centrali i liczba zmian czekających; wiersze trzymane 30 dni.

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
-- centrala: identyfikator jedynego urządzenia, które może prowadzić wymianę (pytać o zmiany z bazy); pusty = nikt nie prowadzi
alter table public.wymiana_stan add column if not exists centrala text not null default '';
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
  zg_dalej boolean; dok_dalej boolean; cen text;
begin
  -- 0. pytać o zmiany z bazy może tylko centrala (wpis wymiana_stan.centrala); sprawdzane przed jakimkolwiek zapisem
  if coalesce((a->>'pobierz')::boolean, false) then
    select w.centrala into cen from public.wymiana_stan w where w.id = 1;
    if coalesce(cen, '') = '' then
      raise exception 'Wymiana z Supabase: centrala nie jest ustawiona w bazie – ustawia się ją poleceniem w czacie Claude.' using errcode = '42501';
    end if;
    if coalesce(a->>'ja', '') <> cen then
      raise exception 'Wymianę z Supabase prowadzi tylko centrala (Surface Go) – to urządzenie nie może pytać o zmiany.' using errcode = '42501';
    end if;
  end if;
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

-- kto teraz prowadzi wymianę według bazy i ile sekund temu pytał (urządzenie, które nie jest centralą, sprawdza to,
-- zanim przejmie wymianę: gdy centrala pyta – nie przejmuje, nawet jeśli jego kopia stanu w narzędziu jest stara)
create or replace function narzedzie.wymiana_stan(a jsonb) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('kto', w.kto, 'puls_s', case when w.puls is null then null else floor(extract(epoch from now() - w.puls)) end)
  from public.wymiana_stan w where w.id = 1
$$;
create or replace function narzedzie.wymiana_stan64(t text) returns text
language sql stable set search_path = public as $$ select narzedzie.b64(narzedzie.wymiana_stan(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;

revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;

-- ── monitor wymiany: co minutę wiek sygnału centrali i liczba zgłoszeń czekających na przeniesienie do narzędzia ──
create table if not exists public.wymiana_monitor (
  kiedy  timestamptz primary key default now(),
  puls   timestamptz,   -- ostatnie pytanie centrali o zmiany
  kto    text,          -- urządzenie, które pytało
  puls_s int,           -- wiek sygnału w sekundach
  czeka  int            -- zgłoszenia zmienione w bazie, których narzędzie jeszcze nie ma
);
alter table public.wymiana_monitor enable row level security;
revoke all on public.wymiana_monitor from anon, authenticated;
do $$ begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname in ('wymiana-monitor', 'wymiana-monitor-sprzataj');
  perform cron.schedule('wymiana-monitor', '* * * * *', $j$
    insert into public.wymiana_monitor (kiedy, puls, kto, puls_s, czeka)
    select now(), w.puls, w.kto, floor(extract(epoch from now() - w.puls))::int,
           (select count(*) from public.zgloszenia z where w.kz is null or z.zmieniono > w.kz)
    from public.wymiana_stan w where w.id = 1
    on conflict do nothing$j$);
  -- wiersze starsze niż 30 dni usuwane raz na dobę (decyzja z 27.12.2026)
  perform cron.schedule('wymiana-monitor-sprzataj', '17 3 * * *', $j$delete from public.wymiana_monitor where kiedy < now() - interval '30 days'$j$);
exception when others then raise notice 'Bez pg_cron – monitora wymiany nie ma: %', sqlerrm; end $$;
