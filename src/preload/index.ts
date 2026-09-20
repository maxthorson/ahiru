import { contextBridge, ipcRenderer } from 'electron'
import type { AhiruApi, OllamaProgress, ResearchSession } from '../shared/types'
const api: AhiruApi = {
  listSessions: () => ipcRenderer.invoke('sessions:list'), createSession: (input) => ipcRenderer.invoke('sessions:create', input), getSettings: () => ipcRenderer.invoke('settings:get'), saveSettings: (settings) => ipcRenderer.invoke('settings:save', settings), ollamaStatus: () => ipcRenderer.invoke('ollama:status'), pullRecommendedModel: () => ipcRenderer.invoke('ollama:pull'), openExternal: (url) => ipcRenderer.invoke('external:open', url),
  onSession: (listener: (session: ResearchSession) => void) => { const handler = (_event: Electron.IpcRendererEvent, session: ResearchSession): void => listener(session); ipcRenderer.on('session:update', handler); return () => ipcRenderer.removeListener('session:update', handler) },
  onOllamaProgress: (listener: (progress: OllamaProgress) => void) => { const handler = (_event: Electron.IpcRendererEvent, progress: OllamaProgress): void => listener(progress); ipcRenderer.on('ollama:progress', handler); return () => ipcRenderer.removeListener('ollama:progress', handler) }
}
contextBridge.exposeInMainWorld('ahiru', api)
