import { useEffect, useMemo, useState } from 'react'
import { RECOMMENDED_MODEL, type OllamaProgress, type OllamaStatus, type ResearchNode, type ResearchSession, type Settings } from '../../shared/types'

const DEMO = `Today we are discussing fluid dynamics. And that's where the idea of Bernoulli's principle comes in. As the velocity of a fluid changes, we also need to think about pressure and conservation of energy.

This connects to lift on an airfoil, although the full explanation of lift is more complicated than one equation.`

export function App(): React.JSX.Element {
  if (!window.ahiru) return <BridgeFailure />
  const [sessions, setSessions] = useState<ResearchSession[]>([])
  const [active, setActive] = useState<ResearchSession | null>(null)
  const [page, setPage] = useState<'map' | 'settings'>('map')
  const [selected, setSelected] = useState<ResearchNode | null>(null)
  const [error, setError] = useState('')
  useEffect(() => {
    void window.ahiru!.listSessions().then((items) => { setSessions(items); setActive(items[0] ?? null) })
    return window.ahiru!.onSession((session) => { setSessions((current) => [session, ...current.filter((item) => item.id !== session.id)]); setActive((current) => current?.id === session.id ? session : current) })
  }, [])
  const create = async (input: { title: string; transcript: string }): Promise<void> => {
    try { const session = await window.ahiru!.createSession(input); setSessions((current) => [session, ...current]); setActive(session); setSelected(null); setPage('map') } catch (reason) { setError(reason instanceof Error ? reason.message : String(reason)) }
  }
  return <div className="shell"><aside>
    <div className="brand"><b>△</b><span><strong>Ahiru</strong><small>Follow the evidence</small></span></div>
    <button className="new" onClick={() => { setActive(null); setSelected(null); setPage('map') }}>＋ New transcript</button>
    <p className="eyebrow">Saved sessions</p><div className="sessions">{sessions.map((session) => <button key={session.id} className={active?.id === session.id ? 'active' : ''} onClick={() => { setActive(session); setSelected(null); setPage('map') }}><strong>{session.title}</strong><small>{session.status} · {session.nodes.length} trails</small></button>)}</div>
    <nav><button className={page === 'map' ? 'active' : ''} onClick={() => setPage('map')}>Research map</button><button className={page === 'settings' ? 'active' : ''} onClick={() => setPage('settings')}>Settings</button></nav>
  </aside><main><header><div><h1>{page === 'settings' ? 'Settings' : active?.title ?? 'Start a trail'}</h1><p>{page === 'settings' ? 'Local models, privacy, and research controls' : active ? `${active.claims.length} evidence-linked claims` : 'Paste a transcript to begin'}</p></div>{active && <span className={`status ${active.status}`}>{active.status}</span>}</header>
  {error && <div className="error"><span>{error}</span><button onClick={() => setError('')}>Dismiss</button></div>}
  {page === 'settings' ? <Settings /> : active ? <Map session={active} selected={selected} onSelect={setSelected} /> : <NewSession onCreate={create} />}
  </main></div>
}

function BridgeFailure(): React.JSX.Element { return <div className="bridge"><section><p className="eyebrow">Desktop connection unavailable</p><h1>Ahiru’s local service did not start.</h1><p>Stop the app and run <code>npm run dev</code> again from the Ahiru folder. If it persists, send the terminal output.</p></section></div> }

function NewSession({ onCreate }: { onCreate: (input: { title: string; transcript: string }) => Promise<void> }): React.JSX.Element {
  const [title, setTitle] = useState('Fluid dynamics lecture'); const [transcript, setTranscript] = useState(DEMO); const [busy, setBusy] = useState(false)
  return <section className="start"><p className="eyebrow">New research trail</p><h2>Paste anything. Follow the rabbit holes.</h2><p>Ahiru notices acronyms, complex terms, and interesting phrases at the moment they appear—then branches into related ideas, evidence, and further questions.</p><label>Session title<input value={title} onChange={(event) => setTitle(event.target.value)} /></label><label>Transcript<textarea rows={13} value={transcript} onChange={(event) => setTranscript(event.target.value)} /></label><button className="primary" disabled={busy} onClick={() => { setBusy(true); void onCreate({ title, transcript }).finally(() => setBusy(false)) }}>{busy ? 'Starting…' : 'Start exploring'}</button></section>
}

function Map({ session, selected, onSelect }: { session: ResearchSession; selected: ResearchNode | null; onSelect: (node: ResearchNode | null) => void }): React.JSX.Element {
  const selectedClaims = useMemo(() => selected ? session.claims.filter((claim) => claim.nodeId === selected.id) : [], [session.claims, selected])
  return <div className="workspace"><div className="legend"><span><i className="spine"/>Transcript</span><span><i className="fact"/>Evidence branch</span><span><i className="guess"/>Hypothesis</span><span style={{ marginLeft: 'auto', color: '#77d3b0' }}>Roots → related ideas → deeper layers</span></div>
    <div className="map"><div className="timeline">{session.segments.map((segment, index) => <article key={index} className="segment"><small>Transcript · {index + 1}</small><p>{segment}</p></article>)}</div><div className="trails">{session.nodes.map((node, index) => <button key={node.id} className={`node ${node.kind} ${selected?.id === node.id ? 'selected' : ''}`} style={{ marginTop: `${(index % 2) * 80}px` }} onClick={() => onSelect(node)}><small>{node.kind === 'hypothesis' ? 'Hypothesis · unverified' : `${node.depth ? `Layer ${node.depth + 1}` : 'Transcript root'} · ${node.status}`}</small><strong>{node.title}</strong><span>{node.summary}</span></button>)}</div></div>
    <aside className="inspector">{selected ? <><button className="close" onClick={() => onSelect(null)}>×</button><p className="eyebrow">{selected.kind === 'hypothesis' ? 'Curiosity lane' : 'Evidence trail'}</p><h2>{selected.title}</h2><p>{selected.summary}</p>{selected.kind === 'hypothesis' ? <div className="warning">This connection is intentionally not presented as fact. It is here to invite further research.</div> : selectedClaims.map((claim) => { const evidence = session.evidence.find((item) => item.id === claim.evidenceId); return <article className="claim" key={claim.id}><small>{claim.status}</small><p>{claim.text}</p>{evidence && <><blockquote>{evidence.excerpt}</blockquote>{evidence.url.startsWith('http') ? <button onClick={() => void window.ahiru!.openExternal(evidence.url)}>{evidence.source} · {evidence.title} ↗</button> : <small style={{ color: '#79b59f' }}>{evidence.source} evidence · exact meeting passage</small>}</>}</article> })}</> : <><p className="eyebrow">Inspect a trail</p><h2>Evidence stays attached.</h2><p>Select a transcript root or a deeper card to trace exactly what sparked it and read the supporting source passage.</p><h3>Trace</h3>{session.trace.slice(-8).reverse().map((item) => <p className="trace" key={`${item.at}-${item.message}`}><small>{item.stage}</small>{item.message}</p>)}</>}</aside>
  </div>
}

function Settings(): React.JSX.Element {
  const [settings, setSettings] = useState<Settings | null>(null)
  const [ollama, setOllama] = useState<OllamaStatus | null>(null)
  const [progress, setProgress] = useState<OllamaProgress | null>(null)
  useEffect(() => { void window.ahiru!.getSettings().then(setSettings); void window.ahiru!.ollamaStatus().then(setOllama); return window.ahiru!.onOllamaProgress((update) => { setProgress(update); if (update.done && !update.error) void window.ahiru!.ollamaStatus().then(setOllama) }) }, [])
  if (!settings) return <div className="loading">Loading settings…</div>
  const save = (next: Settings): void => { setSettings(next); void window.ahiru!.saveSettings(next) }
  return <section className="settings">
    <article><p className="eyebrow">Privacy</p><h2>Web research</h2><p>Rabbit-hole research uses free, no-key sources: Wikipedia, OpenAlex, and Crossref. Only research terms leave this Mac; your transcript stays local.</p><label className="toggle"><input type="checkbox" checked={settings.allowWebResearch} onChange={(event) => save({ ...settings, allowWebResearch: event.target.checked })} /><span />{settings.allowWebResearch ? 'Enabled' : 'Disabled'}</label></article>
    <article><p className="eyebrow">Exploration budget</p><h2>How deep should curiosity go?</h2><p>Ahiru considers source passages in 400-character windows and follows promising terms it finds there. A depth of 4 means four jumps beyond the transcript root.</p><div className="budget-controls"><label>Depth<input type="number" min="1" max="5" value={settings.maxDepth} onChange={(event) => save({ ...settings, maxDepth: Number(event.target.value) })} /></label><label>Trail limit<input type="number" min="10" max="100" step="5" value={settings.maxNodes} onChange={(event) => save({ ...settings, maxNodes: Number(event.target.value) })} /></label><label>Branches each<input type="number" min="1" max="4" value={settings.branchesPerNode} onChange={(event) => save({ ...settings, branchesPerNode: Number(event.target.value) })} /></label></div></article>
    <article><p className="eyebrow">Local AI</p><h2>Ollama</h2><p>{ollama?.available ? `${ollama.models.length} local model${ollama.models.length === 1 ? '' : 's'} detected.` : ollama?.error ?? 'Checking Ollama…'}</p>{ollama?.available && ollama.models.length === 0 && <><p>Download <strong>{RECOMMENDED_MODEL}</strong>, a balanced general-purpose model for Apple Silicon Macs with 16 GB of memory.</p><button className="primary" disabled={Boolean(progress && !progress.done)} onClick={() => void window.ahiru!.pullRecommendedModel()}>{progress && !progress.done ? `${progress.percent ?? '…'}% · ${progress.status}` : `Download ${RECOMMENDED_MODEL}`}</button></>}{progress?.error && <p className="failure">{progress.error}</p>}{progress?.done && !progress.error && <p className="success">{progress.status}</p>}{ollama?.available && ollama.models.length > 0 && <><p>Local models are ready for optional deep dives. They never block the evidence-and-search path.</p><div className="models">{ollama.models.map((model) => <span key={model}>{model}</span>)}</div></>}</article>
  </section>
}
