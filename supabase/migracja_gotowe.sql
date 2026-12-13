-- „Gotowe” pracowników infolinii i rozpisanie grafiku przed niedzielą 18:00 (13.12.2026)
create table if not exists public.grafik_gotowe (
  tydzien date not null check (extract(isodow from tydzien) = 1),
  email   text not null,
  kiedy   timestamptz not null default now(),
  primary key (tydzien, email)
);

create or replace function public.grafik_moze(t date, em text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.grafik_kier()
      or (em = public.moj_email() and public.moja_rola() = 'infolinia' and public.teraz_pl() < public.grafik_blokada(t)
          and not exists (select 1 from public.grafik_tydzien g where g.tydzien = t))
$$;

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

do $$ begin alter publication supabase_realtime add table public.grafik_gotowe; exception when others then null; end $$;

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

revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
