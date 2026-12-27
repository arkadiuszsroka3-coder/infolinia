-- Migracja „porzadek_2712” (27.12.2026) – porządek po przeglądzie projektu. Można uruchomić wiele razy.
-- To samo jest w plikach głównych (schema.sql, narzedzie.sql, moderator.sql, grafik.sql, wymiana.sql).

-- 1. Pracownik infolinii nie ma podglądu zgłoszeń z poczty (kopii danych narzędzia nie czyta wcale).
drop policy if exists dok_czytaj_prac on public.dokumenty;

-- 2. Funkcje po dawnej wymianie, których nic nie wywołuje.
drop function if exists narzedzie.dok_pobierz64(text);
drop function if exists narzedzie.dok_zapisz64(text);
drop function if exists narzedzie.pobierz64(text);
drop function if exists narzedzie.zapisz64(text);
drop function if exists narzedzie.pobierz(timestamptz, text, bigint, int);

-- 3. Stała ścieżka wyszukiwania w funkcjach, które jej nie miały (używają tylko funkcji wbudowanych).
alter function public.teraz_pl() set search_path = '';
alter function public.grafik_blokada(date) set search_path = '';
alter function public.grafik_przypomnienie(date) set search_path = '';
alter function public.grafik_start(date, int) set search_path = '';
alter function public.grafik_tydzien_dla(timestamp) set search_path = '';
alter function narzedzie.b64(jsonb) set search_path = '';
alter function narzedzie.pola(public.zgloszenia) set search_path = '';
alter function narzedzie.json(public.zgloszenia) set search_path = '';

-- 4. Funkcje z prawami właściciela: niezalogowany (anon) nie może ich wywołać. Funkcje wyzwalaczy wywołuje sama baza.
revoke execute on function public.moja_rola(), public.jest_admin(), public.jest_kier(), public.ma_dostep(), public.moje_imie() from public, anon;
grant execute on function public.moja_rola(), public.jest_admin(), public.jest_kier(), public.ma_dostep(), public.moje_imie() to authenticated;
revoke execute on function public.dok_przed(), public.zgl_przed(), public.podb_przed() from public, anon, authenticated;

-- 5. Monitor wymiany: wiersze starsze niż 30 dni usuwane raz na dobę. Samo zadanie monitora (wymiana-monitor) zostaje bez zmian.
do $$ begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'wymiana-monitor-sprzataj';
  perform cron.schedule('wymiana-monitor-sprzataj', '17 3 * * *', $j$delete from public.wymiana_monitor where kiedy < now() - interval '30 days'$j$);
exception when others then raise notice 'Bez pg_cron – monitor nie jest sprzątany: %', sqlerrm; end $$;
