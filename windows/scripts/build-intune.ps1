<#
.SYNOPSIS
  Builds a self-contained, system-context Windows 11 installer and wraps it for Intune.
  With -AllowUnsigned, the output is a test artifact for a disposable Windows machine.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Iscc,
    [Parameter(Mandatory)][string]$ContentPrepTool,
    [scriptblock]$SignApplication,
    [string]$InnoSignCommand,
    [switch]$AllowUnsigned
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')
$Iscc = (Resolve-Path -LiteralPath $Iscc).Path
$ContentPrepTool = (Resolve-Path -LiteralPath $ContentPrepTool).Path
if (-not $AllowUnsigned -and (-not $SignApplication -or -not $InnoSignCommand)) {
    throw 'Provide both signing arguments for a deployable package, or use -AllowUnsigned for testing.'
}

function Invoke-Checked([string]$Executable, [string[]]$Arguments) {
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path -Leaf $Executable) failed with exit code $LASTEXITCODE." }
}

function Assert-Signed([string]$File) {
    if ((Get-AuthenticodeSignature -LiteralPath $File).Status -ne 'Valid') {
        throw "Expected a valid Authenticode signature on $File."
    }
}

$version = Get-ClicksmithVersion
$numericVersion = ($version -replace '-.*$', '') + '.0'
$base = Join-Path $script:Root 'build/intune'
$stage = Join-Path $base 'payload'
$source = Join-Path $base 'setup'
$output = Join-Path $base 'output'
Remove-Item $base -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $stage, $source, $output -Force | Out-Null
if (-not $AllowUnsigned) { Assert-Signed $ContentPrepTool }

Push-Location $script:Root
try {
    foreach ($rid in 'win-x64', 'win-arm64') {
        $app = Join-Path $stage $rid
        foreach ($project in 'Clicksmith.App', 'Clicksmith.Engine', 'Clicksmith.DpiProbe') {
            Invoke-Checked 'dotnet' @('publish', "src/$project/$project.csproj", '-c', 'Release', '-r', $rid,
                '--self-contained', 'true', '-p:DebugType=None', '-p:DebugSymbols=false', '-o', $app, '-nologo')
        }
        Set-Content -LiteralPath (Join-Path $app 'managed-install') -Value $version -Encoding ascii
        foreach ($file in 'Clicksmith.exe', 'Clicksmith.Engine.exe', 'Clicksmith.DpiProbe.exe',
            'Clicksmith.dll', 'Clicksmith.Engine.dll', 'Clicksmith.DpiProbe.dll', 'Clicksmith.Core.dll') {
            $binary = Join-Path $app $file
            if ($SignApplication) { & $SignApplication $binary }
            if (-not $AllowUnsigned) { Assert-Signed $binary }
        }
    }

    $defines = @('/Q', "/DAppVersion=$version", "/DNumericVersion=$numericVersion",
        "/DStage=$stage", "/DOutputDir=$source")
    if ($InnoSignCommand) { $defines += @('/DSignRelease', "/SClicksmith=$InnoSignCommand") }
    Invoke-Checked $Iscc ($defines + @('installer\Clicksmith.Enterprise.iss'))
    $setup = Join-Path $source 'Clicksmith-Enterprise.exe'
    if (-not $AllowUnsigned) { Assert-Signed $setup }

    Invoke-Checked $ContentPrepTool @('-c', $source, '-s', $setup, '-o', $output, '-q')
    $package = Join-Path $output 'Clicksmith-Enterprise.intunewin'
    if (-not (Test-Path -LiteralPath $package -PathType Leaf)) { throw 'The Intune package was not created.' }
    Copy-Item -LiteralPath $setup -Destination $output
    $checksums = foreach ($asset in Get-ChildItem -LiteralPath $output -File) {
        "$((Get-FileHash $asset.FullName -Algorithm SHA256).Hash.ToLowerInvariant())  $($asset.Name)"
    }
    $checksums | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ascii
    Write-Host "Clicksmith $version Intune package: $package"
}
finally {
    Pop-Location
}
