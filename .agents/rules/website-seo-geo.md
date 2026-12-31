---
trigger: model_decision
description: SEO, GEO (Generative Engine Optimization), 20-language i18n, CSP security headers, Analytics, and IndexNow rules whenever editing or deploying the official website (website/) or updating website links in README files.
---

# Official Website (`website/`) SEO & GEO Rules

Before editing, building, or deploying anything in `website/` (or modifying `leafglide.app` links in `README.md` / `docs/README.*.md`), read and follow every constraint in `website/AGENTS.md`:

- **Single source of truth**: Update copy/languages in `website/locales.mjs`, topic landing pages in `website/topics.mjs`, and HTML/JSON-LD/`llms.txt`/`sitemap.xml` generation in `website/build.mjs`.
- **Strict CSP**: Never emit inline `style="..."` attributes or inline executable JS (`public/_headers` enforces `default-src 'self'`).
- **SEO & GEO hygiene**: Keep exactly one `<h1>` per page, `hreflang="x-default"` pointing to `/en/...`, `data-nosnippet` + non-heading tags inside the interactive stargazing preview, visible static HTML for `brew install` and comparison tables, and synced `/llms.txt` + `/llms-full.txt`.
- **Analytics & IndexNow**: Preserve Cloudflare Web Analytics beacon (`b759435d711546f89c6fa0e55112ae04`), IndexNow key file (`public/a0a494f17c0047cd84b08d7fe145ccd1.txt`), and run `cd website && npm test` (plus `npm run verify-live` after deployment).
