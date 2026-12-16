# WELLWAY 官网

纯静态官网，包含 `index.html`（首页）、`privacy.html`（隐私政策）、`terms.html`（用户协议）。

> 2026-12-16 官网改版：参考 Dropset 的暗色高对比风格，采用巨型中文排版、大留白、Bento 圆角卡片和巨型页脚 CTA。
> 首页已替换为当前品牌图标、最新 App 界面截图与预设拟人头像，资源位于 `assets/app-icon.png`、`assets/screens/`、`assets/avatars/`、`assets/bike.png`。
> 页面动效仅使用原生 CSS 与 `IntersectionObserver`，无外部 CDN 依赖，并支持 `prefers-reduced-motion`。

## 本地预览

```bash
cd website && python3 -m http.server 8000
# 打开 http://localhost:8000
```

## 上架前必改（TODO 标记）

搜索 `TODO`，共 3 类，均在 `index.html`：

1. App Store 下载链接（3 处）→ 替换为 App Store 真实短链
2. 联系邮箱 `contact@wellway.app` → 替换为真实邮箱
3. 页脚 ICP 备案号 → 备案通过后填写

## 部署到 Cloudflare Pages（推荐，免费）

```bash
cd website
npx wrangler pages deploy . --project-name wellway
```

或网页操作：Cloudflare 控制台 → Workers & Pages → Create → Pages → 上传 `website/` 目录。
备案通过后：域名 → 添加自定义域 `wellway.cn`（CNAME `wellway.pages.dev`）。

## 部署到阿里云 OSS（备案用，备案时域名需指向大陆服务器）

1. 阿里云控制台 → 对象存储 OSS → 创建 Bucket（地域选大陆，如华东 1），开通「静态网站托管」
2. 把 `website/` 下所有文件上传到 Bucket 根目录
3. 域名管理 → 绑定 `wellway.cn` → 云解析添加 CNAME 指向 Bucket 外网域名
4. 提交 ICP 备案

## 页面清单

| 路径 | 说明 |
|------|------|
| `/` | 官网首页 |
| `/privacy.html` | 个人信息处理规则（隐私政策） |
| `/terms.html` | 用户服务协议 |
