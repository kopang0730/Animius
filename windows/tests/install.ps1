param([string]$Installer,[string]$Version)
$ErrorActionPreference = 'Stop'
$destination = Join-Path $env:RUNNER_TEMP 'AnimiusSmoke'
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--remote-debugging-port=9332'
$exe = Join-Path $destination 'animius.exe'
function Invoke-Setup([string[]]$Arguments) {
    $setup = Start-Process -FilePath $Installer -ArgumentList $Arguments -PassThru
    if (!$setup.WaitForExit(90000) -or $setup.ExitCode -ne 0) { throw 'Installer failed' }
    if (!(Test-Path $exe)) { throw 'Missing application' }
}
function Test-Installed([string]$Phase) {
    node tests/installed.mjs $Phase $Version
    if ($LASTEXITCODE -ne 0) { throw 'Installed app smoke failed' }
    $app = Get-Process -Name animius | Where-Object Path -eq $exe | Select-Object -First 1
    if (!$app -or !$app.CloseMainWindow() -or !$app.WaitForExit(15000)) { throw 'Cannot close Animius' }
}
Invoke-Setup @('/S', "/D=$destination")
Start-Process -FilePath $exe
Test-Installed before
Invoke-Setup @('/S','/UPDATE','/R')
Test-Installed after
