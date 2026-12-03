-- 附近骑行动态：只返回区域聚合人数，不暴露任何个人身份、坐标或精确距离。
-- 计入条件（同时满足）：
--   1) ride_presence 心跳在 120 秒内（正在录制轨迹）
--   2) 绑定的是启用中的路线
--   3) profiles.nearby_share_enabled 已由用户主动打开
--   4) 排除当前用户自己
-- 自由骑行没有 route_id，因此不进入区域统计。

alter table public.profiles
  add column if not exists nearby_share_enabled boolean not null default false;

comment on column public.profiles.nearby_share_enabled is
  '是否参与「附近骑行动态」聚合统计；默认关闭，仅骑行中计入。';

create or replace function public.nearby_activity(
  p_province text default null,
  p_city text default null,
  p_limit integer default 2
)
returns jsonb
language sql
security definer
stable
set search_path = public
as $$
  with cfg as (
    select least(greatest(coalesce(p_limit, 2), 1), 5) as lim
  ),
  normalized_region as (
    select
      p_province as raw_province,
      p_city as raw_city,
      regexp_replace(
        regexp_replace(trim(coalesce(p_province, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
        '(特别行政区|自治区|省|市)$', ''
      ) as province_key,
      regexp_replace(
        regexp_replace(trim(coalesce(p_city, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
        '(特别行政区|自治区|省|市)$', ''
      ) as city_key
  ),
  active_riders as (
    select
      rp.user_id,
      nullif(trim(r.province), '') as province,
      nullif(trim(r.city), '') as city,
      coalesce(nullif(trim(r.city), ''), nullif(trim(r.province), '')) as region_name
    from public.ride_presence rp
    join public.routes r on r.id = rp.route_id
    join public.profiles p on p.id = rp.user_id
    cross join normalized_region nr
    where rp.updated_at > now() - interval '120 seconds'
      and r.is_active
      and p.nearby_share_enabled
      and (auth.uid() is null or rp.user_id <> auth.uid())
      and coalesce(nullif(trim(r.city), ''), nullif(trim(r.province), '')) is not null
      and (
        nr.province_key = ''
        or regexp_replace(
             regexp_replace(trim(coalesce(r.province, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
             '(特别行政区|自治区|省|市)$', ''
           ) = nr.province_key
      )
      and (
        nr.city_key = ''
        or regexp_replace(
             regexp_replace(trim(coalesce(r.city, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
             '(特别行政区|自治区|省|市)$', ''
           ) = nr.city_key
      )
  ),
  grouped as (
    select region_name, province, city, count(distinct user_id)::integer as rider_count
    from active_riders
    group by region_name, province, city
  ),
  enriched as (
    select
      g.region_name,
      g.province,
      g.city,
      g.rider_count,
      (
        select coalesce(nullif(rt.cover_image_url, ''), nullif(rt.map_url, ''))
        from public.routes rt
        where rt.is_active
          and coalesce(nullif(rt.cover_image_url, ''), nullif(rt.map_url, '')) is not null
          and (
            case
              when g.city is not null then
                regexp_replace(
                  regexp_replace(trim(coalesce(rt.city, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                ) = regexp_replace(
                  regexp_replace(coalesce(g.city, ''), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                )
              else
                regexp_replace(
                  regexp_replace(trim(coalesce(rt.province, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                ) = regexp_replace(
                  regexp_replace(coalesce(g.province, ''), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                )
            end
          )
        order by rt.id
        limit 1
      ) as cover_image_url,
      exists (
        select 1
        from public.ride_checkins ci
        join public.ride_records rr on rr.id = ci.ride_id
        join public.routes rt on rt.id = rr.route_id
        where ci.checked_at > now() - interval '30 minutes'
          and rt.is_active
          and (
            case
              when g.city is not null then
                regexp_replace(
                  regexp_replace(trim(coalesce(rt.city, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                ) = regexp_replace(
                  regexp_replace(coalesce(g.city, ''), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                )
              else
                regexp_replace(
                  regexp_replace(trim(coalesce(rt.province, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                ) = regexp_replace(
                  regexp_replace(coalesce(g.province, ''), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                )
            end
          )
      ) as recent_checkin,
      (
        select max(ci.checked_at)
        from public.ride_checkins ci
        join public.ride_records rr on rr.id = ci.ride_id
        join public.routes rt on rt.id = rr.route_id
        where ci.checked_at > now() - interval '30 minutes'
          and rt.is_active
          and (
            case
              when g.city is not null then
                regexp_replace(
                  regexp_replace(trim(coalesce(rt.city, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                ) = regexp_replace(
                  regexp_replace(coalesce(g.city, ''), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                )
              else
                regexp_replace(
                  regexp_replace(trim(coalesce(rt.province, '')), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                ) = regexp_replace(
                  regexp_replace(coalesce(g.province, ''), '壮族|回族|维吾尔|藏族|蒙古族|朝鲜族', '', 'g'),
                  '(特别行政区|自治区|省|市)$', ''
                )
            end
          )
      ) as recent_checkin_at
    from grouped g
  ),
  picked as (
    select *
    from enriched
    order by rider_count desc, recent_checkin desc, region_name
    limit (select lim from cfg)
  )
  select jsonb_build_object(
    'regions',
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'region', region_name,
          'province', province,
          'city', city,
          'rider_count', rider_count,
          'cover_image_url', cover_image_url,
          'recent_checkin', recent_checkin,
          'recent_checkin_at', recent_checkin_at
        )
        order by rider_count desc, recent_checkin desc, region_name
      ),
      '[]'::jsonb
    ),
    'fresh_seconds', 120
  )
  from picked;
$$;

revoke execute on function public.nearby_activity(text, text, integer) from public;
grant execute on function public.nearby_activity(text, text, integer) to anon, authenticated;

comment on function public.nearby_activity(text, text, integer) is
  '附近骑行动态聚合：只返回区域与人数，不返回用户列表、头像、坐标或精确距离。';
