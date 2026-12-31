# Leafglide 官网

[中文首页](https://leafglide.app/) · [English](https://leafglide.app/en/) · [快速查看专题](https://leafglide.app/quick-look/) · [开发工作流专题](https://leafglide.app/workflow/) · [使用指南](https://leafglide.app/guide/) · [llms.txt](https://leafglide.app/llms.txt)

## 本地预览

在本目录使用 Node.js 24.5 以上版本和 npm。预览服务器另需 Python 3。

```sh
npm ci
npm test
npm run preview
```

浏览器打开 <http://127.0.0.1:4173/>。修改后重新构建并刷新浏览器。构建只写入本目录的 `dist/`，与仓库根目录下的 macOS 应用构建产物分开。

## 内容、多语言与 SEO / GEO

- `build.mjs` 结合 `locales.mjs` 与 `topics.mjs`，生成 **20 种语言的首页与使用指南**（共 40 页）、**中英双语高意图专题着陆页**（`/quick-look/`、`/workflow/` 等 4 页）、带 `xhtml:link` 多语言集群的 `sitemap.xml`，以及面向生成式搜索引擎的 `/llms.txt` 与 `/llms-full.txt`。
- 各语种指南直接读取 `Resources/使用指南.md`、`Resources/Getting Started.md` 与 `Resources/<lang>.lproj/Guide.md`；交互试读栏按钮复用 `Resources/<lang>.lproj/Leafglide.json` 中的应用译文。
- 页面自动内联随版本号同步的 Schema.org JSON-LD（`SoftwareApplication`、`FAQPage`、`TechArticle`、`HowTo`、`BreadcrumbList`），试读样本文本通过 `data-nosnippet` 与非标题节点隔离，避免稀释页面核心主题。
- 下载地址按 `Scripts/bundle.py` 中的版本号生成，指向 GitHub Release 中的通用版 DMG。先发布对应版本和校验文件，再运行 `npm run verify-release` 检查可下载性。官网按部署时的版本提供下载，发布新版本后需重新部署。
- 网站直接使用 `docs/icon.png`。线性图标来自 Lucide，许可随网站发布在 `/lucide-license.txt`。品牌图标来自 Simple Icons。两幅插画和分享图的来源见 [素材说明](ARTWORK.md)。

## 发布

使用有权访问 leafglide.app 的 Cloudflare 账号。在本目录完成首次登录后部署。

```sh
npx cf auth login
npm test
npm run deploy
```

`cloudflare.config.ts` 中的 `leafglide-website` 是纯静态 Worker，只发布 `website/dist/`。现有区域级重定向规则独立于应用部署，匹配 www.leafglide.app 和主域名的 HTTP 请求，返回 301 到 https://leafglide.app 并保留路径和查询参数。请确保 Cloudflare 控制台 `Security → Bots` 未拦截 `OAI-SearchBot`、`ClaudeBot`、`PerplexityBot` 等已验证的 AI 搜索爬虫。

发布后可运行 `npm run verify-live` 检查线上版本、多语言页面、站点地图、`llms.txt`、IndexNow 密钥文件、重定向和错误页。`npm run deploy` 会在部署完成后自动调用 `npm run indexnow` 将全站 URL 推送至 IndexNow（Bing / ChatGPT Search 等）。
