-- =====================================================================
-- 경원상사 홈페이지 방문 통계 (관리자 /admin/ > '방문 통계' 탭)
-- Supabase 대시보드 > SQL Editor 에 전체를 붙여넣고 Run 하면 됩니다. (한 번만, 여러 번 실행해도 안전)
--
-- · 방문자 IP 원문은 저장하지 않습니다. 브라우저가 만든 익명 세션 ID만 기록합니다.
-- · 페이지뷰·섹션 이벤트 쓰기는 RPC(record_page_view / record_section_event)로만,
--   읽기는 admins 테이블에 등록된 관리자(auth.uid())만 가능합니다.
-- =====================================================================

-- 1) 페이지뷰 테이블 ---------------------------------------------------
create table if not exists public.page_views (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  path       text not null default '/' check (char_length(path) between 1 and 200),
  lang       text check (lang in ('ko', 'en')),
  country    text not null default 'UNKNOWN' check (country ~ '^[A-Z]{2}$' or country = 'UNKNOWN'),
  device     text check (device in ('mobile', 'desktop')),
  referrer   text not null default '' check (char_length(referrer) <= 200),
  session_id text not null check (char_length(session_id) between 8 and 64)
);
create index if not exists page_views_created_at_idx on public.page_views (created_at);
create index if not exists page_views_session_idx    on public.page_views (session_id);

-- 2) 원페이지 섹션 이벤트 테이블 (view = 2초 이상 체류, click = 서브바 메뉴 클릭)
create table if not exists public.page_events (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  session_id text not null check (char_length(session_id) between 8 and 64),
  section    text not null check (section ~ '^[a-z][a-z0-9-]{0,39}$'),
  lang       text check (lang in ('ko', 'en')),
  event_type text not null check (event_type in ('view', 'click'))
);
create index if not exists page_events_created_at_idx on public.page_events (created_at);
create index if not exists page_events_section_idx    on public.page_events (section);

-- 3) RLS: 읽기는 등록된 관리자만 (anon 공개 금지) ------------------------
alter table public.page_views  enable row level security;
alter table public.page_events enable row level security;

drop policy if exists "page_views admin read"  on public.page_views;
drop policy if exists "page_events admin read" on public.page_events;
create policy "page_views admin read"  on public.page_views  for select to authenticated using (public.is_admin_user());
create policy "page_events admin read" on public.page_events for select to authenticated using (public.is_admin_user());

-- API 권한: anon은 표를 직접 읽거나 쓸 수 없음. authenticated는 관리자만 RLS로 조회.
revoke all on table public.page_views  from anon, authenticated;
revoke all on table public.page_events from anon, authenticated;
grant select on table public.page_views  to authenticated;
grant select on table public.page_events to authenticated;
grant select, insert, update, delete on table public.page_views  to service_role;
grant select, insert, update, delete on table public.page_events to service_role;

-- 4) 방문 기록 RPC (anon 포함 누구나 호출, insert만) ----------------------
create or replace function public.record_page_view(
  p_path       text,
  p_lang       text default null,
  p_country    text default null,
  p_device     text default null,
  p_referrer   text default '',
  p_session_id text default null
) returns void
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  v_path text; v_lang text; v_country text; v_device text; v_ref text; v_sid text;
begin
  v_path := left(coalesce(nullif(btrim(p_path), ''), '/'), 200);
  if left(v_path, 1) <> '/' then v_path := '/' || v_path; end if;

  v_lang := lower(coalesce(p_lang, ''));
  if v_lang not in ('ko', 'en') then v_lang := null; end if;

  v_country := upper(btrim(coalesce(p_country, '')));
  if v_country !~ '^[A-Z]{2}$' then v_country := 'UNKNOWN'; end if;

  v_device := lower(coalesce(p_device, ''));
  if v_device not in ('mobile', 'desktop') then v_device := 'desktop'; end if;

  v_ref := left(regexp_replace(lower(coalesce(p_referrer, '')), '[^a-z0-9.-]', '', 'g'), 200);

  v_sid := coalesce(p_session_id, '');
  if v_sid !~ '^[A-Za-z0-9_-]{8,64}$' then v_sid := replace(gen_random_uuid()::text, '-', ''); end if;

  insert into public.page_views (path, lang, country, device, referrer, session_id)
  values (v_path, v_lang, v_country, v_device, v_ref, v_sid);
end $$;

-- 5) 섹션 이벤트 RPC (anon 포함 누구나 호출, insert만) --------------------
create or replace function public.record_section_event(
  p_section    text,
  p_lang       text default null,
  p_event_type text default 'view',
  p_session_id text default null
) returns void
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  v_section text; v_lang text; v_type text; v_sid text;
begin
  v_section := lower(btrim(coalesce(p_section, '')));
  if v_section !~ '^[a-z][a-z0-9-]{0,39}$' then return; end if;

  v_type := lower(btrim(coalesce(p_event_type, '')));
  if v_type not in ('view', 'click') then return; end if;

  v_lang := lower(coalesce(p_lang, ''));
  if v_lang not in ('ko', 'en') then v_lang := null; end if;

  v_sid := coalesce(p_session_id, '');
  if v_sid !~ '^[A-Za-z0-9_-]{8,64}$' then v_sid := replace(gen_random_uuid()::text, '-', ''); end if;

  insert into public.page_events (session_id, section, lang, event_type)
  values (v_sid, v_section, v_lang, v_type);
end $$;

-- 6) 통계 집계 RPC (관리자 전용, SECURITY DEFINER + 관리자 확인) ----------
create or replace function public.get_visit_stats(p_days int default 7)
returns json
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_days  int := least(greatest(coalesce(p_days, 7), 1), 366);
  v_tz    constant text := 'Asia/Seoul';
  v_today date;
  v_from  date;
  v_start timestamptz;
  v_end   timestamptz;
  v_json  json;
begin
  if not public.is_admin_user() then
    raise exception 'forbidden: administrator only' using errcode = '42501';
  end if;

  v_today := (now() at time zone v_tz)::date;
  v_from  := v_today - (v_days - 1);
  v_start := (v_from::timestamp at time zone v_tz);
  v_end   := ((v_today + 1)::timestamp at time zone v_tz);

  with base as (
    select (created_at at time zone v_tz)::date as d, session_id, path, country, lang, device
    from public.page_views
    where created_at >= v_start and created_at < v_end
  ),
  daily as (
    select gs.d::date as day,
           coalesce(a.views, 0)::int as views,
           coalesce(a.sessions, 0)::int as sessions
    from generate_series(v_from::timestamp, v_today::timestamp, interval '1 day') gs(d)
    left join (
      select d, count(*) as views, count(distinct session_id) as sessions
      from base group by d
    ) a on a.d = gs.d::date
  ),
  countries as (
    select country, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by country order by views desc, country limit 20
  ),
  langs as (
    select coalesce(lang, '') as lang, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by 1 order by views desc
  ),
  devices as (
    select coalesce(device, '') as device, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by 1 order by views desc
  ),
  pages as (
    select path, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by path order by views desc, path limit 20
  ),
  sections as (
    select section,
           count(*) filter (where event_type = 'view')::int  as views,
           count(*) filter (where event_type = 'click')::int as clicks,
           count(distinct session_id)::int as sessions
    from public.page_events
    where created_at >= v_start and created_at < v_end
    group by section
    order by views desc, clicks desc, section
  )
  select json_build_object(
    'days', v_days,
    'start_date', to_char(v_from, 'YYYY-MM-DD'),
    'end_date', to_char(v_today, 'YYYY-MM-DD'),
    'generated_at', now(),
    'total_views', (select count(*)::int from base),
    'unique_sessions', (select count(distinct session_id)::int from base),
    'domestic_views', (select count(*)::int from base where country = 'KR'),
    'foreign_views', (select count(*)::int from base where country not in ('KR', 'UNKNOWN')),
    'unknown_views', (select count(*)::int from base where country = 'UNKNOWN'),
    'daily', coalesce((
      select json_agg(json_build_object('date', to_char(day, 'YYYY-MM-DD'), 'views', views, 'sessions', sessions) order by day)
      from daily), '[]'::json),
    'countries', coalesce((
      select json_agg(json_build_object('country', country, 'views', views, 'sessions', sessions)) from countries), '[]'::json),
    'langs', coalesce((
      select json_agg(json_build_object('lang', lang, 'views', views, 'sessions', sessions)) from langs), '[]'::json),
    'devices', coalesce((
      select json_agg(json_build_object('device', device, 'views', views, 'sessions', sessions)) from devices), '[]'::json),
    'pages', coalesce((
      select json_agg(json_build_object('path', path, 'views', views, 'sessions', sessions)) from pages), '[]'::json),
    'sections', coalesce((
      select json_agg(json_build_object('section', section, 'views', views, 'clicks', clicks, 'sessions', sessions)) from sections), '[]'::json)
  ) into v_json;

  return v_json;
end $$;

-- 6-B) 월별 통계 집계 RPC (관리자 전용, 달력 기준 최근 N개월) ---------------
-- '방문 통계' 탭의 '월별(12개월)' 보기용. 기존 get_visit_stats 는 그대로 두고,
-- 달력月(1일~말일) 단위로 서버에서 정확히 합산한 monthly 배열을 함께 반환합니다.
-- (일별 sessions 합산과 달리 달을 넘나드는 세션을 중복 계산하지 않음)
create or replace function public.get_visit_stats_monthly(p_months int default 12)
returns json
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_months int := least(greatest(coalesce(p_months, 12), 1), 24);
  v_tz     constant text := 'Asia/Seoul';
  v_today  date;
  v_month0 date;   -- 이번 달 1일
  v_from   date;   -- 조회 시작일 (이번 달 포함 p_months개월 전 달의 1일)
  v_start  timestamptz;
  v_end    timestamptz;
  v_json   json;
begin
  if not public.is_admin_user() then
    raise exception 'forbidden: administrator only' using errcode = '42501';
  end if;

  v_today  := (now() at time zone v_tz)::date;
  v_month0 := date_trunc('month', v_today)::date;
  v_from   := (v_month0 - make_interval(months => v_months - 1))::date;
  v_start  := (v_from::timestamp at time zone v_tz);
  v_end    := (((v_month0 + interval '1 month')::date)::timestamp at time zone v_tz);

  with base as (
    select (created_at at time zone v_tz)::date as d,
           to_char(created_at at time zone v_tz, 'YYYY-MM') as ym,
           session_id, path, country, lang, device
    from public.page_views
    where created_at >= v_start and created_at < v_end
  ),
  months as (
    select gs.m::date as month,
           coalesce(a.views, 0)::int as views,
           coalesce(a.sessions, 0)::int as sessions
    from generate_series(v_from::timestamp, v_month0::timestamp, interval '1 month') gs(m)
    left join (
      select date_trunc('month', d)::date as month, count(*) as views, count(distinct session_id) as sessions
      from base group by 1
    ) a on a.month = gs.m::date
  ),
  countries as (
    select country, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by country order by views desc, country limit 20
  ),
  langs as (
    select coalesce(lang, '') as lang, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by 1 order by views desc
  ),
  devices as (
    select coalesce(device, '') as device, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by 1 order by views desc
  ),
  pages as (
    select path, count(*)::int as views, count(distinct session_id)::int as sessions
    from base group by path order by views desc, path limit 20
  ),
  sections as (
    select section,
           count(*) filter (where event_type = 'view')::int  as views,
           count(*) filter (where event_type = 'click')::int as clicks,
           count(distinct session_id)::int as sessions
    from public.page_events
    where created_at >= v_start and created_at < v_end
    group by section
    order by views desc, clicks desc, section
  )
  select json_build_object(
    'mode', 'monthly',
    'months', v_months,
    'start_date', to_char(v_from, 'YYYY-MM-DD'),
    'end_date', to_char(v_today, 'YYYY-MM-DD'),
    'first_date', (select to_char(min((created_at at time zone v_tz)::date), 'YYYY-MM-DD') from public.page_views),
    'generated_at', now(),
    'total_views', (select count(*)::int from base),
    'unique_sessions', (select count(distinct session_id)::int from base),
    'domestic_views', (select count(*)::int from base where country = 'KR'),
    'foreign_views', (select count(*)::int from base where country not in ('KR', 'UNKNOWN')),
    'unknown_views', (select count(*)::int from base where country = 'UNKNOWN'),
    'monthly', coalesce((
      select json_agg(json_build_object('month', to_char(month, 'YYYY-MM'), 'views', views, 'sessions', sessions) order by month)
      from months), '[]'::json),
    'countries', coalesce((
      select json_agg(json_build_object('country', country, 'views', views, 'sessions', sessions)) from countries), '[]'::json),
    'langs', coalesce((
      select json_agg(json_build_object('lang', lang, 'views', views, 'sessions', sessions)) from langs), '[]'::json),
    'devices', coalesce((
      select json_agg(json_build_object('device', device, 'views', views, 'sessions', sessions)) from devices), '[]'::json),
    'pages', coalesce((
      select json_agg(json_build_object('path', path, 'views', views, 'sessions', sessions)) from pages), '[]'::json),
    'sections', coalesce((
      select json_agg(json_build_object('section', section, 'views', views, 'clicks', clicks, 'sessions', sessions)) from sections), '[]'::json)
  ) into v_json;

  return v_json;
end $$;

-- 7) 함수 실행 권한 ----------------------------------------------------
revoke all on function public.record_page_view(text, text, text, text, text, text) from public;
grant execute on function public.record_page_view(text, text, text, text, text, text) to anon, authenticated, service_role;

revoke all on function public.record_section_event(text, text, text, text) from public;
grant execute on function public.record_section_event(text, text, text, text) to anon, authenticated, service_role;

revoke all on function public.get_visit_stats(int) from public;
grant execute on function public.get_visit_stats(int) to authenticated, service_role;

revoke all on function public.get_visit_stats_monthly(int) from public;
grant execute on function public.get_visit_stats_monthly(int) to authenticated, service_role;

-- PostgREST 스키마 캐시 새로고침
notify pgrst, 'reload schema';
