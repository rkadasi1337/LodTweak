<#
  Slovak LOD Tweak - measuring what the tweak brings (no UI).
  Dot-source after LodTweak.Core.ps1.

  1. Tweak history (history.json): what was in the driver, and from when to when.
  2. 3DMark results: Documents\3DMark\*.3dmark-result are ZIP files. Result.xml has the scores and the FPS
     of the graphics tests, Arielle.xml the start and finish time of the run. They are only read, never
     changed or sent anywhere.
  3. Each run gets the setting that was in the driver while it ran. When that is not certain,
     the run counts as "not recorded" and stays out of the comparison.
#>

$RunsPerStep = 3                                  # runs per setting for a trustworthy comparison
$LodPlan = @($null, 1.0, 2.0, 3.0, 5.0, 8.0, 15.0)  # steps of the LOD finder; $null = without the tweak
$RunCache = @{}                                   # file path -> @{ Stamp; Run }

# ---------------------------------------------------------------- tweak history
# Entries: Preset, Time (in the driver since), Seen (last time this was confirmed), Tweak (yes / no),
#          Lod, TrSSAA, AutoLod, Driver. A run is certain only when it fits between Time and Seen.
function ConvertTo-Time([string]$Text) {
    # 3DMark writes 9 decimals, .NET reads at most 7
    $t = $Text.Trim() -replace '(\.\d{1,7})\d*', '$1'
    $v = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($t, $Invariant, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$v)) { return $v }
    return $null
}

function Get-TweakHistory {
    $list = New-Object System.Collections.ArrayList
    try {
        $raw = Read-JsonFile $Paths.History -Strict
    } catch {
        $bad = [IO.Path]::ChangeExtension($Paths.History, '.damaged.json')
        Move-Item -LiteralPath $Paths.History -Destination $bad -Force
        Write-Log "The tweak history was damaged. It was moved to $bad and a new one was started." 'warn'
        return , $list
    }
    foreach ($e in @($raw)) {
        if ($null -eq $e -or -not $e.Preset) { continue }
        $time = ConvertTo-Time $e.Time; $seen = ConvertTo-Time $e.Seen
        if ($null -eq $time -or $null -eq $seen) { continue }
        [void]$list.Add([pscustomobject]@{
                Preset = [string]$e.Preset; Time = $time; Seen = $seen; Tweak = [bool]$e.Tweak
                Lod = [double]$e.Lod; TrSSAA = [uint32]$e.TrSSAA; AutoLod = [uint32]$e.AutoLod; Driver = [string]$e.Driver
            })
    }
    return , $list
}

function Save-TweakHistory([System.Collections.ArrayList]$History) {
    $out = @(foreach ($e in $History) {
            [pscustomobject]@{
                Preset = $e.Preset; Time = $e.Time.ToString('o', $Invariant); Seen = $e.Seen.ToString('o', $Invariant); Tweak = $e.Tweak
                Lod = $e.Lod; TrSSAA = $e.TrSSAA; AutoLod = $e.AutoLod; Driver = $e.Driver
            }
        })
    Write-JsonFile $Paths.History $out
}

# The setting of a preset, picked from the output of Get-TweakStatus.
function Get-CurrentTweak([string]$PresetKey, $Status, [string]$Driver) {
    $row = @($Status | Where-Object { $_ -and $_.Profile -eq $Presets[$PresetKey].Profile })
    if ($row.Count -eq 0 -or $row[0].State -eq 'Inactive') {
        return [pscustomobject]@{ Tweak = $false; Lod = 0.0; TrSSAA = [uint32]0; AutoLod = [uint32]0; Driver = $driver }
    }
    return [pscustomobject]@{
        Tweak = $true; Lod = [double](ConvertFrom-LodRaw $row[0].Lod.Value)
        TrSSAA = [uint32]$row[0].TrSSAA.Value; AutoLod = [uint32]$row[0].AutoLod.Value; Driver = $driver
    }
}

# Compares the driver with the last entry: the same -> confirms it (Seen = now), different -> new entry.
# Runs before and after every change made by this app, so each period is confirmed up to its end.
# Problems here must never stop the tweak itself.
function Sync-TweakHistory([string[]]$PresetKeys = @($Presets.Keys)) {
    try {
        $keys = @($PresetKeys | Where-Object { $Presets[$_].Results })
        if (-not $keys.Count) { return }
        $status = @(Get-TweakStatus)
        Open-Drs
        try { $driver = Get-DrsDriverVersion } finally { Close-Drs }
        $history = Get-TweakHistory
        foreach ($key in $keys) {
            $cur = Get-CurrentTweak $key $status $driver
            $now = [DateTimeOffset]::Now
            $last = $null
            foreach ($e in $history) { if ($e.Preset -eq $key) { $last = $e } }
            if ($last -and $last.Tweak -eq $cur.Tweak -and $last.Lod -eq $cur.Lod -and $last.TrSSAA -eq $cur.TrSSAA -and
                $last.AutoLod -eq $cur.AutoLod -and $last.Driver -eq $cur.Driver) {
                $last.Seen = $now
            } else {
                [void]$history.Add([pscustomobject]@{
                        Preset = $key; Time = $now; Seen = $now; Tweak = $cur.Tweak
                        Lod = $cur.Lod; TrSSAA = $cur.TrSSAA; AutoLod = $cur.AutoLod; Driver = $cur.Driver
                    })
            }
        }
        Save-TweakHistory $history
    } catch {
        Write-Log "  Tweak history not updated: $(Get-ErrorMessage $_)" 'dim'
    }
}

# ---------------------------------------------------------------- reading 3DMark results
function Get-ResultsDir {
    if ($env:LODTWEAK_RESULTS) { return $env:LODTWEAK_RESULTS }
    $saved = [string](Get-Config)['ResultsDir']
    if ($saved) { return $saved }
    return [IO.Path]::Combine([Environment]::GetFolderPath('MyDocuments'), '3DMark')
}

function Read-ZipText($Zip, [string]$Name, [int]$MaxChars) {
    $entry = $Zip.GetEntry($Name)
    if (-not $entry) { return '' }
    $reader = New-Object System.IO.StreamReader -ArgumentList $entry.Open()
    try {
        $buf = New-Object char[] $MaxChars
        $n = $reader.ReadBlock($buf, 0, $MaxChars)
        return [string]::new($buf, 0, $n)
    } finally { $reader.Dispose() }
}

function Get-Median([double[]]$Values) {
    if (-not $Values -or $Values.Count -eq 0) { return $null }
    $s = @($Values | Sort-Object)
    $m = [int][math]::Floor($s.Count / 2)
    if ($s.Count % 2) { return [double]$s[$m] }
    return ($s[$m - 1] + $s[$m]) / 2.0
}

# One .3dmark-result file -> scores, FPS and times. Throws when the file is unreadable.
function Read-RunFile([string]$Path) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $name = [IO.Path]::GetFileNameWithoutExtension($Path)
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $xmlText = Read-ZipText $zip 'Result.xml' 1000000
        $info = Read-ZipText $zip 'Arielle.xml' 20000   # the times are at the beginning
    } finally { $zip.Dispose() }

    $opt = New-Object System.Xml.XmlReaderSettings
    $opt.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $opt.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader -ArgumentList $xmlText), $opt)
    $doc = New-Object System.Xml.XmlDocument
    try { $doc.Load($reader) } finally { $reader.Dispose() }

    # e.g. TimeSpyPerformanceGraphicsScore, FireStrikeCustomPhysicsScore, TimeSpyPerformanceGraphicsTest1
    $found = @{ Score = @(); Graphics = @(); Physics = @(); Combined = @(); Gt1 = @(); Gt2 = @() }
    foreach ($node in $doc.SelectNodes('/benchmark/results/result/*')) {
        $field = switch -Regex ($node.LocalName) {
            '3DMarkScore[A-Z]?$' { 'Score'; break }
            'GraphicsScore[A-Z]?$' { 'Graphics'; break }
            '(Physics|CPU)Score[A-Z]?$' { 'Physics'; break }
            'CombinedScore[A-Z]?$' { 'Combined'; break }
            'GraphicsTest1[A-Z]?$' { 'Gt1'; break }
            'GraphicsTest2[A-Z]?$' { 'Gt2'; break }
        }
        $v = 0.0
        if ($field -and [double]::TryParse($node.InnerText, [Globalization.NumberStyles]::Float, $Invariant, [ref]$v) -and $v -gt 0) { $found[$field] += $v }
    }

    $start = $null; $finish = $null
    if ($info -match '<name>benchmark_start_time</name>\s*<value>([^<]+)<') { $start = ConvertTo-Time $Matches[1] }
    if ($info -match '<name>benchmark_finish_time</name>\s*<value>([^<]+)<') { $finish = ConvertTo-Time $Matches[1] }
    if ($null -eq $finish) { $finish = [DateTimeOffset](Get-Item -LiteralPath $Path).LastWriteTime }

    $test = $(if ($name -match '^3DMark-([A-Za-z0-9]+)-') { $Matches[1] } else { '' })
    return [pscustomobject]@{
        File = $Path; Test = $test; Start = $start; Finish = $finish
        Score = Get-Median $found.Score; Graphics = Get-Median $found.Graphics; Physics = Get-Median $found.Physics
        Combined = Get-Median $found.Combined; Gt1 = Get-Median $found.Gt1; Gt2 = Get-Median $found.Gt2
        Known = $false; Tweak = $false; Lod = 0.0; TrSSAA = [uint32]0; AutoLod = [uint32]0; Driver = ''
    }
}

# The setting that was in the driver during the whole run, or $null when that is not certain.
function Find-RunSetting([System.Collections.ArrayList]$History, [string]$PresetKey, $Run) {
    if ($null -eq $Run.Start) { return $null }
    $hit = $null
    foreach ($e in $History) { if ($e.Preset -eq $PresetKey -and $e.Time -le $Run.Start) { $hit = $e } }
    if ($hit -and $hit.Seen -ge $Run.Finish) { return $hit }
    return $null
}

# All finished runs of the preset's test, newest first. Failed runs and runs without a graphics score are left out.
# Unreadable = files that cannot be read (yet): 3DMark may still be writing them.
function Get-BenchRuns([string]$PresetKey) {
    $match = $Presets[$PresetKey].Results
    $runs = New-Object System.Collections.Generic.List[object]
    $unreadable = 0
    $dir = Get-ResultsDir
    if ($match -and (Test-Path -LiteralPath $dir -PathType Container)) {
        $history = Get-TweakHistory
        foreach ($f in Get-ChildItem -LiteralPath $dir -Filter '*.3dmark-result' -File) {
            if ($f.Name -notmatch "^3DMark-$match" -or $f.Name -match '-FAILED-') { continue }
            $stamp = "$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"
            $c = $RunCache[$f.FullName]
            if (-not $c -or $c.Stamp -ne $stamp) {
                try { $c = @{ Stamp = $stamp; Run = (Read-RunFile $f.FullName) } } catch { $unreadable++; continue }
                $RunCache[$f.FullName] = $c
            }
            if (-not $c.Run.Graphics) { continue }
            $run = $c.Run.PSObject.Copy()
            $s = Find-RunSetting $history $PresetKey $run
            if ($s) {
                $run.Known = $true
                foreach ($k in 'Tweak', 'Lod', 'TrSSAA', 'AutoLod', 'Driver') { $run.$k = $s.$k }
            }
            $runs.Add($run)
        }
    }
    return [pscustomobject]@{ Runs = @($runs | Sort-Object Finish -Descending); Unreadable = $unreadable; Folder = $dir }
}

# ---------------------------------------------------------------- comparison
# "FireStrikeExtremeCustom" -> "Fire Strike Extreme Custom"
function Get-TestLabel([string]$Test) { return ($Test -creplace '(?<=[a-z])(?=[A-Z])', ' ') }

# "No tweak", "LOD +3, TrSSAA", "LOD +8, 2x SGSSAA, driver LOD on"
function Get-SettingLabel($Setting) {
    if (-not $Setting.Tweak) { return 'No tweak' }
    $mode = switch ([uint32]$Setting.TrSSAA) { 0x08 { 'TrSSAA' } 0x18 { '2x SGSSAA' } 0 { 'no TrSSAA' } default { 'TrSSAA 0x{0:X}' -f $_ } }
    $s = "LOD $(Format-Lod $Setting.Lod), $mode"
    if ($Setting.AutoLod) { $s += ', driver LOD on' }
    return $s
}

# Runs of one test on one driver version, grouped by setting: median, spread and the difference to "No tweak".
# The verdict is careful: a difference counts only with enough runs and when the ranges do not overlap.
function Get-RunGroups($Runs, [string]$Test, [string]$Driver) {
    $mine = @($Runs | Where-Object { $_.Known -and $_.Test -eq $Test -and $_.Driver -eq $Driver })
    $groups = @(foreach ($g in ($mine | Group-Object { "$($_.Tweak)|$($_.Lod)|$($_.TrSSAA)|$($_.AutoLod)" })) {
            $scores = @($g.Group | ForEach-Object { [double]$_.Graphics })
            $median = Get-Median $scores
            $m = $scores | Measure-Object -Minimum -Maximum
            $first = $g.Group[0]
            [pscustomobject]@{
                Label = Get-SettingLabel $first; Tweak = $first.Tweak; Lod = $first.Lod; TrSSAA = $first.TrSSAA; AutoLod = $first.AutoLod
                Runs = $g.Count; Median = $median; Min = $m.Minimum; Max = $m.Maximum
                Spread = 100.0 * ($m.Maximum - $m.Minimum) / $median
                Gt1 = Get-Median @($g.Group | Where-Object { $_.Gt1 } | ForEach-Object { $_.Gt1 })
                Gt2 = Get-Median @($g.Group | Where-Object { $_.Gt2 } | ForEach-Object { $_.Gt2 })
                Delta = $null; Verdict = ''
            }
        })
    $base = @($groups | Where-Object { -not $_.Tweak })[0]
    foreach ($g in $groups) {
        $missing = $RunsPerStep - $g.Runs
        if (-not $g.Tweak) {
            $g.Verdict = $(if ($missing -gt 0) { "reference, $missing more needed" } else { 'reference' })
            continue
        }
        if (-not $base) { $g.Verdict = 'no reference yet'; continue }
        $g.Delta = 100.0 * ($g.Median / $base.Median - 1)
        if ($missing -gt 0) { $g.Verdict = "$missing more needed" }
        elseif ($base.Runs -lt $RunsPerStep) { $g.Verdict = 'reference needs more' }
        elseif ($g.Min -gt $base.Max) { $g.Verdict = 'faster' }
        elseif ($g.Max -lt $base.Min) { $g.Verdict = 'slower' }
        else { $g.Verdict = 'no clear difference' }
    }
    return @($groups | Sort-Object Tweak, Lod, TrSSAA)
}

# LOD finder: the first setting of the plan without enough runs, or the winner when all are done.
# TrSSAA / AutoLod = what Apply would write ($null = not written, any value counts).
function Get-LodStep($Groups, $TrSSAA, $AutoLod) {
    $best = $null
    for ($i = 0; $i -lt $LodPlan.Count; $i++) {
        $lod = $LodPlan[$i]
        $g = @($Groups | Where-Object {
                $_ -and $(if ($null -eq $lod) { -not $_.Tweak } else {
                        $_.Tweak -and $_.Lod -eq $lod -and ($null -eq $TrSSAA -or $_.TrSSAA -eq $TrSSAA) -and ($null -eq $AutoLod -or $_.AutoLod -eq $AutoLod)
                    })
            } | Sort-Object Runs -Descending)[0]
        $done = $(if ($g) { $g.Runs } else { 0 })
        if ($done -lt $RunsPerStep) {
            return [pscustomobject]@{ Finished = $false; Step = $i + 1; Steps = $LodPlan.Count; Lod = $lod; Done = $done; Best = $null }
        }
        if ($null -ne $lod -and $g.Verdict -eq 'faster' -and (-not $best -or $g.Median -gt $best.Median)) { $best = $g }
    }
    return [pscustomobject]@{ Finished = $true; Step = $LodPlan.Count; Steps = $LodPlan.Count; Lod = $null; Done = $RunsPerStep; Best = $best }
}

# ---------------------------------------------------------------- output
function Format-Number($Value, [string]$Format = '0') {
    if ($null -eq $Value) { return '-' }
    return ([double]$Value).ToString($Format, $Invariant)
}
function Format-Delta($Value) {
    if ($null -eq $Value) { return '' }
    return ([double]$Value).ToString('+0.0;-0.0;0.0', $Invariant) + ' %'
}
function Format-Run($Run) {
    $set = $(if ($Run.Known) { Get-SettingLabel $Run } else { 'setting not recorded' })
    return "$(Get-TestLabel $Run.Test) | $set | graphics $(Format-Number $Run.Graphics) | GT1 $(Format-Number $Run.Gt1 '0.00') | GT2 $(Format-Number $Run.Gt2 '0.00')"
}

# All runs as CSV for the local Excel (list separator and decimal sign of Windows).
function Export-Runs($Runs, [string]$Path) {
    $c = [Globalization.CultureInfo]::CurrentCulture
    $num = { param($v) if ($null -eq $v) { '' } else { ([double]$v).ToString('0.###', $c) } }
    $rows = @(foreach ($r in $Runs) {
            [pscustomobject][ordered]@{
                Finished = $r.Finish.LocalDateTime.ToString('yyyy-MM-dd HH:mm:ss', $Invariant); Test = Get-TestLabel $r.Test
                Setting = $(if ($r.Known) { Get-SettingLabel $r } else { 'not recorded' })
                LOD = $(if ($r.Known -and $r.Tweak) { & $num $r.Lod } else { '' }); Driver = $r.Driver
                Score = & $num $r.Score; Graphics = & $num $r.Graphics; Physics = & $num $r.Physics; Combined = & $num $r.Combined
                GT1 = & $num $r.Gt1; GT2 = & $num $r.Gt2; File = [IO.Path]::GetFileName($r.File)
            }
        })
    if (-not $rows.Count) { throw 'There are no runs to export.' }
    [IO.File]::WriteAllLines($Path, [string[]]@($rows | ConvertTo-Csv -NoTypeInformation -Delimiter $c.TextInfo.ListSeparator[0]), (New-Object Text.UTF8Encoding $true))
}

# Command line: prints the comparison of every test the preset has runs for.
function Invoke-Results([string]$PresetKey, [string]$CsvPath) {
    $p = Get-Preset $PresetKey
    if (-not $p.Results) { throw "Results can be read only for tests of the current 3DMark: $(@($Presets.Keys | Where-Object { $Presets[$_].Results }) -join ', ')." }
    Sync-TweakHistory $PresetKey
    $res = Get-BenchRuns $PresetKey
    if (-not $res.Runs.Count) { Write-Log "No finished $($p.Name) runs in '$($res.Folder)'." 'warn'; return }
    $driver = @(Get-TweakHistory | ForEach-Object { $_ } | Where-Object { $_.Preset -eq $PresetKey } | ForEach-Object { $_.Driver })[-1]
    foreach ($test in @($res.Runs | ForEach-Object { $_.Test } | Select-Object -Unique)) {
        $all = @($res.Runs | Where-Object { $_.Test -eq $test })
        $groups = @(Get-RunGroups $res.Runs $test $driver)
        $used = ($groups | Measure-Object Runs -Sum).Sum
        Write-Log "$(Get-TestLabel $test), driver ${driver}: $([int]$used) of $($all.Count) runs compared"
        foreach ($g in $groups) {
            Write-Log ('  {0,-26} {1,2}x  graphics {2,6}  spread {3,4} %  GT1 {4,7}  GT2 {5,7}  {6,8}  {7}' -f $g.Label, $g.Runs, (Format-Number $g.Median),
                (Format-Number $g.Spread '0.0'), (Format-Number $g.Gt1 '0.00'), (Format-Number $g.Gt2 '0.00'), (Format-Delta $g.Delta), $g.Verdict) $(if ($g.Verdict -eq 'faster') { 'ok' } else { 'info' })
        }
    }
    if ($CsvPath) { Export-Runs $res.Runs $CsvPath; Write-Log "Saved $($res.Runs.Count) runs to $CsvPath" 'ok' }
}
