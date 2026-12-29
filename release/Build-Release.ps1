<#
.SYNOPSIS
  Builds the portable release ZIP of Slovak LOD Tweak and smoke-tests it.

  1. Checks the sources (UTF-8 BOM + ASCII for .ps1, parse errors).
  2. Runs the test suite (skip with -SkipTests).
  3. Stages the release folder:
       Slovak LOD Tweak vX.Y\
         Slovak LOD Tweak.bat   (start here)
         README.txt
         app\LodTweak.ps1
         app\src\...
  4. Zips it (forward-slash entry names, works with every unzip tool).
  5. Extracts the ZIP to a temp folder, marks the files as downloaded from the internet
     (Mark-of-the-Web) and runs the launcher there: -ListPresets, -Preview (reads the real
     driver if present), -Status, plus the "run from inside the ZIP" error path.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -STA -File release\Build-Release.ps1
#>
param(
    [switch]$SkipTests,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $Root 'dist' }
. (Join-Path $Root 'src\LodTweak.Core.ps1')   # only for $AppName / $AppVersion

$ReleaseName = "$AppName v$AppVersion"
$ZipName = ($AppName -replace '\s', '') + "-v$AppVersion.zip"   # SlovakLODTweak-v3.2.zip
$AppFiles = @('LodTweak.ps1', 'src\LodTweak.Core.ps1', 'src\LodTweak.Results.ps1', 'src\LodTweak.Gui.ps1', 'src\MainWindow.xaml', 'src\NvDrs.cs')

function Step([string]$Text) { Write-Host "`n== $Text" -ForegroundColor Cyan }
function Fail([string]$Text) { throw "RELEASE CHECK FAILED: $Text" }

# ---------------------------------------------------------------- 1. source checks
Step 'Checking sources'
foreach ($rel in $AppFiles + 'LodTweak.bat') {
    $path = Join-Path $Root $rel
    if (-not (Test-Path -LiteralPath $path)) { Fail "missing $rel" }
    $bytes = [IO.File]::ReadAllBytes($path)
    $start = 0
    if ($rel -like '*.ps1') {
        if (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) { Fail "$rel needs a UTF-8 BOM (Windows PowerShell 5.1)" }
        $start = 3
        $tokens = $null; $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        if ($errors.Count) { Fail "$rel has parse errors: $($errors[0].Message) (line $($errors[0].Extent.StartLineNumber))" }
    }
    for ($i = $start; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -gt 0x7F) { Fail "$rel contains non-ASCII characters (byte $i)" } }
    if ($rel -like '*.bat' -and ([Text.Encoding]::ASCII.GetString($bytes) -match "[^`r]`n")) { Fail "$rel needs CRLF line endings" }
    Write-Host "  ok  $rel"
}
[xml]$null = [IO.File]::ReadAllText((Join-Path $Root 'src\MainWindow.xaml'))
Write-Host '  ok  MainWindow.xaml is valid XML'

# ---------------------------------------------------------------- 2. tests
if ($SkipTests) {
    Step 'Tests skipped (-SkipTests)'
} else {
    Step 'Running the test suite'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File (Join-Path $Root 'tests\Run-Tests.ps1')
    if ($LASTEXITCODE -ne 0) { Fail 'tests failed' }
}

# ---------------------------------------------------------------- 3. stage
Step "Staging '$ReleaseName'"
$stageRoot = Join-Path $OutDir 'stage'
$stage = Join-Path $stageRoot $ReleaseName
if (Test-Path -LiteralPath $stageRoot) { Remove-Item -LiteralPath $stageRoot -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $stage 'app\src') | Out-Null
Copy-Item -LiteralPath (Join-Path $Root 'LodTweak.bat') -Destination (Join-Path $stage "$AppName.bat")
foreach ($rel in $AppFiles) { Copy-Item -LiteralPath (Join-Path $Root $rel) -Destination (Join-Path $stage "app\$rel") }
$readme = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'README.txt')).Replace('{VERSION}', "v$AppVersion")
$readme = $readme -replace "`r?`n", "`r`n"
[IO.File]::WriteAllText((Join-Path $stage 'README.txt'), $readme, (New-Object Text.ASCIIEncoding))
Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object { Write-Host "  + $($_.FullName.Substring($stage.Length + 1))" }

# ---------------------------------------------------------------- 4. zip
Step "Creating $ZipName"
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$zipPath = Join-Path $OutDir $ZipName
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
$fs = [IO.File]::Open($zipPath, [IO.FileMode]::CreateNew)
try {
    $zip = New-Object System.IO.Compression.ZipArchive -ArgumentList $fs, ([System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($f in Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName) {
            $entryName = $ReleaseName + '/' + $f.FullName.Substring($stage.Length + 1).Replace('\', '/')
            $entry = $zip.CreateEntry($entryName, [System.IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = $f.LastWriteTime
            $in = $f.OpenRead(); $out = $entry.Open()
            try { $in.CopyTo($out) } finally { $out.Dispose(); $in.Dispose() }
        }
    } finally { $zip.Dispose() }
} finally { $fs.Dispose() }
Remove-Item -LiteralPath $stageRoot -Recurse -Force   # only the ZIP is the release

# ---------------------------------------------------------------- 5. smoke test of the extracted ZIP
Step 'Smoke-testing the extracted ZIP (as downloaded from the internet)'
$smoke = Join-Path ([IO.Path]::GetTempPath()) ("SLT-smoke-" + [guid]::NewGuid().ToString('N').Substring(0, 6) + "\it's a test & more")
New-Item -ItemType Directory -Force -Path $smoke | Out-Null
$oldData = $env:LODTWEAK_DATA
$env:LODTWEAK_DATA = Join-Path $smoke 'data'   # keep the real data folder clean
try {
    [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $smoke)
    $app = Join-Path $smoke $ReleaseName
    $bat = Join-Path $app "$AppName.bat"
    $files = @(Get-ChildItem -LiteralPath $app -Recurse -File)
    foreach ($f in $files) { Set-Content -LiteralPath $f.FullName -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" }

    foreach ($rel in $AppFiles) {
        $a = (Get-FileHash -LiteralPath (Join-Path $Root $rel)).Hash
        $b = (Get-FileHash -LiteralPath (Join-Path $app "app\$rel")).Hash
        if ($a -ne $b) { Fail "extracted $rel differs from the source" }
    }
    Write-Host "  ok  $($files.Count) files extracted to a path with spaces, ' and &, identical to the source"

    $out = & $bat -ListPresets
    if ($LASTEXITCODE -ne 0 -or @($out).Count -ne $Presets.Count) { Fail "-ListPresets (exit $LASTEXITCODE): $out" }
    Write-Host '  ok  -ListPresets'

    $blocked = @($files | Where-Object { $_.Extension -ne '.bat' -and $_.Name -ne 'README.txt' } |
            Where-Object { Get-Item -LiteralPath $_.FullName -Stream Zone.Identifier -ErrorAction SilentlyContinue })
    if ($blocked.Count) { Fail "still blocked after launch: $($blocked.Name -join ', ')" }
    Write-Host '  ok  launcher unblocked the app files'

    $null = & $bat -Preset Nope 2>$null
    if ($LASTEXITCODE -ne 1) { Fail "unknown preset should exit 1, got $LASTEXITCODE" }
    Write-Host '  ok  errors exit with code 1'

    if (Test-Path (Join-Path $env:SystemRoot 'System32\nvapi64.dll')) {
        $out = & $bat -Preset FireStrike -Preview
        if ($LASTEXITCODE -ne 0) { Write-Host ($out -join "`n"); Fail "-Preview exit $LASTEXITCODE" }
        Write-Host '  ok  -Preset FireStrike -Preview against the real driver (read-only, fresh settings):'
        $out | ForEach-Object { Write-Host "        $_" -ForegroundColor DarkGray }
        $null = & $bat -Status
        if ($LASTEXITCODE -ne 0) { Fail "-Status exit $LASTEXITCODE" }
        Write-Host '  ok  -Status'
    } else {
        Write-Host '  --  no NVIDIA driver: -Preview / -Status skipped' -ForegroundColor DarkYellow
    }

    # double-clicking the .bat inside the ZIP in Explorer extracts only the .bat
    $lonely = Join-Path $smoke 'lonely'
    New-Item -ItemType Directory -Path $lonely | Out-Null
    Copy-Item -LiteralPath $bat -Destination $lonely
    $msg = cmd.exe /c "`"$(Join-Path $lonely "$AppName.bat")`" < nul"
    if ($LASTEXITCODE -ne 1 -or ($msg -join ' ') -notlike '*Extract the whole ZIP first*') { Fail "missing-files message (exit $LASTEXITCODE): $msg" }
    Write-Host '  ok  .bat alone (run from inside the ZIP) explains how to extract'
} finally {
    $env:LODTWEAK_DATA = $oldData
    Remove-Item -LiteralPath (Split-Path -Parent $smoke) -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- done
$zipItem = Get-Item -LiteralPath $zipPath
$hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
Step 'Release ready'
Write-Host ("  {0}  ({1:N0} KB)" -f $zipItem.FullName, ($zipItem.Length / 1KB)) -ForegroundColor Green
Write-Host "  SHA256 $hash"
[pscustomobject]@{ Zip = $zipItem.FullName; Size = $zipItem.Length; Sha256 = $hash; Version = $AppVersion }
