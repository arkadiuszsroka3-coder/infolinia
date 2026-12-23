-- MODERATOR I KOPIA DANYCH NARZĘDZIA (uruchom po schema.sql i narzedzie.sql; można uruchamiać wielokrotnie)
--   moderator: wszystko jak administrator (zgłoszenia, podbicia, listy, kopia danych narzędzia), ale w liście dostępu
--              nie widzi i nie zmienia wpisów administratora; dodaje, zmienia i usuwa tylko pracowników infolinii.
--   dokumenty: kopia danych narzędzia „Serwis i Przegląd” dla strony moderatora – bez kont narzędzia (loginy i hasła
--              administratora nigdy tu nie trafiają) i bez zgłoszeń infolinii (te są w tabelach aplikacji).
--              Czyta i zapisuje tylko administrator i moderator. Usunięcie = znacznik „usuniety” (narzędzie też wtedy usuwa).
--              Wymianę z narzędziem prowadzi centrala przez łącznik Supabase (funkcje narzedzie.dok_*).

-- ── poziomy kont ───────────────────────────────────────────────────────────────────────
alter table public.dostep drop constraint if exists dostep_rola_check;
alter table public.dostep add constraint dostep_rola_check check (rola in ('admin', 'moderator', 'infolinia'));

-- administrator albo moderator (prawa do danych); jest_admin() zostaje tylko dla administratora
create or replace function public.jest_kier() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select rola in ('admin', 'moderator') from public.dostep where email = public.moj_email()), false)
$$;

-- ── zgłoszenia i podbicia: moderator jak administrator ─────────────────────────────────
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

create or replace function public.podb_przed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.systemowy() then return new; end if;
  -- administrator / moderator: zostają podane czas i autor podbicia (dane z narzędzia)
  if public.jest_kier() and coalesce(new.kto, '') <> '' then
    new.tekst := btrim(new.tekst); new.autor := auth.uid();
    if new.kiedy is null then new.kiedy := public.teraz_pl(); end if;
    if coalesce(new.kto_imie, '') = '' and new.kto = public.moj_email() then new.kto_imie := public.moje_imie(); end if;
    if new.tekst = '' then raise exception 'Wpisz treść podbicia.' using errcode = '23514'; end if;
    return new;
  end if;
  new.kiedy := public.teraz_pl(); new.kto := public.moj_email(); new.kto_imie := public.moje_imie(); new.autor := auth.uid();
  new.tekst := btrim(new.tekst);
  if new.tekst = '' then raise exception 'Wpisz treść podbicia.' using errcode = '23514'; end if;
  if not public.jest_kier() and not exists (select 1 from public.zgloszenia z where z.id = new.zgl_id and z.lista = 'Tablica zgłoszeń') then
    raise exception 'Podbijać można tylko zgłoszenia z Tablicy.' using errcode = '42501';
  end if;
  return new;
end $$;

-- ── reguły dostępu: moderator jak administrator, poza wpisami administratora w liście dostępu ──
drop policy if exists dostep_czytaj on public.dostep;
create policy dostep_czytaj on public.dostep for select to authenticated
  using (public.jest_admin() or email = public.moj_email() or (public.moja_rola() = 'moderator' and rola <> 'admin'));
drop policy if exists dostep_mod_dodaj on public.dostep;
create policy dostep_mod_dodaj on public.dostep for insert to authenticated
  with check (public.moja_rola() = 'moderator' and rola = 'infolinia');
drop policy if exists dostep_mod_zmien on public.dostep;
create policy dostep_mod_zmien on public.dostep for update to authenticated
  using (public.moja_rola() = 'moderator' and rola = 'infolinia') with check (public.moja_rola() = 'moderator' and rola = 'infolinia');
drop policy if exists dostep_mod_usun on public.dostep;
create policy dostep_mod_usun on public.dostep for delete to authenticated
  using (public.moja_rola() = 'moderator' and rola = 'infolinia');

drop policy if exists listy_admin on public.listy;
create policy listy_admin on public.listy for update to authenticated using (public.jest_kier()) with check (public.jest_kier());
drop policy if exists ven_admin on public.ven_lista;
create policy ven_admin on public.ven_lista for all to authenticated using (public.jest_kier()) with check (public.jest_kier());
drop policy if exists stac_admin on public.stacjonarne;
create policy stac_admin on public.stacjonarne for all to authenticated using (public.jest_kier()) with check (public.jest_kier());
drop policy if exists zgl_czytaj on public.zgloszenia;
create policy zgl_czytaj on public.zgloszenia for select to authenticated using (public.ma_dostep() and (kosz_kiedy is null or public.jest_kier()));
drop policy if exists zgl_admin on public.zgloszenia;
create policy zgl_admin on public.zgloszenia for update to authenticated using (public.jest_kier()) with check (public.jest_kier());

-- ── hasła do wglądu (od 21.12.2026) ──────────────────────────────────────────────────────
-- Notatka administratora: hasło, które ustawił danej osobie w panelu Supabase, wpisane ręcznie w narzędziu
-- (Ustawienia → Konta, kolumna „Hasło”), żeby było wiadomo, jakie hasło ma pracownik. To NIE jest hasło do logowania –
-- wpis tutaj niczego w logowaniu nie zmienia. Widzi: administrator – wszystkie; moderator – wszystkie poza
-- administratorami; pracownik infolinii – żadnego. Wpisuje i zmienia tylko administrator, w narzędziu (narzedzie.konta).
-- Tabela bez dostępu wprost (RLS bez reguł, bez uprawnień) – tylko przez funkcje.
create table if not exists public.konta_hasla (
  email     text primary key,
  haslo     text not null check (char_length(haslo) between 1 and 200),
  zmieniono timestamptz not null default now()
);
alter table public.konta_hasla enable row level security;
revoke all on public.konta_hasla from public, anon, authenticated;

-- usunięcie osoby z listy dostępu usuwa też notatkę z jej hasłem (każdą drogą: narzędzie, moderator, aplikacja)
create or replace function public.konta_hasla_sprzataj() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.konta_hasla where email = old.email;
  return old;
end $$;
revoke all on function public.konta_hasla_sprzataj() from public, anon, authenticated;
drop trigger if exists dostep_hasla_sprzataj on public.dostep;
create trigger dostep_hasla_sprzataj after delete on public.dostep for each row execute function public.konta_hasla_sprzataj();

-- konta aplikacji z datą ostatniego logowania (to, co wolno zobaczyć zalogowanemu: administrator – wszystko,
-- moderator – bez administratorów, pozostali – tylko siebie); haslo = hasło do wglądu: administrator i moderator
-- (moderator bez administratorów), pracownik infolinii dostaje null
drop function if exists public.konta_lista();
create function public.konta_lista() returns table (email text, rola text, imie text, dodano timestamptz, konto boolean, zalogowano timestamptz, haslo text)
language sql stable security definer set search_path = public as $$
  select d.email, d.rola, d.imie, d.dodano, u.id is not null, u.last_sign_in_at,
         case when public.jest_admin() or (public.moja_rola() = 'moderator' and d.rola <> 'admin') then coalesce(h.haslo, '') end
  from public.dostep d left join auth.users u on lower(u.email) = d.email left join public.konta_hasla h on h.email = d.email
  where public.jest_admin() or d.email = public.moj_email() or (public.moja_rola() = 'moderator' and d.rola <> 'admin')
  order by case d.rola when 'admin' then 0 when 'moderator' then 1 else 2 end, d.imie, d.email
$$;
revoke all on function public.konta_lista() from public, anon;
grant execute on function public.konta_lista() to authenticated;

-- ── kopia danych narzędzia ─────────────────────────────────────────────────────────────
create table if not exists public.dokumenty (
  kolekcja  text not null check (kolekcja ~ '^[a-z][a-z0-9_]{0,39}$' and kolekcja not in ('konta', 'infolinia')),
  id        text not null check (id <> '' and length(id) <= 200 and position('/' in id) = 0),
  dane      jsonb not null default '{}'::jsonb check (jsonb_typeof(dane) = 'object'),
  skrot     text not null default '',          -- skrót danych (liczy strona, która zapisuje)
  skrot_n   text,                              -- skrót wersji, którą ma narzędzie (ustawia tylko wymiana z narzędziem)
  usuniety  timestamptz,
  kto       text not null default '',
  zmieniono timestamptz not null default now(),
  primary key (kolekcja, id),
  constraint dokumenty_bez_stanu_wymiany check (not (kolekcja = 'ustawienia' and id in ('centrala', 'supabase')))
);
create index if not exists dokumenty_zmieniono on public.dokumenty (zmieniono, kolekcja, id);
-- skróty pól wersji, którą ma narzędzie (podstawa scalania po polach, gdy dokument zmieniono w obu miejscach; ustawia tylko wymiana)
alter table public.dokumenty add column if not exists pola_n jsonb;

create or replace function public.dok_przed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.systemowy() then
    if tg_op = 'INSERT' or new.dane is distinct from old.dane or new.usuniety is distinct from old.usuniety or new.skrot is distinct from old.skrot then
      new.zmieniono := now();
    end if;
    return new;
  end if;
  if not public.jest_kier() then raise exception 'Brak dostępu do danych narzędzia.' using errcode = '42501'; end if;
  new.kto := public.moje_imie(); new.zmieniono := now();
  new.skrot_n := case when tg_op = 'INSERT' then null else old.skrot_n end;
  if tg_op = 'UPDATE' and (new.kolekcja <> old.kolekcja or new.id <> old.id) then
    raise exception 'Nie można zmienić miejsca dokumentu.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists dok_przed on public.dokumenty;
create trigger dok_przed before insert or update on public.dokumenty for each row execute function public.dok_przed();

alter table public.dokumenty enable row level security;
revoke all on public.dokumenty from anon;
grant select, insert, update on public.dokumenty to authenticated;
revoke delete, truncate, references, trigger on public.dokumenty from authenticated;
drop policy if exists dok_czytaj on public.dokumenty;
create policy dok_czytaj on public.dokumenty for select to authenticated using (public.jest_kier());
-- pracownik infolinii: tylko podgląd zgłoszeń z poczty (kolekcja zgl_mail) i daty „Start systemu” (ustawienia/start) – zakładka „Zgłoszenia” w aplikacji
drop policy if exists dok_czytaj_prac on public.dokumenty;
create policy dok_czytaj_prac on public.dokumenty for select to authenticated
  using (public.moja_rola() = 'infolinia' and (kolekcja = 'zgl_mail' or (kolekcja = 'ustawienia' and id = 'start')));
drop policy if exists dok_dodaj on public.dokumenty;
create policy dok_dodaj on public.dokumenty for insert to authenticated with check (public.jest_kier());
drop policy if exists dok_zmien on public.dokumenty;
create policy dok_zmien on public.dokumenty for update to authenticated using (public.jest_kier()) with check (public.jest_kier());
do $$ begin
  alter publication supabase_realtime add table public.dokumenty;
exception when others then null; end $$;

-- ── wymiana kopii z narzędziem (wywołuje tylko narzędzie przez łącznik; dane jako base64 z JSON) ──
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

-- konta aplikacji z narzędzia (administrator): lista oraz dodanie / zmiana / usunięcie wpisu dostępu;
-- pole haslo (dodaj, zmien) = hasło do wglądu: brak pola – bez zmiany, puste – usuwa notatkę
create or replace function narzedzie.konta(a jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare op text := coalesce(a->>'op', 'lista'); em text := lower(btrim(coalesce(a->>'email', ''))); ro text := coalesce(a->>'rola', '');
        im text := btrim(coalesce(a->>'imie', '')); r public.dostep; msg text := '';
        ha text := case when a ? 'haslo' then btrim(coalesce(a->>'haslo', '')) end;
begin
  if op in ('dodaj', 'zmien', 'usun') then
    if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Nieprawidłowy adres e-mail.'; end if;
    if char_length(ha) > 200 then raise exception 'Hasło do wglądu może mieć najwyżej 200 znaków.'; end if;
    select * into r from public.dostep where email = em;
    if op = 'dodaj' then
      if found then raise exception 'Ten e-mail już jest na liście.'; end if;
      if ro not in ('admin', 'moderator', 'infolinia') then raise exception 'Wybierz poziom konta.'; end if;
      insert into public.dostep (email, rola, imie) values (em, ro, im);
    elsif not found then raise exception 'Nie ma takiego konta.';
    elsif op = 'zmien' then
      if ro not in ('admin', 'moderator', 'infolinia') then raise exception 'Wybierz poziom konta.'; end if;
      if r.rola = 'admin' and ro <> 'admin' and (select count(*) from public.dostep where rola = 'admin') <= 1 then
        raise exception 'To jedyny administrator – nie można zmienić mu poziomu.';
      end if;
      update public.dostep set rola = ro, imie = im where email = em;
    else
      if r.rola = 'admin' and (select count(*) from public.dostep where rola = 'admin') <= 1 then
        raise exception 'To jedyny administrator – nie można go usunąć.';
      end if;
      delete from public.dostep where email = em;
    end if;
    if op in ('dodaj', 'zmien') and ha is not null then
      if ha = '' then delete from public.konta_hasla where email = em;
      else
        insert into public.konta_hasla (email, haslo) values (em, ha)
        on conflict (email) do update set haslo = excluded.haslo, zmieniono = now() where konta_hasla.haslo is distinct from excluded.haslo;
      end if;
    end if;
  end if;
  return jsonb_build_object('konta', coalesce((select jsonb_agg(jsonb_build_object('email', d.email, 'rola', d.rola, 'imie', d.imie, 'dodano', d.dodano,
           'konto', u.id is not null, 'zalogowano', u.last_sign_in_at, 'haslo', coalesce(h.haslo, ''))
           order by case d.rola when 'admin' then 0 when 'moderator' then 1 else 2 end, d.imie, d.email)
         from public.dostep d left join auth.users u on lower(u.email) = d.email left join public.konta_hasla h on h.email = d.email), '[]'::jsonb));
end $$;

create or replace function narzedzie.dok_pobierz64(t text) returns text
language sql stable set search_path = public as $$
  select narzedzie.b64(narzedzie.dok_pobierz(nullif(a->>'od', '')::timestamptz, coalesce(a->>'od_k', ''), coalesce(a->>'od_id', ''),
                                             least(greatest(coalesce((a->>'lim')::int, 500), 1), 2000),
                                             least(greatest(coalesce((a->>'maxb')::int, 150000), 1000), 400000)))
  from (select convert_from(decode(t, 'base64'), 'UTF8')::jsonb a) x
$$;
create or replace function narzedzie.dok_zapisz64(t text) returns text
language sql set search_path = public as $$ select narzedzie.b64(narzedzie.dok_zapisz(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;
create or replace function narzedzie.konta64(t text) returns text
language sql set search_path = public as $$ select narzedzie.b64(narzedzie.konta(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;

revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
