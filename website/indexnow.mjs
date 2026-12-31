import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

process.chdir(import.meta.dirname)
const host = 'leafglide.app'
const site = `https://${host}`
const key = 'a0a494f17c0047cd84b08d7fe145ccd1'
const keyFile = readFileSync(`dist/${key}.txt`, 'utf8').trim()
assert.equal(keyFile, key, 'IndexNow key file content mismatch')

const sitemap = readFileSync('dist/sitemap.xml', 'utf8')
const pageUrls = [...sitemap.matchAll(/<loc>(https:\/\/leafglide\.app\/[^<]*)<\/loc>/g)].map(m => m[1])
const urlList = [...new Set([...pageUrls, `${site}/llms.txt`, `${site}/llms-full.txt`, `${site}/sitemap.xml`])]

const response = await fetch('https://api.indexnow.org/indexnow', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json; charset=utf-8' },
  body: JSON.stringify({
    host,
    key,
    keyLocation: `${site}/${key}.txt`,
    urlList,
  }),
  signal: AbortSignal.timeout(30000),
})

assert.ok(
  response.status === 200 || response.status === 202,
  `IndexNow submission returned HTTP ${response.status}: ${await response.text()}`
)
console.log(`Submitted ${urlList.length} URLs to IndexNow (HTTP ${response.status}).`)
