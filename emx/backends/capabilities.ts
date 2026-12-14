// Static adapter properties. Live model catalogs and modes still come from the CLI.
import type { PermissionMode } from '../daemon/modes.ts'

interface AdapterCapabilities {
  fork: boolean
  catalog: 'none' | 'static' | 'app-server' | 'rpc' | 'acp'
  selectionFallback: PermissionMode
  guardianAuto?: boolean
  revisionFeedback?: boolean
}

const adapters = {
  echo:   { fork: false, catalog: 'none', selectionFallback: 'plan' },
  claude: { fork: true, catalog: 'static', selectionFallback: 'ask', revisionFeedback: true },
  codex:  { fork: true, catalog: 'app-server', selectionFallback: 'edits' },
  dsh:    { fork: true, catalog: 'none', selectionFallback: 'plan' },
  pi:     { fork: true, catalog: 'rpc', selectionFallback: 'plan', guardianAuto: true, revisionFeedback: true },
  agy:    { fork: false, catalog: 'acp', selectionFallback: 'plan' },
} satisfies Record<string, AdapterCapabilities>

export type BackendKind = keyof typeof adapters

/** Pass the resolved protocol kind, not the configured agent identity. */
export function backendCapabilities(kind: string): Readonly<AdapterCapabilities> {
  return Object.hasOwn(adapters, kind) ? adapters[kind as BackendKind] : adapters.echo
}
