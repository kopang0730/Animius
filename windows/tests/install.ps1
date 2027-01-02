param([string]$Installer,[string]$Version)
$ErrorActionPreference = 'Stop'
$destination = Join-Path $env:RUNNER_TEMP 'AnimiusSmoke'
$exe = Join-Path $destination 'animius.exe'
$env:WEBVIEW2_USER_DATA_FOLDER = Join-Path $env:RUNNER_TEMP 'AnimiusWebView'
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--remote-debugging-port=9332 --disable-gpu'
function Invoke-Setup([string[]]$Arguments) {
    $setup = Start-Process -FilePath $Installer -ArgumentList $Arguments -PassThru
    if (!$setup.WaitForExit(90000) -or $setup.ExitCode -ne 0) { throw 'Installer failed' }
    if (!(Test-Path $exe)) { throw 'Missing application' }
    Write-Host "Installed $((Get-Item $exe).VersionInfo.ProductVersion)"
}
function Start-Installed {
    $start = [System.Diagnostics.ProcessStartInfo]::new($exe)
    $start.UseShellExecute = $false
    $start.WorkingDirectory = $destination
    $start.Environment['WEBVIEW2_USER_DATA_FOLDER'] = $env:WEBVIEW2_USER_DATA_FOLDER
    $start.Environment['WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS'] = $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS
    return [System.Diagnostics.Process]::Start($start)
}
function Wait-ForWindow {
    for ($i = 0; $i -lt 40; $i++) {
        $app = Get-Process -Name animius -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | Select-Object -First 1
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
function Test-Installed([string]$Phase) {
    $app = Wait-ForWindow
    if ($Phase -ne 'before') {
        # RunAsUser may start a new session without the runner's WebView2 settings.
        # Require a real automatic relaunch before opening a fresh test session.
        Close-Installed $app
        $null = Start-Installed
        $app = Wait-ForWindow
    }
    node tests/installed.mjs $Phase $Version
    if ($LASTEXITCODE -ne 0) { throw 'Installed app smoke failed' }
    Close-Installed $app
}
try {
    Invoke-Setup @('/S', "/D=$destination")
    $first = Start-Installed
    Test-Installed before
    Invoke-Setup @('/S','/UPDATE','/R')
    Test-Installed after
    if ($env:CHECK_LIVE -eq 'true') {
        $old = Start-Installed
        $null = Wait-ForWindow
        node tests/installed.mjs upgrade $Version
        if ($LASTEXITCODE -ne 0 -or !$old.WaitForExit(30000)) { throw 'Confirmed installer did not take over' }
        Test-Installed upgraded
    }
} catch {
    if ($first -and $first.HasExited) { Write-Host "Exit code $($first.ExitCode)" }
    Get-Process -Name animius,msedgewebview2 -ErrorAction SilentlyContinue |
        Select-Object Id,ProcessName,MainWindowTitle,Path | Format-Table | Out-Host
    Get-NetTCPConnection -LocalPort 9332 -ErrorAction SilentlyContinue | Select-Object State,OwningProcess | Out-Host
    throw
}
