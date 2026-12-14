// Native execution bounds and the reviewer used for automatic decisions.
// Keep the existing wire names. Guardian and native auto are peers, not
// successive increases in a child's execution privileges.
const levels = { plan: 0, ask: 1, edits: 2, auto: 3, guardian: 3, full: 4 } as const
export type PermissionMode = keyof typeof levels
export function isPermissionMode(value: unknown): value is PermissionMode {
  return typeof value === 'string' && Object.hasOwn(levels, value)
}

export function limitChildMode(parent?: string | null, requested?: string | null): PermissionMode {
  const cap = isPermissionMode(parent) ? parent : 'plan'
  if (requested == null) return cap
  if (!isPermissionMode(requested)) return 'plan'
  if (levels[requested] > levels[cap]) return cap
  if (cap === 'guardian' && requested === 'auto') return 'guardian'
  return requested
}
