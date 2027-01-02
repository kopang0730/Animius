param([string]$Installer,[string]$Version)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'This disposable installation test must run on a GitHub-hosted Windows runner'
}
$destination = Join-Path $env:RUNNER_TEMP 'AnimiusSmoke'
$exe = Join-Path $destination 'animius.exe'
$dataDir = Join-Path $env:LOCALAPPDATA 'com.kopang0730.animius'
$library = Join-Path $dataDir 'library-v1.json'
function Invoke-Setup([string[]]$Arguments) {
    $setup = Start-Process -FilePath $Installer -ArgumentList $Arguments -PassThru
    if (!$setup.WaitForExit(90000) -or $setup.ExitCode -ne 0) { throw 'Installer failed' }
    if (!(Test-Path $exe)) { throw 'Missing application' }
    Write-Host "Installed $((Get-Item $exe).VersionInfo.ProductVersion)"
}
function Wait-ForWindow {
    for ($i = 0; $i -lt 60; $i++) {
        $app = Get-Process -Name animius -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | Select-Object -First 1
        # Only the frontend invoking the native Info command can set the versioned window title.
        if ($app -and $app.MainWindowTitle -match '^Animius \d+\.\d+\.\d+$') {
            Write-Host "Ready $($app.MainWindowTitle) PID $($app.Id)"
            return $app
        }
        Start-Sleep -Seconds 1
    }
    throw 'The installed app did not finish initialization'
}
function Close-Installed($App) {
    if (!$App.CloseMainWindow() -or !$App.WaitForExit(15000)) { throw 'Cannot close Animius' }
    Start-Sleep -Seconds 2
}
if (Test-Path $library) { throw 'Refusing to touch an existing library' }
New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
$seed = '{"version":1,"items":{"/detail/123":{"title":"Smoke","poster":"","star":100,"unstar":0,"cleared":0,"episodes":{"/play/123/2/4":{"name":"4","at":200,"position":125000,"duration":1440000}}}}}'
Set-Content -Path $library -Value $seed -Encoding utf8NoBOM
Invoke-Setup @('/S', "/D=$destination")
Start-Process -FilePath $exe -WorkingDirectory $destination
$first = Wait-ForWindow
if ($first.MainWindowTitle -ne "Animius $Version") { throw 'Unexpected version' }
if ($env:CHECK_LIVE -eq 'true') {
    if (!$first.WaitForExit(210000)) {
        Get-ChildItem "$dataDir/updates" -ErrorAction SilentlyContinue | Select-Object Name,Length | Out-Host
        throw 'The live discovery, download or confirmation failed'
    }
} else {
    Close-Installed $first
    Invoke-Setup @('/S','/UPDATE','/R')
}
$after = Wait-ForWindow
if ($after.Id -eq $first.Id) { throw 'Expected a new process' }
if ($env:CHECK_LIVE -eq 'true') {
    if ($after.MainWindowTitle -eq "Animius $Version") { throw 'Did not upgrade' }
    $actual = $after.MainWindowTitle.Substring(8)
    if (!(Test-Path "$dataDir/updates/Animius-$actual-windows-x64-setup.exe.sig")) { throw 'Missing actual update signature' }
} elseif ($after.MainWindowTitle -ne "Animius $Version") { throw 'Unexpected reinstall version' }
Close-Installed $after
$items = (Get-Content -Raw $library | ConvertFrom-Json).items
if ($items.'/detail/123'.star -ne 100 -or $items.'/detail/123'.episodes.'/play/123/2/4'.position -ne 125000) { throw 'Lost history or favorite' }
if ($env:CHECK_LIVE -eq 'true' -and !$items.'/detail/456'.star) { throw 'Missing confirmation marker' }
Write-Host "Install, IPC, relaunch and library retention passed."
