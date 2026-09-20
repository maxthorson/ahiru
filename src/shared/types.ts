export type NodeKind = 'concept' | 'hypothesis' | 'decision' | 'action' | 'blocker' | 'dependency' | 'risk' | 'metric' | 'correction' | 'signal'
export type ClaimStatus = 'verified' | 'supported' | 'hypothesis' | 'insufficient'
export interface Evidence { id: string; url: string; title: string; excerpt: string; retrievedAt: string; source: 'Transcript' | 'Wikipedia' | 'OpenAlex' | 'Crossref' | 'Web' }
export interface Claim { id: string; nodeId: string; text: string; status: ClaimStatus; evidenceId?: string }
export interface ResearchNode { id: string; title: string; kind: NodeKind; segmentIndex: number; summary: string; status: 'queued' | 'researching' | 'complete' | 'insufficient'; parentId?: string; depth?: number }
export interface ResearchSession { id: string; title: string; transcript: string; segments: string[]; nodes: ResearchNode[]; claims: Claim[]; evidence: Evidence[]; trace: Array<{ at: string; stage: string; message: string }>; status: 'researching' | 'complete' | 'failed'; createdAt: string; mode?: 'meeting' | 'research'; localModel?: string }
export interface Settings { allowWebResearch: boolean; preferredModel: string; maxDepth: number; maxNodes: number; branchesPerNode: number }
export interface OllamaStatus { available: boolean; models: string[]; error?: string }
export interface OllamaProgress { model: string; status: string; percent?: number; done: boolean; error?: string }
export const DEFAULT_SETTINGS: Settings = { allowWebResearch: true, preferredModel: 'qwen3:8b', maxDepth: 4, maxNodes: 60, branchesPerNode: 2 }
export const RECOMMENDED_MODEL = 'qwen3:8b'
export interface AhiruApi {
  listSessions(): Promise<ResearchSession[]>; createSession(input: { title: string; transcript: string }): Promise<ResearchSession>
  getSettings(): Promise<Settings>; saveSettings(settings: Settings): Promise<Settings>; ollamaStatus(): Promise<OllamaStatus>; pullRecommendedModel(): Promise<void>; openExternal(url: string): Promise<void>
  onSession(listener: (session: ResearchSession) => void): () => void; onOllamaProgress(listener: (progress: OllamaProgress) => void): () => void
}
