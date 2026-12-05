# Test in a temporary local user's session without adding that user to Administrators.
param(
    [string]$Installer = (Join-Path $PWD 'build/per-user/Clicksmith-Setup-PerUser.exe'),
    [string]$ExpectedSha256
)
$ErrorActionPreference = 'Stop'
$actualHash = (Get-FileHash -LiteralPath $Installer -Algorithm SHA256).Hash
if ($ExpectedSha256 -and $actualHash -ne $ExpectedSha256) { throw 'Installer SHA-256 mismatch.' }
Write-Host "Installer SHA-256: $actualHash"
$user = 'ClicksmithSmoke-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
$password = 'Aa1!' + [guid]::NewGuid().ToString('N')
$localUser = New-LocalUser -Name $user -Password (ConvertTo-SecureString $password -AsPlainText -Force)
$dir = Join-Path $env:PUBLIC "Documents\$user"
try {
    Add-Type -TypeDefinition @"
using System.Runtime.InteropServices;
using System.Text;
public static class ClicksmithTestProfile
{
    [DllImport("userenv.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    public static extern int CreateProfile(string sid, string name, StringBuilder path, uint pathSize);
}
"@
    $profile = [Text.StringBuilder]::new(260)
    $result = [ClicksmithTestProfile]::CreateProfile($localUser.SID.Value, $user, $profile, [uint32]$profile.Capacity)
    if ($result -ne 0) { throw ('CreateProfile failed with HRESULT 0x{0:X8}.' -f $result) }
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $localUser
    New-Item -ItemType Directory $dir | Out-Null
    icacls.exe $dir /grant ('*{0}:(OI)(CI)M' -f $localUser.SID.Value) | Out-Null
    if ($LASTEXITCODE) { throw 'Unable to give the test account access to its scratch folder.' }
    Copy-Item -LiteralPath $Installer -Destination (Join-Path $dir 'Clicksmith-Setup-PerUser.exe')
    @'
param([string]$ProfilePath, [string]$ExpectedSid)
$ErrorActionPreference = 'Stop'
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $adminSid = 'S-1-5-32-544'
    if ($identity.User.Value -ne $ExpectedSid -or $principal.IsInRole($adminSid) -or
        $adminSid -in $identity.Groups.Value -or $identity.IsSystem) {
        throw 'Test must run as the temporary standard user.'
    }

    # A secondary logon on hosted CI does not initialise Explorer's shell folders.
    # Configure the ordinary folder layout explicitly in this disposable profile's own hive.
    $hive = [Microsoft.Win32.Registry]::Users.OpenSubKey($ExpectedSid, $true)
    if (-not $hive) { throw 'Windows did not load the temporary user hive.' }
    $localAppData = Join-Path $ProfilePath 'AppData\Local'
    $roaming = Join-Path $ProfilePath 'AppData\Roaming'
    $startMenu = Join-Path $roaming 'Microsoft\Windows\Start Menu'
    $programs = Join-Path $startMenu 'Programs'
    $startup = Join-Path $programs 'Startup'
    $folders = @{
        'AppData' = $roaming; 'Local AppData' = $localAppData;
        'Start Menu' = $startMenu; 'Programs' = $programs; 'Startup' = $startup
    }
    try {
        foreach ($subKey in 'User Shell Folders', 'Shell Folders') {
            $folderKey = $hive.CreateSubKey("Software\Microsoft\Windows\CurrentVersion\Explorer\$subKey")
            try {
                foreach ($entry in $folders.GetEnumerator()) {
                    New-Item -ItemType Directory -Force -Path $entry.Value | Out-Null
                    $folderKey.SetValue($entry.Key, $entry.Value, [Microsoft.Win32.RegistryValueKind]::String)
                }
            } finally { $folderKey.Dispose() }
        }
    } finally { $hive.Dispose() }

    # Start-Process can inherit the runner's environment when alternate credentials are used.
    # In particular, Setup needs a temporary directory the target user can write to.
    $env:USERPROFILE = $ProfilePath
    $env:LOCALAPPDATA = $localAppData
    $env:APPDATA = $roaming
    $env:TEMP = Join-Path $localAppData 'Temp'
    $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null

    $app = Join-Path $localAppData 'Programs\Clicksmith'
    $setup = Join-Path $PSScriptRoot 'Clicksmith-Setup-PerUser.exe'
    $uninstaller = Join-Path $app 'unins000.exe'
    $log = Join-Path $PSScriptRoot 'setup.log'
    $flags = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="{0}"' -f $log

    function Run($file, $arguments) {
        $p = Start-Process -FilePath $file -ArgumentList $arguments -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "$file returned $($p.ExitCode)." }
    }

    Run $setup $flags
    'Installation exit code 0' | Add-Content (Join-Path $PSScriptRoot 'steps.txt')
    $appKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6F1C2C61-5D7A-4F5B-9F64-2B3E1C0A1D2C}_is1'
    if (-not (Test-Path -LiteralPath $appKey)) { throw 'Expected a per-user uninstall entry.' }
    Run $setup $flags
    'Reinstallation exit code 0' | Add-Content (Join-Path $PSScriptRoot 'steps.txt')
    foreach ($name in 'Clicksmith.exe', 'Clicksmith.Engine.exe', 'hostfxr.dll', 'PresentationFramework.dll') {
        if (-not (Test-Path -LiteralPath (Join-Path $app $name))) { throw "Missing $name." }
    }
    if (Test-Path -LiteralPath (Join-Path $app 'managed-install')) { throw 'Unexpected managed-install marker.' }
    Run (Join-Path $app 'Clicksmith.Engine.exe') '--stop-installed-processes'
    Run $uninstaller '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
    if ((Test-Path (Join-Path $app 'Clicksmith.exe')) -or (Test-Path -LiteralPath $appKey)) { throw 'Uninstall left the app registered.' }
    'Standard user installation, reinstallation and uninstallation passed.' | Set-Content (Join-Path $PSScriptRoot 'result.txt')
} catch {
    $_ | Out-String | Set-Content (Join-Path $PSScriptRoot 'result.txt')
    exit 1
}
'@ | Set-Content (Join-Path $dir 'check.ps1')
    $credentials = [PSCredential]::new("$env:COMPUTERNAME\$user", (ConvertTo-SecureString $password -AsPlainText -Force))
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}" -ProfilePath "{1}" -ExpectedSid "{2}"' -f (Join-Path $dir 'check.ps1'), $profile.ToString(), $localUser.SID.Value
    $test = Start-Process -FilePath $powershell -ArgumentList $arguments -WorkingDirectory $dir -Credential $credentials -LoadUserProfile -PassThru
    if (-not $test.WaitForExit(90000)) {
        $test.Kill()
        Get-Content (Join-Path $dir 'setup.log') -Tail 30 -ErrorAction SilentlyContinue
        throw 'Standard user installation test timed out.'
    }
    $result = Join-Path $dir 'result.txt'
    if (-not (Test-Path $result)) { throw "The standard-user PowerShell process returned $($test.ExitCode) without a test result." }
    $message = Get-Content $result -Raw
    Get-Content (Join-Path $dir 'steps.txt') -ErrorAction SilentlyContinue
    Write-Host $message
    if ($test.ExitCode -ne 0 -or $message.Trim() -ne 'Standard user installation, reinstallation and uninstallation passed.') {
        Get-Content (Join-Path $dir 'setup.log') -Tail 30 -ErrorAction SilentlyContinue
        throw 'Standard user installation test failed.'
    }
} finally {
    Remove-LocalUser -Name $user
    if (Test-Path $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
}
