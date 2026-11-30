-- =====================================================================
--  Analytics do Pacote de Jogos de Natal  (estilo Utmify, sem dados pessoais)
--  Rode este arquivo UMA vez no Supabase: SQL Editor > New query > Run
--  Antes de rodar, troque __SENHA__ (linha marcada) pela senha do seu painel.
-- =====================================================================
create extension if not exists pgcrypto;

-- ---------- tabelas ----------
create table if not exists public.pn_events (
  id          bigserial primary key,
  created_at  timestamptz not null default now(),
  visitor_id  text not null,
  session_id  text not null,
  type        text not null check (type in ('pageview','section','scroll','click','checkout','heartbeat','exit','purchase')),
  name        text,
  value       numeric,
  page        text,
  utm_source  text, utm_medium text, utm_campaign text, utm_content text, utm_term text,
  referrer    text,
  device      text, browser text, os text, screen text,
  data        jsonb
);
create index if not exists pn_events_created on public.pn_events (created_at);
create index if not exists pn_events_session on public.pn_events (session_id);
create index if not exists pn_events_type    on public.pn_events (type, created_at);

create table if not exists public.pn_spend (
  id        bigserial primary key,
  day       date not null,
  campaign  text not null default '',
  content   text not null default '',
  amount    numeric not null default 0,
  note      text,
  unique (day, campaign, content)
);

create table if not exists public.pn_config   (key text primary key, value text not null);
create table if not exists public.pn_attempts (id bigserial primary key, at timestamptz not null default now());

-- ---------- segurança: o site só pode GRAVAR eventos; ninguém lê direto ----------
alter table public.pn_events   enable row level security;
alter table public.pn_spend    enable row level security;
alter table public.pn_config   enable row level security;
alter table public.pn_attempts enable row level security;

drop policy if exists pn_events_insert on public.pn_events;
create policy pn_events_insert on public.pn_events for insert to anon
  with check (length(visitor_id) between 8 and 64 and length(session_id) between 8 and 64
              and coalesce(length(name),0) < 120 and coalesce(length(referrer),0) < 500
              and coalesce(length(data::text),0) < 1500);
revoke all on public.pn_events, public.pn_spend, public.pn_config, public.pn_attempts from anon, authenticated;
grant insert on public.pn_events to anon;
grant usage, select on sequence public.pn_events_id_seq to anon;

-- ---------- senha do painel (guardada com hash) ----------
insert into public.pn_config(key, value)
values ('pw_hash', crypt('__SENHA__', gen_salt('bf')))     -- <<< troque __SENHA__
on conflict (key) do nothing;

create or replace function public.pn_check(p_pw text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare h text; fails int;
begin
  select count(*) into fails from pn_attempts where at > now() - interval '10 minutes';
  if fails >= 12 then raise exception 'muitas tentativas, aguarde alguns minutos'; end if;
  select value into h from pn_config where key = 'pw_hash';
  if h is not null and crypt(coalesce(p_pw,''), h) = h then return true; end if;
  insert into pn_attempts default values;
  return false;
end $$;

create or replace function public.pn_login(p_pw text) returns boolean
language sql security definer set search_path = public, extensions as $$ select public.pn_check(p_pw) $$;

create or replace function public.pn_set_password(p_old text, p_new text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not pn_check(p_old) then return false; end if;
  if length(coalesce(p_new,'')) < 8 then raise exception 'use ao menos 8 caracteres'; end if;
  update pn_config set value = crypt(p_new, gen_salt('bf')) where key = 'pw_hash';
  return true;
end $$;

-- ---------- gastos por anúncio ----------
create or replace function public.pn_save_spend(p_pw text, p_day date, p_campaign text, p_content text, p_amount numeric)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
begin
  if not pn_check(p_pw) then return false; end if;
  insert into pn_spend(day, campaign, content, amount) values (p_day, coalesce(p_campaign,''), coalesce(p_content,''), p_amount)
  on conflict (day, campaign, content) do update set amount = excluded.amount;
  return true;
end $$;

create or replace function public.pn_delete_spend(p_pw text, p_id bigint) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not pn_check(p_pw) then return false; end if;
  delete from pn_spend where id = p_id; return true;
end $$;

-- ---------- o painel: tudo agregado em um JSON ----------
create or replace function public.pn_dashboard(p_pw text, p_from timestamptz, p_to timestamptz)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r jsonb;
begin
  if not pn_check(p_pw) then raise exception 'senha incorreta'; end if;
  with ev as (
    select * from pn_events where created_at >= p_from and created_at < p_to
  ), s as (
    select session_id,
      min(created_at) as started,
      max(visitor_id) as visitor,
      max(utm_source) as src, max(utm_campaign) as camp, max(utm_content) as cont,
      max(device) as device, max(browser) as browser,
      coalesce(max(value) filter (where type='scroll'), 0) as scroll,
      coalesce(max(value) filter (where type in ('heartbeat','exit')), 0) as secs,
      (array_agg(name order by created_at desc) filter (where type='section'))[1] as last_sec,
      bool_or(type='checkout') as checkout,
      max(referrer) as referrer
    from ev where type <> 'purchase' group by session_id
  ), pur as (
    select visitor_id, max(utm_source) src, max(utm_campaign) camp, max(utm_content) cont, min(created_at) at
    from ev where type = 'purchase' group by visitor_id
  )
  select jsonb_build_object(
    'range', jsonb_build_object('from', p_from, 'to', p_to),
    'kpis', (select jsonb_build_object(
        'visitors', count(distinct visitor), 'sessions', count(*),
        'avg_secs', coalesce(round(avg(nullif(secs,0))),0), 'avg_scroll', coalesce(round(avg(scroll)),0),
        'checkouts', count(*) filter (where checkout),
        'purchases', (select count(*) from pur),
        'live', (select count(distinct session_id) from pn_events where created_at > now() - interval '3 minutes'))
      from s),
    'funnel', (select jsonb_build_array(
        jsonb_build_object('label','Visitas','n', count(*)),
        jsonb_build_object('label','Rolaram 25%','n', count(*) filter (where scroll >= 25)),
        jsonb_build_object('label','Rolaram 50%','n', count(*) filter (where scroll >= 50)),
        jsonb_build_object('label','Rolaram 75%','n', count(*) filter (where scroll >= 75)),
        jsonb_build_object('label','Chegaram ao fim','n', count(*) filter (where scroll >= 100)),
        jsonb_build_object('label','Clicaram no checkout','n', count(*) filter (where checkout)),
        jsonb_build_object('label','Compraram','n', (select count(*) from pur))) from s),
    'sections', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'reached', reached, 'left', lft) order by ord), '[]'::jsonb) from (
        select e.name n, count(distinct e.session_id) reached,
               (select count(*) from s where s.last_sec = e.name) lft,
               min(e.value) ord
        from ev e where e.type = 'section' group by e.name) q),
    'clicks', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'type', type, 'n', n, 'sessions', ss) order by n desc), '[]'::jsonb) from (
        select name, type, count(*) n, count(distinct session_id) ss from ev
        where type in ('click','checkout') and name is not null group by name, type order by 3 desc limit 20) q),
    'campaigns', (select coalesce(jsonb_agg(row_to_json(c)::jsonb order by c.sessions desc), '[]'::jsonb) from (
        select g.source, g.campaign, g.content, g.sessions, g.checkouts, g.avg_secs, g.avg_scroll,
               (select count(*) from pur p where coalesce(nullif(p.src,''),'(direto)') = g.source
                  and coalesce(nullif(p.camp,''),'(sem campanha)') = g.campaign
                  and coalesce(nullif(p.cont,''),'-') = g.content) as purchases,
               (select coalesce(sum(sp.amount),0) from pn_spend sp
                 where sp.day >= (p_from at time zone 'America/Sao_Paulo')::date
                   and sp.day <= ((p_to - interval '1 second') at time zone 'America/Sao_Paulo')::date
                   and sp.campaign = g.camp_raw and sp.content = g.cont_raw) as spend
        from (
          select coalesce(nullif(src,''),'(direto)') as source, coalesce(nullif(camp,''),'(sem campanha)') as campaign,
                 coalesce(nullif(cont,''),'-') as content, min(coalesce(camp,'')) as camp_raw, min(coalesce(cont,'')) as cont_raw,
                 count(*) as sessions, count(*) filter (where checkout) as checkouts,
                 coalesce(round(avg(nullif(secs,0))),0) as avg_secs, coalesce(round(avg(scroll)),0) as avg_scroll
          from s group by 1,2,3 order by sessions desc limit 50) g) c),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('day', d, 'sessions', ss, 'checkouts', ck) order by d), '[]'::jsonb) from (
        select (started at time zone 'America/Sao_Paulo')::date d, count(*) ss, count(*) filter (where checkout) ck from s group by 1) q),
    'purchases_daily', (select coalesce(jsonb_agg(jsonb_build_object('day', d, 'n', n) order by d), '[]'::jsonb) from (
        select (at at time zone 'America/Sao_Paulo')::date d, count(*) n from pur group by 1) q),
    'hours', (select coalesce(jsonb_agg(jsonb_build_object('h', h, 'n', n) order by h), '[]'::jsonb) from (
        select extract(hour from started at time zone 'America/Sao_Paulo')::int h, count(*) n from s group by 1) q),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('name', coalesce(device,'?'), 'n', n) order by n desc), '[]'::jsonb) from (
        select device, count(*) n from s group by 1) q),
    'sources', (select coalesce(jsonb_agg(jsonb_build_object('name', nm, 'n', n) order by n desc), '[]'::jsonb) from (
        select coalesce(nullif(src,''), case when referrer is null or referrer = '' then '(direto)' else regexp_replace(referrer, '^https?://([^/]+).*$', '\1') end) nm, count(*) n
        from s group by 1 order by 2 desc limit 8) q),
    'spend_rows', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'day', day, 'campaign', campaign, 'content', content, 'amount', amount) order by day desc, id desc), '[]'::jsonb) from (
        select * from pn_spend order by day desc, id desc limit 60) q)
  ) into r;
  return r;
end $$;

grant execute on function public.pn_login(text), public.pn_set_password(text,text),
  public.pn_save_spend(text,date,text,text,numeric), public.pn_delete_spend(text,bigint),
  public.pn_dashboard(text,timestamptz,timestamptz) to anon;
