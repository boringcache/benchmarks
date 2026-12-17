const { appendFileSync } = require('node:fs')
const { GITHUB_STATE, BENCH_PHASE, BENCH_CASE, BORINGCACHE_OBSERVABILITY_JSONL_PATH } = process.env
appendFileSync(GITHUB_STATE, `phase=${BENCH_PHASE}\ncase=${BENCH_CASE}\ntrace=${BORINGCACHE_OBSERVABILITY_JSONL_PATH}\n`)
