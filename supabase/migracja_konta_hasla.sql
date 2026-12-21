-- Migracja konta_hasla (21.12.2026): kolumna „Hasło” w Ustawienia → Konta – hasło do wglądu wpisywane ręcznie przez administratora.
-- Treść wzięta z moderator.sql.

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

notify pgrst, 'reload schema';
