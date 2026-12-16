-- 后台运营模块：管理员只读查看用户、骑行与徽章数据
-- ride_records / user_badges / vehicles 默认只能读取本人数据，
-- 这里补一条管理员 select 策略，供后台「骑行记录」「徽章发放」使用。

drop policy if exists "profiles_admin_select" on public.profiles;
create policy "profiles_admin_select" on public.profiles
for select to authenticated
using (public.is_admin());

drop policy if exists "rides_admin_select" on public.ride_records;
create policy "rides_admin_select" on public.ride_records
for select to authenticated
using (public.is_admin());

drop policy if exists "user_badges_admin_select" on public.user_badges;
create policy "user_badges_admin_select" on public.user_badges
for select to authenticated
using (public.is_admin());

drop policy if exists "vehicles_admin_select" on public.vehicles;
create policy "vehicles_admin_select" on public.vehicles
for select to authenticated
using (public.is_admin());

-- 路线收藏 / 打卡明细 / 行程计划：仅补充管理员只读策略，不改变用户本人读写逻辑
drop policy if exists "route_favorites_admin_select" on public.route_favorites;
create policy "route_favorites_admin_select" on public.route_favorites
for select to authenticated
using (public.is_admin());

drop policy if exists "ride_checkins_admin_select" on public.ride_checkins;
create policy "ride_checkins_admin_select" on public.ride_checkins
for select to authenticated
using (public.is_admin());

drop policy if exists "trip_plans_admin_select" on public.trip_plans;
create policy "trip_plans_admin_select" on public.trip_plans
for select to authenticated
using (public.is_admin());
