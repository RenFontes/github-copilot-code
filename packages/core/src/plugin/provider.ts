import { GithubCopilotPlugin } from "./provider/github-copilot.js"
import type { PluginInternal } from "./internal.js"

// GitHub Copilot Code only ships the GitHub Copilot provider. All other providers
// (including OpenCode Zen and its free models) are intentionally not registered.
export const ProviderPlugins: PluginInternal.InternalPlugin[] = [GithubCopilotPlugin]
