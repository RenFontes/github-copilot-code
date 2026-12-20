# Builds GitHub Copilot Code for Windows on this machine and uploads the artifacts to the GitHub Release.
# Requires: bun, rustup/cargo, gh (logged in), Git, tar.exe (Windows built-in).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File script\release-windows-local.ps1 -Version 2.6.4-gcc.2
#   pwsh script/release-windows-local.ps1 -Version 2.6.4-gcc.2
#
# Cargo keeps packages/desktop/target between runs, so subsequent builds are much faster.
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$Repo = "RenFontes/github-copilot-code",
    [string]$OutDir = "",
    [string]$BuildRoot = "",
    [switch]$NoUpload,
    [switch]$SkipCli,
    [switch]$SkipDesktop,
    [switch]$SkipLinuxCli,
    [switch]$SkipDebugBuild
)

$ErrorActionPreference = "Stop"
$version = $Version.TrimStart("v")
$tag = "v$version"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $BuildRoot) {
    # Prefer the data drive so the Cargo build never fills C:.
    $BuildRoot = if (Test-Path "D:\") { "D:\github-copilot-code-build" } else { Join-Path $root "dist\windows-local" }
}
if (-not $OutDir) { $OutDir = Join-Path $BuildRoot $version }
$cargoTarget = Join-Path $BuildRoot "cargo-target"
$env:CARGO_TARGET_DIR = $cargoTarget
$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $BuildRoot "cargo-home" }
if (-not $env:CARGO_HOME) {
    New-Item -ItemType Directory -Force -Path $cargoHome | Out-Null
    $env:CARGO_HOME = $cargoHome
}
$cargoBin = Join-Path $cargoHome "bin"
if (Test-Path $cargoBin) { $env:PATH = "$cargoBin;$env:PATH" }
$artifacts = Join-Path $OutDir "artifacts"
$portableDir = Join-Path $OutDir "portable"
$stage = Join-Path (Join-Path $OutDir "pkg") "stage"
New-Item -ItemType Directory -Force -Path $artifacts | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$artifacts = Join-Path $OutDir "artifacts"
$portableDir = Join-Path $OutDir "portable"
$stage = Join-Path (Join-Path $OutDir "pkg") "stage"

Write-Host "== GitHub Copilot Code $version (Windows x64 local build) =="
Write-Host "Root:       $root"
Write-Host "Build root: $BuildRoot"
Write-Host "Cargo dir:  $cargoTarget"
Write-Host "Cargo home: $env:CARGO_HOME"
Write-Host "Artifacts:  $artifacts"

if (-not (Get-Command bun -ErrorAction SilentlyContinue)) { throw "bun is not on PATH" }
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw "cargo is not on PATH" }
if (-not $NoUpload -and -not (Get-Command gh -ErrorAction SilentlyContinue)) { throw "gh is not on PATH" }

if (-not $SkipCli -or -not $SkipDesktop) {
    Write-Host "`n[0/5] Running unit tests and debug desktop launch smoke test..."
    $testArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $root "script\test-windows-local.ps1"), "-BuildRoot", $BuildRoot)
    if ($SkipDebugBuild) { $testArgs += "-SkipDebugBuild" }
    & powershell @testArgs
    if ($LASTEXITCODE -ne 0) { throw "Windows local test gate failed" }
}

$env:OPENCODE_VERSION = $version
$env:OPENCODE_CHANNEL = "latest"
$env:OPENCODE_TARGET = "windows-x64-baseline"
$env:OPENCODE_RUNE_VERSION = $version
$env:OPENCODE_RUNE_BUILD_CHANNEL = "stable"
$env:OPENCODE_RUNE_WINDOW_TITLE = "GitHub Copilot Code"
$env:OPENCODE_RUNE_BUNDLE_ID = "com.renfontes.github-copilot-code"
$env:OPENCODE_RUNE_URL_SCHEME = "github-copilot-code"
$env:OPENCODE_RUNE_BUNDLE_CLI = "0"

$cliDist = Join-Path $BuildRoot "cli-dist"
$cli = Join-Path $cliDist "cli-windows-x64-baseline\bin\opencode.exe"
if (-not $SkipCli) {
    Write-Host "`n[1/5] Building Windows CLI..."
    Push-Location (Join-Path $root "packages\cli")
    try {
        & bun run build -- --skip-web-ui "--outdir=$cliDist"
        if ($LASTEXITCODE -ne 0) { throw "CLI build failed" }
    } finally { Pop-Location }
}
if (-not (Test-Path $cli)) { throw "Built CLI not found at $cli" }

if (-not $SkipLinuxCli) {
    Write-Host "`n[1b/5] Building Linux CLI assets for WSL and SSH plugins..."
    $linuxDist = Join-Path $BuildRoot "linux-cli-dist"
    $linuxStageRoot = Join-Path $OutDir "linux-cli-stage"
    foreach ($linuxTarget in @("linux-x64-baseline", "linux-arm64")) {
        $prevTarget = $env:OPENCODE_TARGET
        $env:OPENCODE_TARGET = $linuxTarget
        Push-Location (Join-Path $root "packages\cli")
        try {
            & bun run build -- --skip-web-ui "--outdir=$linuxDist"
            if ($LASTEXITCODE -ne 0) { throw "Linux CLI build failed ($linuxTarget)" }
        } finally {
            Pop-Location
            $env:OPENCODE_TARGET = $prevTarget
        }
        $linuxBin = Join-Path $linuxDist "cli-$linuxTarget\bin\opencode"
        if (-not (Test-Path $linuxBin)) { throw "Built Linux CLI not found at $linuxBin" }
        Remove-Item -Recurse -Force $linuxStageRoot -ErrorAction SilentlyContinue
        $linuxBinDir = Join-Path $linuxStageRoot "package\bin"
        New-Item -ItemType Directory -Force -Path $linuxBinDir | Out-Null
        Copy-Item $linuxBin (Join-Path $linuxBinDir "opencode") -Force
        $tgz = Join-Path $artifacts "github-copilot-code-cli-$linuxTarget.tgz"
        if (Test-Path $tgz) { Remove-Item $tgz -Force }
        $tar = Join-Path $env:SystemRoot "System32\tar.exe"
        & $tar -czf $tgz -C $linuxStageRoot "package"
        if ($LASTEXITCODE -ne 0) { throw "packaging Linux CLI failed ($linuxTarget)" }
    }
    Remove-Item -Recurse -Force $linuxStageRoot -ErrorAction SilentlyContinue
}

if (-not $SkipDesktop) {
    Write-Host "`n[2/5] Building Windows desktop (Cargo release-thin; this is the slow step the first time)..."
    Push-Location (Join-Path $root "packages\desktop")
    try {
        & rustup toolchain install
        if ($LASTEXITCODE -ne 0) { throw "rustup toolchain install failed" }
        $pkgDir = Join-Path $OutDir "pkg"
        & powershell -NoProfile -ExecutionPolicy Bypass -File "apps\installer\scripts\package.ps1" -Out $pkgDir -Arch x64 -Profile release-thin -NoPgo -StageOnly
        if ($LASTEXITCODE -ne 0) { throw "desktop packaging failed" }
    } finally { Pop-Location }
}
if (-not (Test-Path (Join-Path $stage "opencode-desktop.exe"))) { throw "Desktop stage not found at $stage" }

Write-Host "`n[3/5] Assembling portable build and installer payload..."
# Installer payload keeps the upstream internal names the installer/updater expect.
Copy-Item $cli (Join-Path $stage "opencode-cli.exe") -Force
Set-Content -Path (Join-Path $stage "opencode-cli.version") -Value $version -Encoding ascii

# Bundle the Browser Engine (CEF) and Office Engine archives beside the executable. The app loads
# them from <exe dir>/engines/<engine>/index.json using a file: source and never contacts opencode.ai.
$engineCache = Join-Path $BuildRoot "engines-cache"
$browserArchive = Join-Path $engineCache "browser-engine.tar.zst"
$officeArchive = Join-Path $engineCache "office-engine.tar.zst"
if (-not (Test-Path $browserArchive)) { throw "Missing bundled Browser Engine archive at $browserArchive" }
if (-not (Test-Path $officeArchive)) { throw "Missing bundled Office Engine archive at $officeArchive" }
$enginesRoot = Join-Path $stage "engines"
Remove-Item -Recurse -Force $enginesRoot -ErrorAction SilentlyContinue
$browserDir = Join-Path $enginesRoot "browser-engine"
$officeDir = Join-Path $enginesRoot "office-engine"
New-Item -ItemType Directory -Force -Path $browserDir, $officeDir | Out-Null
Copy-Item $browserArchive (Join-Path $browserDir "browser-engine.tar.zst") -Force
Copy-Item $officeArchive (Join-Path $officeDir "office-engine.tar.zst") -Force
$browserInfo = [ordered]@{
    schema = 1
    artifact = "browser-engine"
    release = [ordered]@{
        version = "158.0.7-67"
        targets = [ordered]@{
            "windows-x64" = [ordered]@{
                url = "browser-engine.tar.zst"
                size = (Get-Item (Join-Path $browserDir "browser-engine.tar.zst")).Length
                sha256 = (Get-FileHash -Algorithm SHA256 (Join-Path $browserDir "browser-engine.tar.zst")).Hash.ToLowerInvariant()
            }
        }
    }
}
$officeInfo = [ordered]@{
    schema = 1
    artifact = "office-engine"
    release = [ordered]@{
        version = "0.5.1-11"
        targets = [ordered]@{
            "windows-x64" = [ordered]@{
                url = "office-engine.tar.zst"
                size = (Get-Item (Join-Path $officeDir "office-engine.tar.zst")).Length
                sha256 = (Get-FileHash -Algorithm SHA256 (Join-Path $officeDir "office-engine.tar.zst")).Hash.ToLowerInvariant()
            }
        }
    }
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $browserDir "index.json"), ($browserInfo | ConvertTo-Json -Depth 8), $utf8NoBom)
[IO.File]::WriteAllText((Join-Path $officeDir "index.json"), ($officeInfo | ConvertTo-Json -Depth 8), $utf8NoBom)

Remove-Item -Recurse -Force $portableDir -ErrorAction SilentlyContinue
Copy-Item $stage $portableDir -Recurse
Rename-Item (Join-Path $portableDir "opencode-desktop.exe") "github-copilot-code-desktop.exe"
Rename-Item (Join-Path $portableDir "opencode-desktop.dll") "github-copilot-code-desktop.dll"
Rename-Item (Join-Path $portableDir "opencode-cli.exe") "github-copilot-code-cli.exe"
Rename-Item (Join-Path $portableDir "opencode-cli.version") "github-copilot-code-cli.version"

$readme = @"
GitHub Copilot Code $version (Windows x64, portable)
========================================================
1. Extract this folder anywhere you like.
2. Run github-copilot-code-desktop.exe.
No installation is required.

This fork only supports GitHub Copilot provider subscriptions.
On first launch, sign in with GitHub Copilot in the Connect dialog.

The browser engine and Office viewer engine are bundled under the engines folder; no OpenCode
update, telemetry, tunnel, or dictation services are used.
"@
$readme | Set-Content -Path (Join-Path $portableDir "README-PORTABLE.txt") -Encoding utf8

$portable = Join-Path $artifacts "GitHub-Copilot-Code-$version-win-x64-portable.zip"
if (Test-Path $portable) { Remove-Item $portable -Force }
Compress-Archive -Path (Join-Path $portableDir "*") -DestinationPath $portable

$payload = Join-Path $artifacts "payload.tar.zst"
if (Test-Path $payload) { Remove-Item $payload -Force }
$entries = @(Get-ChildItem -LiteralPath $stage | Sort-Object Name | ForEach-Object Name)
$tar = Join-Path $env:SystemRoot "System32\tar.exe"
& $tar --format paxr --zstd --options "zstd:compression-level=19,zstd:threads=0" -cf $payload -C $stage -- @entries
if ($LASTEXITCODE -ne 0) { throw "creating payload.tar.zst failed" }

if (-not $SkipDesktop) {
    Write-Host "`n[4/5] Building installer exe..."
    Push-Location (Join-Path $root "packages\desktop")
    try {
        $setupOut = Join-Path $OutDir "setup"
        & powershell -NoProfile -ExecutionPolicy Bypass -File "apps\installer\scripts\package.ps1" -Out $setupOut -Arch x64 -Profile release-thin -NoPgo -Payload $payload
        if ($LASTEXITCODE -ne 0) { throw "installer packaging failed" }
        Copy-Item (Join-Path $setupOut "OpenCode-Rune-$version-windows-x64-setup.exe") (Join-Path $artifacts "GitHub-Copilot-Code-$version-win-x64-setup.exe") -Force
    } finally { Pop-Location }
} elseif (-not (Test-Path (Join-Path $artifacts "GitHub-Copilot-Code-$version-win-x64-setup.exe"))) {
    Write-Warning "SkipDesktop set and no existing installer found; building installer with -Payload only."
    Push-Location (Join-Path $root "packages\desktop")
    try {
        $setupOut = Join-Path $OutDir "setup"
        & powershell -NoProfile -ExecutionPolicy Bypass -File "apps\installer\scripts\package.ps1" -Out $setupOut -Arch x64 -Profile release-thin -NoPgo -Payload $payload
        if ($LASTEXITCODE -ne 0) { throw "installer packaging failed" }
        Copy-Item (Join-Path $setupOut "OpenCode-Rune-$version-windows-x64-setup.exe") (Join-Path $artifacts "GitHub-Copilot-Code-$version-win-x64-setup.exe") -Force
    } finally { Pop-Location }
}
Remove-Item $payload -Force -ErrorAction SilentlyContinue

Write-Host "`n[5/5] Checksums..."
$lines = Get-ChildItem $artifacts -File | Where-Object { $_.Name -ne "SHA256SUMS.txt" } | Sort-Object Name | ForEach-Object {
    $hash = (Get-FileHash -Algorithm SHA256 $_.FullName).Hash.ToLowerInvariant()
    "{0}  {1}" -f $hash, $_.Name
}
$lines | Set-Content (Join-Path $artifacts "SHA256SUMS.txt") -Encoding ascii
Get-ChildItem $artifacts -File | Format-Table Name, @{ Label = "MB"; Expression = { [math]::Round($_.Length / 1MB, 1) } }

Write-Host "`nAuditing runtime sources and packaged binaries for OpenCode/Anomaly hosts..."
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "script\audit-no-opencode.ps1") -Stage $stage
if ($LASTEXITCODE -ne 0) { throw "OpenCode/Anomaly egress audit failed" }

if ($NoUpload) {
    Write-Host "`nDone (not uploaded; -NoUpload). Artifacts: $artifacts"
    exit 0
}

Write-Host "`nPublishing to GitHub Release $tag ($Repo)..."
$remoteTag = & git -C $root ls-remote --tags origin "refs/tags/$tag"
if (-not $remoteTag) {
    $dirty = & git -C $root status --porcelain
    if ($dirty) { Write-Warning "Working tree has uncommitted changes; the release tag points to the current HEAD commit." }
    & git -C $root tag -f $tag HEAD | Out-Null
    & git -C $root push origin $tag
    if ($LASTEXITCODE -ne 0) { throw "Could not push tag $tag. Push your commits first, then re-run with -SkipCli -SkipDesktop to upload." }
}

$files = @(Get-ChildItem $artifacts -File | ForEach-Object FullName)
# Windows PowerShell turns a native command's stderr into a terminating error while
# ErrorActionPreference is Stop, so probe for the release with stderr silenced and
# temporarily relaxed.
$prevErrorAction = $ErrorActionPreference
$ErrorActionPreference = "Continue"
if (Get-Command gh) { & gh release view $tag --repo $Repo 2>$null | Out-Null }
$releaseExists = $LASTEXITCODE -eq 0
$ErrorActionPreference = $prevErrorAction
if ($releaseExists) {
    & gh release upload $tag $files --repo $Repo --clobber
    if ($LASTEXITCODE -ne 0) { throw "gh release upload failed" }
} else {
    $notes = @"
# GitHub Copilot Code $version

Windows x64 desktop client forked from OpenCode, limited to GitHub Copilot subscriptions.

## Downloads
- **Installer:** ``GitHub-Copilot-Code-$version-win-x64-setup.exe``
- **Portable (no install):** ``GitHub-Copilot-Code-$version-win-x64-portable.zip`` — extract anywhere and run ``github-copilot-code-desktop.exe``.
- ``github-copilot-code-cli-linux-x64-baseline.tgz`` and ``github-copilot-code-cli-linux-arm64.tgz``: Linux CLI assets used by the WSL and SSH plugins.
- ``SHA256SUMS.txt`` for checksums.

The Windows downloads bundle both the browser engine (CEF) and Office viewer engine.
"@
    $notesPath = Join-Path $OutDir "release-notes.md"
    $notes | Set-Content -Path $notesPath -Encoding utf8
    & gh release create $tag $files --repo $Repo --title "GitHub Copilot Code $version" --notes-file $notesPath --target (git -C $root rev-parse HEAD)
    if ($LASTEXITCODE -ne 0) { throw "gh release create failed" }
}

$releaseUrl = "https://github.com/$Repo/releases/tag/$tag"
Write-Host "`nRelease published: $releaseUrl"
