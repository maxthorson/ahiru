import { app, BrowserWindow, ipcMain, shell } from 'electron'
import { readFile, rename, writeFile } from 'node:fs/promises'
import { existsSync } from 'node:fs'
import { join } from 'node:path'
import { DEFAULT_SETTINGS, RECOMMENDED_MODEL, type Evidence, type OllamaProgress, type ResearchNode, type ResearchSession, type Settings } from '../shared/types'
import { canonicalTopic, discoverFromExcerpt, extractRabbitHoles, followUps } from './rabbit-holes'

interface AppState { sessions: ResearchSession[]; settings: Settings }
let state: AppState = { sessions: [], settings: structuredClone(DEFAULT_SETTINGS) }
let appWindow: BrowserWindow | null = null
let modelPull: Promise<void> | null = null
const makeId = (): string => crypto.randomUUID()
const statePath = (): string => join(app.getPath('userData'), 'ahiru-state.json')

async function loadState(): Promise<void> {
  if (!existsSync(statePath())) return
  try { const saved = JSON.parse(await readFile(statePath(), 'utf8')) as Partial<AppState>; state = { sessions: saved.sessions ?? [], settings: { ...DEFAULT_SETTINGS, ...saved.settings } } } catch { /* keep safe defaults */ }
}
async function saveState(): Promise<void> { const next = `${statePath()}.next`; await writeFile(next, JSON.stringify(state, null, 2)); await rename(next, statePath()) }
const sendSession = (session: ResearchSession): void => appWindow?.webContents.send('session:update', session)
const sendProgress = (update: OllamaProgress): void => appWindow?.webContents.send('ollama:progress', update)

function createWindow(): void {
  appWindow = new BrowserWindow({ width: 1480, height: 940, minWidth: 1080, minHeight: 700, titleBarStyle: 'hiddenInset', backgroundColor: '#07110f', webPreferences: { preload: join(__dirname, '../preload/index.js'), contextIsolation: true, sandbox: true, nodeIntegration: false } })
  appWindow.webContents.setWindowOpenHandler(({ url }) => { try { const parsed = new URL(url); if (parsed.protocol === 'https:' || parsed.protocol === 'http:') void shell.openExternal(url) } catch { /* deny */ } return { action: 'deny' } })
  if (process.env.ELECTRON_RENDERER_URL) void appWindow.loadURL(process.env.ELECTRON_RENDERER_URL)
  else void appWindow.loadFile(join(__dirname, '../renderer/index.html'))
  if (!app.isPackaged) appWindow.webContents.once('did-finish-load', () => void appWindow?.webContents.executeJavaScript('Boolean(globalThis.ahiru)').then((ready) => console.info(`Desktop bridge ready: ${Boolean(ready)}`)))
}

function segments(transcript: string): string[] { const values = transcript.split(/\n\s*\n/).map((item) => item.replace(/\s+/g, ' ').trim()).filter(Boolean); return values.length ? values : [transcript.trim()] }
function concepts(values: string[]): ResearchNode[] {
  const found: ResearchNode[] = []; const seen = new Set<string>(); const patterns = [/\b([A-Za-z][\w’'-]{2,30}(?:\s+[A-Za-z][\w’'-]{2,30}){0,2}\s+(?:principle|theory|law|effect|paradox|equation|model))\b/gi, /(?:called|known as)\s+[“\"]?([A-Za-z][\w’' -]{3,55})/gi]
  values.forEach((segment, segmentIndex) => patterns.forEach((pattern) => { pattern.lastIndex = 0; for (const match of segment.matchAll(pattern)) { const title = (match[1] ?? '').replace(/[.,;:!?]+$/, '').trim(); const key = title.toLowerCase().replace(/[’']/g, ''); if (!title || seen.has(key) || found.length >= 8) continue; seen.add(key); found.push({ id: makeId(), title, kind: 'concept', segmentIndex, summary: 'Finding evidence…', status: 'queued' }) } }))
  if (found.length === 0) (values[0]?.match(/\b[A-Za-z]{5,}\b/g)?.slice(0, 3) ?? []).forEach((title) => found.push({ id: makeId(), title, kind: 'concept', segmentIndex: 0, summary: 'Finding evidence…', status: 'queued' }))
  return found
}
async function wikipedia(topic: string): Promise<Evidence | null> {
  const searchUrl = `https://en.wikipedia.org/w/api.php?${new URLSearchParams({ action: 'query', list: 'search', srsearch: topic, srlimit: '1', format: 'json', origin: '*' })}`
  const search = await fetch(searchUrl); if (!search.ok) return null
  const searchJson = await search.json() as { query?: { search?: Array<{ title: string }> } }; const topicTitle = searchJson.query?.search?.[0]?.title; if (!topicTitle) return null
  const response = await fetch(`https://en.wikipedia.org/api/rest_v1/page/summary/${encodeURIComponent(topicTitle)}`); if (!response.ok) return null
  const page = await response.json() as { title?: string; extract?: string; content_urls?: { desktop?: { page?: string } } }; if (!page.extract || page.extract.length < 30) return null
  return { id: makeId(), title: page.title ?? topicTitle, url: page.content_urls?.desktop?.page ?? `https://en.wikipedia.org/wiki/${encodeURIComponent(topicTitle.replace(/ /g, '_'))}`, excerpt: page.extract, retrievedAt: new Date().toISOString(), source: 'Wikipedia' }
}
async function openAlex(topic: string): Promise<Evidence | null> {
  const response = await fetch(`https://api.openalex.org/works?${new URLSearchParams({ search: topic, 'per-page': '1' })}`, { signal: AbortSignal.timeout(8_000) }); if (!response.ok) return null
  const json = await response.json() as { results?: Array<{ title?: string; abstract_inverted_index?: Record<string, number[]>; doi?: string; id?: string }> }; const work = json.results?.[0]
  if (!work?.title || !work.abstract_inverted_index) return null
  const abstract = Object.entries(work.abstract_inverted_index).flatMap(([word, positions]) => positions.map((position) => [position, word] as const)).sort(([a], [b]) => a - b).map(([, word]) => word).join(' ')
  if (abstract.length < 30) return null
  return { id: makeId(), title: work.title, url: work.doi ?? work.id ?? 'https://openalex.org', excerpt: abstract.slice(0, 1_500), retrievedAt: new Date().toISOString(), source: 'OpenAlex' }
}
async function crossref(topic: string): Promise<Evidence | null> {
  const response = await fetch(`https://api.crossref.org/works?${new URLSearchParams({ query: topic, rows: '1' })}`, { signal: AbortSignal.timeout(8_000) }); if (!response.ok) return null
  const json = await response.json() as { message?: { items?: Array<{ title?: string[]; abstract?: string; DOI?: string }> } }; const item = json.message?.items?.[0]; const excerpt = item?.abstract?.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim()
  if (!item?.title?.[0] || !excerpt || excerpt.length < 30) return null
  return { id: makeId(), title: item.title[0], url: item.DOI ? `https://doi.org/${item.DOI}` : 'https://search.crossref.org', excerpt, retrievedAt: new Date().toISOString(), source: 'Crossref' }
}
function sourceQuery(topic: string): string {
  const queries: Record<string, string> = { SFTP: 'SSH File Transfer Protocol', FTP: 'File Transfer Protocol', 'Single sign-on': 'Single sign-on', 'Open redirect': 'Open redirect', 'Identity provider': 'Identity provider', 'Callback allow-list': 'Allowlist', 'Data streaming': 'Data stream processing', 'p95 latency': 'Percentile' }
  return queries[topic] ?? topic
}
function relevant(source: Evidence, query: string): boolean {
  const words = query.toLowerCase().match(/[a-z0-9]{3,}/g)?.filter((word) => !['and', 'for', 'the', 'with'].includes(word)) ?? []
  if (!words.length) return false
  const text = `${source.title} ${source.excerpt}`.toLowerCase()
  const mentions = (word: string): boolean => new RegExp(`\\b${word.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\$&')}\\b`, 'i').test(text)
  return words.length === 1 ? mentions(words[0]!) : words.filter(mentions).length >= Math.min(2, words.length)
}
async function freeResearch(topic: string): Promise<Evidence | null> {
  const query = sourceQuery(topic)
  const encyclopedia = await wikipedia(query); if (encyclopedia && relevant(encyclopedia, query)) return encyclopedia
  const results = await Promise.allSettled([openAlex(query), crossref(query)])
  return results.flatMap((result) => result.status === 'fulfilled' && result.value && relevant(result.value, query) ? [result.value] : [])[0] ?? null
}
async function research(session: ResearchSession): Promise<void> {
  if (!state.settings.allowWebResearch) { session.nodes.forEach((node) => { node.status = 'insufficient'; node.summary = 'Web research is disabled in Settings.' }); session.trace.push({ at: new Date().toISOString(), stage: 'policy', message: 'Skipped web research because consent is disabled.' }); session.status = 'complete'; await saveState(); sendSession(session); return }
  const maxDepth = Math.max(1, Math.min(5, state.settings.maxDepth)); const maxNodes = Math.max(10, Math.min(100, state.settings.maxNodes)); const branchesPerNode = Math.max(1, Math.min(4, state.settings.branchesPerNode))
  for (let cursor = 0; cursor < session.nodes.length && cursor < maxNodes; cursor += 1) {
    const node = session.nodes[cursor]!; if (node.kind !== 'concept') continue
    node.status = 'researching'; session.trace.push({ at: new Date().toISOString(), stage: 'search', message: `Searching free sources for ${node.title} (layer ${(node.depth ?? 0) + 1})` }); await saveState(); sendSession(session)
    try {
      const source = await freeResearch(node.title)
      if (!source) { node.status = 'insufficient'; node.summary = 'No source passage passed the evidence policy.'; continue }
      session.evidence.push(source); const claim = source.excerpt.match(/^(.{35,450}?[.!?])(?:\s|$)/)?.[1] ?? source.excerpt.slice(0, 450)
      session.claims.push({ id: makeId(), nodeId: node.id, text: claim, status: 'supported', evidenceId: source.id }); node.summary = claim; node.status = 'complete'; session.trace.push({ at: new Date().toISOString(), stage: 'verify', message: `Stored an evidence-linked claim for ${node.title}` })
      if ((node.depth ?? 0) < maxDepth) {
        const existing = new Set(session.nodes.map((item) => canonicalTopic(item.title)))
        const sourceDiscoveries = discoverFromExcerpt(source.excerpt, node.title)
        const additions = [...sourceDiscoveries, ...followUps(node.title)].filter((title, index, values) => !existing.has(canonicalTopic(title)) && values.findIndex((item) => canonicalTopic(item) === canonicalTopic(title)) === index).slice(0, branchesPerNode)
        for (const title of additions) { if (session.nodes.length >= maxNodes) break; session.nodes.push({ id: makeId(), title, kind: 'concept', parentId: node.id, depth: (node.depth ?? 0) + 1, segmentIndex: node.segmentIndex, summary: `Suggested by the ${node.title} trail. Finding evidence…`, status: 'queued' }) }
        if (additions.length) session.trace.push({ at: new Date().toISOString(), stage: 'branch', message: `Opened ${additions.length} related rabbit hole${additions.length === 1 ? '' : 's'} from ${node.title}.` })
      }
    } catch (error) { node.status = 'insufficient'; node.summary = 'Research source could not be reached.'; session.trace.push({ at: new Date().toISOString(), stage: 'error', message: error instanceof Error ? error.message : String(error) }) }
    await saveState(); sendSession(session)
  }
  session.status = 'complete'; session.trace.push({ at: new Date().toISOString(), stage: 'complete', message: `Research run completed with ${session.nodes.length} explored trails.` }); await saveState(); sendSession(session)
}
async function getOllama(): Promise<{ available: boolean; models: string[]; error?: string }> { try { const response = await fetch('http://127.0.0.1:11434/api/tags', { signal: AbortSignal.timeout(2500) }); if (!response.ok) throw new Error(); const json = await response.json() as { models?: Array<{ name?: string }> }; return { available: true, models: (json.models ?? []).flatMap((model) => model.name ? [model.name] : []) } } catch { return { available: false, models: [], error: 'Ollama is not running. Open the Ollama app, then refresh.' } } }
async function pullOllama(): Promise<void> {
  const model = RECOMMENDED_MODEL; sendProgress({ model, status: 'Preparing download…', done: false }); const response = await fetch('http://127.0.0.1:11434/api/pull', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ model, stream: true }) }); if (!response.ok || !response.body) throw new Error('Ollama is not running. Open it first, then try again.')
  const reader = response.body.getReader(); const decoder = new TextDecoder(); let remainder = ''
  while (true) { const { done, value } = await reader.read(); remainder += decoder.decode(value ?? new Uint8Array(), { stream: !done }); const lines = remainder.split('\n'); remainder = lines.pop() ?? ''; for (const line of lines) { if (!line.trim()) continue; const update = JSON.parse(line) as { status?: string; completed?: number; total?: number; error?: string; done?: boolean }; if (update.error) throw new Error(update.error); sendProgress({ model, status: update.status ?? 'Downloading…', percent: update.total && update.completed ? Math.round(update.completed / update.total * 100) : undefined, done: Boolean(update.done) }) } if (done) break }
  sendProgress({ model, status: 'Ready to use locally', percent: 100, done: true })
}

app.whenReady().then(async () => {
  await loadState(); createWindow()
  ipcMain.handle('sessions:list', () => state.sessions)
  ipcMain.handle('sessions:create', async (_event, raw: { title: string; transcript: string }) => { if (!raw?.title?.trim() || raw.transcript.trim().length < 30) throw new Error('Enter a title and a transcript of at least 30 characters.'); const transcriptSegments = segments(raw.transcript); const nodes = extractRabbitHoles(transcriptSegments); const session: ResearchSession = { id: makeId(), title: raw.title.trim(), transcript: raw.transcript.trim(), segments: transcriptSegments, nodes, claims: [], evidence: [], trace: [{ at: new Date().toISOString(), stage: 'extract', message: `Anchored ${nodes.length} curiosity trails to the transcript.` }, { at: new Date().toISOString(), stage: 'budget', message: `Configured for ${state.settings.maxDepth} expansion layers, ${state.settings.branchesPerNode} branches per source, and up to ${state.settings.maxNodes} trails.` }, { at: new Date().toISOString(), stage: 'policy', message: 'Local Ollama is not on the critical path, so a slow model cannot stop research.' }], status: 'researching', createdAt: new Date().toISOString(), mode: 'research' }; state.sessions.unshift(session); await saveState(); sendSession(session); void research(session); return session })
  ipcMain.handle('settings:get', () => state.settings)
  ipcMain.handle('settings:save', async (_event, settings: Settings) => { state.settings = { allowWebResearch: Boolean(settings.allowWebResearch), preferredModel: String(settings.preferredModel || RECOMMENDED_MODEL), maxDepth: Math.max(1, Math.min(5, Number(settings.maxDepth) || DEFAULT_SETTINGS.maxDepth)), maxNodes: Math.max(10, Math.min(100, Number(settings.maxNodes) || DEFAULT_SETTINGS.maxNodes)), branchesPerNode: Math.max(1, Math.min(4, Number(settings.branchesPerNode) || DEFAULT_SETTINGS.branchesPerNode)) }; await saveState(); return state.settings })
  ipcMain.handle('ollama:status', getOllama)
  ipcMain.handle('ollama:pull', () => { if (!modelPull) modelPull = pullOllama().finally(() => { modelPull = null }); return modelPull })
  ipcMain.handle('external:open', async (_event, url: string) => { const parsed = new URL(url); if (!['https:', 'http:'].includes(parsed.protocol)) throw new Error('Unsafe URL'); await shell.openExternal(url) })
})
app.on('window-all-closed', () => { if (process.platform !== 'darwin') app.quit() })
