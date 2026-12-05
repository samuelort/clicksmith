<#
.SYNOPSIS
  Smoke test for the unsigned Enterprise installer on a clean Windows CI machine.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')
$package = Join-Path $script:Root 'build/intune/output/Clicksmith-Enterprise.exe'
$app = Join-Path $env:ProgramFiles 'Clicksmith'
$key = 'HKLM:\SOFTWARE\Clicksmith\Enterprise'
$log = Join-Path $env:TEMP 'Clicksmith-Enterprise-Smoke.log'
$version = Get-ClicksmithVersion
if (Test-Path $key) { throw 'The smoke test requires a clean machine.' }

function Invoke-AsSystem([string]$File, [string]$Arguments = '') {
    $taskName = 'ClicksmithSmoke-' + [guid]::NewGuid().ToString()
    $action = if ($Arguments) { New-ScheduledTaskAction -Execute $File -Argument $Arguments }
    else { New-ScheduledTaskAction -Execute $File }
    Register-ScheduledTask -TaskName $taskName -Action $action -User SYSTEM -RunLevel Highest | Out-Null
    try {
        $before = (Get-ScheduledTaskInfo -TaskName $taskName).LastRunTime
        Start-ScheduledTask -TaskName $taskName
        $deadline = (Get-Date).AddMinutes(5)
        do {
            Start-Sleep -Milliseconds 500
            $task = Get-ScheduledTask -TaskName $taskName
            $info = Get-ScheduledTaskInfo -TaskName $taskName
            if ($info.LastRunTime -ne $before -and $task.State -notin @('Running', 'Queued')) {
                if ($info.LastTaskResult -ne 0) { throw "$File returned $($info.LastTaskResult)." }
                return
            }
        } while ((Get-Date) -lt $deadline)
        throw "$File timed out."
    } finally {
        Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    }
}

try {
    $installArgs = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="{0}"' -f $log
    Invoke-AsSystem $package $installArgs
    Invoke-AsSystem $package $installArgs
    if ((Get-ItemProperty -LiteralPath $key).Version -ne $version) { throw 'Version detection failed.' }
    foreach ($file in 'Clicksmith.exe', 'Clicksmith.Engine.exe', 'managed-install', 'hostfxr.dll', 'PresentationFramework.dll') {
        if (-not (Test-Path -LiteralPath (Join-Path $app $file))) { throw "Missing installed file: $file." }
    }
    if (Get-Process -Name Clicksmith, Clicksmith.Engine -ErrorAction SilentlyContinue) {
        throw 'Setup started an interactive process in System context.'
    }
    # Exercise the installed apphost and bundled runtime without opening a window or installing a hook.
    Invoke-AsSystem (Join-Path $app 'Clicksmith.Engine.exe') '--stop-installed-processes'
    Invoke-AsSystem (Join-Path $app 'unins000.exe') '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
    if ((Test-Path $key) -or (Test-Path (Join-Path $app 'Clicksmith.exe'))) { throw 'Uninstall left the app registered.' }
} catch {
    Get-Content -LiteralPath $log -Tail 30 -ErrorAction SilentlyContinue
    throw
}
