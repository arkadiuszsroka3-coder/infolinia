# Infolinia

Aplikacja dla pracowników infolinii automatów VEN i administratora: Tablica zgłoszeń (Przyjęte / W realizacji / Zakończone), Tabela zgłoszeń (VEN i Inne, listy, Kosz), podbicia, formularz zgłoszenia, ustawienia dostępu i list.

- Strona: GitHub Pages (pliki w katalogu głównym).
- Dane i logowanie: Supabase. Uprawnień pilnuje baza (reguły RLS i wyzwalacze w `supabase/schema.sql`), nie strona.
- Klucz w `config.js` to publiczny klucz „anon” – może być w kodzie strony.

## Poziomy dostępu
- **Pracownik infolinii** – czyta zgłoszenia (bez Kosza), dodaje nowe, poprawia zgłoszenia „Przyjęte” z Tablicy (tylko pola formularza), podbija zgłoszenia z Tablicy. Nie zmienia statusów, nie archiwizuje, nie usuwa.
- **Administrator** – wszystko: statusy, archiwum, Kosz, lista dostępu, listy wyboru.
- Konto bez wpisu w tabeli `dostep` nie widzi niczego.

## Uruchomienie bazy
1. Supabase → SQL Editor → `supabase/schema.sql` → Run.
2. `supabase/dostep_start.sql` → Run.
3. Authentication → URL Configuration → Site URL i Redirect URLs = adres strony na GitHub Pages.
