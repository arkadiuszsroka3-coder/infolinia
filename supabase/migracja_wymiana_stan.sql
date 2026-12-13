-- kto teraz prowadzi wymianę według bazy i ile sekund temu pytał (urządzenie, które nie jest centralą, sprawdza to,
-- zanim przejmie wymianę: gdy centrala pyta – nie przejmuje, nawet jeśli jego kopia stanu w narzędziu jest stara)
create or replace function narzedzie.wymiana_stan(a jsonb) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('kto', w.kto, 'puls_s', case when w.puls is null then null else floor(extract(epoch from now() - w.puls)) end)
  from public.wymiana_stan w where w.id = 1
$$;
create or replace function narzedzie.wymiana_stan64(t text) returns text
language sql stable set search_path = public as $$ select narzedzie.b64(narzedzie.wymiana_stan(convert_from(decode(t, 'base64'), 'UTF8')::jsonb)) $$;

revoke all on all functions in schema narzedzie from public;
do $$ begin execute 'revoke all on all functions in schema narzedzie from anon, authenticated'; exception when undefined_object then null; end $$;
