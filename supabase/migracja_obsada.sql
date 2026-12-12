-- MIGRACJA „obsada po równo w tygodniu” (12.12.2026): nowa funkcja grafik_policz (tekst 1:1 z grafik.sql)

-- obsada tygodnia t z dyspozycji: każdy blok z dyspozycją dostaje jedną z osób, które ją złożyły.
-- Najważniejsze: godziny w TYM tygodniu jak najbardziej po równo (w granicach dyspozycji – nikt nie dostaje bloku, którego nie zgłosił).
-- Gdy po równo się nie da (np. 14 bloków na 3 osoby = 5, 5, 4), więcej dostaje ten, kto ma mniej godzin z 4 poprzednich tygodni.
-- Metoda: układ wstępny, potem przesunięcia łańcuchem (A oddaje blok X, X oddaje blok Y, … aż do P), dopóki poprawiają wynik.
create or replace function public.grafik_policz(t date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  baza jsonb := public.grafik_baza(t);
  k jsonb := '{}'::jsonb;                         -- blok → lista chętnych
  plan text[] := array_fill(''::text, array[14]);
  ppl text[] := '{}';                             -- osoby z dyspozycją w tym tygodniu
  cnt jsonb := '{}'::jsonb;                       -- ile bloków ma w tym tygodniu
  ile jsonb := '{}'::jsonb;                       -- ile bloków zgłosił
  b int; e text; x text; best text; bs numeric; s numeric; c text[]; kol int[]; n int := 0;
  a text; p text; u text; vis jsonb; prev jsonb; prevb jsonb; kolejka text[]; qi int; zm boolean;
  ca int; cp int; ha numeric; hp numeric;
begin
  for b in 0..13 loop
    select coalesce(array_agg(d.email order by d.email), '{}') into c
    from public.grafik_dysp d join public.dostep r on r.email = d.email and r.rola = 'infolinia'
    where d.tydzien = t and d.blok = b;
    k := k || jsonb_build_object(b::text, to_jsonb(c));
    foreach e in array c loop
      ile := ile || jsonb_build_object(e, coalesce((ile->>e)::int, 0) + 1);
      if not (e = any(ppl)) then ppl := ppl || e; cnt := cnt || jsonb_build_object(e, 0); end if;
    end loop;
  end loop;
  -- 1. układ wstępny: najpierw bloki z jednym chętnym, potem z coraz większą liczbą; w bloku – kto ma mniej w tym tygodniu,
  --    potem mniej godzin wstecz, potem sąsiedni blok już tej osoby (mniej przekazań), potem mniej zgłoszonych bloków
  select array_agg(bb order by jsonb_array_length(k->bb::text), bb) into kol from generate_series(0, 13) bb where jsonb_array_length(k->bb::text) > 0;
  foreach b in array coalesce(kol, '{}') loop
    best := null; bs := null;
    for e in select jsonb_array_elements_text(k->b::text) order by 1 loop
      s := (cnt->>e)::numeric * 1000000 + coalesce((baza->>e)::numeric, 0) * 100
           - case when (b > 0 and plan[b] = e) or (b < 13 and plan[b + 2] = e) then 50 else 0 end
           + coalesce((ile->>e)::int, 0);
      if bs is null or s < bs then best := e; bs := s; end if;
    end loop;
    plan[b + 1] := best;
    cnt := cnt || jsonb_build_object(best, (cnt->>best)::int + 1);
  end loop;
  -- 2. poprawki: z osoby A do osoby P łańcuchem bloków, gdy A ma o 2+ bloki więcej niż P,
  --    albo o 1 więcej i więcej godzin wstecz niż P
  loop
    zm := false; n := n + 1; exit when n > 500;
    for a in select q from unnest(ppl) q order by (cnt->>q)::int desc, coalesce((baza->>q)::numeric, 0) desc, q loop
      vis := jsonb_build_object(a, true); prev := '{}'::jsonb; prevb := '{}'::jsonb; kolejka := array[a]; qi := 1;
      while qi <= coalesce(array_length(kolejka, 1), 0) loop
        u := kolejka[qi]; qi := qi + 1;
        for b in 0..13 loop
          continue when plan[b + 1] <> u;
          for x in select jsonb_array_elements_text(k->b::text) loop
            if not vis ? x then
              vis := vis || jsonb_build_object(x, true); prev := prev || jsonb_build_object(x, u); prevb := prevb || jsonb_build_object(x, b);
              kolejka := kolejka || x;
            end if;
          end loop;
        end loop;
      end loop;
      ca := (cnt->>a)::int; ha := coalesce((baza->>a)::numeric, 0); best := null;
      for p in select q from unnest(kolejka) q where q <> a order by (cnt->>q)::int, coalesce((baza->>q)::numeric, 0), q loop
        cp := (cnt->>p)::int; hp := coalesce((baza->>p)::numeric, 0);
        if ca - cp >= 2 or (ca - cp = 1 and ha > hp) then best := p; exit; end if;
      end loop;
      if best is not null then
        p := best;
        while p <> a loop
          b := (prevb->>p)::int; plan[b + 1] := p; p := prev->>p;
        end loop;
        cnt := cnt || jsonb_build_object(a, ca - 1) || jsonb_build_object(best, (cnt->>best)::int + 1);
        zm := true; exit;
      end if;
    end loop;
    exit when not zm;
  end loop;
  return jsonb_build_object('plan', to_jsonb(plan), 'baza', baza);
end $$;
