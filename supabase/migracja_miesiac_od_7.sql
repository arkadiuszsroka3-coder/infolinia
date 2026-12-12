create or replace function public.grafik_godziny(od date, do_ date) returns jsonb
language sql stable security definer set search_path = public as $$
  with b as (
    select x.e, public.grafik_start(g.tydzien, (x.i - 1)::int) s
    from public.grafik_tydzien g, jsonb_array_elements_text(g.plan) with ordinality x(e, i)
    where g.tydzien between od - 7 and do_ + 31),
  m as (select generate_series(date_trunc('month', od::timestamp), date_trunc('month', do_::timestamp), interval '1 month') ms)
  select coalesce(jsonb_agg(jsonb_build_object('miesiac', to_char(ms, 'YYYY-MM'), 'email', e, 'godz', h) order by ms, e), '[]'::jsonb) from (
    select m.ms, b.e, count(*) * 12 h
    from b join m on date_trunc('month', b.s - interval '7 hours') = m.ms
    group by m.ms, b.e) q
$$;
