-- INFOLINIA – baza aplikacji dla pracowników infolinii i administratora
-- Uruchom raz w Supabase: SQL Editor → wklej całość → Run.
-- Uprawnienia pilnuje baza (reguły RLS i wyzwalacze), nie strona:
--   pracownik infolinii: czyta zgłoszenia (bez Kosza), dodaje nowe, poprawia zgłoszenia „Przyjęte” z Tablicy
--                        (tylko pola z formularza), podbija zgłoszenia z Tablicy; nic nie usuwa, nie zmienia statusów;
--   administrator: wszystko; lista dostępu, listy wyboru, lista VEN i automatów stacjonarnych.
--   moderator (moderator.sql): jak administrator, ale bez wpisów administratora w liście dostępu.
-- Kolejność: schema.sql → narzedzie.sql → moderator.sql (moderator.sql podmienia część funkcji i reguł z tego pliku).

-- ── kto ma dostęp (e-mail konta → poziom) ──────────────────────────────────────────────
create table if not exists public.dostep (
  email  text primary key check (email = lower(email) and position('@' in email) > 1),
  rola   text not null check (rola in ('admin', 'infolinia')),
  imie   text not null default '',
  dodano timestamptz not null default now()
);

create or replace function public.moj_email() returns text
language sql stable set search_path = public as $$
  select lower(coalesce(auth.jwt() ->> 'email', ''))
$$;
create or replace function public.moja_rola() returns text
language sql stable security definer set search_path = public as $$
  select rola from public.dostep where email = public.moj_email()
$$;
create or replace function public.jest_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select rola = 'admin' from public.dostep where email = public.moj_email()), false)
$$;
create or replace function public.ma_dostep() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.dostep where email = public.moj_email())
$$;
create or replace function public.moje_imie() returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select nullif(imie, '') from public.dostep where email = public.moj_email()), public.moj_email())
$$;
-- zapis „systemowy” (SQL Editor, zadanie archiwizacji) – nie przez stronę
create or replace function public.systemowy() returns boolean
language sql stable set search_path = public as $$
  select coalesce(auth.role(), '') not in ('authenticated', 'anon')
$$;
create or replace function public.teraz_pl() returns timestamp
language sql stable set search_path = '' as $$ select date_trunc('second', now() at time zone 'Europe/Warsaw') $$;

-- ── listy wyboru do formularza ─────────────────────────────────────────────────────────
create table if not exists public.listy (
  id          int primary key default 1 check (id = 1),
  przedmioty  text[] not null default array['Kawomat','Snack','Szafka górna','Szafka techniczna','Terminal','Inna'],
  stacje      text[] not null default '{}',
  zglaszajacy text[] not null default array['Wars','Kierownik pociągu','Klient - Stacjonarny'],
  zmieniono   timestamptz not null default now()
);
insert into public.listy (id) values (1) on conflict (id) do nothing;

-- ── automaty (kopia z narzędzia: numer VEN albo kod automatu stacjonarnego i dane do karty automatu) ────
--    infolinia = true: projekt automatu jest obsługiwany przez infolinię – automat można wybrać w nowym zgłoszeniu
create table if not exists public.ven_lista (
  ven     text primary key,
  projekt text not null default '',
  wagon   text not null default '',
  klient  text not null default '',
  miejsce text not null default '',
  odbior  date
);
alter table public.ven_lista add column if not exists typ         text    not null default '';
alter table public.ven_lista add column if not exists stacjonarny boolean not null default false;
alter table public.ven_lista add column if not exists infolinia   boolean not null default true;
-- opis projektu (prostymi słowami, z Dane → Grupy → Projekty) i „uklad” projektu (zestaw | pojedynczy | '' – brak projektu): do zakładki „Nasze automaty”
alter table public.ven_lista add column if not exists opis_projektu text not null default '';
alter table public.ven_lista add column if not exists uklad         text not null default '';
-- automaty stacjonarne (S…, K…) – do zgłoszeń z listy „Inne”
create table if not exists public.stacjonarne (
  kod     text primary key,
  miejsce text not null default '',
  klient  text not null default '',
  odbior  date
);

-- ── zgłoszenia ─────────────────────────────────────────────────────────────────────────
create table if not exists public.zgloszenia (
  id           text primary key default ('n' || substr(md5(random()::text || clock_timestamp()::text), 1, 8)),
  data         timestamp not null default public.teraz_pl(),
  przyjal      text not null default '',
  przyjal_imie text not null default '',
  status       text not null default 'Przyjęte' check (status in ('Przyjęte','W realizacji','Zakończone','Archiwum','Niepotwierdzone')),
  data_real    timestamp,
  data_zak     timestamp,
  data_serw    date,
  ven          text not null default '',
  stacja       text not null default '',
  przedmiot    text not null default '',
  opis         text not null default '',
  blad_aut     text not null default '',
  blad_term    text not null default '',
  zglaszajacy  text not null default '',
  wyl          boolean not null default false,
  uspr         boolean not null default false,
  obserwacja   boolean not null default false,
  kosz_kiedy   timestamp,
  kosz_kto     text,
  lista        text generated always as (case when kosz_kiedy is not null then 'Kosz' when status = 'Archiwum' then 'Archiwum'
                 when status = 'Niepotwierdzone' then 'Niepotwierdzone' when uspr then 'Usprawnienia zdalne' else 'Tablica zgłoszeń' end) stored,
  dodal        uuid,
  utworzono    timestamptz not null default now(),
  zmieniono    timestamptz not null default now()
);
create index if not exists zgloszenia_zmieniono on public.zgloszenia (zmieniono);

create or replace function public.zgl_przed() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  adm boolean := public.jest_admin();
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
drop trigger if exists zgl_przed on public.zgloszenia;
create trigger zgl_przed before insert or update on public.zgloszenia for each row execute function public.zgl_przed();

-- ── podbicia (kolejny telefon w tej samej sprawie; informacja wewnętrzna) ───────────────
create table if not exists public.podbicia (
  id       bigint generated by default as identity primary key,
  zgl_id   text not null references public.zgloszenia (id) on delete cascade,
  kiedy    timestamp not null default public.teraz_pl(),
  tekst    text not null,
  kto      text not null default '',
  kto_imie text not null default '',
  autor    uuid
);
create index if not exists podbicia_zgl on public.podbicia (zgl_id);

create or replace function public.podb_przed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.systemowy() then return new; end if;
  -- wczytanie danych z narzędzia przez administratora: zostają czas i autor podbicia
  if public.jest_admin() and coalesce(new.kto, '') <> '' then new.tekst := btrim(new.tekst); return new; end if;
  new.kiedy := public.teraz_pl(); new.kto := public.moj_email(); new.kto_imie := public.moje_imie(); new.autor := auth.uid();
  new.tekst := btrim(new.tekst);
  if new.tekst = '' then raise exception 'Wpisz treść podbicia.' using errcode = '23514'; end if;
  if not public.jest_admin() and not exists (select 1 from public.zgloszenia z where z.id = new.zgl_id and z.lista = 'Tablica zgłoszeń') then
    raise exception 'Podbijać można tylko zgłoszenia z Tablicy.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists podb_przed on public.podbicia;
create trigger podb_przed before insert on public.podbicia for each row execute function public.podb_przed();

-- ── reguły dostępu (RLS) ───────────────────────────────────────────────────────────────
-- dostęp przez API: tylko zalogowani (anon – nic); co wolno, rozstrzygają reguły RLS niżej
-- (nowe projekty Supabase nie nadają tych uprawnień same, gdy wyłączone „Grant API access to new tables automatically”)
grant usage on schema public to anon, authenticated;
revoke all on all tables in schema public from anon;
grant select, insert, update, delete on all tables in schema public to authenticated;
revoke truncate, references, trigger on all tables in schema public from authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
-- funkcje z prawami właściciela: niezalogowany (anon) nie może ich wywołać; funkcje wyzwalaczy wywołuje sama baza
revoke execute on function public.moja_rola(), public.jest_admin(), public.ma_dostep(), public.moje_imie() from public, anon;
revoke execute on function public.zgl_przed(), public.podb_przed() from public, anon, authenticated;

alter table public.dostep      enable row level security;
alter table public.listy       enable row level security;
alter table public.ven_lista   enable row level security;
alter table public.stacjonarne enable row level security;
alter table public.zgloszenia  enable row level security;
alter table public.podbicia    enable row level security;

drop policy if exists dostep_czytaj on public.dostep;
create policy dostep_czytaj on public.dostep for select to authenticated using (public.jest_admin() or email = public.moj_email());
drop policy if exists dostep_admin on public.dostep;
create policy dostep_admin on public.dostep for all to authenticated using (public.jest_admin()) with check (public.jest_admin());

drop policy if exists listy_czytaj on public.listy;
create policy listy_czytaj on public.listy for select to authenticated using (public.ma_dostep());
drop policy if exists listy_admin on public.listy;
create policy listy_admin on public.listy for update to authenticated using (public.jest_admin()) with check (public.jest_admin());

drop policy if exists ven_czytaj on public.ven_lista;
create policy ven_czytaj on public.ven_lista for select to authenticated using (public.ma_dostep());
drop policy if exists ven_admin on public.ven_lista;
create policy ven_admin on public.ven_lista for all to authenticated using (public.jest_admin()) with check (public.jest_admin());

drop policy if exists stac_czytaj on public.stacjonarne;
create policy stac_czytaj on public.stacjonarne for select to authenticated using (public.ma_dostep());
drop policy if exists stac_admin on public.stacjonarne;
create policy stac_admin on public.stacjonarne for all to authenticated using (public.jest_admin()) with check (public.jest_admin());

drop policy if exists zgl_czytaj on public.zgloszenia;
create policy zgl_czytaj on public.zgloszenia for select to authenticated using (public.ma_dostep() and (kosz_kiedy is null or public.jest_admin()));
drop policy if exists zgl_dodaj on public.zgloszenia;
create policy zgl_dodaj on public.zgloszenia for insert to authenticated with check (public.ma_dostep());
drop policy if exists zgl_admin on public.zgloszenia;
create policy zgl_admin on public.zgloszenia for update to authenticated using (public.jest_admin()) with check (public.jest_admin());
-- pracownik infolinii poprawia: zgłoszenie z Tablicy ze statusem „Przyjęte” (bez limitu czasu) oraz zgłoszenie z listy
-- „Usprawnienia zdalne” przez 24 godziny od daty zgłoszenia (np. gdy „Usprawiono maszynę?” zaznaczyło się przez pomyłkę)
drop policy if exists zgl_prac on public.zgloszenia;
create policy zgl_prac on public.zgloszenia for update to authenticated
  using (public.moja_rola() = 'infolinia' and status = 'Przyjęte' and kosz_kiedy is null
         and (not uspr or data > public.teraz_pl() - interval '24 hours'))
  with check (public.moja_rola() = 'infolinia' and kosz_kiedy is null);

drop policy if exists podb_czytaj on public.podbicia;
create policy podb_czytaj on public.podbicia for select to authenticated using (public.ma_dostep());
drop policy if exists podb_dodaj on public.podbicia;
create policy podb_dodaj on public.podbicia for insert to authenticated with check (public.ma_dostep());

-- bez logowania – nic
revoke all on public.dostep, public.listy, public.ven_lista, public.stacjonarne, public.zgloszenia, public.podbicia from anon;
-- nikt przez stronę nie usuwa zgłoszeń ani podbić (Kosz to zmiana, nie usunięcie)
revoke delete on public.zgloszenia, public.podbicia from authenticated;

-- ── zmiany na żywo w aplikacji ─────────────────────────────────────────────────────────
do $$ begin
  alter publication supabase_realtime add table public.zgloszenia;
exception when others then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.podbicia;
exception when others then null; end $$;

-- ── Do Archiwum i Niepotwierdzonych tylko samo (jak w AppSheet, od 4:00 rano): Zakończone → Archiwum w 4. dniu
--    po zakończeniu, Przyjęte bez usprawnienia → Niepotwierdzone w 11. dniu od zgłoszenia; zadanie co godzinę ─────────
create or replace function public.infolinia_przedawnij() returns integer
language plpgsql security definer set search_path = public as $f$
declare n integer;
begin
  update public.zgloszenia set status = case status when 'Zakończone' then 'Archiwum' else 'Niepotwierdzone' end
   where not uspr and kosz_kiedy is null and (
     (status = 'Zakończone' and data_zak is not null and public.teraz_pl() >= date_trunc('day', data_zak) + interval '4 days 4 hours')
     or (status = 'Przyjęte' and public.teraz_pl() >= date_trunc('day', data) + interval '11 days 4 hours'));
  get diagnostics n = row_count;
  return n;
end $f$;
revoke all on function public.infolinia_przedawnij() from public, anon, authenticated;
do $$ begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'infolinia-archiwum';
  perform cron.schedule('infolinia-archiwum', '7 * * * *', $j$select public.infolinia_przedawnij()$j$);
exception when others then raise notice 'Bez pg_cron – archiwizuje aplikacja administratora: %', sqlerrm; end $$;
