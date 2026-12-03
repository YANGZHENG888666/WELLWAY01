-- 骑行细分统计：节奏、山路、安全与夜间里程
-- 全部字段可空，旧记录保持兼容；未执行本迁移时 App 自动降级。

alter table public.ride_points
  add column if not exists altitude double precision;

alter table public.ride_records
  add column if not exists moving_s integer,
  add column if not exists stopped_s integer,
  add column if not exists rest_s integer,
  add column if not exists congestion_s integer,
  add column if not exists stop_count integer,
  add column if not exists descent_m integer,
  add column if not exists max_altitude_m integer,
  add column if not exists min_altitude_m integer,
  add column if not exists max_slope_pct double precision,
  add column if not exists night_distance_m integer,
  add column if not exists curve_count integer,
  add column if not exists u_turn_count integer,
  add column if not exists hard_accel_count integer,
  add column if not exists hard_brake_count integer,
  add column if not exists overspeed_s integer,
  add column if not exists overspeed_count integer;
