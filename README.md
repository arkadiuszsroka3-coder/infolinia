# Infolinia

Dwie strony na GitHub Pages i pliki bazy Supabase dla infolinii automatów VEN.

## Co tu jest

| Katalog | Co | Dla kogo |
|---|---|---|
| katalog główny (`index.html`, `app.js`, `grafik_ui.js`, `ogloszenia_ui.js` …) | **aplikacja infolinii** – Tablica zgłoszeń (Przyjęte / W realizacji / Zakończone), Tabela zgłoszeń, podbicia, formularz zgłoszenia, grafik, ogłoszenia; dla administratora także podgląd zgłoszeń z poczty | pracownicy infolinii (telefon) i administrator |
| `narzedzie/` (`index.html`, `zewn.js`) | **strona moderatora** – narzędzie „Serwis i Przegląd” w wersji na zwykły adres; plik `index.html` jest budowany ze strony narzędzia i nie jest edytowany ręcznie | moderator |
| `supabase/` | pliki SQL bazy: tabele, reguły dostępu, wyzwalacze, wymiana danych z narzędziem | administrator bazy |

- Strona moderatora ma w Ustawieniach kartę „Wymiana z narzędziem VEN”: przycisk zapisuje tylko prośbę, samą wymianę robi narzędzie na centrali (ta strona z bazą narzędzia VEN się nie łączy).
- Dane i logowanie: Supabase. Uprawnień pilnuje baza (reguły RLS i wyzwalacze), nie strona.
- Klucz w `config.js` to publiczny klucz „anon” – może być w kodzie strony.
- W repozytorium nie ma adresów e-mail osób, haseł ani tajnych kluczy.

## Poziomy dostępu

- **Pracownik infolinii** – czyta zgłoszenia (bez Kosza), dodaje nowe, poprawia zgłoszenia „Przyjęte” z Tablicy (tylko pola formularza), podbija zgłoszenia z Tablicy, korzysta z grafiku i ogłoszeń. Telefon z listy „Usprawnienia zdalne” może poprawiać przez 24 godziny. Nie zmienia statusów, nie archiwizuje, nie usuwa. Zgłoszeń z poczty (zakładka „Zgłoszenia”) nie widzi – ani w aplikacji, ani w bazie.
- **Moderator** – wszystko jak administrator, poza kontami: nie widzi i nie zmienia wpisu administratora; dodaje, zmienia i usuwa tylko pracowników infolinii.
- **Administrator** – wszystko: statusy, archiwum, Kosz, lista dostępu, listy wyboru. Tylko on dodaje i usuwa moderatora.
- Konto bez wpisu w tabeli `dostep` nie widzi niczego. Konta w Supabase zakłada administrator.

## Pliki bazy (`supabase/`)

Kolejność przy stawianiu bazy od zera:

1. `schema.sql` – tabele aplikacji, role, reguły RLS, wyzwalacze.
2. `narzedzie.sql` – schemat `narzedzie` (wymiana danych z narzędziem; dostęp tylko przez łącznik, nie z aplikacji).
3. `moderator.sql` – rola moderatora i tabela `dokumenty` (kopia danych narzędzia dla strony moderatora).
4. `grafik.sql` – grafik infolinii.
5. `wymiana.sql` – wymiana na bieżąco z narzędziem (prowadzi ją jedno urządzenie – centrala).
6. `ogloszenia.sql` – ogłoszenia.
7. `info800_dziennik.sql` – dziennik wpisów grafiku do info800.
8. Pliki `migracja_*.sql` – pojedyncze zmiany wprowadzane później do działającej bazy; to, co tworzą, jest też w plikach z punktów 1–7, więc przy stawianiu bazy od zera nie są potrzebne. Ostatnia: `migracja_porzadek_2712.sql` (27.12.2026 – usunięte nieużywane funkcje, stała ścieżka wyszukiwania w funkcjach, funkcje z prawami właściciela niedostępne bez logowania, monitor wymiany trzymany 30 dni, pracownik infolinii bez podglądu zgłoszeń z poczty). `migracja_zgl_mail_podglad.sql` jest wycofana – uruchomiona tylko usuwa dawną regułę podglądu.

Uruchamianie: Supabase → SQL Editor → Run. `moderator.sql`, `grafik.sql` i `wymiana.sql` można uruchamiać wielokrotnie. Po postawieniu bazy: Authentication → URL Configuration → Site URL i Redirect URLs = adres strony na GitHub Pages.
