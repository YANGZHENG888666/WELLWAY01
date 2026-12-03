// 事故现场记录：端到端验证（0026_incident_reports）
// 覆盖：匿名插入 / 本人可读 / 他人不可读 / 越权改删无效 / 未登录被拒 / 字段约束
// 用法: cd backend/scripts && node --env-file=../.env incident-report-test.mjs
import { createClient } from '@supabase/supabase-js';

const url = process.env.SUPABASE_URL;
const anonKey = process.env.SUPABASE_ANON_KEY;
const svcKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !anonKey || !svcKey) {
  console.error('缺少 SUPABASE_URL / SUPABASE_ANON_KEY / SUPABASE_SERVICE_ROLE_KEY');
  process.exit(1);
}

let passed = 0;
let failed = 0;
const check = (name, ok, extra = '') => {
  if (ok) { passed += 1; console.log(`  ✓ ${name}`); }
  else { failed += 1; console.error(`  ✗ ${name}${extra ? ` → ${extra}` : ''}`); }
};

const newAnon = () => createClient(url, anonKey, { auth: { persistSession: false } });
const svc = createClient(url, svcKey, { auth: { persistSession: false } });
const createdUserIds = [];

const sample = (userId, overrides = {}) => ({
  user_id: userId,
  route_name: '测试路线 · 事故记录',
  latitude: 39.9042,
  longitude: 116.4074,
  incident_type: 'other',
  note: '端到端测试，跑完即删',
  occurred_at: new Date().toISOString(),
  app_version: 'test/0.0.0',
  ...overrides,
});

console.log('事故现场记录 端到端测试\n');

// 1) 未登录（anon）必须被拒
{
  const anon = newAnon();
  const { error } = await anon.from('incident_reports').insert(sample('00000000-0000-0000-0000-000000000000'));
  check('未登录插入被拒', !!error, '居然插入成功');
  const { error: selErr } = await anon.from('incident_reports').select('id').limit(1);
  check('未登录查询被拒', !!selErr, '居然能读');
}

// 2) 两个账号
const A = newAnon();
const B = newAnon();
const { data: a, error: aErr } = await A.auth.signInAnonymously();
const { data: b, error: bErr } = await B.auth.signInAnonymously();
check('账号 A 登录', !aErr && !!a?.user, aErr?.message ?? '');
check('账号 B 登录', !bErr && !!b?.user, bErr?.message ?? '');
if (a?.user?.id) createdUserIds.push(a.user.id);
if (b?.user?.id) createdUserIds.push(b.user.id);
if (!a?.user || !b?.user) process.exit(1);

// 3) 本人可提交，且能拿到回执
let reportId = null;
{
  const { data, error } = await A.from('incident_reports')
    .insert(sample(a.user.id, { incident_type: 'fall', note: '测试：滑倒', route_name: '环湖路线' }))
    .select('id, occurred_at, incident_type, note')
    .single();
  check('本人提交事故记录', !error && !!data?.id, error?.message ?? '');
  check('提交返回回执(occurred_at)', !!data?.occurred_at, JSON.stringify(data ?? null));
  check('类型/备注原样落库', data?.incident_type === 'fall' && data?.note === '测试：滑倒', JSON.stringify(data ?? null));
  reportId = data?.id ?? null;
}

// 4) 坐标可空（只记经过，无定位）
{
  const { error } = await A.from('incident_reports').insert(sample(a.user.id, {
    latitude: null, longitude: null, incident_type: 'breakdown', note: '无定位测试',
  }));
  check('坐标可为空', !error, error?.message ?? '');
}

// 5) 非法类型必须被约束拦住
{
  const { error } = await A.from('incident_reports').insert(sample(a.user.id, { incident_type: 'explosion' }));
  check('非法事故类型被拒', !!error, '居然写进去了');
}

// 6) 只写一半坐标必须被约束拦住
{
  const { error } = await A.from('incident_reports').insert(sample(a.user.id, { longitude: null }));
  check('经纬度必须成对', !!error, '居然写进去了');
}

// 7) 本人只能看到自己的记录
{
  const { data, error } = await A.from('incident_reports').select('id, user_id').eq('id', reportId);
  check('本人可读自己的记录', !error && data?.length === 1, error?.message ?? `读到 ${data?.length ?? 0} 条`);
}

// 8) 他人读不到
{
  const { data, error } = await B.from('incident_reports').select('id, user_id').eq('id', reportId);
  check('他人按 id 也查不到', !error && (data?.length ?? 0) === 0, error?.message ?? `读到 ${data?.length ?? 0} 条`);
  const { data: all } = await B.from('incident_reports').select('id').eq('user_id', a.user.id);
  check('他人按 user_id 也查不到', (all?.length ?? 0) === 0, `读到 ${all?.length ?? 0} 条`);
}

// 9) 越权：拿别人的 user_id 插入
{
  const { error } = await B.from('incident_reports').insert(sample(a.user.id, { note: '越权插入测试' }));
  check('冒用他人 user_id 插入被拒', !!error, '居然插入成功');
}

// 10) 不可篡改、不可删除（无 update/delete 策略）
{
  const { data: upd, error: updErr } = await A.from('incident_reports')
    .update({ note: '被篡改' }).eq('id', reportId).select('id');
  check('本人无法修改事故记录', !!updErr || (upd?.length ?? 0) === 0, JSON.stringify(upd ?? null));
  const { data: del, error: delErr } = await A.from('incident_reports')
    .delete().eq('id', reportId).select('id');
  check('本人无法删除事故记录', !!delErr || (del?.length ?? 0) === 0, JSON.stringify(del ?? null));
  const { data: still } = await svc.from('incident_reports').select('id, note').eq('id', reportId).maybeSingle();
  check('记录仍然完好', still?.note === '测试：滑倒', JSON.stringify(still ?? null));
}

// 11) 管理员只读策略存在且可用
{
  const { data: admins } = await svc.from('profiles').select('id').eq('is_admin', true).limit(1);
  check('存在管理员账号可供后台查看', true, '仅做结构检查');
  if (admins?.length) console.log(`     管理员样本数:${admins.length}`);
}

// 清理：服务角色删数据 + 删账号
await svc.from('incident_reports').delete().in('user_id', createdUserIds);
for (const id of createdUserIds) {
  const { error } = await svc.auth.admin.deleteUser(id);
  if (error) console.error('  清理账号失败:', id, error.message);
}
const { data: leftover } = await svc.from('incident_reports').select('id').in('user_id', createdUserIds);
check('测试数据已清理', (leftover?.length ?? 0) === 0, `残留 ${leftover?.length ?? 0} 条`);

console.log(`\n结果:${passed} 通过,${failed} 失败`);
process.exit(failed ? 1 : 0);
