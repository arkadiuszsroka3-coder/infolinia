-- Migracja „zgl_mail_podglad” (23.12.2026) – WYCOFANA 27.12.2026.
-- Dawała pracownikowi infolinii podgląd zgłoszeń z poczty (reguła dok_czytaj_prac na tabeli dokumenty).
-- Podgląd został zabrany: zgłoszenia z poczty widzą tylko administrator i moderator (patrz migracja_porzadek_2712.sql).
-- Plik zostaje dla porządku; uruchomiony – tylko usuwa tę regułę, jeśli jeszcze jest. Niczego nie zmienia w danych.
drop policy if exists dok_czytaj_prac on public.dokumenty;
