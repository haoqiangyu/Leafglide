# Leafglide Website (`leafglide.app`) — AI Agent Rules (SEO, GEO & i18n)

Whenever modifying anything under `website/` (or updating website links in `README.md` / `docs/README.*.md`), enforce all rules below and run `cd website && npm test` before finishing.

## 1. Architecture & Single Source of Truth
- **Pure static build**: `build.mjs` compiles 20 localized homepages + 20 localized user guides (`locales.mjs` + `../Resources/`), bilingual high-intent topic pages (`topics.mjs`), `sitemap.xml`, `/llms.txt`, and `/llms-full.txt` into `website/dist/` (separate from root macOS app `dist/`).
- **Version sync**: App version and Universal DMG URL are derived automatically from `../Scripts/bundle.py` (`CFBundleShortVersionString`). Never hardcode version numbers or DMG filenames in templates.
- **CLI choice**: This project uses `cloudflare.config.ts` (`cf` CLI), NOT Wrangler. Do not add `wrangler.toml` / `wrangler.jsonc`.

## 2. Technical SEO Invariants
- **URL stability**: Never rename or delete existing published routes (`/`, `/en/`, `/<locale>/`, `.../guide/`, `/quick-look/`, `/en/quick-look/`, `/workflow/`, `/en/workflow/`) without configuring a `301` redirect in `public/_redirects` or Cloudflare Rules.
- **Heading & Demo isolation**:
  - Every page must have **exact one `<h1>`** carrying core product/intent entities.
  - The interactive stargazing sample (`reader()` in `build.mjs`) must NEVER use `<article>` or `<h1..h6>` tags (use `.demo-h2` / `.demo-h3` `<div>`s) and must keep `data-nosnippet` on `.note`, `.chapters`, and `.raw` so sample prose never pollutes search snippets.
- **Internationalization (`hreflang` & RTL)**:
  - Keep all 20 languages in `locales.mjs` aligned with `../Resources/Languages.json` and `../Resources/<lang>.lproj/Leafglide.json`.
  - `hreflang="x-default"` must ALWAYS point to the English URL (`https://leafglide.app/en/...`), never `/`.
  - Arabic (`ar`) and Urdu (`ur`) require `dir="rtl"` on `<html>`; use CSS logical properties (`margin-inline`, `inset-inline-end`, `text-align: start`) in `public/style.css` so RTL layouts never break.
- **Structured Data (JSON-LD)**:
  - Keep `@graph` JSON-LD valid and synced on every page (`WebSite` + `SoftwareApplication` + `FAQPage` on homepages; `TechArticle` + `BreadcrumbList` on guides; plus `HowTo` + `FAQPage` on topic pages).

## 3. GEO (Generative Engine Optimization) Invariants
- **Crawlable facts over vague slogans**: When adding new app features to landing pages, lead with verifiable specs (supported file extensions, exact keyboard shortcuts like `⇧⌘F` / `⌥⌘L` / `⌥⌘R` / `⇧⌘E`, byte thresholds like `>32 MiB`, offline/privacy guarantees, and explicit boundaries such as read-only design).
- **Keep critical text outside hidden containers**: Primary install commands (`brew install --cask haoqiangyu/tap/leafglide`) and core comparison facts must remain rendered in visible static HTML (not trapped solely inside closed `<dialog>` elements or client-only JS), because RAG/AI extractors strip `<dialog>` and `[hidden]` nodes.
- **Sync `/llms.txt` and `/llms-full.txt`**: Whenever adding a major feature, new topic page, or new language, update the `llmsTxt` / `llmsFullTxt` generator in `build.mjs` so AI search engines get accurate, zero-hallucination specs.
- **AI Crawlers**: Keep `public/robots.txt` permissive for search and AI search bots (`OAI-SearchBot`, `ChatGPT-User`, `GPTBot`, `ClaudeBot`, `PerplexityBot`, `Google-Extended`, `Applebot-Extended`).

## 4. CSP, Analytics & IndexNow Invariants
- **Strict CSP (`public/_headers`)**: `Content-Security-Policy` uses `default-src 'self'` with `script-src 'self' https://static.cloudflareinsights.com` and `connect-src 'self' https://cloudflareinsights.com`.
  - **NEVER add inline `style="..."` attributes or inline executable `<script>` tags** (they will be blocked by CSP; `<script type="application/ld+json">` data blocks are fine). Put all styles in `public/style.css` and executable scripts in `public/site.js`.
  - If introducing a new external script/media origin, whitelist it in `public/_headers` first.
- **Cloudflare Web Analytics**: Keep the `beacon.min.js` tag (`token: b759435d711546f89c6fa0e55112ae04`) in `build.mjs` and `public/404.html` (`auto_install` is disabled in Cloudflare dashboard to prevent double counting on Workers Static Assets).
- **IndexNow**: Keep `public/a0a494f17c0047cd84b08d7fe145ccd1.txt` intact. `npm run deploy` automatically runs `npm run indexnow` (`indexnow.mjs`) to push all URLs from `sitemap.xml` plus `llms.txt` / `llms-full.txt`.

## 5. Mandatory Verification Before & After Deploy
1. Local gate: `cd website && npm test` (runs `build.mjs`, syntax-checks `site.js` & `indexnow.mjs`, and runs `verify.mjs` across all pages).
2. If editing `../README.md` or `../docs/README.*.md`, preserve `<!-- languages -->` markers and `../Resources/...` links required by `python3 Scripts/localizations.py check`.
3. Production verification after deploy: `cd website && npm run verify-live`.
