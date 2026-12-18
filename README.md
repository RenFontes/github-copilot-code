# GitHub Copilot Code

A fork of [OpenCode](https://github.com/anomalyco/opencode) for Windows focused on using **GitHub Copilot subscriptions only**.

## What changed

- **GitHub Copilot only:** all other model providers are disabled, including OpenCode Zen and its free models. The provider registry, model catalog, config overlay and integration list only expose `github-copilot`.
- **No free models:** the OpenCode free-model picks and provider are gone; an account needs GitHub Copilot access (subscription or organization seat) to sign in.
- **No OpenCode telemetry / update calls:** the bundled model catalog is used offline (no `models.opencode.ai` refresh), the OpenCode update service is disabled in both the CLI and desktop app, the What's New changelog fetch is removed, and OpenCode Console usage polling is disabled.
- **Mobile pairing and browser features kept:** `opencode pair` / remote tunnel pairing, the built-in browser pane and browser extensions keep working; the browser engine still downloads from OpenCode's engine feed because it is required for the browser feature.
- **Custom icon:** a blend of the GitHub Octocat mark and the OpenCode square mark.
- **Windows builds:** see the repository's **Releases** page for:
  - `GitHub-Copilot-Code-<version>-win-x64-setup.exe` — per-user installer.
  - `GitHub-Copilot-Code-<version>-win-x64-portable.zip` — portable build, extract and run `github-copilot-code-desktop.exe` with no installation (the portable folder renames the bundled files to `github-copilot-code-desktop.exe`, `github-copilot-code-desktop.dll`, `github-copilot-code-cli.exe` and `github-copilot-code-cli.version`).

## Releases

Pushing a tag like `v1.0.0` (or running the **release-windows** workflow manually) builds the CLI, desktop client, portable zip and installer on GitHub Actions and publishes them to the GitHub Releases page. GitHub Actions and GitHub Releases are free for public repositories.

## Development

The normal OpenCode development docs still apply. Build the Windows CLI and desktop app from source with the same steps as `.github/workflows/release-windows.yml`, or build locally and upload the release from your machine with:

```powershell
pwsh script/release-windows-local.ps1 -Version 2.6.4-gcc.2
```

The local script builds the fork CLI, the desktop client, the portable zip (with `github-copilot-code-*` file names) and the installer, then uploads them to the GitHub Release with `gh`. By default it puts build outputs and the shared Cargo target on `D:\github-copilot-code-build` when `D:\` exists (override with `-BuildRoot <dir>`), so `C:` is not filled up. Cargo keeps the target between runs, so subsequent local builds are much faster than the GitHub-hosted runner.

## License

MIT (see `LICENSE`). Original work by Anomaly and OpenCode contributors.
