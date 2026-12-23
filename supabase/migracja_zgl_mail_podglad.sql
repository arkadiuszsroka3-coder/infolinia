-- Migracja „zgl_mail_podglad” (23.12.2026): pracownik infolinii może czytać (tylko czytać) zgłoszenia z poczty –
-- dokumenty kolekcji zgl_mail – oraz datę „Start systemu” (ustawienia/start), od której zależy indeks Historyczny / Statystyczny.
-- Do zakładki „Zgłoszenia” w aplikacji pracowników. Niczego nie zmienia w danych; zapisu pracownik dalej nie ma. Można uruchomić wiele razy.
drop policy if exists dok_czytaj_prac on public.dokumenty;
create policy dok_czytaj_prac on public.dokumenty for select to authenticated
  using (public.moja_rola() = 'infolinia' and (kolekcja = 'zgl_mail' or (kolekcja = 'ustawienia' and id = 'start')));
