-- Migracja „uspr_24h” (22.12.2026): pracownik infolinii może poprawić zgłoszenie z listy „Usprawnienia zdalne”
-- przez 24 godziny od daty zgłoszenia (wcześniej: tylko zgłoszenia z Tablicy ze statusem „Przyjęte”).
-- Zmienia jedną regułę dostępu (zgl_prac); danych nie dotyka. Można uruchomić wiele razy.
drop policy if exists zgl_prac on public.zgloszenia;
create policy zgl_prac on public.zgloszenia for update to authenticated
  using (public.moja_rola() = 'infolinia' and status = 'Przyjęte' and kosz_kiedy is null
         and (not uspr or data > public.teraz_pl() - interval '24 hours'))
  with check (public.moja_rola() = 'infolinia' and kosz_kiedy is null);
