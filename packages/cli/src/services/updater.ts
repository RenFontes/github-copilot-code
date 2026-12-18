import { Global } from "@opencode/util/global"
import { AppProcess } from "@opencode/util/process"
import { Context, Effect, FileSystem, Layer } from "effect"
import { ChildProcess } from "effect/process"
import { parse, type ParseError } from "jsonc-parser"
import path from "node:path"
import { parseReleaseVersion, type Policy } from "./updater-action"

export const methods = ["curl", "npm", "pnpm", "bun", "yarn", "vp", "brew", "winget"] as const

export type Method = (typeof methods)[number]
export type RunResult = { readonly type: "available" | "installed"; readonly version: string }
export type CheckResult = RunResult | { readonly type: "unavailable"; readonly message: string }

export class UpgradeError extends Error {
  readonly title: string
  readonly detail: string
  readonly command?: string
  readonly retry: string

  constructor(
    input: {
      readonly title: string
      readonly detail: string
      readonly command?: string
      readonly retry: string
    },
    options?: ErrorOptions,
  ) {
    super(input.detail, options)
    this.name = "UpgradeError"
    this.title = input.title
    this.detail = input.detail
    this.command = input.command
    this.retry = input.retry
  }
}

const wingetPackage = "Anomaly.OpenCode"
const wingetArgs = [
  "--id",
  wingetPackage,
  "--exact",
  "--source",
  "winget",
  "--accept-source-agreements",
  "--disable-interactivity",
]

export interface Interface {
  readonly run: (onInstall?: (version: string) => void) => Effect.Effect<RunResult | undefined>
  readonly check: () => Effect.Effect<CheckResult | undefined, Error>
  readonly apply: (version: string) => Effect.Effect<void, Error>
  readonly method: () => Effect.Effect<Method | undefined>
  readonly managed: (version?: string) => Effect.Effect<UpgradeError | undefined, Error>
  readonly latest: (method?: Method) => Effect.Effect<string, Error>
  readonly upgrade: (method: Method, version: string) => Effect.Effect<void, Error>
  readonly removal: (
    method: Method,
  ) => { readonly command: ReadonlyArray<string>; readonly run: Effect.Effect<void, Error> } | undefined
}

export class Service extends Context.Service<Service, Interface>()("@opencode/cli/Updater") {}

export function decodePolicy(text: string): Policy | undefined {
  const errors: ParseError[] = []
  const input: unknown = parse(text, errors, { allowTrailingComma: true })
  if (errors.length || typeof input !== "object" || input === null) return
  if ("update" in input) {
    const value = input.update
    if (value === "disable" || value === "notify" || value === "auto") return value
    return
  }
  if (!("autoupdate" in input)) return
  if (input.autoupdate === false) return "disable"
  if (input.autoupdate === "notify") return "notify"
  if (input.autoupdate === true) return "auto"
}

const make = Effect.gen(function* () {
  const fs = yield* FileSystem.FileSystem
  const global = yield* Global.Service
  const appProcess = yield* AppProcess.Service
  const executable = yield* fs.realPath(process.execPath).pipe(Effect.orElseSucceed(() => process.execPath))
  const installedPackage = yield* Effect.gen(function* () {
    const directory = path.dirname(path.dirname(executable))
    const manifest: { name: string; bin?: Record<string, string> } = yield* fs
      .readFileString(path.join(directory, "package.json"))
      .pipe(Effect.flatMap((text) => Effect.try(() => JSON.parse(text))))
    if (!/^@opencode(?:-ai)?\/cli(?:-node)?$/.test(manifest.name)) return
    if (Object.values(manifest.bin ?? {}).some((bin) => path.resolve(directory, bin) === executable))
      return manifest.name
  }).pipe(Effect.orElseSucceed(() => undefined))
  const installedFormula = ["opencode", "opencode-beta", "opencode-v2"].find((name) =>
    executable.includes(`${path.sep}Cellar${path.sep}${name}${path.sep}`),
  )
  const installedWinget = /[\\/]winget[\\/]packages[\\/]anomaly\.opencode_/i.test(executable)
  const curlPath = path.resolve(
    global.home,
    ".opencode",
    "bin",
    process.platform === "win32" ? "opencode.exe" : "opencode",
  )
  const curlBinary = yield* fs.realPath(curlPath).pipe(Effect.orElseSucceed(() => curlPath))

  const exec = Effect.fnUntraced(function* (command: string[]) {
    return yield* appProcess.run(ChildProcess.make(command[0], command.slice(1)), {
      timeout: "5 minutes",
      maxOutputBytes: 100_000,
      maxErrorBytes: 100_000,
    })
  })

  const method = Effect.fnUntraced(function* () {
    if (executable === curlBinary) return "curl"
    if (installedFormula) return "brew"
    if (installedWinget) return "winget"
    if (!installedPackage) return
    if (executable.toLowerCase().split(path.sep).some((part) => part.replace(/^\./, "") === "bun"))
      return "bun"
    const result = yield* exec(["npm", "list", "-g", "--depth=0", installedPackage]).pipe(
      Effect.orElseSucceed(() => undefined),
    )
    if (result?.exitCode === 0 && result.stdout.toString("utf8").includes(installedPackage)) return "npm"
  })

  const removalCommand = (selected: Method) => {
    if (selected === "winget") return ["winget", "uninstall", ...wingetArgs]
    if (selected === "curl" || selected === "brew" || !installedPackage) return undefined
    const commands = {
      npm: ["npm", "uninstall", "--global", installedPackage],
      pnpm: ["pnpm", "remove", "--global", installedPackage],
      bun: ["bun", "remove", "--global", installedPackage],
      yarn: ["yarn", "global", "remove", installedPackage],
      vp: ["vp", "uninstall", "-g", installedPackage],
    }
    return commands[selected]
  }

  const removal = (selected: Method) => {
    const command = removalCommand(selected)
    if (!command) return undefined
    return {
      command,
      run: exec(command).pipe(
        Effect.flatMap((result) =>
          result.exitCode === 0 ? Effect.void : Effect.fail(new Error(result.stderr.toString("utf8") || "Removal failed")),
        ),
        Effect.mapError((error) => (error instanceof Error ? error : new Error(String(error)))),
      ),
    }
  }

  const disabled = () =>
    new UpgradeError({
      title: "Updates are managed outside this build",
      detail: "GitHub Copilot Code is distributed through GitHub Releases and does not use OpenCode's update service.",
      retry: "Download the latest build from the GitHub Releases page.",
    })

  const validTarget = (input: string) => parseReleaseVersion(input) !== undefined

  const run = Effect.fn("cli.updater.run")(function* (_onInstall: (version: string) => void = () => {}) {
    return undefined
  })

  const check = Effect.fn("cli.updater.check")(function* () {
    return {
      type: "unavailable" as const,
      message: "GitHub Copilot Code does not use OpenCode's update service. Download updates from GitHub Releases.",
    }
  })

  const apply = Effect.fn("cli.updater.apply")(function* (_version: string) {
    return yield* Effect.fail(disabled())
  })

  const managed = Effect.fnUntraced(function* (_version?: string) {
    return undefined
  })

  const latest = Effect.fnUntraced(function* (_selected?: Method) {
    return yield* Effect.fail(disabled())
  })

  const upgrade = Effect.fnUntraced(function* (_selected: Method, input: string) {
    if (!validTarget(input)) return yield* Effect.fail(new Error(`Invalid version: ${input}`))
    return yield* Effect.fail(disabled())
  })

  return Service.of({ run, check, apply, method, managed, latest, upgrade, removal })
})

export const layer = Layer.effect(Service, make)

export * as Updater from "./updater"
export { action, type Action, type Policy } from "./updater-action"
