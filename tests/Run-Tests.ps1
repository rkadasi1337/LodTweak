<#
.SYNOPSIS
  Slovak LOD Tweak test suite. Needs no admin rights and never writes the real driver profiles.

  * Unit tests run the real core logic against an in-memory fake NVAPI driver
    (it models the DRS session: changes count only after Save, Close discards them).
  * Driver tests only READ the real NVIDIA driver (skipped without nvapi64.dll).
  * GUI tests load the window off-screen, drive it and render it to a PNG.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1 -ScreenshotDir .\out -SkipDriver
#>
param(
    [switch]$SkipDriver,
    [switch]$SkipGui,
    [string]$ScreenshotDir,
    [string]$Filter = '*'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$TestRoot = Join-Path ([IO.Path]::GetTempPath()) ('LodTweakTests-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $TestRoot | Out-Null
$OldDataEnv = $env:LODTWEAK_DATA
$OldResultsEnv = $env:LODTWEAK_RESULTS
$env:LODTWEAK_RESULTS = Join-Path $TestRoot 'no-results'
$env:LODTWEAK_DATA = Join-Path $TestRoot 'data-entry'   # child processes never touch the real data folder

. (Join-Path $Root 'src\LodTweak.Core.ps1')
. (Join-Path $Root 'src\LodTweak.Results.ps1')
. (Join-Path $Root 'src\LodTweak.Gui.ps1')
$Results = New-Object System.Collections.Generic.List[object]
$Captured = New-Object System.Collections.Generic.List[object]
$Counter = @{ N = 0; File = 0 }

# ---------------------------------------------------------------- mini test framework
function Assert-Equal($Expected, $Actual, [string]$What = 'value') {
    $e = (@($Expected) | ForEach-Object { "$_" }) -join ' | '
    $a = (@($Actual) | ForEach-Object { "$_" }) -join ' | '
    if ($e -cne $a) { throw "${What}: expected <$e> but got <$a>" }
}
function Assert-True($Condition, [string]$What) { if (-not $Condition) { throw "Expected: $What" } }
function Assert-Throws([scriptblock]$Body, [string]$Like) {
    try { & $Body } catch {
        $m = Get-ErrorMessage $_
        if ($Like -and $m -notlike $Like) { throw "Wrong error. Expected like <$Like> but got <$m>" }
        return
    }
    throw "Expected an error like <$Like>, but nothing was thrown."
}
function Assert-LogContains([string]$Like) {
    $hit = @($Captured | Where-Object { $_.Message -like $Like })
    if ($hit.Count -eq 0) { throw "Log has no line like <$Like>. Log:`n  " + (($Captured | ForEach-Object { $_.Message }) -join "`n  ") }
}

function It([string]$Name, [scriptblock]$Body) {
    if ($Name -notlike $Filter) { return }
    $Counter.N++
    Set-DataDir (Join-Path $TestRoot "data$($Counter.N)")
    $Captured.Clear()
    $Log.Sink = { param($Message, $Level) $Captured.Add([pscustomobject]@{ Message = $Message; Level = $Level }) }
    New-StandardFake
    try {
        & $Body
        $Results.Add([pscustomobject]@{ Name = $Name; Ok = $true; Skipped = $false })
        Write-Host "  PASS  $Name" -ForegroundColor Green
    } catch {
        $Results.Add([pscustomobject]@{ Name = $Name; Ok = $false; Skipped = $false })
        Write-Host "  FAIL  $Name" -ForegroundColor Red
        Write-Host "        $(Get-ErrorMessage $_)" -ForegroundColor Red
        Write-Host "        at line $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())" -ForegroundColor DarkGray
    } finally {
        $Log.Sink = $null
        if ($Fake.Session) { $Results[$Results.Count - 1].Ok = $false; Write-Host '        driver session left open!' -ForegroundColor Red; $Fake.Session = $null }
    }
}
function Skip([string]$Name, [string]$Reason) {
    if ($Name -notlike $Filter) { return }
    $Results.Add([pscustomobject]@{ Name = $Name; Ok = $true; Skipped = $true })
    Write-Host "  SKIP  $Name ($Reason)" -ForegroundColor DarkYellow
}
function Section([string]$Title) { Write-Host "`n$Title" -ForegroundColor Cyan }

# ---------------------------------------------------------------- fake NVAPI driver
$Fake = @{ Committed = $null; Session = $null; Saves = 0; FailOn = @{} }

function New-FakeState { @{ Profiles = @{}; Apps = @{}; Global = @{} } }
function Copy-FakeState($s) {
    $c = New-FakeState
    foreach ($k in $s.Profiles.Keys) { $c.Profiles[$k] = @{ User = $s.Profiles[$k].User.Clone(); Predef = $s.Profiles[$k].Predef.Clone() } }
    $c.Apps = $s.Apps.Clone()
    $c.Global = $s.Global.Clone()
    return $c
}
function Reset-FakeDriver {
    $Fake.Committed = New-FakeState
    $Fake.Session = $null
    $Fake.Saves = 0
    $Fake.FailOn = @{}   # function name -> number of calls before it throws
}
function Add-FakeProfile([string]$Name, [hashtable]$User = @{}, [hashtable]$Predef = @{}, [string[]]$Exes = @()) {
    $p = @{ User = @{}; Predef = @{} }
    foreach ($k in $User.Keys) { $p.User[[uint32]$k] = [uint32]$User[$k] }
    foreach ($k in $Predef.Keys) { $p.Predef[[uint32]$k] = [uint32]$Predef[$k] }
    $Fake.Committed.Profiles[$Name] = $p
    foreach ($e in $Exes) { $Fake.Committed.Apps[$e.ToLowerInvariant()] = $Name }
}
# Profiles that look like the real driver on the test machine (see NVAPI exe mapping).
function New-StandardFake {
    Reset-FakeDriver
    $Fake.Committed.Global[$SettingId.AutoLod] = [uint32]1
    Add-FakeProfile '3DMark' -Exes '3DMark.exe'
    Add-FakeProfile '3DMark Fire Strike' -Exes '3DMarkICFWorkload.exe', '3DMarkICFDemo.exe' `
        -User @{ ($SettingId.LodBias) = 0x10 } -Predef @{ ($SettingId.TrSSAA) = 0x00 }
    Add-FakeProfile '3DMark TimeSpy' -Exes '3DMarkTimeSpy.exe' -User @{ ($SettingId.LodBias) = 0x08 }
    Add-FakeProfile '3DMark Port Royal DLSS' -Exes '3DMarkPortRoyal.exe'
    Add-FakeProfile '3DMark Vantage' -Exes '3DMarkVantageGame.exe'
    Add-FakeProfile 'Other Game' -Exes 'Foo.exe'
}
function Get-FakeSnapshot {
    $s = $Fake.Committed
    $lines = foreach ($n in ($s.Profiles.Keys | Sort-Object)) {
        $p = $s.Profiles[$n]
        $u = ($p.User.Keys | Sort-Object | ForEach-Object { '{0:X8}={1:X}' -f $_, $p.User[$_] }) -join ','
        $d = ($p.Predef.Keys | Sort-Object | ForEach-Object { '{0:X8}={1:X}' -f $_, $p.Predef[$_] }) -join ','
        "$n [user $u] [predef $d]"
    }
    $apps = ($s.Apps.Keys | Sort-Object | ForEach-Object { "$_>$($s.Apps[$_])" }) -join ','
    return (@($lines) + "apps: $apps") -join "`n"
}
function Get-FakeValue([string]$ProfileName, [uint32]$Id) {
    $p = $Fake.Committed.Profiles[$ProfileName]
    if ($p -and $p.User.ContainsKey($Id)) { return $p.User[$Id] }
    return $null
}
function Assert-FakeOpen([string]$Fn) {
    if (-not $Fake.Session) { throw "$Fn called without an open driver session" }
    if ($Fake.FailOn.ContainsKey($Fn)) {
        if ($Fake.FailOn[$Fn] -le 0) { throw "Simulated NVAPI failure in $Fn" }
        $Fake.FailOn[$Fn]--
    }
}
function Get-FakeProfileOrThrow([string]$ProfileName) {
    $p = $Fake.Session.Profiles[$ProfileName]
    if (-not $p) { throw "Profile '$ProfileName' does not exist." }
    return $p
}

# the driver seam, replaced by the fake (same names as in LodTweak.Core.ps1)
function Open-Drs { if ($Fake.Session) { throw 'Driver session is already open' }; $Fake.Session = Copy-FakeState $Fake.Committed }
function Close-Drs { $Fake.Session = $null }
function Save-Drs { Assert-FakeOpen 'Save-Drs'; $Fake.Committed = Copy-FakeState $Fake.Session; $Fake.Saves++ }
function Get-DrsDriverVersion { '621.01' }
function Test-DrsProfile([string]$ProfileName) { Assert-FakeOpen 'Test-DrsProfile'; $Fake.Session.Profiles.ContainsKey($ProfileName) }
function Get-DrsExeProfile([string]$ExePath) {
    Assert-FakeOpen 'Get-DrsExeProfile'
    $n = [IO.Path]::GetFileName($ExePath).ToLowerInvariant()
    if ($Fake.Session.Apps.ContainsKey($n)) { return $Fake.Session.Apps[$n] }
    return ''
}
function Add-DrsExe([string]$ProfileName, [string]$ExeName) {
    Assert-FakeOpen 'Add-DrsExe'
    if (-not $Fake.Session.Profiles.ContainsKey($ProfileName)) { $Fake.Session.Profiles[$ProfileName] = @{ User = @{}; Predef = @{} } }
    $Fake.Session.Apps[$ExeName.ToLowerInvariant()] = $ProfileName
}
function Get-DrsSetting([string]$ProfileName, [uint32]$Id) {
    Assert-FakeOpen 'Get-DrsSetting'
    $p = Get-FakeProfileOrThrow $ProfileName
    if ($p.User.ContainsKey($Id)) { return [pscustomobject]@{ Found = $true; InProfile = $true; UserModified = $true; Value = [uint32]$p.User[$Id] } }
    if ($p.Predef.ContainsKey($Id)) { return [pscustomobject]@{ Found = $true; InProfile = $true; UserModified = $false; Value = [uint32]$p.Predef[$Id] } }
    if ($Fake.Session.Global.ContainsKey($Id)) { return [pscustomobject]@{ Found = $true; InProfile = $false; UserModified = $false; Value = [uint32]$Fake.Session.Global[$Id] } }
    return [pscustomobject]@{ Found = $false; InProfile = $false; UserModified = $false; Value = [uint32]0 }
}
function Set-DrsDword([string]$ProfileName, [uint32]$Id, [uint32]$Value) {
    Assert-FakeOpen 'Set-DrsDword'
    (Get-FakeProfileOrThrow $ProfileName).User[$Id] = $Value
}
function Restore-DrsSetting([string]$ProfileName, [uint32]$Id, [bool]$InProfile, [bool]$UserModified, [uint32]$Value) {
    Assert-FakeOpen 'Restore-DrsSetting'
    $p = $Fake.Session.Profiles[$ProfileName]
    if (-not $p) { return }
    if ($UserModified) { $p.User[$Id] = $Value } else { $p.User.Remove($Id) }   # predefined / inherited value comes back
}
function Remove-DrsProfile([string]$ProfileName) {
    Assert-FakeOpen 'Remove-DrsProfile'
    $Fake.Session.Profiles.Remove($ProfileName)
    foreach ($k in @($Fake.Session.Apps.Keys)) { if ($Fake.Session.Apps[$k] -eq $ProfileName) { $Fake.Session.Apps.Remove($k) } }
}

# ---------------------------------------------------------------- fake install folders
function New-FakeFile([string]$Path) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    [IO.File]::WriteAllBytes($Path, [byte[]](0x4D, 0x5A))
}
$Fake3DMark = Join-Path $TestRoot 'Steam\steamapps\common\3DMark'
foreach ($f in 'SystemInfoSetupAssistant.exe', 'bin\x64\3DMark.exe', 'bin\x64\DirectStorageCollector.exe', 'bin\x64\jre\bin\java.exe',
    'bin\x64\jre_arm\bin\javaw.exe', 'bin\x64\slinfo\slinfo.exe', 'dlc\fire-strike-test\bin\x64\3DMarkICFWorkload.exe',
    'dlc\fire-strike-test\bin\x64\3DMarkICFDemo.exe', 'dlc\time-spy-test\bin\x64\3DMarkTimeSpy.exe',
    'dlc\port-royal-test\bin\x64\3DMarkPortRoyal.exe', 'dlc\port-royal-test\bin\ARM64\3DMarkPortRoyal.exe') {
    New-FakeFile (Join-Path $Fake3DMark $f)
}
$FakeVantage = Join-Path $TestRoot 'Futuremark\3DMark Vantage'
foreach ($f in '3DMarkVantage.exe', 'bin\3DMarkVantageGame.exe', 'vcredist_x86.exe', 'unins000.exe', 'Tools\Foo.exe') {
    New-FakeFile (Join-Path $FakeVantage $f)
}

function Invoke-FireStrike([double]$Lod = 3, [switch]$Preview) {
    Invoke-Apply -PresetKey FireStrike -Lod $Lod -Mode ReplayAll -Folder $Fake3DMark -Preview:$Preview
}

# ---------------------------------------------------------------- fake 3DMark results
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# Uses a fresh results folder for the current test.
function New-ResultsDir {
    $env:LODTWEAK_RESULTS = Join-Path $Paths.Data '3DMark results'
    New-Item -ItemType Directory -Force -Path $env:LODTWEAK_RESULTS | Out-Null
}
# Same structure as the files 3DMark 2.31 writes.
function New-FakeRun([double]$Graphics, [DateTimeOffset]$Start, [string]$Test = 'FireStrike', [double]$Seconds = 120, [string]$Label) {
    $finish = $Start.AddSeconds($Seconds)
    if (-not $Label) { $Label = "$([int]$Graphics)" }
    $Counter.File++
    $path = Join-Path $env:LODTWEAK_RESULTS ('3DMark-{0}-{1}-{2:yyyyMMddHHmmss}{3}.3dmark-result' -f $Test, $Label, $finish, $Counter.File)
    $g = $Graphics.ToString($Invariant); $g1 = ($Graphics / 200).ToString($Invariant); $g2 = ($Graphics / 250).ToString($Invariant)
    $p = $Test + $(if ($Test -notlike '*Custom') { 'Performance' })
    $result = "<?xml version=`"1.0`" encoding=`"UTF-8`"?><benchmark><results><result><name/><passIndex>-1</passIndex><${p}GraphicsScore>$g</${p}GraphicsScore>" +
        "<${p}PhysicsScore>50000</${p}PhysicsScore><${p}3DMarkScore>40000</${p}3DMarkScore><${p}CombinedScore>0</${p}CombinedScore></result><result><passIndex>0</passIndex>" +
        "<${p}GraphicsScoreForPass>1</${p}GraphicsScoreForPass><${p}GraphicsTest1>$g1</${p}GraphicsTest1><${p}GraphicsTest2>$g2</${p}GraphicsTest2></result></results></benchmark>"
    $fmt = "yyyy-MM-ddTHH:mm:ss.fffffff'00'zzz"   # 9 decimals like 3DMark
    $info = "<benchmark><application_info><info><name>benchmark_start_time</name>`n <value>$($Start.ToString($fmt, $Invariant))</value></info>" +
        "<info><name>benchmark_finish_time</name>`n <value>$($finish.ToString($fmt, $Invariant))</value></info></application_info></benchmark>"
    $zip = [IO.Compression.ZipFile]::Open($path, 'Create')
    try {
        foreach ($e in @('Result.xml', $result), @('Arielle.xml', $info)) {
            $w = New-Object System.IO.StreamWriter -ArgumentList $zip.CreateEntry($e[0]).Open()
            $w.Write($e[1]); $w.Dispose()
        }
    } finally { $zip.Dispose() }
    return $path
}
function New-HistoryEntry([DateTimeOffset]$Time, [DateTimeOffset]$Seen, $Lod, [string]$Driver = '621.01') {
    [pscustomobject]@{ Preset = 'FireStrike'; Time = $Time; Seen = $Seen; Tweak = ($null -ne $Lod); Lod = [double]$Lod; TrSSAA = [uint32]$(if ($null -ne $Lod) { 8 } else { 0 }); AutoLod = [uint32]0; Driver = $Driver }
}
# Runs with a given LOD ($null = no tweak) as Get-BenchRuns returns them.
function New-RunSet($Lod, [double[]]$Scores, [string]$Driver = '621.01') {
    foreach ($s in $Scores) {
        [pscustomobject]@{ File = "x$s"; Test = 'FireStrike'; Start = [DateTimeOffset]::Now; Finish = [DateTimeOffset]::Now; Score = 40000; Graphics = $s; Physics = 1; Combined = 1; Gt1 = 200.0; Gt2 = 180.0
            Known = $true; Tweak = ($null -ne $Lod); Lod = [double]$Lod; TrSSAA = [uint32]$(if ($null -ne $Lod) { 8 } else { 0 }); AutoLod = [uint32]0; Driver = $Driver }
    }
}

# ================================================================= tests
Write-Host "$AppName $AppVersion tests  (temp: $TestRoot)"

Section 'LOD values'
It 'ConvertTo-LodRaw matches the NVAPI encoding (LOD x 8, int32)' {
    Assert-Equal 0x18 (ConvertTo-LodRaw 3) '+3'
    Assert-Equal 0x78 (ConvertTo-LodRaw 15) '+15'
    Assert-Equal 0x80 (ConvertTo-LodRaw 16) '+16'
    Assert-Equal 1 (ConvertTo-LodRaw 0.125) '+0.125'
    Assert-Equal ([uint32]4294967272) (ConvertTo-LodRaw -3) '-3 (0xFFFFFFE8)'
    Assert-Equal -3 (ConvertFrom-LodRaw ([uint32]4294967272)) 'raw -3'
}
It 'LOD round-trips over the whole range in 0.125 steps' {
    for ($i = -24; $i -le 216; $i++) {
        $v = $i / 8.0
        if ((ConvertFrom-LodRaw (ConvertTo-LodRaw $v)) -ne $v) { throw "round-trip failed for $v" }
    }
}
It 'Format-Lod ignores the Windows culture (sk-SK uses a comma)' {
    $old = [Threading.Thread]::CurrentThread.CurrentCulture
    try {
        [Threading.Thread]::CurrentThread.CurrentCulture = 'sk-SK'
        Assert-Equal '+2.5' (Format-Lod 2.5)
        Assert-Equal '-0.125' (Format-Lod -0.125)
        Assert-Equal '0' (Format-Lod 0)
        Assert-Equal '+27' (Format-Lod 27)
    } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
}
It 'ConvertFrom-LodText parses, rounds to 0.125 and clamps' {
    Assert-Equal 3 (ConvertFrom-LodText '+3')
    Assert-Equal 2.5 (ConvertFrom-LodText '2,5')
    Assert-Equal 12.125 (ConvertFrom-LodText ' 12.13 ')
    Assert-Equal 27 (ConvertFrom-LodText '99')
    Assert-Equal -3 (ConvertFrom-LodText '-10')
    Assert-Equal 10 (ConvertFrom-LodText '1e1')
    Assert-True ($null -eq (ConvertFrom-LodText 'abc')) 'abc -> null'
    Assert-True ($null -eq (ConvertFrom-LodText '')) 'empty -> null'
    Assert-True ($null -eq (ConvertFrom-LodText 'NaN')) 'NaN -> null'
}
It 'Format-SettingState shows default / unchanged / values' {
    $notFound = [pscustomobject]@{ Found = $false; InProfile = $false; UserModified = $false; Value = [uint32]0 }
    $lod = [pscustomobject]@{ Found = $true; InProfile = $true; UserModified = $true; Value = [uint32]0x18 }
    Assert-Equal 'LOD +3 | TrSSAA default | Driver LOD unchanged' (Format-SettingState $lod $notFound $null)
    Assert-Equal 'LOD -3 | TrSSAA 0x08 | Driver LOD off' (Format-SettingState -3.0 ([uint32]8) 0)
}

Section 'Finding benchmarks'
It 'Get-BenchExes skips installers, SystemInfo, Java, slinfo and ARM64 builds' {
    $names = @(Get-BenchExes $Fake3DMark | ForEach-Object { $_.Name })
    Assert-Equal '3DMark.exe | 3DMarkICFDemo.exe | 3DMarkICFWorkload.exe | 3DMarkPortRoyal.exe | 3DMarkTimeSpy.exe' (($names | Sort-Object) -join ' | ')
}
It 'Fire Strike ExeMatch finds only the Fire Strike workload/demo' {
    $names = @(Get-BenchExes $Fake3DMark $Presets.FireStrike.ExeMatch | ForEach-Object { $_.Name } | Sort-Object)
    Assert-Equal '3DMarkICFDemo.exe | 3DMarkICFWorkload.exe' ($names -join ' | ')
}
It 'Resolve-PathCase restores the real folder case' {
    $real = Join-Path $TestRoot 'CaseTest\MixedCase Folder'
    New-Item -ItemType Directory -Force -Path $real | Out-Null
    $resolved = Resolve-PathCase $real.ToLowerInvariant()
    Assert-True ($resolved -clike '*\CaseTest\MixedCase Folder') "case restored: $resolved"
    Assert-Equal 'X:\does\not\exist' (Resolve-PathCase 'X:\does\not\exist') 'missing path unchanged'
}
It 'Find-SuiteFolder uses the saved folder from config.json' {
    Set-ConfigValue '3DMark' $Fake3DMark.ToLowerInvariant()
    Assert-Equal $Fake3DMark (Find-SuiteFolder '3DMark')
}
It 'Steam libraries on missing drives are ignored (regression)' {
    foreach ($lib in Get-SteamLibraries) { Assert-True (Test-Path -LiteralPath $lib) "library exists: $lib" }
    foreach ($suite in $Suites.Keys) { $null = Find-SuiteFolder $suite }   # used to throw "Cannot find drive"
}
It 'Config keeps several values' {
    Set-ConfigValue 'LastPreset' 'Vantage'
    Set-ConfigValue '3DMark' 'C:\x'
    $c = Get-Config
    Assert-Equal 'Vantage' $c.LastPreset
    Assert-Equal 'C:\x' $c['3DMark']
}

Section 'Apply / Restore (fake driver)'
It 'Fire Strike changes only the "3DMark Fire Strike" profile' {
    $before = Get-FakeSnapshot
    Invoke-FireStrike
    Assert-Equal 0x18 (Get-FakeValue '3DMark Fire Strike' $SettingId.LodBias) 'LOD bias'
    Assert-Equal 0x08 (Get-FakeValue '3DMark Fire Strike' $SettingId.TrSSAA) 'TrSSAA'
    Assert-Equal 0 (Get-FakeValue '3DMark Fire Strike' $SettingId.AutoLod) 'Driver LOD'
    $after = Get-FakeSnapshot
    foreach ($other in '3DMark TimeSpy', '3DMark Port Royal DLSS', '3DMark ', 'Other Game') {
        $b = ($before -split "`n") | Where-Object { $_ -like "$other*" -and $_ -notlike '3DMark Fire Strike*' }
        $a = ($after -split "`n") | Where-Object { $_ -like "$other*" -and $_ -notlike '3DMark Fire Strike*' }
        Assert-Equal $b $a "profile '$other' untouched"
    }
    Assert-Equal 1 $Fake.Saves 'saved once'
    Assert-Equal 3 (Get-Backup).Count 'backup entries'
    Assert-True (Test-BackupExists) 'tweak active'
    Assert-LogContains '*3DMarkICFWorkload.exe -> profile ''3DMark Fire Strike''*'
}
It 'Restore puts back user, predefined and missing values exactly' {
    $before = Get-FakeSnapshot
    Invoke-FireStrike
    Invoke-Restore
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
    Assert-True (-not (Test-BackupExists)) 'backup removed'
    Assert-LogContains 'Everything is back*'
}
It 'Applying twice keeps the first (real) original in the backup' {
    $before = Get-FakeSnapshot
    Invoke-FireStrike 3
    Invoke-FireStrike 5
    Assert-Equal 0x28 (Get-FakeValue '3DMark Fire Strike' $SettingId.LodBias) 'second LOD'
    $lodBackup = (Get-Backup) | Where-Object { [uint32]$_.SettingId -eq $SettingId.LodBias }
    Assert-Equal 0x10 ([uint32]$lodBackup.Value) 'original LOD in backup'
    Invoke-Restore
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
}
It 'Negative LOD survives the JSON backup (uint32 0xFFFFFFE8)' {
    Add-FakeProfile '3DMark Fire Strike' -User @{ ($SettingId.LodBias) = [uint32]4294967272 } -Exes '3DMarkICFWorkload.exe'
    $before = Get-FakeSnapshot
    Invoke-FireStrike 3
    Invoke-Restore
    Assert-Equal $before (Get-FakeSnapshot)
}
It 'Suite without own profile: new custom profile, unrelated profile skipped, restore deletes it' {
    $before = Get-FakeSnapshot
    Invoke-Apply -PresetKey Vantage -Lod 5 -Mode ReplayAll -Folder $FakeVantage
    Assert-Equal 'LOD Tweak - Vantage' $Fake.Committed.Apps['3dmarkvantage.exe'] 'exe moved to custom profile'
    Assert-Equal 0x28 (Get-FakeValue 'LOD Tweak - Vantage' $SettingId.LodBias) 'custom profile LOD'
    Assert-Equal 0x28 (Get-FakeValue '3DMark Vantage' $SettingId.LodBias) 'existing Vantage profile LOD'
    Assert-True ($null -eq (Get-FakeValue 'Other Game' $SettingId.LodBias)) 'Other Game untouched'
    Assert-LogContains '*Ignored, not part of 3DMark Vantage: Foo.exe*'
    Assert-True (-not $Fake.Committed.Apps.ContainsKey('vcredist_x86.exe')) 'installer not added'
    Invoke-Restore
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
    Assert-LogContains '*Deleted custom profile ''LOD Tweak - Vantage''*'
}
It 'Mode Keep and DisableAutoLod=$false leave those settings alone' {
    Invoke-Apply -PresetKey FireStrike -Lod 3 -Mode Keep -Folder $Fake3DMark -DisableAutoLod $false
    Assert-Equal 1 (Get-Backup).Count 'only LOD bias backed up'
    Assert-True ($null -eq (Get-FakeValue '3DMark Fire Strike' $SettingId.AutoLod)) 'Driver LOD not written'
}
It 'Preview changes nothing and creates nothing' {
    $before = Get-FakeSnapshot
    Invoke-Apply -PresetKey Vantage -Lod 5 -Mode ReplayAll -Folder $FakeVantage -Preview
    Invoke-FireStrike -Preview
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
    Assert-Equal 0 $Fake.Saves 'no save'
    Assert-True (-not (Test-BackupExists)) 'no backup'
    Assert-True (-not (Test-Path -LiteralPath $Paths.Config)) 'config not written'
    Assert-LogContains '*3DMarkVantage.exe -> new profile ''LOD Tweak - Vantage'' (would be created)*'
    Assert-LogContains '*''3DMark Fire Strike'': LOD +2 | TrSSAA 0x00 | Driver LOD on  ->  LOD +3 | TrSSAA 0x08 | Driver LOD off*'
}
It 'Status reports the applied values' {
    Invoke-FireStrike 2.5
    $s = @(Get-TweakStatus)
    Assert-Equal 1 $s.Count
    Assert-Equal 2.5 (ConvertFrom-LodRaw $s[0].Lod.Value)
    Assert-Equal 8 $s[0].TrSSAA.Value
    Assert-Equal 0 $s[0].AutoLod.Value
    Assert-Equal 'Active' $s[0].State
    Invoke-Status
    Assert-LogContains '*''3DMark Fire Strike'': LOD +2.5 | TrSSAA 0x08 | Driver LOD off*'
}

Section 'Only the chosen benchmark is touched'
It '3DMark 11 / Vantage / 3DMark03 presets never touch the new 3DMark (Time Spy, Port Royal)' {
    $before = Get-FakeSnapshot
    foreach ($k in '3DMark11', 'Vantage', '3DMark03', 'HeavenXtreme', 'Aquamark') {
        Assert-Throws { Invoke-Apply -PresetKey $k -Lod 5 -Mode ReplayAll -Folder $Fake3DMark } '*is not installed in*'
    }
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
    Assert-True (-not (Test-BackupExists)) 'no backup'
    Assert-True (-not (Test-Path -LiteralPath $Paths.Config)) 'the wrong folder is not remembered'
}
It 'A forbidden profile is skipped even when it owns a matching .exe' {
    Add-FakeProfile '3DMark TimeSpy' -Exes '3DMark11.exe'
    $d = Join-Path $TestRoot 'Forbidden'; New-FakeFile (Join-Path $d '3DMark11.exe'); New-FakeFile (Join-Path $d '3DMark11Workload1.exe')
    Invoke-Apply -PresetKey 3DMark11 -Lod 15 -Mode ReplayAll -Folder $d
    Assert-True ($null -eq (Get-FakeValue '3DMark TimeSpy' $SettingId.LodBias)) 'Time Spy untouched'
    Assert-LogContains '*3DMark11.exe belongs to profile ''3DMark TimeSpy'' - skipped*'
    Assert-Equal 'LOD Tweak - 3DMark11' $Fake.Committed.Apps['3dmark11workload1.exe']
}
It 'A wide folder adds only the benchmark, not other programs in it' {
    $w = Join-Path $TestRoot 'Bench'
    foreach ($f in 'Heaven\bin\Heaven.exe', 'CPU-Z\cpuz.exe', 'Games\game.exe') { New-FakeFile (Join-Path $w $f) }
    Invoke-Apply -PresetKey HeavenXtreme -Lod 15 -Mode ReplayAll -Folder $w
    Assert-Equal 'LOD Tweak - HeavenXtreme' $Fake.Committed.Apps['heaven.exe']
    Assert-True (-not $Fake.Committed.Apps.ContainsKey('cpuz.exe')) 'cpuz.exe not added'
    Assert-True (-not $Fake.Committed.Apps.ContainsKey('game.exe')) 'game.exe not added'
}
It 'A whole drive is refused' {
    Assert-Throws { Invoke-Apply -PresetKey HeavenXtreme -Lod 15 -Mode Keep -Folder "$env:SystemDrive\" -Preview } '*is a whole drive*'
}
It 'Known .exe names of the older benchmarks match their preset' {
    foreach ($c in @('3DMark11', '3DMark11.exe', '3DMark11Cmd.exe', '3DMark11Workload1.exe'), @('Vantage', '3DMarkVantage.exe', '3DMarkVantageCmd.exe'),
        @('3DMark03', '3DMark03.exe'), @('HeavenBasic', 'Heaven.exe', 'Unigine.exe'), @('Aquamark', 'AquaMark3.exe', 'AquaMark.exe')) {
        foreach ($n in $c[1..9]) { Assert-True ("\bin\$n" -match $Presets[$c[0]].ExeMatch) "$n belongs to $($c[0])" }
    }
}

Section 'Folders'
It 'A folder inside the install is widened to the install folder and remembered' {
    Assert-Equal 'C:\B\3DMark' (Resolve-InstallRoot 'C:\B\3DMark\dlc\fire-strike-test\bin\x64')
    Assert-Equal 'C:\B\3DMark 11' (Resolve-InstallRoot 'C:\B\3DMark 11\bin\x64\')
    Assert-Equal 'C:\B\Heaven' (Resolve-InstallRoot 'C:\B\Heaven')
    Assert-Equal 'D:\bin\x64' (Resolve-InstallRoot 'D:\bin\x64') 'never a whole drive'
    Invoke-Apply -PresetKey FireStrike -Lod 3 -Mode ReplayAll -Folder (Join-Path $Fake3DMark 'dlc\fire-strike-test\bin\x64')
    Assert-Equal $Fake3DMark (Get-Config)['3DMark'] 'saved folder'
}
It 'A saved folder without the benchmark is not used' {
    Set-ConfigValue '3DMark11' $Fake3DMark
    Assert-True ((Find-SuiteFolder '3DMark11') -ne $Fake3DMark) 'stale folder ignored'
}
It 'Get-InstallState tells installed, not installed and unknown apart' {
    Assert-Equal 'Installed' (Get-InstallState FireStrike $Fake3DMark)
    Assert-Equal 'NotInstalled' (Get-InstallState SkyDiver $Fake3DMark)
    Assert-Equal 'NotInstalled' (Get-InstallState 3DMark11 $Fake3DMark)
    Assert-Equal 'NoFolder' (Get-InstallState 3DMark11 '')
    $d = Join-Path $TestRoot 'Standalone\3DMark'; New-FakeFile (Join-Path $d 'bin\x64\3DMark.exe')
    Assert-Equal 'Unknown' (Get-InstallState FireStrike $d) 'no dlc folder'
    Invoke-Apply -PresetKey FireStrike -Lod 3 -Mode ReplayAll -Folder $d   # still works through the driver profile
    Assert-Equal 0x18 (Get-FakeValue '3DMark Fire Strike' $SettingId.LodBias)
}

Section 'Real state of the tweak'
It 'State is None, then Active, then None' {
    Assert-Equal 'None' (Get-TweakState)
    Invoke-FireStrike
    Assert-Equal 'Active' (Get-TweakState)
    Invoke-Restore
    Assert-Equal 'None' (Get-TweakState)
}
It 'Driver reinstall: state is Inactive and Status says so (values show as default)' {
    Invoke-FireStrike
    $Fake.Committed.Profiles['3DMark Fire Strike'] = @{ User = @{}; Predef = @{} }
    Assert-Equal 'Inactive' (Get-TweakState)
    Invoke-Status
    Assert-LogContains 'The tweak is NOT in the driver*'
    Assert-LogContains '*LOD default | TrSSAA default | Driver LOD on*'
}
It 'One value changed elsewhere: state is Partial' {
    Invoke-FireStrike
    $Fake.Committed.Profiles['3DMark Fire Strike'].User[$SettingId.LodBias] = [uint32]0x40
    Assert-Equal 'Partial' (Get-TweakState)
}
It 'A backup from v3.2 (no Applied value) still gives a sensible state and restores' {
    $before = Get-FakeSnapshot
    Invoke-FireStrike
    $old = @(Get-Backup | ForEach-Object { $_ } | Select-Object Profile, SettingId, InProfile, UserModified, Value)
    Write-JsonFile $Paths.Backup $old
    Assert-Equal 'Active' (Get-TweakState)
    Invoke-Restore
    Assert-Equal $before (Get-FakeSnapshot)
    Write-JsonFile $Paths.Backup $old
    Assert-Equal 'Inactive' (Get-TweakState) 'originals are in the driver'
}
It 'Failed save: the backup stays, but the state is not Active' {
    $Fake.FailOn['Save-Drs'] = 0
    Assert-Throws { Invoke-FireStrike } 'Simulated NVAPI failure*'
    $Fake.FailOn.Clear()
    Assert-True (Test-BackupExists) 'backup kept'
    Assert-Equal 'Inactive' (Get-TweakState)
    Assert-True (-not @($Captured | Where-Object { $_.Message -like '  OK *' }).Count) 'no OK line before the save'
}
It 'A failed second Apply keeps the first one active' {
    Invoke-FireStrike 3
    $Fake.FailOn['Set-DrsDword'] = 1
    Assert-Throws { Invoke-FireStrike 5 } 'Simulated NVAPI failure*'
    $Fake.FailOn.Clear()
    Assert-Equal 'Active' (Get-TweakState)
}
It 'Restore reports a profile that no longer exists instead of "Restored"' {
    Invoke-FireStrike
    $Fake.Committed.Profiles.Remove('3DMark Fire Strike')
    Assert-Equal 'Inactive' (Get-TweakState)
    $Captured.Clear()
    Invoke-Restore
    Assert-LogContains '*''3DMark Fire Strike'' no longer exists*'
    Assert-True (-not @($Captured | Where-Object { $_.Message -like '*Restored*' }).Count) 'no "Restored" line'
    Assert-True (-not (Test-BackupExists)) 'backup removed'
}
It 'LOD is rounded to 0.125 in the log too' {
    Invoke-FireStrike 3.3
    Assert-Equal 0x1A (Get-FakeValue '3DMark Fire Strike' $SettingId.LodBias)
    Assert-LogContains '*LOD +3.3 rounded to +3.25*'
    Assert-LogContains '*OK*LOD +3.25*'
}

Section 'Results: which setting a run used'
It 'A 3DMark result file is read: scores, FPS of GT1 / GT2, times' {
    New-ResultsDir
    $start = [DateTimeOffset]::Parse('2026-12-25T20:00:00+01:00')
    $r = Read-RunFile (New-FakeRun 75000 $start)
    Assert-Equal 'FireStrike | 75000 | 40000 | 50000 | 375 | 300' "$($r.Test) | $($r.Graphics) | $($r.Score) | $($r.Physics) | $($r.Gt1) | $($r.Gt2)"
    Assert-True ($null -eq $r.Combined) 'a zero score means "not run"'
    Assert-Equal 0 ($r.Start - $start).TotalSeconds 'start'
    Assert-Equal 120 ($r.Finish - $start).TotalSeconds 'finish'
}
It 'Failed runs, other tests and broken files are left out; a broken file is reported' {
    New-ResultsDir
    $now = [DateTimeOffset]::Now
    $null = New-FakeRun 75000 $now; $null = New-FakeRun 76000 $now 'FireStrikeExtreme'; $null = New-FakeRun 30000 $now 'TimeSpy'; $null = New-FakeRun 0 $now 'FireStrike' 120 'FAILED'
    $null = New-FakeRun 0 $now 'FireStrikeCustom'
    [IO.File]::WriteAllText((Join-Path $env:LODTWEAK_RESULTS '3DMark-FireStrike-1-20260101000000.3dmark-result'), 'half written')
    $res = Get-BenchRuns FireStrike
    Assert-Equal 'FireStrike | FireStrikeExtreme' (($res.Runs | ForEach-Object { $_.Test } | Sort-Object) -join ' | ')
    Assert-Equal 1 $res.Unreadable
}
It 'Real flow: runs before, during and after the tweak get the right setting' {
    New-ResultsDir
    $null = New-FakeRun 70000 ([DateTimeOffset]::Now.AddHours(-1))          # before anything was recorded
    Sync-TweakHistory
    $null = New-FakeRun 71000 ([DateTimeOffset]::Now) 'FireStrike' 0; Start-Sleep -Milliseconds 30
    Invoke-FireStrike 5
    $null = New-FakeRun 72000 ([DateTimeOffset]::Now) 'FireStrike' 0; Start-Sleep -Milliseconds 30
    Invoke-Restore
    $null = New-FakeRun 73000 ([DateTimeOffset]::Now) 'FireStrike' 0; Start-Sleep -Milliseconds 30
    Sync-TweakHistory
    $by = @{}; foreach ($r in (Get-BenchRuns FireStrike).Runs) { $by["$($r.Graphics)"] = $(if ($r.Known) { Get-SettingLabel $r } else { '?' }) }
    Assert-Equal '? / No tweak / LOD +5, TrSSAA / No tweak' "$($by['70000']) / $($by['71000']) / $($by['72000']) / $($by['73000'])"
}
It 'A setting changed outside the app makes the runs in between uncertain' {
    New-ResultsDir
    Invoke-FireStrike 3
    Start-Sleep -Milliseconds 20
    $Fake.Committed.Profiles['3DMark Fire Strike'].User[$SettingId.LodBias] = [uint32]0x40   # Profile Inspector
    $null = New-FakeRun 72000 ([DateTimeOffset]::Now) 'FireStrike' 0; Start-Sleep -Milliseconds 20
    Sync-TweakHistory FireStrike
    Assert-Equal $false (Get-BenchRuns FireStrike).Runs[0].Known 'run between'
    $h = Get-TweakHistory
    Assert-Equal 8 $h[$h.Count - 1].Lod 'the new value is recorded from now on'
}
It 'A setting changed during a run makes that run uncertain' {
    $t = [DateTimeOffset]::Now.AddHours(-1)
    $h = New-Object System.Collections.ArrayList
    [void]$h.Add((New-HistoryEntry $t $t.AddMinutes(10) $null)); [void]$h.Add((New-HistoryEntry $t.AddMinutes(10) $t.AddMinutes(60) 3))
    $run = @{ Start = $t.AddMinutes(9); Finish = $t.AddMinutes(11) }
    Assert-True ($null -eq (Find-RunSetting $h 'FireStrike' ([pscustomobject]$run))) 'spans the change'
    $run = @{ Start = $t.AddMinutes(12); Finish = $t.AddMinutes(14) }
    Assert-Equal 3 (Find-RunSetting $h 'FireStrike' ([pscustomobject]$run)).Lod
}
It 'The history survives saving, and a damaged one does not block Apply' {
    $h = New-Object System.Collections.ArrayList
    [void]$h.Add((New-HistoryEntry ([DateTimeOffset]::Now) ([DateTimeOffset]::Now) -2.5))
    Save-TweakHistory $h
    Assert-Equal -2.5 (Get-TweakHistory)[0].Lod
    [IO.File]::WriteAllText($Paths.History, '{ broken')
    Invoke-FireStrike
    Assert-Equal 'Active' (Get-TweakState)
    Assert-LogContains 'The tweak history was damaged*'
    Assert-True ((Get-TweakHistory).Count -ge 1) 'new history'
}
It 'Preview writes no history' {
    Invoke-FireStrike -Preview
    Assert-True (-not (Test-Path -LiteralPath $Paths.History)) 'no file'
}

Section 'Results: comparison and LOD finder'
It 'Median, spread, difference and careful verdicts' {
    $runs = @(New-RunSet $null 70000, 70100, 70200) + @(New-RunSet 3 72000, 72100, 72300) + @(New-RunSet 5 70150, 70250, 70300) + @(New-RunSet 8 69000, 69100, 69050) + @(New-RunSet 15 80000)
    $g = @(Get-RunGroups $runs 'FireStrike' '621.01')
    Assert-Equal 'No tweak:reference | LOD +3, TrSSAA:faster | LOD +5, TrSSAA:no clear difference | LOD +8, TrSSAA:slower | LOD +15, TrSSAA:2 more needed' (($g | ForEach-Object { "$($_.Label):$($_.Verdict)" }) -join ' | ')
    Assert-Equal 70100 $g[0].Median; Assert-Equal '+2.9 %' (Format-Delta $g[1].Delta); Assert-Equal '0.3' (Format-Number $g[0].Spread '0.0')
    Assert-Equal '-1.5 %' (Format-Delta $g[3].Delta)
}
It 'Without a reference there is no difference; other drivers and unknown runs are left out' {
    $runs = @(New-RunSet 3 72000, 72100, 72300) + @(New-RunSet $null 60000, 60000, 60000 '600.00')
    $g = @(Get-RunGroups $runs 'FireStrike' '621.01')
    Assert-Equal 1 $g.Count; Assert-Equal 'no reference yet' $g[0].Verdict; Assert-True ($null -eq $g[0].Delta) 'no delta'
    Assert-Equal 0 @(Get-RunGroups @() 'FireStrike' '621.01').Count 'no runs'
}
It 'LOD finder goes through the plan and picks the best clear winner' {
    $s = Get-LodStep @() ([uint32]8) ([uint32]0)
    Assert-Equal '1 - 0' "$($s.Step) - $($s.Done)"; Assert-True ($null -eq $s.Lod) 'starts without the tweak'
    $runs = @(New-RunSet $null 70000, 70100, 70200) + @(New-RunSet 1 71000)
    $s = Get-LodStep @(Get-RunGroups $runs 'FireStrike' '621.01') ([uint32]8) ([uint32]0)
    Assert-Equal '2 - 1 - 1' "$($s.Step) - $($s.Lod) - $($s.Done)"
    Assert-Equal 0 (Get-LodStep @(Get-RunGroups $runs 'FireStrike' '621.01') ([uint32]0x18) ([uint32]0)).Done 'other TrSSAA mode does not count'
    $runs = @(New-RunSet $null 70000, 70100, 70200); $x = 0
    foreach ($l in 1, 2, 3, 5, 8, 15) { $x++; $b = 70100 + $(if ($l -eq 5) { 4000 } else { $x * 300 }); $runs += @(New-RunSet $l $b, ($b + 50), ($b + 90)) }
    $s = Get-LodStep @(Get-RunGroups $runs 'FireStrike' '621.01') ([uint32]8) ([uint32]0)
    Assert-True $s.Finished 'finished'; Assert-Equal 5 $s.Best.Lod 'best LOD'
    $same = @(foreach ($l in $LodPlan) { New-RunSet $l 70000, 70100, 70200 })
    $s = Get-LodStep @(Get-RunGroups $same 'FireStrike' '621.01') ([uint32]8) ([uint32]0)
    Assert-True ($s.Finished -and $null -eq $s.Best) 'no winner when nothing is faster'
}
It 'CSV export uses the Windows separators' {
    $old = [Threading.Thread]::CurrentThread.CurrentCulture
    try {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::new('sk-SK', $false)
        Initialize-DataDir; $csv = Join-Path $Paths.Data 'runs.csv'
        $r = @(New-RunSet 2.5 72000.5); $r[0].Gt1 = 201.25
        Export-Runs $r $csv
        $row = @(Import-Csv -LiteralPath $csv -Delimiter ';')[0]
        Assert-Equal '2,5 | 72000,5 | 201,25 | LOD +2.5, TrSSAA' "$($row.LOD) | $($row.Graphics) | $($row.GT1) | $($row.Setting)"
    } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
    Assert-Throws { Export-Runs @() 'x' } 'There are no runs*'
}
It 'Command line summary; presets without results are refused' {
    New-ResultsDir
    Sync-TweakHistory
    1..3 | ForEach-Object { $null = New-FakeRun (70000 + $_) ([DateTimeOffset]::Now) 'FireStrike' 0 }; Start-Sleep -Milliseconds 20
    Invoke-Results 'FireStrike' ''
    Assert-LogContains 'Fire Strike, driver 621.01: 3 of 3 runs compared'
    Assert-LogContains '*No tweak*3x*70002*reference*'
    Assert-Throws { Invoke-Results 'Vantage' '' } 'Results can be read only*'
}

Section 'Errors and recovery'
It 'Bad input gives clear errors' {
    Assert-Throws { Invoke-Apply -PresetKey Nope -Lod 3 -Mode ReplayAll -Folder $Fake3DMark } 'Unknown preset*'
    Assert-Throws { Invoke-Apply -PresetKey FireStrike -Lod 40 -Mode ReplayAll -Folder $Fake3DMark } 'LOD must be between*'
    Assert-Throws { Invoke-Apply -PresetKey FireStrike -Lod 3 -Mode Bogus -Folder $Fake3DMark } 'Unknown Transparency*'
    Assert-Throws { Invoke-Apply -PresetKey FireStrike -Lod 3 -Mode ReplayAll -Folder (Join-Path $TestRoot 'missing') } 'Install folder*not found*'
    $empty = Join-Path $TestRoot 'EmptyBench'; New-Item -ItemType Directory -Force $empty | Out-Null
    Assert-Throws { Invoke-Apply -PresetKey 3DMark03 -Lod 3 -Mode Keep -Folder $empty } '3DMark03 (DX9) is not installed in*'
}
It 'A driver error during Apply saves nothing and closes the session' {
    $before = Get-FakeSnapshot
    $Fake.FailOn['Set-DrsDword'] = 1
    Assert-Throws { Invoke-FireStrike } 'Simulated NVAPI failure*'
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
    Assert-Equal 0 $Fake.Saves 'no save'
    $Fake.FailOn.Clear()
    Invoke-Restore   # the backup written before the failure must still restore cleanly
    Assert-Equal $before (Get-FakeSnapshot) 'driver state after restore'
}
It 'A driver error during Restore keeps the backup, so Restore can be retried' {
    $before = Get-FakeSnapshot
    Invoke-FireStrike
    $Fake.FailOn['Restore-DrsSetting'] = 1
    Assert-Throws { Invoke-Restore } 'Simulated NVAPI failure*'
    Assert-True (Test-BackupExists) 'backup kept'
    $Fake.FailOn.Clear()
    Invoke-Restore
    Assert-Equal $before (Get-FakeSnapshot) 'driver state'
}
It 'A damaged backup.json is reported, never treated as "nothing to restore"' {
    Initialize-DataDir
    [IO.File]::WriteAllText($Paths.Backup, '{ broken json')
    Assert-Throws { Invoke-Restore } 'Cannot read*backup.json*'
    Assert-True (Test-BackupExists) 'file kept'
    Assert-Throws { Invoke-FireStrike } 'Cannot read*'
}
It 'An empty backup ("[]") is cleaned up' {
    Initialize-DataDir
    [IO.File]::WriteAllText($Paths.Backup, '[]')
    Invoke-Restore
    Assert-True (-not (Test-BackupExists)) 'removed'
    Assert-LogContains 'Nothing to restore*'
}
It 'Write-Log writes the file and the sink; Get-ErrorMessage unwraps .NET errors' {
    Write-Log 'hello file' 'warn'
    Assert-True ((Get-Content -LiteralPath $Paths.Log -Raw) -like '*hello file*') 'in file'
    Assert-LogContains 'hello file'
    try { [IO.File]::ReadAllText((Join-Path $TestRoot 'nope.txt')) } catch { $m = Get-ErrorMessage $_ }
    Assert-True ($m -notlike 'Exception calling*') "unwrapped: $m"
}

Section 'Command line helpers'
It 'ConvertTo-ProcessArgument quotes paths safely' {
    Assert-Equal '"C:\a b\\"' (ConvertTo-ProcessArgument 'C:\a b\')
    Assert-Equal '"x\"y"' (ConvertTo-ProcessArgument 'x"y')
    Assert-Equal '"plain"' (ConvertTo-ProcessArgument 'plain')
}
It 'Get-RelaunchArguments keeps all parameters (and the dot in 3.5 under sk-SK)' {
    $old = [Threading.Thread]::CurrentThread.CurrentCulture
    try {
        [Threading.Thread]::CurrentThread.CurrentCulture = 'sk-SK'
        $bp = [ordered]@{ Preset = 'FireStrike'; Lod = [Nullable[double]]3.5; Folder = 'D:\Bench\'; Preview = [switch]$true; KeepDriverAutoLod = [switch]$false }
        $a = Get-RelaunchArguments 'C:\x\LodTweak.ps1' $bp $false
        Assert-Equal '-NoProfile -ExecutionPolicy Bypass -STA -NoExit -File "C:\x\LodTweak.ps1" -Preset "FireStrike" -Lod 3.5 -Folder "D:\Bench\\" -Preview' ($a -join ' ')
        $g = Get-RelaunchArguments 'C:\x\LodTweak.ps1' @{} $true
        Assert-Equal '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "C:\x\LodTweak.ps1"' ($g -join ' ')
    } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
}
It 'Entry script: -ListPresets, unknown preset exit code, Preview needs no admin' {
    $entry = Join-Path $Root 'LodTweak.ps1'
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $entry -ListPresets
    Assert-Equal 0 $LASTEXITCODE 'ListPresets exit code'
    Assert-True (@($out).Count -eq $Presets.Count) 'one line per preset'
    $null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $entry -Preset Nope 2>$null
    Assert-Equal 1 $LASTEXITCODE 'unknown preset exit code'
    $null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $entry -Preset FireStrike -Lod 99 2>$null
    Assert-Equal 1 $LASTEXITCODE 'LOD out of range exit code'
    if (-not $SkipDriver -and (Test-Path (Join-Path $env:SystemRoot 'System32\nvapi64.dll'))) {
        # read-only against the real driver; a trailing \" (cmd quoting) must not break the folder
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $entry -Preset FireStrike -Preview -Folder "$Fake3DMark\`""
        Assert-Equal 0 $LASTEXITCODE "Preview exit code. Output:`n$($out -join "`n")"
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $entry -Status
        Assert-Equal 0 $LASTEXITCODE 'Status exit code'
    }
}
It 'Restore log names the settings' {
    Invoke-FireStrike
    Invoke-Restore
    Assert-LogContains "*Restored '3DMark Fire Strike': LOD bias*"
    Assert-LogContains "*Restored '3DMark Fire Strike': Transparency SS*"
}

Section 'Real NVIDIA driver (read-only)'
$hasNvapi = Test-Path (Join-Path $env:SystemRoot 'System32\nvapi64.dll')
if ($SkipDriver -or -not $hasNvapi) {
    Skip 'NvDrs.cs compiles, is cached and reads the driver' $(if ($SkipDriver) { '-SkipDriver' } else { 'no nvapi64.dll' })
} else {
    It 'NvDrs.cs compiles, is cached and reads the driver' {
        Initialize-Nvapi
        Assert-True ('LodTweak.NvDrs' -as [type]) 'type loaded'
        Assert-True (@(Get-ChildItem -LiteralPath $Paths.Data -Filter 'NvDrs-*.dll').Count -eq 1) 'cached DLL'
        [LodTweak.NvDrs]::Open()
        try {
            $v = [LodTweak.NvDrs]::DriverVersion()
            Assert-True ($v -match '^\d+\.\d\d$') "driver version '$v'"
            if ([LodTweak.NvDrs]::ProfileExists('3DMark Fire Strike')) {
                $s = [LodTweak.NvDrs]::GetState('3DMark Fire Strike', $SettingId.LodBias)
                Assert-True ($null -ne $s) 'GetState'
            }
            Assert-True (-not [LodTweak.NvDrs]::ProfileExists('LOD Tweak - definitely not a profile')) 'missing profile'
            Assert-Throws { [LodTweak.NvDrs]::GetState('LOD Tweak - definitely not a profile', 1) } '*does not exist*'
        } finally { [LodTweak.NvDrs]::Close() }
    }
    $real3DMark = $null
    foreach ($lib in Get-SteamLibraries) { $p = [IO.Path]::Combine($lib, 'steamapps\common\3DMark'); if (Test-Path -LiteralPath $p) { $real3DMark = $p } }
    if ($real3DMark -and (Test-Path (Join-Path $real3DMark 'dlc\fire-strike-test'))) {
        It 'Real driver maps the Fire Strike workload to "3DMark Fire Strike"' {
            [LodTweak.NvDrs]::Open()
            try {
                $exe = Get-BenchExes $real3DMark $Presets.FireStrike.ExeMatch | Where-Object { $_.Name -eq '3DMarkICFWorkload.exe' }
                Assert-True $exe 'workload found'
                Assert-Equal '3DMark Fire Strike' ([LodTweak.NvDrs]::ProfileForExe($exe.FullName))
            } finally { [LodTweak.NvDrs]::Close() }
        }
    } else {
        Skip 'Real driver maps the Fire Strike workload to "3DMark Fire Strike"' '3DMark Fire Strike not installed'
    }
}

Section 'GUI (off-screen)'
$sta = [Threading.Thread]::CurrentThread.ApartmentState -eq 'STA'
if ($SkipGui -or -not $sta) {
    Skip 'Window loads, reacts to input and renders' $(if ($SkipGui) { '-SkipGui' } else { 'needs an STA thread (powershell -STA)' })
} else {
    It 'App icon is a valid multi-size .ico' {
        Initialize-Wpf
        $ico = Join-Path $TestRoot 'test.ico'
        Save-AppIcon $ico
        $b = [IO.File]::ReadAllBytes($ico)
        Assert-Equal '0 0 1 0 5 0' (($b[0..5] | ForEach-Object { $_ }) -join ' ') 'ICONDIR'
        Add-Type -AssemblyName System.Drawing
        $i = New-Object System.Drawing.Icon -ArgumentList $ico, 32, 32
        Assert-Equal 32 $i.Width 'loads as a 32px icon'
        $i.Dispose()
    }
    It 'Window loads, reacts to input and renders' {
        Set-ConfigValue '3DMark' $Fake3DMark
        Set-ConfigValue 'LastPreset' 'FireStrike'
        $shot = $(if ($ScreenshotDir) { New-Item -ItemType Directory -Force $ScreenshotDir | Out-Null; Join-Path (Resolve-Path $ScreenshotDir) 'gui.png' } else { Join-Path $TestRoot 'gui.png' })
        $checks = {
            $ui = $Gui.Ui
            Assert-Equal 'Slovak LOD Tweak' $Gui.Window.Title 'window title'
            Assert-Equal 'Slovak LOD Tweak' $ui.txtAppName.Text 'header'
            Assert-Equal '@hwslovak_killer' $ui.runInstagram.Text 'Instagram handle'
            Assert-Equal 'FireStrike' $Gui.Keys[$ui.cbPreset.SelectedIndex] 'last preset restored'
            Assert-Equal $Fake3DMark $ui.tbFolder.Text 'folder from config'
            Assert-Equal 'Install folder found.' $ui.txtFolderHint.Text
            Assert-Equal 'Not applied' $ui.txtStatus.Text
            Assert-True ($ui.txtSystem.Text -like '*Driver 621.01*') "header: $($ui.txtSystem.Text)"
            # typing a LOD with a comma, then arrow keys
            $ui.tbLod.Text = '2,5'; Confirm-LodText
            Assert-Equal 2.5 $ui.slLod.Value 'slider'
            Assert-Equal '0x00000014' $ui.txtRaw.Text 'raw'
            Step-Lod 0.125
            Assert-Equal '+2.625' $ui.tbLod.Text 'step up'
            # preset with LOD above the NVAPI range
            Assert-Equal 'Visible' $ui.btLodReset.Visibility 'reset link shown'
            $ui.btLodReset.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList ([System.Windows.Controls.Button]::ClickEvent)))
            Assert-Equal '+3' $ui.tbLod.Text 'back to the recommended LOD'
            Assert-Equal 'Hidden' $ui.btLodReset.Visibility 'reset link hidden'
            # a test that is not installed: marked in the list, Apply and Preview off
            $ui.cbPreset.SelectedIndex = [array]::IndexOf($Gui.Keys, 'SkyDiver')
            Assert-Equal 'not installed' $Gui.Items[$ui.cbPreset.SelectedIndex].Detail
            Assert-Equal '3DMark Sky Diver is not installed in this folder.' $ui.txtFolderHint.Text
            Assert-True (-not $ui.btApply.IsEnabled -and -not $ui.btPreview.IsEnabled) 'Apply / Preview disabled'
            $ui.cbPreset.SelectedIndex = [array]::IndexOf($Gui.Keys, 'Vantage')
            $ui.tbFolder.Text = $FakeVantage; Update-InstallState
            Assert-True $ui.btApply.IsEnabled 'Apply enabled after picking the right folder'
            Assert-Equal 'LOD +5' $Gui.Items[$ui.cbPreset.SelectedIndex].Detail 'list updated'
            Assert-Equal 'Vantage' $Gui.Keys[$ui.cbPreset.SelectedIndex] 'selection kept'
            Assert-Equal $FakeVantage $ui.tbFolder.Text 'folder kept'
            $ui.cbPreset.SelectedIndex = [array]::IndexOf($Gui.Keys, '3DMark03')
            Assert-Equal 27 $ui.slLod.Value '3DMark03 LOD'
            Assert-True ($ui.txtLodHint.Text -like 'Above +16*') 'warning shown'
            Assert-Equal "Don't change (DX9 - not needed)" $ui.cbMode.SelectedItem
            # Preview + Apply through the GUI action wrapper (fake driver)
            $ui.cbPreset.SelectedIndex = 0
            $ui.tbFolder.Text = $Fake3DMark
            Invoke-GuiAction { $sel = Get-GuiSelection; Invoke-Apply @sel -Preview }
            Assert-LogContains 'Preview only*'
            Invoke-GuiAction { $sel = Get-GuiSelection; Invoke-Apply @sel }
            Assert-Equal 'Tweak active' $ui.txtStatus.Text 'status chip'
            $saved = $Fake.Committed.Profiles['3DMark Fire Strike']
            $Fake.Committed.Profiles['3DMark Fire Strike'] = @{ User = @{}; Predef = @{} }
            Update-StatusChip
            Assert-Equal 'Not in driver' $ui.txtStatus.Text 'chip after a driver reinstall'
            $Fake.Committed.Profiles['3DMark Fire Strike'] = $saved
            # the LOD applied last is offered again
            Set-ConfigValue 'Lod.FireStrike' 4.5
            $ui.cbPreset.SelectedIndex = 1; $ui.cbPreset.SelectedIndex = 0
            Assert-Equal '+4.5' $ui.tbLod.Text 'remembered LOD'
            Set-ConfigValue 'Lod.FireStrike' 3
            # the window cannot be closed while it works
            $seen = @{}
            Invoke-GuiAction { $Gui.Window.Close(); $seen.Locked = -not $ui.cardSettings.IsEnabled }
            Assert-True $seen.Locked 'form locked while working'
            Assert-True $Gui.Window.IsVisible 'still open'
            Assert-True $ui.btApply.IsEnabled 'buttons enabled again'
            Invoke-GuiAction { throw 'boom' }
            Assert-LogContains 'ERROR: boom'
            Invoke-GuiAction { Invoke-Restore }
            Assert-Equal 'Not applied' $ui.txtStatus.Text 'status chip after restore'
            # Windows without a browser / Notepad (e.g. tiny11 core): clicks must not crash the window
            function Start-Process { throw 'The system cannot find the file specified' }
            $script:Clip = $null
            function Set-ClipboardText([string]$Text) { $script:Clip = $Text }
            $click = New-Object System.Windows.RoutedEventArgs -ArgumentList ([System.Windows.Controls.Button]::ClickEvent)
            $ui.btInstagram.RaiseEvent($click)
            Assert-LogContains 'No web browser is available to open https://www.instagram.com/hwslovak_killer/. It was copied to the clipboard.'
            Assert-Equal 'https://www.instagram.com/hwslovak_killer/' $script:Clip 'link in clipboard'
            $ui.btOpenLog.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList ([System.Windows.Controls.Button]::ClickEvent)))
            Assert-LogContains 'Cannot open the log. It is here:*'
            $ui.cbPreset.SelectedIndex = 0
            # ---- results page: empty, then a new run, then a full comparison
            New-ResultsDir
            Set-ConfigValue 'Lod.FireStrike' 3; $ui.cbPreset.SelectedIndex = 1; $ui.cbPreset.SelectedIndex = 0
            $ui.tabResults.IsChecked = $true
            Assert-Equal 'Visible / Collapsed / Collapsed' "$($ui.pageResults.Visibility) / $($ui.cardSettings.Visibility) / $($ui.pageActions.Visibility)" 'page switched'
            Assert-True ($ui.txtResultsNote.Text -like 'No finished 3DMark Fire Strike runs yet*') 'empty page explains itself'
            Assert-True ($ui.txtStep.Text -like 'Step 1 of 7: run it without the tweak (0 of 3*') "finder: $($ui.txtStep.Text)"
            Assert-Equal 'Collapsed' $ui.btStep.Visibility 'nothing to set'
            foreach ($v in 70010, 70180, 70090) { $null = New-FakeRun $v ([DateTimeOffset]::Now) 'FireStrike' 0 }
            Start-Sleep -Milliseconds 20
            $Gui.DirTime = $null; Find-NewResults
            Assert-LogContains 'New result: Fire Strike | No tweak | graphics 70180 | GT1 350.90 | GT2 280.72'
            Assert-Equal 1 @($ui.icGroups.ItemsSource).Count 'one group'
            Assert-Equal 'Set LOD +1' $ui.btStep.Content 'next step offered'
            $ui.btStep.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList ([System.Windows.Controls.Button]::ClickEvent)))
            Assert-Equal 8 (Get-FakeValue '3DMark Fire Strike' $SettingId.LodBias) 'LOD +1 written'
            Assert-Equal 'Tweak active' $ui.txtStatus.Text
            Assert-True ($ui.txtStepHint.Text -like 'The driver is set. Start 3DMark Fire Strike now*') "hint: $($ui.txtStepHint.Text)"
            $n = @($Captured | Where-Object { $_.Message -like 'New result*' }).Count
            $Gui.DirTime = $null; Find-NewResults
            Assert-Equal $n @($Captured | Where-Object { $_.Message -like 'New result*' }).Count 'a run is announced once'
            $plan = @{ 1 = 70700; 2 = 71400; 3 = 72300 }
            foreach ($l in 1, 2, 3) {
                Invoke-FireStrike $l
                foreach ($d in 0, 90, 160) { $null = New-FakeRun ($plan[$l] + $d) ([DateTimeOffset]::Now) 'FireStrike' 0 }
                Start-Sleep -Milliseconds 20
            }
            $Gui.DirTime = $null; Find-NewResults
            Assert-Equal 4 @($ui.icGroups.ItemsSource).Count 'four groups'
            Assert-Equal 'faster' @($ui.icGroups.ItemsSource)[3].Verdict
            Assert-Equal 'Set LOD +5' $ui.btStep.Content
            $Gui.Window.UpdateLayout(); Invoke-DispatcherPump
            if ($ScreenshotDir) { Save-WindowImage ($shot -replace 'gui\.png$', 'results.png') }
            Assert-True ($ui.icGroups.ActualHeight -gt 60) 'table is drawn'
            Assert-True ($ui.rtbLog.ActualHeight -gt 40) "log still visible: $($ui.rtbLog.ActualHeight)"
            $ui.tabTweak.IsChecked = $true
            Assert-Equal 'Collapsed / Visible' "$($ui.pageResults.Visibility) / $($ui.cardSettings.Visibility)" 'back to the tweak page'
            Invoke-GuiAction { Invoke-Restore }
            Assert-True (-not @($Captured | Where-Object { $_.Message -like 'ERROR*' -and $_.Message -ne 'ERROR: boom' }).Count) "no errors in the log: $(($Captured | Where-Object { $_.Message -like 'ERROR*' } | ForEach-Object { $_.Message }) -join '; ')"
        }
        # the GUI log sink replaces ours while the window is open -> mirror lines into $Captured
        $Captured.Clear()
        Show-Gui -ScreenshotPath $shot -BeforeScreenshot {
            $orig = $Log.Sink
            $Log.Sink = { param($m, $l) $Captured.Add([pscustomobject]@{ Message = $m; Level = $l }); & $orig $m $l }.GetNewClosure()
            & $checks
        }
        Assert-True ((Get-Item $shot).Length -gt 20KB) 'screenshot written'
        if ($ScreenshotDir) { Write-Host "        screenshot: $shot" -ForegroundColor DarkGray }
    }
}

# ================================================================= summary
$failed = @($Results | Where-Object { -not $_.Ok })
$skipped = @($Results | Where-Object { $_.Skipped })
$passed = $Results.Count - $failed.Count - $skipped.Count
Write-Host ''
Write-Host ("{0} passed, {1} failed, {2} skipped" -f $passed, $failed.Count, $skipped.Count) -ForegroundColor $(if ($failed.Count) { 'Red' } else { 'Green' })
$env:LODTWEAK_DATA = $OldDataEnv
$env:LODTWEAK_RESULTS = $OldResultsEnv
try { Remove-Item -LiteralPath $TestRoot -Recurse -Force } catch { }
exit $(if ($failed.Count) { 1 } else { 0 })
