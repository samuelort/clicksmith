# Deploy Clicksmith through Intune

The enterprise installer requires Windows 11, installs native x64 or ARM64 program files under
Program Files and includes .NET 10 Desktop Runtime. It runs in System context, without downloading
dependencies or starting the mouse engine during installation. A user opens Clicksmith from Start.
To start the engine at every sign-in, IT can add /TASKS=startengine to the install command. The
engine runs inside the signed-in user's session with that user's rights.

Remove the old per-user beta before assigning the managed app. Uninstalling the beta leaves the
user's existing settings in AppData, where the managed app can read them.

## Build and sign

On a Windows build machine, use the .NET 10 SDK, Inno Setup 6.3 or later and the
[Microsoft Win32 Content Prep Tool](https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool).
From the windows folder, run scripts/build-intune.ps1 with these arguments:

| Argument | Value |
|---|---|
| -Iscc | Path to ISCC.exe |
| -ContentPrepTool | Path to Microsoft's IntuneWinAppUtil.exe |
| -SignApplication | PowerShell script block accepting one file path and applying a timestamped Authenticode signature with the release identity |
| -InnoSignCommand | Inno SignTool command for the same identity. Use Inno's $f placeholder for the file being signed |
| -AllowUnsigned | Lab builds only. CI uses this switch and labels its artifact unsigned |

The script validates signatures on the Clicksmith binaries and installer for deployable builds.
Inno signs the uninstaller using the same SignTool definition. Consult the
[Inno SignTool syntax](https://jrsoftware.org/inno-setup/documentation/topic_setup_signtool.htm)
when connecting the organisation's signer. Rebuild and release the package when Microsoft patches
the bundled .NET runtime. Output is in build/intune/output.

## Add the Win32 app

| Intune field | Value |
|---|---|
| App type | Windows app (Win32) |
| Upload | Clicksmith-Enterprise.intunewin from a signed build |
| Install behavior | System |
| Install command | Clicksmith-Enterprise.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART |
| Uninstall command | "C:\Program Files\Clicksmith\unins000.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART |
| Requirements | Windows 11 and x64 or ARM64 |
| Detection | Registry key HKEY_LOCAL_MACHINE\SOFTWARE\Clicksmith\Enterprise, value Version, string equals the packaged version. Use the 64-bit registry view |
| Return codes | Keep the standard codes and map nonzero Inno Setup errors to failure. Inno Setup writes a log by default |
| Pilot assignment | Available to a small Windows test group in Company Portal |

Use the installed uninstaller path from the registered Windows entry if the organisation uses a
nonstandard Program Files path. Apply standard Windows application-control policies through IT.
Use Intune supersedence to ship the next release. Reassigning an earlier signed package is the
IT-managed rollback path. Test this with the profiles used in the pilot.

## Machine policy

The managed package disables in-app updates and user-controlled startup. It ships with text snippets,
app launching and primary-button remapping disabled. IT can set these REG_DWORD values in the
64-bit HKLM\SOFTWARE\Policies\Clicksmith key:

| Setting | Value 1 |
|---|---|
| AllowText | Allow text snippets |
| AllowOpenApp | Allow launching approved apps |
| AllowPrimaryButtons | Allow users to opt in to remapping left and right mouse buttons |
| Managed | Apply these managed defaults to compatible Clicksmith installations even without the enterprise installer |

Changes take effect when the app and engine both restart. The engine applies the policy to imported
profiles too. Profiles and their backups stay under %APPDATA%\Clicksmith. Uninstalling the managed
package leaves that user data and any IT policies in place.

## Pilot checks

Run the unsigned CI artifact on a disposable Windows runner. Before assigning a signed build,
check installation under System, startup as a standard user, an upgrade, rollback and uninstall.
Repeat on ARM64 if present in the fleet. Confirm that Clicksmith launches under the real App Control
policy, maps a side button in Teams only, passes the click through elsewhere and behaves correctly
after lock, unlock and sleep. Confirm that neither installation nor in-app updates contact GitHub.
