import { expect } from "bun:test"
import { Effect } from "effect"
import { tmpdirScoped } from "../../core/test/fixture/tmpdir"
import { it } from "../../core/test/lib/effect"
import { serveRoutes } from "./fixture/routes"

it.live(
  "lists only GitHub Copilot with the GitHub.com and Enterprise OAuth form and no API-key method",
  () =>
    Effect.gen(function* () {
      const tmp = yield* tmpdirScoped("opencode-integration-copilot-")
      const server = yield* serveRoutes({
        password: "secret",
        database: { path: ":memory:" },
        models: { fetch: false },
        fs: { filewatcher: false },
        config: { directory: tmp.path, project: false },
      })
      yield* server.pluginsLoaded(tmp.path)
      const request = (route: string) =>
        Effect.promise(async () => {
          const url = new URL(route, "http://opencode.local")
          url.searchParams.set("location[directory]", tmp.path)
          const response = await server.fetch(url, {
            headers: { authorization: `Basic ${btoa("opencode:secret")}` },
          })
          return { status: response.status, body: await response.json() }
        })

      const list = yield* request("/api/integration")
      expect(list.status).toBe(200)
      expect(list.body.data.map((integration: { id: string }) => integration.id)).toEqual(["github-copilot"])

      const integration = list.body.data[0]
      expect(integration.name).toBe("GitHub Copilot")
      expect(integration.methods.some((method: { type: string }) => method.type === "key")).toBe(false)
      const oauth = integration.methods.find((method: { type: string }) => method.type === "oauth")
      expect(oauth).toMatchObject({ id: "device", label: "Login with GitHub Copilot" })

      const deploymentType = oauth.form.find((field: { key: string }) => field.key === "deploymentType")
      expect(deploymentType.options.map((option: { value: string }) => option.value)).toEqual([
        "github.com",
        "enterprise",
      ])
      const enterpriseUrl = oauth.form.find((field: { key: string }) => field.key === "enterpriseUrl")
      expect(enterpriseUrl.when).toEqual([{ key: "deploymentType", op: "eq", value: "enterprise" }])

      const get = yield* request("/api/integration/github-copilot")
      expect(get.status).toBe(200)
      expect(get.body.data.methods.some((method: { type: string }) => method.type === "key")).toBe(false)
    }),
  30_000,
)
