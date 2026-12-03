// 把管理后台(admin/index.html)部署到 Supabase 公开存储桶,得到公网地址
// 用法: node backend/scripts/deploy-admin.mjs
import { createClient } from '@supabase/supabase-js';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const env = Object.fromEntries(
  readFileSync(new URL('../.env', import.meta.url), 'utf8')
    .split('\n')
    .filter((l) => l.includes('='))
    .map((l) => {
      const i = l.indexOf('=');
      return [l.slice(0, i).trim(), l.slice(i + 1).trim()];
    })
);
const url = env.SUPABASE_URL;
const key = env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !key) {
  console.error('缺少 SUPABASE_URL 或 SUPABASE_SERVICE_ROLE_KEY');
  process.exit(1);
}

const sb = createClient(url, key, { auth: { persistSession: false } });
const BUCKET = 'admin-site';
const CONTENT_TYPE = 'text/html; charset=utf-8';

const { data: buckets } = await sb.storage.listBuckets();
if (!buckets?.some((b) => b.name === BUCKET)) {
  const { error } = await sb.storage.createBucket(BUCKET, { public: true });
  if (error) {
    console.error('创建桶失败:', error.message);
    process.exit(1);
  }
  console.log('已创建公开桶', BUCKET);
} else {
  console.log('桶已存在');
}

const html = readFileSync(
  new URL('../../admin/index.html', import.meta.url),
  'utf8'
);
// Node 环境不会可靠地从 Blob.type 推导 Storage 的 Content-Type，必须显式传入
const blob = new Blob([html], { type: CONTENT_TYPE });
let { error } = await sb.storage.from(BUCKET).upload('index.html', blob, {
  upsert: true,
  cacheControl: '60',
  contentType: CONTENT_TYPE,
});
if (error) {
  console.error('上传失败:', error.message);
  process.exit(1);
}

const { data } = sb.storage.from(BUCKET).getPublicUrl('index.html');
// CDN 会按旧的 cache-control 缓存一段时间；带版本参数可立即读到最后一次上传的内容
const versioned = `${data.publicUrl}?v=${Date.now()}`;
console.log('后台公网地址:', data.publicUrl);
console.log('立即生效地址(带版本参数):', versioned);
const { data: info } = await sb.storage.from(BUCKET).info('index.html');
console.log('对象完整元数据:', JSON.stringify(info));
