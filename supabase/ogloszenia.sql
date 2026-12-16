-- OGŁOSZENIA dla pracowników infolinii (Infolinia → Ogłoszenia).
-- Dodaje, zmienia i usuwa administrator albo moderator (narzędzie „Serwis i Przegląd” – przez łącznik, jako zapis systemowy);
-- pracownicy infolinii tylko czytają. Wymaga: schema.sql, moderator.sql (jest_kier), narzedzie.sql (narzedzie.b64).
-- Można uruchamiać wiele razy.

create table if not exists public.ogloszenia (
  id        uuid primary key default gen_random_uuid(),
  tytul     text not null check (btrim(tytul) <> '' and char_length(tytul) <= 120),
  opis      text not null default '' check (char_length(opis) <= 4000),
  dodano    timestamptz not null default now(),
  zmieniono timestamptz not null default now()
);
create index if not exists ogloszenia_dodano on public.ogloszenia (dodano desc);

-- kto może dodawać, zmieniać i usuwać
create or replace function public.ogloszenia_kier() returns boolean
language sql stable security definer set search_path = public as $$ select public.systemowy() or public.jest_kier() $$;

-- stan dla każdego, kto ma dostęp: lista (najnowsze u góry) i czy wolno zmieniać
create or replace function public.ogloszenia_stan() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.systemowy() or public.ma_dostep()) then raise exception 'Brak dostępu.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'moze', public.ogloszenia_kier(),
    'lista', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'tytul', o.tytul, 'opis', o.opis, 'dodano', o.dodano, 'zmieniono', o.zmieniono)
                                        order by o.dodano desc, o.id) from public.ogloszenia o), '[]'::jsonb));
end $$;

-- nowe ogłoszenie (p_id puste) albo zmiana istniejącego; zwraca nowy stan
create or replace function public.ogloszenie_zapisz(p_id uuid, p_tytul text, p_opis text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t text := btrim(coalesce(p_tytul, '')); o text := btrim(coalesce(p_opis, ''), E' \n\r\t');
begin
  if not public.ogloszenia_kier() then raise exception 'Ogłoszenia dodaje i zmienia administrator albo moderator.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Wpisz tytuł ogłoszenia.' using errcode = '22023'; end if;
  if char_length(t) > 120 then raise exception 'Tytuł może mieć najwyżej 120 znaków.' using errcode = '22023'; end if;
  if char_length(o) > 4000 then raise exception 'Opis może mieć najwyżej 4000 znaków.' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.ogloszenia (tytul, opis) values (t, o);
  else
    update public.ogloszenia set tytul = t, opis = o, zmieniono = now() where id = p_id;
    if not found then raise exception 'Tego ogłoszenia już nie ma.' using errcode = 'P0002'; end if;
  end if;
  return public.ogloszenia_stan();
end $$;

-- usunięcie; zwraca nowy stan
create or replace function public.ogloszenie_usun(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.ogloszenia_kier() then raise exception 'Ogłoszenia usuwa administrator albo moderator.' using errcode = '42501'; end if;
  delete from public.ogloszenia where id = p_id;
  return public.ogloszenia_stan();
end $$;

-- ── NOWE OGŁOSZENIA: czerwony pasek „Nowe ogłoszenie” w aplikacji pracownika infolinii ───
-- Dla każdej osoby baza pamięta, do którego ogłoszenia (chwila dodania) już je widziała – zapisuje się to, gdy osoba otworzy
-- zakładkę Ogłoszenia. „Nowe” = dodane później; zmiana treści ogłoszenia nie robi z niego nowego. Pasek jest tylko dla pracowników infolinii.
do $$ begin
  if to_regclass('public.ogloszenia_widziane') is null then
    create table public.ogloszenia_widziane (
      email    text primary key,
      widziano timestamptz not null
    );
    -- start: ogłoszenia dodane przed włączeniem tej funkcji nie są „nowe” dla osób, które już mają dostęp
    insert into public.ogloszenia_widziane (email, widziano) select lower(email), now() from public.dostep on conflict do nothing;
  end if;
end $$;

-- ile ogłoszeń jest nowych dla zalogowanej osoby (pracownik infolinii; dla pozostałych zawsze 0)
create or replace function public.ogloszenia_nowe() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('nowe', case when public.moja_rola() = 'infolinia' then
    (select count(*) from public.ogloszenia o
      where o.dodano > coalesce((select w.widziano from public.ogloszenia_widziane w where w.email = public.moj_email()), '-infinity'::timestamptz))
    else 0 end)
$$;

-- osoba otworzyła zakładkę Ogłoszenia i widzi listę do ogłoszenia dodanego w chwili p_do (puste = do teraz); zwraca, ile zostało nowych
create or replace function public.ogloszenia_przeczytane(p_do timestamptz default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v timestamptz := least(coalesce(p_do, now()), now());
begin
  if not public.ma_dostep() then raise exception 'Brak dostępu.' using errcode = '42501'; end if;
  insert into public.ogloszenia_widziane (email, widziano) values (public.moj_email(), v)
    on conflict (email) do update set widziano = greatest(public.ogloszenia_widziane.widziano, excluded.widziano);
  return public.ogloszenia_nowe();
end $$;

-- ── uprawnienia: tabelę każdy z dostępem tylko czyta; zapis wyłącznie funkcjami wyżej ───
alter table public.ogloszenia enable row level security;
revoke all on public.ogloszenia from anon;
alter table public.ogloszenia_widziane enable row level security;   -- bez reguł: tylko funkcje wyżej
revoke all on public.ogloszenia_widziane from anon, authenticated;
revoke insert, update, delete, truncate, references, trigger on public.ogloszenia from authenticated;
grant select on public.ogloszenia to authenticated;
drop policy if exists ogloszenia_czytaj on public.ogloszenia;
create policy ogloszenia_czytaj on public.ogloszenia for select to authenticated using (public.ma_dostep());
do $$ declare f text; begin
  foreach f in array array['ogloszenia_kier()', 'ogloszenia_stan()', 'ogloszenie_zapisz(uuid,text,text)', 'ogloszenie_usun(uuid)', 'ogloszenia_nowe()', 'ogloszenia_przeczytane(timestamptz)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
do $$ begin alter publication supabase_realtime add table public.ogloszenia; exception when others then null; end $$;

-- ogłoszenia z narzędzia (przez łącznik; dane jako base64 z JSON): {op: stan|zapisz|usun, id, tytul, opis}
create or replace function narzedzie.ogloszenia(a jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare op text := coalesce(a->>'op', 'stan');
begin
  if op = 'zapisz' then return public.ogloszenie_zapisz(nullif(a->>'id', '')::uuid, a->>'tytul', a->>'opis');
  elsif op = 'usun' then return public.ogloszenie_usun((a->>'id')::uuid);
  elsif op <> 'stan' then raise exception 'Nieznana operacja ogłoszeń.';
  end if;
  return public.ogloszenia_stan();
end $$;
create or replace function narzedzie.ogloszenia64(t text) returns text
language sql set search_path = public as $$ select narzedzie.b64(narzedzie.ogloszenia(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;
revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
