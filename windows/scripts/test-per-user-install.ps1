# Test in a temporary local user's session without adding that user to Administrators.
$ErrorActionPreference = 'Stop'
$user = 'ClicksmithSmoke-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
$password = 'Aa1!' + [guid]::NewGuid().ToString('N')
$localUser = New-LocalUser -Name $user -Password (ConvertTo-SecureString $password -AsPlainText -Force)
$dir = Join-Path $env:PUBLIC "Documents\$user"
try {
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $localUser
    New-Item -ItemType Directory $dir | Out-Null
    icacls.exe $dir /grant ('*{0}:(OI)(CI)M' -f $localUser.SID.Value) | Out-Null
    if ($LASTEXITCODE) { throw 'Unable to give the test account access to its scratch folder.' }
    Copy-Item build/per-user/Clicksmith-Setup-PerUser.exe $dir
    @'
$ErrorActionPreference = 'Stop'
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $adminSid = 'S-1-5-32-544'
    if ($principal.IsInRole($adminSid) -or $adminSid -in $identity.Groups.Value -or $identity.IsSystem) {
        throw 'Test must run as a standard user.'
    }

    $app = Join-Path $env:LOCALAPPDATA 'Programs\Clicksmith'
    $setup = Join-Path $PSScriptRoot 'Clicksmith-Setup-PerUser.exe'
    $uninstaller = Join-Path $app 'unins000.exe'
    $log = Join-Path $PSScriptRoot 'setup.log'
    $flags = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="{0}"' -f $log

    function Run($file, $arguments) {
        $p = Start-Process -FilePath $file -ArgumentList $arguments -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "$file returned $($p.ExitCode)." }
    }

    Run $setup $flags
    Run $setup $flags
    foreach ($name in 'Clicksmith.exe', 'Clicksmith.Engine.exe', 'hostfxr.dll', 'PresentationFramework.dll') {
        if (-not (Test-Path -LiteralPath (Join-Path $app $name))) { throw "Missing $name." }
    }
    if (Test-Path -LiteralPath (Join-Path $app 'managed-install')) { throw 'Unexpected managed-install marker.' }
    Run (Join-Path $app 'Clicksmith.Engine.exe') '--stop-installed-processes'
    Run $uninstaller '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
    if (Test-Path (Join-Path $app 'Clicksmith.exe')) { throw 'Clicksmith.exe was not removed.' }
    'Standard user installation, reinstallation and uninstallation passed.' | Set-Content (Join-Path $PSScriptRoot 'result.txt')
} catch {
    $_ | Out-String | Set-Content (Join-Path $PSScriptRoot 'result.txt')
    exit 1
}
'@ | Set-Content (Join-Path $dir 'check.ps1')
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}"' -f (Join-Path $dir 'check.ps1'))
    Register-ScheduledTask -TaskName $user -Action $action -User "$env:COMPUTERNAME\$user" -Password $password -RunLevel Limited | Out-Null
    Start-ScheduledTask -TaskName $user
    $result = Join-Path $dir 'result.txt'
    $deadline = (Get-Date).AddMinutes(4)
    while (-not (Test-Path $result) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
    if (-not (Test-Path $result)) { throw "Test did not finish. Task result: $((Get-ScheduledTaskInfo -TaskName $user).LastTaskResult)" }
    $message = Get-Content $result -Raw
    Write-Host $message
    if ($message.Trim() -ne 'Standard user installation, reinstallation and uninstallation passed.') {
        Get-Content (Join-Path $dir 'setup.log') -Tail 30 -ErrorAction SilentlyContinue
        throw 'Standard user installation test failed.'
    }
} finally {
    Stop-ScheduledTask -TaskName $user -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $user -Confirm:$false -ErrorAction SilentlyContinue
    Remove-LocalUser -Name $user
    if (Test-Path $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
}
