# Launches a built GitHub Copilot Code desktop executable in an isolated RUNE_DIRS_ROOT and
# verifies that it opens a window, stays alive for a few seconds, and writes no last-fault panic.
# Usage: powershell -ExecutionPolicy Bypass -File script\smoke-desktop.ps1 -Exe <path\to\opencode-desktop.exe>
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [int]$TimeoutSeconds = 30,
    [int]$SettleSeconds = 5
)

$ErrorActionPreference = "Stop"
$Exe = (Resolve-Path $Exe).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("gcc-desktop-smoke-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $root | Out-Null
$prevRoot = $env:RUNE_DIRS_ROOT
$proc = $null
$passed = $false
try {
    $env:RUNE_DIRS_ROOT = $root
    $proc = Start-Process -FilePath $Exe -WorkingDirectory (Split-Path $Exe) -PassThru
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $proc.Refresh()
        if ($proc.HasExited) {
            throw "Desktop exited before opening a window (exit code $($proc.ExitCode))"
        }
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero) { break }
    }
    $proc.Refresh()
    if ($proc.HasExited) {
        throw "Desktop exited before opening a window (exit code $($proc.ExitCode))"
    }
    if ($proc.MainWindowHandle -eq [IntPtr]::Zero) {
        throw "Desktop did not open a window within $TimeoutSeconds seconds"
    }
    $title = $proc.MainWindowTitle
    Start-Sleep -Seconds $SettleSeconds
    $proc.Refresh()
    if ($proc.HasExited) {
        throw "Desktop exited after opening its window (exit code $($proc.ExitCode))"
    }
    $faults = @(Get-ChildItem -Path $root -Recurse -File -Filter "last-fault.txt" -ErrorAction SilentlyContinue)
    if ($faults.Count -gt 0) {
        $faultText = Get-Content $faults[0].FullName -Raw
        throw "Desktop recorded a fault:`n$faultText"
    }
    $passed = $true
    Write-Host "Desktop smoke passed: pid=$($proc.Id) title=[$title] profile=$root"
} finally {
    if ($proc -and -not $proc.HasExited) {
        try {
            if (-not $proc.CloseMainWindow()) { $proc.Kill() }
            elseif (-not $proc.WaitForExit(10000)) { $proc.Kill() }
        } catch {
            try { $proc.Kill() } catch {}
        }
    }
    if ($null -eq $prevRoot) {
        Remove-Item Env:RUNE_DIRS_ROOT -ErrorAction SilentlyContinue
    } else {
        $env:RUNE_DIRS_ROOT = $prevRoot
    }
    if ($passed -and (Test-Path $root)) {
        Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
    }
}
