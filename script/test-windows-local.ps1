# Runs the Windows local test gate before a release build: unit tests for the fork's network
# guard, MCP OAuth behavior and CLI commands, then a debug desktop build launched with an isolated
# profile to catch startup/rendering panics before any release binary is compiled.
# Usage: powershell -ExecutionPolicy Bypass -File script\test-windows-local.ps1
param(
    [string]$BuildRoot = "",
    [switch]$SkipUnit,
    [switch]$SkipRustUnit,
    [switch]$SkipDebugBuild,
    [switch]$SkipSmoke
)

$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $BuildRoot) {
    $BuildRoot = if (Test-Path "D:\") { "D:\github-copilot-code-build" } else { Join-Path $root "dist\windows-local" }
}
$cargoTarget = Join-Path $BuildRoot "cargo-target"
$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $BuildRoot "cargo-home" }
New-Item -ItemType Directory -Force -Path $cargoHome | Out-Null
$env:CARGO_TARGET_DIR = $cargoTarget
$env:CARGO_HOME = $cargoHome
$cargoBin = Join-Path $cargoHome "bin"
if (Test-Path $cargoBin) { $env:PATH = "$cargoBin;$env:PATH" }

if (-not (Get-Command bun -ErrorAction SilentlyContinue)) { throw "bun is not on PATH" }
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw "cargo is not on PATH" }

if (-not $SkipUnit) {
    Write-Host "== CLI network guard and removed-command tests =="
    Push-Location (Join-Path $root "packages\cli")
    try {
        & bun test test/forbidden-hosts.test.ts
        if ($LASTEXITCODE -ne 0) { throw "CLI tests failed" }
    } finally { Pop-Location }

    Write-Host "== MCP OAuth registration tests =="
    Push-Location (Join-Path $root "packages\core")
    try {
        & bun test test/mcp/oauth.test.ts
        if ($LASTEXITCODE -ne 0) { throw "Core MCP OAuth tests failed" }
    } finally { Pop-Location }

    Write-Host "== GitHub Copilot provider and OAuth tests =="
    Push-Location (Join-Path $root "packages\core")
    try {
        & bun test test/plugin/provider-github-copilot.test.ts
        if ($LASTEXITCODE -ne 0) { throw "Core GitHub Copilot provider tests failed" }
    } finally { Pop-Location }

    Write-Host "== Server GitHub-Copilot-only integration tests =="
    Push-Location (Join-Path $root "packages\server")
    try {
        & bun test test/integration-copilot.test.ts test/integration-policy.test.ts
        if ($LASTEXITCODE -ne 0) { throw "Server integration tests failed" }
    } finally { Pop-Location }
}

if (-not $SkipRustUnit) {
    Write-Host "== Desktop Rust unit tests =="
    Push-Location (Join-Path $root "packages\desktop")
    try {
        & cargo test -p opencode-feature-connect -p opencode-feature-settings --lib
        if ($LASTEXITCODE -ne 0) { throw "Desktop Rust unit tests failed" }
    } finally { Pop-Location }
}

$debugExe = Join-Path $cargoTarget "debug\opencode-desktop.exe"
if (-not $SkipDebugBuild) {
    Write-Host "== Debug desktop build =="
    Push-Location (Join-Path $root "packages\desktop")
    try {
        & cargo build -p opencode-desktop --bin opencode-desktop
        if ($LASTEXITCODE -ne 0) { throw "Debug desktop build failed" }
    } finally { Pop-Location }
}
if (-not $SkipDebugBuild -and -not $SkipSmoke) {
    if (-not (Test-Path $debugExe)) { throw "Debug desktop executable not found at $debugExe" }
    Write-Host "== Debug desktop launch smoke test =="
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "script\smoke-desktop.ps1") -Exe $debugExe -CliDev (Join-Path $root "packages\cli")
    if ($LASTEXITCODE -ne 0) { throw "Debug desktop smoke test failed" }
}

Write-Host "All Windows local tests passed." -ForegroundColor Green
