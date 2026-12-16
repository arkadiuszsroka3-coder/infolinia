-- Dziennik przebiegów zadania „Grafik infolinii → info800” (do analizy).
-- Źródło: dokument narzędzia ustawienia/info800, pole dziennik (kopia w public.dokumenty, wymiana przez Surface).
-- poprawny = przebieg zrobił, co miał: wynik ok i wszystkie kontrole ok (albo „brak zadania” – nie było czego robić).
create or replace view narzedzie.info800_przebiegi as
select
  (e->>'start')::timestamptz                                   as start,
  (e->>'koniec')::timestamptz                                  as koniec,
  extract(epoch from (e->>'koniec')::timestamptz - (e->>'start')::timestamptz)::int as trwalo_s,
  e->>'sposob'                                                 as sposob,
  e->>'tydzien'                                                as tydzien,
  e->>'tryb'                                                   as tryb,
  (e->>'komputer')::boolean                                    as komputer,
  (e->>'narzedzia')::int                                       as narzedzia,
  (e->>'proby')::int                                           as proby,
  e->>'logowanie'                                              as logowanie,
  (e->>'przed')::int                                           as przed,
  (e->>'usunieto')::int                                        as usunieto,
  (e->>'dodano')::int                                          as dodano,
  (e->>'po')::int                                              as po,
  e->'kontrole'                                                as kontrole,
  e->>'wynik'                                                  as wynik,
  case
    when e->>'wynik' = 'brak zadania' then true
    when e->>'wynik' = 'ok' then coalesce(e->'kontrole'->>'liczba' = 'ok' and e->'kontrole'->>'zgodnosc' = 'ok'
                                          and e->'kontrole'->>'ciaglosc' = 'ok' and e->'kontrole'->>'drugi' = 'ok', false)
    else false
  end                                                          as poprawny
from public.dokumenty d, jsonb_array_elements(coalesce(d.dane->'dziennik', '[]'::jsonb)) e
where d.kolekcja = 'ustawienia' and d.id = 'info800' and d.usuniety is null;
revoke all on narzedzie.info800_przebiegi from public, anon, authenticated;

-- Wpisy do info800 dla tygodnia t – to samo, co liczy narzędzie (GRAF.odcinki): kolejne bloki tej samej osoby
-- łączą się w jeden wpis; od = start bloku + 1 s, do = koniec ostatniego bloku; blok bez dyspozycji →
-- pusty_pierwszy / pusty_drugi, pracownik → jego nazwa w info800 / drugi. Używa tego czat „aktualizuj info800”.
create or replace function narzedzie.info800_wpisy(t date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare g public.grafik_tydzien; u public.grafik_ust; w jsonb;
begin
  select * into g from public.grafik_tydzien where tydzien = t;
  select * into u from public.grafik_ust where id = 1;
  if g.tydzien is null then
    return jsonb_build_object('tydzien', t, 'obsada', false, 'wpisy', '[]'::jsonb, 'brak_nazw', '[]'::jsonb);
  end if;
  with p as (select (x.i - 1)::int b, x.e from jsonb_array_elements_text(g.plan) with ordinality x(e, i)),
       q as (select b, e, case when b = 0 or e is distinct from lag(e) over (order by b) then 1 else 0 end nowy from p),
       r as (select b, e, sum(nowy) over (order by b) grp from q),
       s as (select grp, min(b) b0, max(b) b1, min(e) e from r group by grp)
  select coalesce(jsonb_agg(jsonb_build_object(
           'od', to_char(public.grafik_start(t, s.b0) + interval '1 second', 'YYYY-MM-DD HH24:MI:SS'),
           'do', to_char(public.grafik_start(t, s.b1 + 1), 'YYYY-MM-DD HH24:MI:SS'),
           'pierwszy', case when s.e = '' then u.pusty_pierwszy else coalesce(o.info800, '') end,
           'drugi', case when s.e = '' then u.pusty_drugi else u.drugi end,
           'bez_nazwy', case when s.e <> '' and coalesce(o.info800, '') = '' then s.e end
         ) order by s.b0), '[]'::jsonb)
    into w
  from s left join public.grafik_osoby o on o.email = s.e;
  return jsonb_build_object(
    'tydzien', t, 'obsada', true, 'plan_zmieniono', to_jsonb(g.zmieniono), 'usluga', u.usluga,
    'wpisy', (select coalesce(jsonb_agg(x - 'bez_nazwy'), '[]'::jsonb) from jsonb_array_elements(w) x),
    'brak_nazw', (select coalesce(jsonb_agg(distinct x->>'bez_nazwy'), '[]'::jsonb) from jsonb_array_elements(w) x where x->>'bez_nazwy' is not null));
end $$;
revoke all on function narzedzie.info800_wpisy(date) from public, anon, authenticated;
