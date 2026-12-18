import { describe, expect, test } from "bun:test"
import { blockForbiddenHosts, forbiddenHost } from "../src/forbidden-hosts"
import { Commands } from "../src/commands/commands"

describe("forbiddenHost", () => {
  test("matches OpenCode, Anomaly and OpenTunnel hosts and their subdomains", () => {
    expect(forbiddenHost("https://opencode.ai/")).toBe("opencode.ai")
    expect(forbiddenHost("https://models.opencode.ai/api.json")).toBe("models.opencode.ai")
    expect(forbiddenHost("https://anoma.ly/hex/")).toBe("anoma.ly")
    expect(forbiddenHost("https://api.opentunnel.xyz/")).toBe("api.opentunnel.xyz")
    expect(forbiddenHost("https://OPENCODE.AI./")).toBe("opencode.ai")
  })

  test("allows GitHub Copilot endpoints, localhost, private LAN and user-configured hosts", () => {
    expect(forbiddenHost("https://api.githubcopilot.com/models")).toBeUndefined()
    expect(forbiddenHost("https://github.com/RenFontes/github-copilot-code")).toBeUndefined()
    expect(forbiddenHost("http://127.0.0.1:4096/api/info")).toBeUndefined()
    expect(forbiddenHost("http://192.168.1.10:4096/")).toBeUndefined()
    expect(forbiddenHost("https://mcp.example.com/")).toBeUndefined()
  })

  test("ignores malformed URLs and lookalike domains", () => {
    expect(forbiddenHost("not a url")).toBeUndefined()
    expect(forbiddenHost("https://opencode.ai.example.com/")).toBeUndefined()
    expect(forbiddenHost("https://evil-opencode.ai/")).toBeUndefined()
  })
})

test("blockForbiddenHosts rejects upstream requests before they reach the network", async () => {
  const restore = blockForbiddenHosts()
  try {
    await expect(fetch("https://opencode.ai/anything")).rejects.toThrow("Blocked connection to opencode.ai")
    await expect(fetch("https://models.opencode.ai/catalog.json")).rejects.toThrow(
      "Blocked connection to models.opencode.ai",
    )
    await expect(fetch("https://anoma.ly/hex/")).rejects.toThrow("Blocked connection to anoma.ly")
    await expect(fetch("https://route.opentunnel.xyz/")).rejects.toThrow("Blocked connection to route.opentunnel.xyz")
  } finally {
    restore()
  }
})

test("the CLI no longer registers upgrade or update commands", () => {
  expect((Commands.commands as Record<string, unknown>).upgrade).toBeUndefined()
  expect((Commands.commands as Record<string, unknown>).update).toBeUndefined()
})
