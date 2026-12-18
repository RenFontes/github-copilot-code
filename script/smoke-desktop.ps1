# Launches a built GitHub Copilot Code desktop executable in an isolated RUNE_DIRS_ROOT and
# verifies that it opens a window, stays alive for a few seconds, and writes no last-fault panic.
# Usage: powershell -ExecutionPolicy Bypass -File script\smoke-desktop.ps1 -Exe <path\to\opencode-desktop.exe>
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [int]$TimeoutSeconds = 30,
    [int]$SettleSeconds = 5,
    [string]$CliDev = ""
)

$ErrorActionPreference = "Stop"
$Exe = (Resolve-Path $Exe).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("gcc-desktop-smoke-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $root | Out-Null
$prevRoot = $env:RUNE_DIRS_ROOT
$prevCliDev = $env:OPENCODE_DESKTOP_CLI_DEV
$prevPath = $env:PATH
$proc = $null
$sidecarPid = $null
$passed = $false
try {
    $env:RUNE_DIRS_ROOT = $root
    if ($CliDev) {
        $env:OPENCODE_DESKTOP_CLI_DEV = (Resolve-Path $CliDev).Path
        # The desktop spawns `bun` directly; Windows' npm shim is only a .cmd wrapper, so expose the
        # real bun.exe directory on PATH for the dev-CLI smoke run.
        $bunCmd = Get-Command bun.cmd -ErrorAction SilentlyContinue
        if ($bunCmd) {
            $bunBin = Join-Path (Split-Path $bunCmd.Source) "node_modules\bun\bin"
            if (Test-Path (Join-Path $bunBin "bun.exe")) { $env:PATH = "$bunBin;$env:PATH" }
        }
    } else {
        Remove-Item Env:OPENCODE_DESKTOP_CLI_DEV -ErrorAction SilentlyContinue
    }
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

    # The desktop must start its bundled server with only GitHub Copilot and the OAuth login form
    # (GitHub.com / Enterprise), never an API-key method or another provider.
    $serviceFile = $null
    $service = $null
    $serviceDeadline = (Get-Date).AddSeconds(30)
    $stateRoot = Join-Path $root "state"
    while (-not $serviceFile -and (Get-Date) -lt $serviceDeadline) {
        foreach ($candidate in @(Get-ChildItem -Path $stateRoot -Recurse -File -Filter "service*.json" -ErrorAction SilentlyContinue)) {
            try {
                $parsed = Get-Content $candidate.FullName -Raw | ConvertFrom-Json
                if ($parsed.url) { $serviceFile = $candidate; $service = $parsed; break }
            } catch {}
        }
        if (-not $serviceFile) { Start-Sleep -Milliseconds 250 }
    }
    if (-not $serviceFile) { throw "Bundled server did not register service.json under the isolated profile" }
    if ($service.pid) { $sidecarPid = [int]$service.pid }
    $base = ($service.url -as [string]).TrimEnd("/")
    if (-not $base) { throw "service.json has no server url" }
    $auth = @{}
    if ($service.password) {
        $auth.Authorization = "Basic " + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("opencode:" + $service.password))
    }
    $integrations = $null
    $apiDeadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $apiDeadline) {
        try {
            $reply = Invoke-RestMethod -Uri "$base/api/integration" -Headers $auth -TimeoutSec 3
            if ($reply.data -and @($reply.data).Count -gt 0) { $integrations = @($reply.data); break }
        } catch {}
        Start-Sleep -Milliseconds 300
    }
    if (-not $integrations) { throw "Bundled server returned no integrations" }
    $ids = @($integrations | ForEach-Object { $_.id })
    if (($ids -join ",") -ne "github-copilot") { throw "Expected only github-copilot integration, got: $($ids -join ", ")" }
    $methods = @($integrations[0].methods)
    if ($methods | Where-Object { $_.type -eq "key" }) { throw "GitHub Copilot still exposes an API-key method" }
    $oauth = $methods | Where-Object { $_.type -eq "oauth" } | Select-Object -First 1
    if (-not $oauth -or $oauth.id -ne "device") { throw "GitHub Copilot OAuth device method is missing" }
    $deployment = @($oauth.form) | Where-Object { $_.key -eq "deploymentType" } | Select-Object -First 1
    $options = @($deployment.options | ForEach-Object { $_.value })
    if (($options -join ",") -ne "github.com,enterprise") { throw "GitHub Copilot deployment choices are wrong: $($options -join ", ")" }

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
    if ($sidecarPid) {
        Stop-Process -Id $sidecarPid -Force -ErrorAction SilentlyContinue
    }
    if ($null -eq $prevRoot) {
        Remove-Item Env:RUNE_DIRS_ROOT -ErrorAction SilentlyContinue
    } else {
        $env:RUNE_DIRS_ROOT = $prevRoot
    }
    if ($null -eq $prevCliDev) {
        Remove-Item Env:OPENCODE_DESKTOP_CLI_DEV -ErrorAction SilentlyContinue
    } else {
        $env:OPENCODE_DESKTOP_CLI_DEV = $prevCliDev
    }
    $env:PATH = $prevPath
    if ($passed -and (Test-Path $root)) {
        Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
    }
}
