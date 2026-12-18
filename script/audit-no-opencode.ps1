# Audits GitHub Copilot Code runtime sources and a built stage for OpenCode/Anomaly hosts.
# Usage:
#   powershell -ExecutionPolicy Bypass -File script\audit-no-opencode.ps1
#   powershell -ExecutionPolicy Bypass -File script\audit-no-opencode.ps1 -Stage D:\github-copilot-code-build\2.6.4-gcc.6\pkg\stage
param(
    [string]$Stage = "",
    [switch]$SkipSource,
    [switch]$IncludeEngines
)

$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$patterns = @(
    "opencode.ai",
    "anoma.ly",
    "opentunnel.xyz",
    "github.com/anomalyco/opencode",
    "raw.githubusercontent.com/anomalyco/opencode",
    "registry.npmjs.org/@opencode/cli"
)
$regex = ($patterns | ForEach-Object { [regex]::Escape($_) }) -join "|"
$issues = New-Object System.Collections.Generic.List[string]

if (-not $SkipSource) {
    $dirs = @(
        "packages\cli\src",
        "packages\core\src",
        "packages\server\src",
        "packages\tui\src",
        "packages\ui\src",
        "packages\schema\src",
        "packages\theme\src",
        "packages\protocol\src",
        "packages\util\src",
        "packages\ai\src",
        "packages\client\src",
        "packages\plugin\src",
        "packages\desktop\apps\desktop\src",
        "packages\desktop\apps\installer\src",
        "packages\desktop\apps\web",
        "packages\desktop\features",
        "packages\desktop\crates",
        "packages\desktop\plugins"
    ) | ForEach-Object { Join-Path $root $_ } | Where-Object { Test-Path $_ }

    $extensions = @("*.ts", "*.tsx", "*.js", "*.rs", "*.json", "*.toml")
    $exclude = '\\(node_modules|dist|target|locales|stories|storybook|test|tests|fixtures|fixture|parity|docs|i18n)\\|\.cache\\'
    foreach ($dir in $dirs) {
        Get-ChildItem -Path $dir -Recurse -File -Include $extensions | Where-Object {
            $_.FullName -notmatch $exclude -and $_.Name -notmatch '\.test\.tsx?$' -and $_.Name -ne 'forbidden-hosts.ts'
        } | ForEach-Object {
            $lineNo = 0
            foreach ($line in [IO.File]::ReadLines($_.FullName)) {
                $lineNo += 1
                if ($line -notmatch $regex) { continue }
                $trim = $line.TrimStart()
                if ($trim.StartsWith("//") -or $trim.StartsWith("/*") -or $trim.StartsWith("*") -or $trim.StartsWith("#")) { continue }
                $issues.Add("source: $($_.FullName):$lineNo  $($line.Trim())")
            }
        }
    }
}

if ($Stage) {
    if (-not (Test-Path $Stage)) { throw "Stage not found: $Stage" }
    $rg = Get-Command rg -ErrorAction SilentlyContinue
    if (-not $rg) {
        Write-Warning "ripgrep (rg) not found; skipping binary audit."
    } else {
        $files = @(Get-ChildItem $Stage -File | Where-Object { $_.Extension -in @(".exe", ".dll") } | ForEach-Object FullName)
        if ($IncludeEngines) {
            $engineDirs = @((Join-Path $Stage "engines")) | Where-Object { Test-Path $_ }
            foreach ($engineDir in $engineDirs) {
                $files += @(Get-ChildItem $engineDir -Recurse -File | Where-Object { $_.Extension -in @(".exe", ".dll") } | ForEach-Object FullName)
            }
        }
        foreach ($file in $files) {
            $matches = & $rg -a -o -e $regex -- $file 2>$null
            if ($LASTEXITCODE -eq 0 -and $matches) {
                $unique = $matches | Sort-Object -Unique
                foreach ($m in $unique) {
                    $issues.Add("binary: $file  contains $m")
                }
            }
        }
    }
}

if ($issues.Count -gt 0) {
    Write-Host "Forbidden OpenCode/Anomaly host references found:" -ForegroundColor Red
    $issues | Select-Object -First 200 | ForEach-Object { Write-Host "  $_" }
    if ($issues.Count -gt 200) { Write-Host "  ... and $($issues.Count - 200) more" }
    exit 1
}
Write-Host "Audit passed: no OpenCode/Anomaly host references in runtime sources or binaries." -ForegroundColor Green
