-- Migracja tylko_centrala (21.12.2026): wymianę z Supabase prowadzi wyłącznie centrala (Surface Go).
-- Baza odrzuca pytanie o zmiany (pobierz) od urządzenia innego niż wpisane w wymiana_stan.centrala; wpis zmienia tylko polecenie SQL.
-- Na żywo po dodaniu kolumny ustawiany jest identyfikator centrali (ten sam, co w dokumencie narzędzia ustawienia/centrala):
--   update public.wymiana_stan set centrala = '<identyfikator>' where id = 1;
alter table public.wymiana_stan add column if not exists centrala text not null default '';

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
