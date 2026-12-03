// 后台 schema 审计：确认 App 用到的表 / RPC 在云端真实存在，且私有表对 anon 不可见。
// 用法: cd backend/scripts && node --env-file=../.env schema-audit.mjs
import { createClient } from '@supabase/supabase-js';
import { readFileSync } from 'node:fs';

const url = process.env.SUPABASE_URL;
const anonKey = process.env.SUPABASE_ANON_KEY;
const svcKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !anonKey || !svcKey) {
  console.error('缺少 SUPABASE_URL / SUPABASE_ANON_KEY / SUPABASE_SERVICE_ROLE_KEY');
  process.exit(1);
}

const svc = createClient(url, svcKey, { auth: { persistSession: false } });
const anon = createClient(url, anonKey, { auth: { persistSession: false } });

let bad = 0;
const check = (name, ok, extra = '') => {
  if (ok) console.log(`  ✓ ${name}`);
  else { bad += 1; console.error(`  ✗ ${name}${extra ? ` → ${extra}` : ''}`); }
};

// App 里出现过的所有表（ios/WELLWAY 内 .from("...") 去重）
const tables = [
  'badges', 'brands', 'checkpoints', 'feedback', 'incident_reports',
  'models', 'profiles', 'ride_checkins', 'ride_points', 'ride_presence',
  'ride_records', 'route_favorites', 'routes', 'user_badges', 'vehicles',
];

// App 里出现过的所有 RPC，参数用最小合法值
const rpcs = {
  count_route_riders_today: {},
  moto_rule: { p_city_code: '110100' },
  rider_count_to_dest: { p_dest_lat: 39.9042, p_dest_lon: 116.4074, p_radius_m: 1000 },
  riders_nearby: { p_lat: 39.9042, p_lon: 116.4074, p_bearing: 0, p_radius_m: 1000 },
  riders_on_route: { p_route_id: 1 },
};

// 必须对 anon 不可见（或至少读不到数据）的私有表
const privateTables = ['profiles', 'incident_reports', 'ride_records', 'vehicles'];

console.log('后台 schema 审计\n');

console.log('表');
for (const t of tables) {
  const { error } = await svc.from(t).select('*').limit(1);
  check(t, !error, error?.message ?? '');
}

console.log('\nRPC');
for (const [fn, args] of Object.entries(rpcs)) {
  const { error } = await svc.rpc(fn, args);
  const missing = !!error && (error.code === 'PGRST202' || /does not exist|could not find/i.test(error.message));
  check(fn, !missing, error?.message ?? '');
}

console.log('\n匿名访问限制');
for (const t of privateTables) {
  const { data, error } = await anon.from(t).select('*').limit(1);
  const limited = !!error || (data?.length ?? 0) === 0;
  check(`anon 读不到 ${t}`, limited, error?.message ?? `读到 ${data?.length ?? 0} 行`);
}

console.log('\n存储桶');
{
  const { data: buckets, error } = await svc.storage.listBuckets();
  const ids = new Set((buckets ?? []).map((b) => b.id));
  check('storage.listBuckets', !error, error?.message ?? '');
  for (const b of ['avatars', 'vehicle-photos', 'route-images', 'catalog-images', 'admin-site']) {
    check(`桶 ${b} 存在`, ids.has(b), [...ids].join(', ') || '无桶');
  }
}

console.log('\n路线图片');
{
  const { data: routes, error } = await svc
    .from('routes')
    .select('id, name, is_active, cover_image_url, map_url')
    .order('id');
  check('读取路线图片字段', !error, error?.message ?? '');

  if (!error) {
    const base = url.replace(/\/+$/, '');
    const imageUrl = (raw) => {
      const value = String(raw ?? '').trim();
      if (!value) return null;
      if (/^https?:\/\//i.test(value)) return value;
      const key = (value.startsWith('route-images/') ? value : `route-images/${value}`)
        .replace(/^\/+|\/+$/g, '');
      return `${base}/storage/v1/object/public/${key}`;
    };

    let configured = 0;
    let empty = 0;
    for (const route of routes ?? []) {
      for (const field of ['cover_image_url', 'map_url']) {
        const raw = route[field];
        if (!raw) {
          empty += 1;
          continue;
        }
        configured += 1;
        const target = imageUrl(raw);
        if (!target) {
          check(`路线 ${route.id} ${field} 地址可解析`, false, String(raw).slice(0, 120));
          continue;
        }

        let status = 0;
        let contentType = '';
        let detail = '';
        try {
          const res = await fetch(target, {
            method: 'HEAD',
            cache: 'no-store',
            signal: AbortSignal.timeout(15000),
          });
          status = res.status;
          contentType = res.headers.get('content-type') ?? '';
          detail = `HTTP ${status}${contentType ? ` ${contentType}` : ''}`;
        } catch (err) {
          detail = err?.message ?? String(err);
        }
        const ok = status >= 200 && status < 400 && (!contentType || /^image\//i.test(contentType));
        check(`路线 ${route.id}「${route.name}」${field} 可访问`, ok, detail);
      }
    }
    console.log(`     已配置 ${configured} 个；空值 ${empty} 个（App 使用内置线稿兜底）`);
  }
}

console.log('\n存储读写(真实账号)');
{
  // 1x1 透明 PNG
  const png = Buffer.from(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    'base64',
  );
  const user = createClient(url, anonKey, { auth: { persistSession: false } });
  const { data: signed, error: signErr } = await user.auth.signInAnonymously();
  check('存储测试账号登录', !signErr && !!signed?.user, signErr?.message ?? '');
  const uid = signed?.user?.id;

  if (uid) {
    for (const bucket of ['avatars', 'vehicle-photos']) {
      const path = `${uid}/audit.png`;
      const up = await user.storage.from(bucket).upload(path, png, { contentType: 'image/png', upsert: true });
      check(`${bucket} 本人可上传`, !up.error, up.error?.message ?? '');
      const down = await user.storage.from(bucket).download(path);
      check(`${bucket} 本人可下载`, !down.error && !!down.data, down.error?.message ?? '');
      const rm = await user.storage.from(bucket).remove([path]);
      check(`${bucket} 本人可删除`, !rm.error, rm.error?.message ?? '');
    }

    const avatarPath = `${uid}/audit.png`;
    await user.storage.from('avatars').upload(avatarPath, png, { contentType: 'image/png', upsert: true });
    const { error: profileErr } = await user.from('profiles').update({ avatar_url: avatarPath }).eq('id', uid);
    check('profiles.avatar_url 可写', !profileErr, profileErr?.message ?? '');
    await user.storage.from('avatars').remove([avatarPath]);

    const { error: delErr } = await svc.auth.admin.deleteUser(uid);
    check('存储测试账号已清理', !delErr, delErr?.message ?? '');
  }
}

console.log('\n管理后台 RPC');
{
  const calls = [
    ['admin_dashboard_stats', {}],
    ['admin_list', {}],
    ['admin_grant', { p_email: 'audit-missing-user@example.invalid' }],
    ['admin_revoke', { p_email: 'audit-missing-user@example.invalid' }],
  ];
  for (const [fn, args] of calls) {
    const { error } = await svc.rpc(fn, args);
    const missing = !!error && error.code === 'PGRST202' && /could not find|does not exist/i.test(error.message);
    check(fn, !missing, error?.message ?? '');
  }
}

console.log('\n写入链路');
{
  const { data: signed, error: signErr } = await anon.auth.signInAnonymously();
  const uid = signed?.user?.id;
  check('写入测试账号登录', !signErr && !!uid, signErr?.message ?? '');
  if (uid) {
    // App 内所有反馈入口都在登录后(匿名会话)，因此按 authenticated 验证
    const { data: fb, error: fbErr } = await anon
      .from('feedback')
      .insert({ user_id: uid, content: 'schema 审计测试，自动清理', app_version: 'audit' })
      .select('id')
      .maybeSingle();
    check('本人可提交反馈', !fbErr && !!fb?.id, fbErr?.message ?? '');
    if (fb?.id) {
      const { error: cleanupErr } = await svc.from('feedback').delete().eq('id', fb.id);
      check('反馈测试数据已清理', !cleanupErr, cleanupErr?.message ?? '');
    }

    // 路线收藏：本人可收藏 / 可读 / 可取消
    const { data: route } = await svc.from('routes').select('id').limit(1).maybeSingle();
    if (route?.id) {
      const { error: favErr } = await anon.from('route_favorites').insert({ user_id: uid, route_id: route.id });
      check('路线收藏可写入', !favErr, favErr?.message ?? '');
      const { data: mine, error: readErr } = await anon.from('route_favorites').select('route_id').eq('user_id', uid);
      check('本人可读自己的收藏', !readErr && (mine?.length ?? 0) === 1, readErr?.message ?? `读到 ${mine?.length ?? 0} 条`);
      const { error: unfavErr } = await anon.from('route_favorites').delete().eq('user_id', uid).eq('route_id', route.id);
      check('路线收藏可取消', !unfavErr, unfavErr?.message ?? '');
    }
    await svc.auth.admin.deleteUser(uid);
  }
}

console.log('\n管理后台页面');
{
  const local = readFileSync(new URL('../../admin/index.html', import.meta.url));

  // 正式入口：GitHub Pages（Supabase Storage 会把 text/html 强制降级为 text/plain，不能直接渲染）
  const pageUrl = (process.env.ADMIN_PAGE_URL ?? 'https://yangzheng888666.github.io/WELLWAY01/admin/index.html')
    .replace(/\/+$/, '');
  let online = null;
  try {
    const res = await fetch(`${pageUrl}?v=${Date.now()}`, { cache: 'no-store', signal: AbortSignal.timeout(20000) });
    const contentType = (res.headers.get('content-type') ?? '').toLowerCase();
    online = Buffer.from(await res.arrayBuffer());
    check('后台页面可公开访问', res.ok, `HTTP ${res.status}`);
    check('后台页面 MIME 为 HTML', contentType.startsWith('text/html') && contentType.includes('charset=utf-8'), contentType || '缺少 Content-Type');
    check('公网返回最新内容', res.ok && online.equals(local), `线上 ${online.length}B / 本地 ${local.length}B`);
  } catch (err) {
    check('后台页面可公开访问', false, err?.message ?? String(err));
  }

  // 内容镜像：对象与本地一致即可；该地址在浏览器中只会显示源码
  const { data: buckets } = await svc.storage.listBuckets();
  const hasBucket = (buckets ?? []).some((b) => b.id === 'admin-site');
  check('镜像桶 admin-site 存在', hasBucket, '未创建，执行 deploy-admin.mjs');
  if (hasBucket) {
    const obj = await svc.storage.from('admin-site').download('index.html');
    check('镜像对象与本地一致', !obj.error && Buffer.from(await obj.data.arrayBuffer()).equals(local), obj.error?.message ?? '内容不一致，执行 deploy-admin.mjs');
    console.log('     （admin-site 仅作内容备份，浏览请用上面的 Pages 地址）');
  }
}

console.log(`\n结果:${bad === 0 ? '全部通过' : `${bad} 项异常`}`);
process.exit(bad ? 1 : 0);
