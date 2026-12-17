const fs = require('node:fs')
const { STATE_phase: phase, STATE_case: project, STATE_trace: trace } = process.env
const counters = { hits: 0, misses: 0, writes: 0, errors: 0 }
const tools = Object.create(null)
const archives = Object.create(null)
let fresh = 0
const warm = phase === 'warm'
for (const line of fs.readFileSync(trace, 'utf8').split('\n')) {
  if (!line.trim()) continue
  const event = JSON.parse(line)
  const { adapter, lifecycle, proxy } = event
  const counts = event.unit_evidence?.counts
  if (event.operation === 'cache_session_summary' && counts?.scope === 'cargo_units') fresh += counts.up_to_date || 0
  if (!['ci_archive.v1', 'ci_tool_cache.v1'].includes(event.schema)) continue
  if (['error', 'publication_issue', 'start_failed', 'save_failed'].includes(lifecycle.outcome)) counters.errors++
  if (event.schema === 'ci_archive.v1') {
    if (lifecycle.outcome === 'selected') continue
    archives[adapter] ||= []
    archives[adapter].push(lifecycle.outcome)
    continue
  }
  if (lifecycle.outcome !== 'used') continue
  const tool = tools[adapter] ||= { hits: 0, misses: 0, writes: 0, errors: 0 }
  for (const key of Object.keys(counters)) {
    tool[key] += proxy[key]
    counters[key] += proxy[key]
  }
}
const outcomes = Object.values(archives).flat()
const restored = outcomes.includes('hit')
const saved = outcomes.includes('save_completed')
const kind = project.split('/')[0]
const adapter = { docker: 'oci', cargo: 'sccache', go: 'gocache', turbo: 'turborepo' }[kind] || kind
const target = tools[adapter]
const reused = target?.hits > 0 || (kind === 'cargo' && fresh > 0) || (kind === 'run' && restored)
const published = target?.writes > 0 || (kind === 'run' && saved)
const ok = !counters.errors && (warm ? !counters.writes && !saved && reused : published || reused)
console.log('BENCH_AUTOMATIC_RESULT=' + JSON.stringify({ ok, tools, archives, fresh, ...counters }))
if (!ok) throw Error('Automatic cache evidence missing or inconsistent with the job policy')
