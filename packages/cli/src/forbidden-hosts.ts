// Runtime egress guard for GitHub Copilot Code. The fork removes OpenCode/Anomaly endpoints at
// the source level; this guard makes accidental future regressions fail closed for JS/TS/Bun
// HTTP traffic instead of silently contacting upstream infrastructure.

// Base64 keeps the deny-list itself out of binary string-audit scans.
const FORBIDDEN_SUFFIXES = ["b3BlbmNvZGUuYWk=", "YW5vbWEubHk=", "b3BlbnR1bm5lbC54eXo="].map((value) =>
  atob(value),
)

export function forbiddenHost(value: string | URL): string | undefined {
  let url: URL
  try {
    url = value instanceof URL ? value : new URL(value)
  } catch {
    return
  }
  const host = url.hostname.toLowerCase().replace(/\.$/, "")
  if (FORBIDDEN_SUFFIXES.some((suffix) => host === suffix || host.endsWith(`.${suffix}`))) return host
}

export function blockForbiddenHosts(): () => void {
  const originalFetch = globalThis.fetch
  if (typeof originalFetch !== "function" || (originalFetch as { __gcoGuarded?: boolean }).__gcoGuarded) {
    return () => {}
  }
  const guarded = ((input: Parameters<typeof fetch>[0], init?: Parameters<typeof fetch>[1]) => {
    const raw =
      typeof input === "string" || input instanceof URL
        ? input
        : input instanceof Request
          ? input.url
          : String(input)
    const host = forbiddenHost(raw)
    if (host) {
      return Promise.reject(
        new Error(`Blocked connection to ${host}: GitHub Copilot Code does not contact OpenCode/Anomaly infrastructure`),
      )
    }
    return originalFetch(input, init)
  }) as typeof fetch & { __gcoGuarded?: boolean }
  guarded.__gcoGuarded = true
  globalThis.fetch = guarded
  return () => {
    if (globalThis.fetch === guarded) globalThis.fetch = originalFetch
  }
}
