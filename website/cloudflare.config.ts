import { defineConfig } from "cf/config"

export default defineConfig({
  worker: {
    name: "leafglide-website",
    compatibilityDate: "2026-12-31",
    domains: ["leafglide.app", "www.leafglide.app"],
    workersDev: false,
    assets: { notFoundHandling: "404-page" },
    observability: { enabled: true, traces: { enabled: true } },
  },
})
