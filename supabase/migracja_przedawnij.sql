create or replace function public.infolinia_przedawnij() returns integer
language plpgsql security definer set search_path = public as $f$
declare n integer;
begin
  update public.zgloszenia set status = case status when 'Zakończone' then 'Archiwum' else 'Niepotwierdzone' end
   where not uspr and kosz_kiedy is null and (
     (status = 'Zakończone' and data_zak is not null and public.teraz_pl() >= date_trunc('day', data_zak) + interval '4 days 4 hours')
     or (status = 'Przyjęte' and public.teraz_pl() >= date_trunc('day', data) + interval '11 days 4 hours'));
  get diagnostics n = row_count;
  return n;
end $f$;
revoke all on function public.infolinia_przedawnij() from public, anon, authenticated;
do $$ begin
  create extension if not exists pg_cron;
  perform cron.unschedule(jobid) from cron.job where jobname = 'infolinia-archiwum';
  perform cron.schedule('infolinia-archiwum', '7 * * * *', $j$select public.infolinia_przedawnij()$j$);
exception when others then raise notice 'Bez pg_cron: %', sqlerrm; end $$;
