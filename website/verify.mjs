import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { LOCALES } from './locales.mjs'
import { TOPICS } from './topics.mjs'

process.chdir(import.meta.dirname)
const site = 'https://leafglide.app'
const indexNowKey = 'a0a494f17c0047cd84b08d7fe145ccd1'
const cfAnalyticsToken = 'b759435d711546f89c6fa0e55112ae04'
const install = 'brew install --cask haoqiangyu/tap/leafglide'
const read = path => readFileSync(`dist${path}`, 'utf8')

const homePages = LOCALES.map(l => (l.slug ? `/${l.slug}/` : '/'))
const guidePages = homePages.map(p => `${p}guide/`)
const topicPages = []
for (const key of Object.keys(TOPICS)) {
  topicPages.push(`/${TOPICS[key]['zh-Hans'].slug}`)
  topicPages.push(`/en/${TOPICS[key].en.slug}`)
}
const pages = [...homePages, ...guidePages, ...topicPages]
assert.equal(pages.length, 44, `Expected 44 total pages, got ${pages.length}`)

const index = read('/index.html')
const download = index.match(/href="(https:\/\/github\.com\/haoqiangyu\/Leafglide\/releases\/download\/v([\d.]+)\/[^"]+\.dmg)"/)
assert.ok(download, 'Missing Universal DMG download link on root homepage')
const [ , downloadUrl, version ] = download
const sitemap = read('/sitemap.xml')
const robots = read('/robots.txt')
const page404 = read('/404.html')
const llms = read('/llms.txt')
const llmsFull = read('/llms-full.txt')

// Verify robots.txt, 404.html, IndexNow key, Web Analytics CSP, llms.txt & llms-full.txt
assert.equal(read(`/${indexNowKey}.txt`).trim(), indexNowKey)
const headersFile = read('/_headers')
assert.ok(headersFile.includes('https://static.cloudflareinsights.com') && headersFile.includes('https://cloudflareinsights.com'))
assert.ok(page404.includes(cfAnalyticsToken))
assert.ok(robots.includes(`Sitemap: ${site}/sitemap.xml`))
assert.ok(robots.includes('OAI-SearchBot') && robots.includes('PerplexityBot') && robots.includes('ClaudeBot'))
assert.ok(page404.includes('<meta name="robots" content="noindex">'))
for (const doc of [llms, llmsFull]) {
  assert.ok(doc.includes(`v${version}`), 'llms output out of sync with app version')
  assert.ok(doc.includes(downloadUrl), 'llms output missing direct DMG URL')
  assert.ok(doc.includes(install), 'llms output missing Homebrew command')
}
assert.ok(llmsFull.length > llms.length + 15000, 'llms-full.txt should embed full manuals')
for (const home of homePages) {
  assert.ok(llms.includes(`${site}${home}`), `llms.txt missing localized homepage ${home}`)
}

for (const path of pages) {
  const html = read(path + 'index.html')
  const isGuide = path.endsWith('/guide/')
  const isTopic = topicPages.includes(path)
  const isLanding = !isGuide && !isTopic

  // Canonical, sitemap & single H1
  assert.ok(html.includes(`<link rel="canonical" href="${site}${path}">`), `Bad canonical on ${path}`)
  assert.ok(sitemap.includes(`<loc>${site}${path}</loc>`), `Missing ${path} in sitemap.xml`)
  assert.equal(html.match(/<h1\b/g)?.length, 1, `Expected single <h1> on ${path}`)

  // Ensure inline style="..." is never introduced (CSP default-src 'self' blocks inline styles)
  assert.ok(!/\sstyle="/.test(html), `Inline style attribute violates CSP on ${path}`)
  assert.ok(html.includes(cfAnalyticsToken), `Missing Cloudflare Web Analytics beacon on ${path}`)
  const withoutScripts = html.replace(/<script\b[^>]*>[\s\S]*?<\/script>/g, '')
  assert.ok(!/&(?![a-zA-Z0-9#]+;)/.test(withoutScripts), `Unescaped ampersand in HTML on ${path}`)

  // Ensure x-default always targets English (/en/...)
  const suffix = isGuide ? 'guide/' : (isTopic ? path.replace(/^\/(?:en\/)?/, '') : '')
  assert.ok(
    html.includes(`<link rel="alternate" hreflang="x-default" href="${site}/en/${suffix}">`),
    `x-default must point to English URL on ${path}`
  )

  // RTL check for Arabic and Urdu
  if (path.startsWith('/ar/') || path.startsWith('/ur/')) {
    assert.ok(html.includes('dir="rtl"'), `Missing dir="rtl" on ${path}`)
  }

  // Landing & topic pages checks: 2 DMG CTAs, static crawlable brew command outside <dialog>
  if (!isGuide) {
    assert.equal(html.split(`href="${downloadUrl}"`).length - 1, 2, `Expected 2 DMG CTA buttons on ${path}`)
    const withoutDialog = html.replace(/<dialog[\s\S]*?<\/dialog>/g, '')
    assert.ok(withoutDialog.includes(install), `Homebrew command must be visible outside <dialog> on ${path}`)
  }

  // Interactive reader demo checks: data-nosnippet and no <h2>-<h4> heading pollution
  if (isLanding) {
    const noteMatch = html.match(/<div class="note prose" data-nosnippet>([\s\S]*?)<\/div>\s*<pre class="raw"/)
    assert.ok(noteMatch, `Interactive preview missing data-nosnippet wrapper on ${path}`)
    assert.ok(!/<h[1-6]\b/i.test(noteMatch[1]), `Interactive preview must not emit <h1-h6> headings on ${path}`)
    assert.equal(
      html.match(/<link rel="alternate" hreflang="/g)?.length,
      LOCALES.length + 1,
      `Expected ${LOCALES.length} language alternates + x-default on ${path}`
    )
  }

  // JSON-LD schema validation
  const ldMatch = html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)
  assert.ok(ldMatch, `Missing JSON-LD on ${path}`)
  const ld = JSON.parse(ldMatch[1])
  assert.equal(ld['@context'], 'https://schema.org')
  const types = new Set(ld['@graph'].map(node => node['@type']))
  assert.ok(types.has('WebSite'), `Missing WebSite schema on ${path}`)
  if (isLanding) {
    assert.ok(types.has('SoftwareApplication') && types.has('FAQPage'), `Missing SoftwareApplication/FAQPage on ${path}`)
  } else if (isTopic) {
    assert.ok(
      types.has('TechArticle') && types.has('HowTo') && types.has('FAQPage') && types.has('BreadcrumbList'),
      `Missing topic schemas on ${path}`
    )
  } else {
    assert.ok(types.has('TechArticle') && types.has('BreadcrumbList'), `Missing guide schemas on ${path}`)
  }

  // Internal link, asset & #anchor integrity
  for (const [, value] of html.matchAll(/(?:href|src|property="og:image" content)="([^"]+)"/g)) {
    const url = new URL(value, site + path)
    if (url.origin !== site) continue
    const file = url.pathname + (url.pathname.endsWith('/') ? 'index.html' : '')
    assert.ok(existsSync('dist' + file), `Missing ${file} referenced from ${path}`)
    if (url.hash) {
      const id = decodeURIComponent(url.hash.slice(1))
      assert.ok(read(file).includes(`id="${id}"`), `Missing anchor ${value} in ${file} (from ${path})`)
    }
  }
}
console.log(`Verified ${pages.length} localized & topic pages, JSON-LD schemas, hreflang clusters, llms.txt, internal links, and sitemap.`)

async function request(url, status = 200) {
  const response = await fetch(url, {
    redirect: status === 301 ? 'manual' : 'follow',
    signal: AbortSignal.timeout(90000),
  })
  assert.equal(response.status, status, `${url} returned ${response.status}`)
  return response
}

if (process.argv.includes('--release')) {
  const digest = (await (await request(downloadUrl + '.sha256')).text()).trim().split(/\s+/)[0]
  const file = await request(downloadUrl)
  const hash = createHash('sha256')
  for await (const chunk of file.body) hash.update(chunk)
  assert.equal(hash.digest('hex'), digest)
  console.log(`Confirmed DMG and SHA-256 for ${downloadUrl}`)
}

if (process.argv.includes('--live')) {
  for (const path of [...pages, '/sitemap.xml', '/llms.txt', '/llms-full.txt', `/${indexNowKey}.txt`, '/style.css', '/site.js']) {
    const live = await request(site + path)
    const expected = read(path + (path.endsWith('/') ? 'index.html' : ''))
    assert.ok((await live.text()) === expected, `Production differs from build at ${path}`)
  }
  const redirect = await request('https://www.leafglide.app/en/guide/?ref=test', 301)
  assert.equal(redirect.headers.get('location'), site + '/en/guide/?ref=test')
  const missing = await request(site + '/test-not-found', 404)
  assert.equal(await missing.text(), read('/404.html'))
  console.log('Confirmed production content, redirect and 404 page.')
}
