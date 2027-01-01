import { bindings, defineConfig } from "cf/config"
import * as entrypoint from "./worker.mjs" with { type: "cf-worker" }

const id = process.env.ANIMIUS_D1_ID
if (!id) throw Error("Set ANIMIUS_D1_ID to the dedicated Animius database")
export default defineConfig({
  worker: {
    name: "animius-sync",
    compatibilityDate: "2027-01-01",
    entrypoint,
    observability: { enabled: true, logs: { enabled: true }, traces: { enabled: true, headSamplingRate: 0.01 } },
    env: { DB: bindings.d1({ id }) }
  }
})
