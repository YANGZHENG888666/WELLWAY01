-- WELL WAY 后台升级 2026-12-11
-- 数据监测 2.0：在原有统计基础上补充里程、时长、活跃时段热力、
-- 用户增长、路线热度、距离分布与内容资产等指标。
-- 用法: Supabase SQL Editor 整体粘贴执行, 可重复执行。

create or replace function public.admin_dashboard_stats()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  if not public.is_admin() then
    raise exception 'forbidden: 仅管理员可查看数据监测';
  end if;

  select jsonb_build_object(
    -- 用户
    'users_total',      (select count(*) from auth.users),
    'users_today',      (select count(*) from auth.users
                          where created_at >= date_trunc('day', now() at time zone 'Asia/Shanghai')
                                               at time zone 'Asia/Shanghai'),
    'users_7d',         (select count(*) from auth.users where created_at >= now() - interval '7 days'),
    'users_30d',        (select count(*) from auth.users where created_at >= now() - interval '30 days'),

    -- 骑行
    'rides_total',      (select count(*) from public.ride_records),
    'rides_today',      (select count(*) from public.ride_records
                          where started_at >= date_trunc('day', now() at time zone 'Asia/Shanghai')
                                              at time zone 'Asia/Shanghai'),
    'riders_today',     (select count(distinct user_id) from public.ride_records
                          where started_at >= date_trunc('day', now() at time zone 'Asia/Shanghai')
                                              at time zone 'Asia/Shanghai'),
    'rides_7d_total',   (select count(*) from public.ride_records where started_at >= now() - interval '7 days'),
    'rides_30d_total',  (select count(*) from public.ride_records where started_at >= now() - interval '30 days'),

    -- 里程 / 时长
    'distance_total_m', coalesce((select sum(distance_m) from public.ride_records), 0),
    'distance_30d_m',   coalesce((select sum(distance_m) from public.ride_records where started_at >= now() - interval '30 days'), 0),
    'duration_total_s', coalesce((select sum(duration_s) from public.ride_records), 0),
    'avg_distance_m',   coalesce((select round(avg(distance_m)) from public.ride_records where distance_m > 0), 0),
    'avg_duration_s',   coalesce((select round(avg(duration_s)) from public.ride_records where duration_s > 0), 0),
    'avg_speed_kmh',    coalesce((select round(avg(avg_speed_kmh)::numeric, 1) from public.ride_records where avg_speed_kmh > 0), 0),

    -- 实时
    'active_riders',    (select count(distinct user_id) from public.ride_presence
                          where updated_at > now() - interval '10 minutes'),

    -- 内容资产
    'routes_total',     (select count(*) from public.routes),
    'routes_active',    (select count(*) from public.routes where is_active),
    'brands_total',     (select count(*) from public.brands),
    'models_total',     (select count(*) from public.models),
    'checkpoints_total',(select count(*) from public.checkpoints),
    'badges_total',     (select count(*) from public.badges),
    'badges_earned',    (select count(*) from public.user_badges),
    'checkins_total',   (select count(*) from public.ride_checkins),
    'favorites_total',  (select count(*) from public.route_favorites),
    'trip_plans_total', (select count(*) from public.trip_plans),

    -- 反馈与安全
    'feedback_total',   (select count(*) from public.feedback),
    'feedback_7d',      (select count(*) from public.feedback where created_at >= now() - interval '7 days'),
    'incidents_total',  (select count(*) from public.incident_reports),

    -- 近 7 日每日骑行
    'rides_7d', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', to_char(d, 'MM-DD'), 'cnt', c
      ) order by d), '[]'::jsonb)
      from (
        select d, count(r.id)::int as c
        from generate_series(0, 6) as n(days_ago),
             lateral (select ((now() at time zone 'Asia/Shanghai')::date - n.days_ago)::date as d) day,
             lateral (select (day.d::timestamp at time zone 'Asia/Shanghai') as d_start) bounds
        left join public.ride_records r
          on r.started_at >= bounds.d_start
         and r.started_at <  bounds.d_start + interval '1 day'
        group by day.d
      ) x
    ),

    -- 近 30 日骑行（次数 + 里程）
    'rides_30d', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', to_char(x.d, 'MM-DD'), 'cnt', x.cnt, 'distance_m', x.dist
      ) order by x.d), '[]'::jsonb)
      from (
        select day.d,
               count(r.id)::int as cnt,
               coalesce(sum(r.distance_m), 0)::bigint as dist
        from generate_series(29, 0, -1) as n(days_ago)
        cross join lateral (select ((now() at time zone 'Asia/Shanghai')::date - n.days_ago) as d) day
        left join public.ride_records r
          on (r.started_at at time zone 'Asia/Shanghai')::date = day.d
        group by day.d
      ) x
    ),

    -- 近 30 日新增用户
    'new_users_30d', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', to_char(x.d, 'MM-DD'), 'cnt', x.cnt
      ) order by x.d), '[]'::jsonb)
      from (
        select day.d, count(u.id)::int as cnt
        from generate_series(29, 0, -1) as n(days_ago)
        cross join lateral (select ((now() at time zone 'Asia/Shanghai')::date - n.days_ago) as d) day
        left join auth.users u
          on (u.created_at at time zone 'Asia/Shanghai')::date = day.d
        group by day.d
      ) x
    ),

    -- 近 7 日 × 24 小时活跃热力
    'heatmap', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', to_char(x.d, 'MM-DD'), 'dow', x.dow, 'h', x.h, 'cnt', x.cnt
      ) order by x.d, x.h), '[]'::jsonb)
      from (
        select day.d,
               extract(isodow from day.d)::int as dow,
               h.h,
               count(r.id)::int as cnt
        from generate_series(6, 0, -1) as n(days_ago)
        cross join lateral (select ((now() at time zone 'Asia/Shanghai')::date - n.days_ago) as d) day
        cross join generate_series(0, 23) as h(h)
        left join public.ride_records r
          on (r.started_at at time zone 'Asia/Shanghai')::date = day.d
         and extract(hour from (r.started_at at time zone 'Asia/Shanghai'))::int = h.h
        group by day.d, h.h
      ) x
    ),

    -- 今日各路线骑行人数
    'routes_today', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'route_id', route_id, 'rider_count', rider_count
      ) order by rider_count desc), '[]'::jsonb)
      from public.count_route_riders_today()
    ),

    -- 近 7 日路线热度
    'routes_top_7d', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'route_id', t.route_id,
        'ride_count', t.ride_count,
        'rider_count', t.rider_count,
        'distance_m', t.distance_m
      ) order by t.ride_count desc, t.rider_count desc), '[]'::jsonb)
      from (
        select r.route_id,
               count(*)::int as ride_count,
               count(distinct r.user_id)::int as rider_count,
               coalesce(sum(r.distance_m), 0)::bigint as distance_m
        from public.ride_records r
        where r.route_id is not null
          and r.started_at >= now() - interval '7 days'
        group by r.route_id
        order by 2 desc
        limit 8
      ) t
    ),

    -- 骑行距离分布
    'distance_buckets', jsonb_build_array(
      jsonb_build_object('key', '< 20 km',  'cnt', (select count(*) from public.ride_records where distance_m is not null and distance_m < 20000)),
      jsonb_build_object('key', '20–50 km','cnt', (select count(*) from public.ride_records where distance_m >= 20000 and distance_m < 50000)),
      jsonb_build_object('key', '50–100 km','cnt',(select count(*) from public.ride_records where distance_m >= 50000 and distance_m < 100000)),
      jsonb_build_object('key', '100 km+',  'cnt', (select count(*) from public.ride_records where distance_m >= 100000))
    ),

    -- 路线难度构成
    'difficulty', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'key', s.k, 'cnt', s.c
      ) order by s.c desc), '[]'::jsonb)
      from (
        select coalesce(nullif(difficulty, ''), '未标注') as k, count(*)::int as c
        from public.routes
        group by 1
      ) s
    )
  ) into v;

  return v;
end;
$$;

grant execute on function public.admin_dashboard_stats() to authenticated;

notify pgrst, 'reload schema';
