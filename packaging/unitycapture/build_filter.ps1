# build_filter.ps1
#
# Builds stream mode's virtual camera filter -- Unity Capture, patched -- into
# vendor\unitycapture\, where reflex.iss expects it (PACKAGING.md step 2c).
#
# THE PATCH (stream_time.patch): upstream stamps each frame it hands a capture
# graph with a frame count (n x 1/30 s from 0, never reset between runs), not
# with the time the frame arrived. Panopto's recorder stamps the microphone
# with the graph's clock, so the picture landed a different distance from the
# sound in every recording and drifted within one -- measured 2026-12-17 at
# anything from ~0 to ~175 ms in one sitting. The patch stamps with the
# graph's stream time, as a webcam's driver does. See DECISIONS.md.
#
# Needs: git, and Visual Studio (or its Build Tools) with the "Desktop
# development with C++" workload. Upstream is pinned to the commit the patch
# was written against; moving it means re-checking the patch still applies.
#
# Usage, from anywhere:  powershell -ExecutionPolicy Bypass -File build_filter.ps1

$ErrorActionPreference = "Stop"

$Upstream = "https://github.com/schellingb/UnityCapture"
$Commit   = "3ed54c325e0ad71afcf4f246c07e5e17b3d7f2d2"

$Here   = $PSScriptRoot
$Repo   = Resolve-Path (Join-Path $Here "..\..")
$Out    = Join-Path $Repo "vendor\unitycapture"
$Work   = Join-Path ([IO.Path]::GetTempPath()) "reflex-unitycapture-build"

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) { throw "Visual Studio is not installed (no vswhere.exe)." }
$msbuild = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -First 1
if (-not $msbuild) { throw "No Visual Studio with the C++ workload found." }

if (Test-Path $Work) { Remove-Item -Recurse -Force $Work }
git clone --quiet $Upstream $Work
if ($LASTEXITCODE) { throw "git clone failed." }
git -C $Work checkout --quiet $Commit
if ($LASTEXITCODE) { throw "Pinned commit $Commit not found upstream." }
git -C $Work apply (Join-Path $Here "stream_time.patch")
if ($LASTEXITCODE) { throw "stream_time.patch no longer applies to $Commit." }

# The project file names toolsets only up to VS 2017 (v141); pass the
# installed one's, and the newest Windows 10/11 SDK.
$vsMajor = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -property installationVersion).Split(".")[0]
$toolset = @{ "17" = "v143"; "18" = "v145" }[$vsMajor]
if (-not $toolset) { throw "Unrecognised Visual Studio version $vsMajor; add its toolset here." }
& $msbuild (Join-Path $Work "Source\UnityCaptureFilter.vcxproj") /nologo /verbosity:minimal `
    /p:Configuration=Release /p:Platform=x64 /p:PlatformToolset=$toolset /p:WindowsTargetPlatformVersion=10.0
if ($LASTEXITCODE) { throw "Build failed." }

$dll = Get-ChildItem -Recurse -Path $Work -Filter "UnityCaptureFilter64.dll" |
    Where-Object { $_.FullName -notlike "*\Install\*" } | Select-Object -First 1
if (-not $dll) { throw "Build produced no UnityCaptureFilter64.dll." }

New-Item -ItemType Directory -Force $Out | Out-Null
try { Copy-Item $dll.FullName (Join-Path $Out "UnityCaptureFilter64.dll") -Force }
catch { throw "The filter in $Out is in use: close every app that lists cameras (Panopto, browsers) and re-run. The build is in $Work." }
@"
UnityCaptureFilter64.dll -- Unity Capture, modified for Reflex.

Source: $Upstream (commit $Commit)
Modification: frames are timestamped with the DirectShow graph's stream
time instead of a frame count (Reflex: packaging/unitycapture/stream_time.patch).

Unity Capture -- Copyright (c) 2018 Bernhard Schelling
Based on UnityCam -- Copyright (c) 2016 MHD Yamen Saraiji
Licensed under the MIT License:

$((Get-Content (Join-Path $Work "Source\UnityCaptureFilter.cpp") -TotalCount 26 | Select-Object -Skip 8) -join "`r`n")
"@ | Set-Content -Encoding UTF8 (Join-Path $Out "NOTICE.txt")

Remove-Item -Recurse -Force $Work
Write-Host "Built $Out\UnityCaptureFilter64.dll (patched, $Commit)."
Write-Host "Re-register it to test on this machine (elevated): regsvr32 `"$Out\UnityCaptureFilter64.dll`""
