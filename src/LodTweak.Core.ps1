<#
  Slovak LOD Tweak - core logic (no UI).
  Dot-source this file. It only defines settings and functions; nothing runs on load.

  All driver access goes through the *-Drs functions below (the "driver seam"),
  so the test suite can replace them with an in-memory fake driver.
#>

$AppName = 'Slovak LOD Tweak'
$AppVersion = '3.4'
$AppInstagram = 'hwslovak_killer'
$SrcDir = $PSScriptRoot
$AppRoot = Split-Path -Parent $SrcDir
$Invariant = [Globalization.CultureInfo]::InvariantCulture
$CustomPrefix = 'LOD Tweak - '   # name prefix of profiles we create; keep it, Restore recognizes them by it
$LodRange = @{ Min = -3.0; Max = 27.0; NvapiMax = 16.0; Step = 0.125 }

# NVAPI DRS setting IDs (NvApiDriverSettings.h)
$SettingId = @{
    TrSSAA  = [uint32]0x10D48A85   # Antialiasing - Transparency Supersampling
    LodBias = [uint32]0x00738E8F   # Texture filtering - LOD Bias (DX), stored as LOD*8 (int32)
    AutoLod = [uint32]0x00638E8F   # Texture filtering - Driver Controlled LOD Bias
}
function Get-SettingName([uint32]$Id) {
    if ($Id -eq $SettingId.TrSSAA) { return 'Transparency SS' }
    if ($Id -eq $SettingId.LodBias) { return 'LOD bias' }
    if ($Id -eq $SettingId.AutoLod) { return 'Driver LOD' }
    return '0x{0:X8}' -f $Id
}

# ---------------------------------------------------------------- presets
# Lod      = recommended LOD bias
# Mode     = Transparency Supersampling mode (key of $ModeValues, or 'Keep')
# Profile  = the test's own NVIDIA profile (if the driver has one)
# Results  = regex on the test name in 3DMark result files (LodTweak.Results.ps1)
# ExeMatch = regex on the .exe path relative to the install folder (it starts with "\");
#            only matching .exe files are ever touched, whatever folder the user picks
$Presets = [ordered]@{
    'FireStrike'   = @{ Name = '3DMark Fire Strike';    Suite = '3DMark';   Lod = 3;  Mode = 'ReplayAll'; Profile = '3DMark Fire Strike'; ExeMatch = 'fire-?strike|3DMarkICF'; Results = 'FireStrike' }
    'SkyDiver'     = @{ Name = '3DMark Sky Diver';      Suite = '3DMark';   Lod = 15; Mode = 'ReplayAll'; Profile = '3DMark Sky Diver';   ExeMatch = 'sky-?diver'; Results = 'SkyDiver' }
    'CloudGate'    = @{ Name = '3DMark Cloud Gate';     Suite = '3DMark';   Lod = 15; Mode = 'ReplayAll'; Profile = '3DMark Cloud Gate';  ExeMatch = 'cloud-?gate'; Results = 'CloudGate' }
    '3DMark11'     = @{ Name = '3DMark 11';             Suite = '3DMark11'; Lod = 15; Mode = 'ReplayAll'; ExeMatch = '\\3dmark[ _-]?11[^\\]*$' }
    'Vantage'      = @{ Name = '3DMark Vantage';        Suite = 'Vantage';  Lod = 5;  Mode = 'ReplayAll'; ExeMatch = '\\[^\\]*vantage[^\\]*$' }
    '3DMark03'     = @{ Name = '3DMark03 (DX9)';        Suite = '3DMark03'; Lod = 27; Mode = 'Keep'; ExeMatch = '\\3dmark[ _-]?(20)?03[^\\]*$' }
    'HeavenXtreme' = @{ Name = 'Unigine Heaven Xtreme'; Suite = 'Heaven';   Lod = 15; Mode = 'ReplayAll'; ExeMatch = '\\(heaven|unigine)[^\\]*$' }
    'HeavenBasic'  = @{ Name = 'Unigine Heaven Basic';  Suite = 'Heaven';   Lod = 15; Mode = 'Keep'; ExeMatch = '\\(heaven|unigine)[^\\]*$' }
    'Aquamark'     = @{ Name = 'Aquamark3 (DX9)';       Suite = 'Aquamark'; Lod = 27; Mode = 'Keep'; ExeMatch = '\\aquamark[^\\]*$' }
}

$PF = $env:ProgramFiles
$PF86 = ${env:ProgramFiles(x86)}
# Folders = default install folders, Steam = folder names under steamapps\common,
# ProfileMatch = regex for NVIDIA profile names that belong to this suite (others are never touched)
$Suites = @{
    '3DMark'   = @{ Folders = @("$PF\UL\3DMark", "$PF\Futuremark\3DMark", "$PF86\UL\3DMark", "$PF86\Futuremark\3DMark"); Steam = @('3DMark'); ProfileMatch = '3dmark|futuremark|\bUL\b' }
    '3DMark11' = @{ Folders = @("$PF\Futuremark\3DMark 11", "$PF86\Futuremark\3DMark 11", "$PF\UL\3DMark 11"); Steam = @('3DMark 11'); ProfileMatch = '3dmark|futuremark' }
    'Vantage'  = @{ Folders = @("$PF86\Futuremark\3DMark Vantage", "$PF\Futuremark\3DMark Vantage"); Steam = @('3DMark Vantage'); ProfileMatch = '3dmark|futuremark|vantage' }
    '3DMark03' = @{ Folders = @("$PF86\Futuremark\3DMark03", "$PF\Futuremark\3DMark03"); Steam = @(); ProfileMatch = '3dmark|futuremark' }
    'Heaven'   = @{ Folders = @("$PF86\Unigine\Heaven Benchmark 4.0", "$PF\Unigine\Heaven Benchmark 4.0"); Steam = @(); ProfileMatch = 'unigine|heaven' }
    'Aquamark' = @{ Folders = @("$PF86\AquaMark3", "$PF\AquaMark3", "$PF86\Massive Development\AquaMark3"); Steam = @(); ProfileMatch = 'aquamark' }
}

# NVIDIA profiles of other 3DMark tests (HWBOT forbids the tweak in Time Spy and Port Royal).
# Never changed, whatever preset or folder is used.
$ForbiddenProfile = 'time ?spy|port ?royal|\bdxr\b|dlss|xess|speed ?way|steel ?nomad|solar ?bay|wild ?life|night ?raid'

# .exe files that never belong in a profile (installers, reporters, SystemInfo, ...)
$ExcludeExe = '^(unins|setup|install|vc_?redist|dxsetup|dxwebsetup|crash|bugreport|.*update|systeminfo|fmsi|.*uninstall|dotnet|ndp|directstoragecollector|slinfo)'
# folders (relative to the install folder) whose .exe files never belong in a profile:
# bundled Java / runtimes and ARM64 builds
$ExcludeDir = '\\(jre|jdk|java|openjdk|runtime|redist|_commonredist|arm64)[^\\]*\\'

$ModeValues = @{ 'ReplayAll' = [uint32]0x8; 'SGSSAA2x' = [uint32]0x18; 'Off' = [uint32]0x0 }
$ModeLabels = [ordered]@{
    'ReplayAll' = 'AA_MODE_REPLAY_MODE_ALL (0x08)'
    'SGSSAA2x'  = '2x Sparse Grid Supersampling (0x18)'
    'Off'       = 'Off / Multisampling (0x00)'
    'Keep'      = "Don't change (DX9 - not needed)"
}

# ---------------------------------------------------------------- data folder + logging
# Hashtables (not plain variables) so functions can change them without scope tricks.
$Paths = @{}
$Log = @{ Sink = $null }   # the GUI sets Sink = { param($Message, $Level) ... }

function Set-DataDir([string]$Path) {
    $Paths.Data = $Path
    $Paths.Backup = Join-Path $Path 'backup.json'
    $Paths.Config = Join-Path $Path 'config.json'
    $Paths.History = Join-Path $Path 'history.json'
    $Paths.Log = Join-Path $Path 'lodtweak.log'
    $Paths.Icon = Join-Path $Path 'LodTweak.ico'
}
# LODTWEAK_DATA overrides the data folder (the tests use it to keep the real one clean)
Set-DataDir $(if ($env:LODTWEAK_DATA) { $env:LODTWEAK_DATA } else { Join-Path $env:LOCALAPPDATA 'LodTweak' })

function Initialize-DataDir {
    if (-not (Test-Path -LiteralPath $Paths.Data)) { New-Item -ItemType Directory -Path $Paths.Data | Out-Null }
}

# Keeps the log small: above 1 MB the current log becomes lodtweak.old.log.
function Initialize-Log {
    try {
        Initialize-DataDir
        $f = Get-Item -LiteralPath $Paths.Log -ErrorAction SilentlyContinue
        if ($f -and $f.Length -gt 1MB) {
            Move-Item -LiteralPath $Paths.Log -Destination ([IO.Path]::ChangeExtension($Paths.Log, '.old.log')) -Force
        }
    } catch { }
}

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('info', 'ok', 'warn', 'error', 'dim')][string]$Level = 'info'
    )
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
    try { Initialize-DataDir; Add-Content -LiteralPath $Paths.Log -Value $line -Encoding UTF8 } catch { }
    if ($Log.Sink) {
        & $Log.Sink $Message $Level
    } else {
        $color = @{ info = 'Gray'; ok = 'Green'; warn = 'Yellow'; error = 'Red'; dim = 'DarkGray' }[$Level]
        Write-Host ('{0:HH:mm:ss}  {1}' -f (Get-Date), $Message) -ForegroundColor $color
    }
}

# The real message of an error (unwraps "Exception calling X with N argument(s)").
function Get-ErrorMessage($ErrorRecord) {
    $e = $ErrorRecord
    if ($e -is [System.Management.Automation.ErrorRecord]) { $e = $e.Exception }
    $base = $e.GetBaseException()
    if ($base -and $base.Message) { return $base.Message }
    return $e.Message
}

# ---------------------------------------------------------------- LOD values
function ConvertTo-LodRaw([double]$Lod) {
    $raw = [int][math]::Round($Lod * 8)
    return [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$raw), 0)
}
function ConvertFrom-LodRaw([uint32]$Raw) {
    return ([BitConverter]::ToInt32([BitConverter]::GetBytes($Raw), 0)) / 8.0
}
function Format-Lod([double]$Lod) {
    $s = $Lod.ToString('0.###', $Invariant)
    if ($Lod -gt 0) { return "+$s" }
    return $s
}
# The driver stores LOD x 8, so only 0.125 steps exist.
function Get-RoundedLod([double]$Lod) { return [math]::Round($Lod / $LodRange.Step) * $LodRange.Step }
function Test-LodValue([double]$Lod) {
    return ($Lod -ge $LodRange.Min -and $Lod -le $LodRange.Max)
}
# Parses user input ("+3", "2,5", " 12.125 ") -> value clamped to the range and rounded
# to the 0.125 step, or $null when it is not a number.
function ConvertFrom-LodText([string]$Text) {
    if ($null -eq $Text) { return $null }
    $t = $Text.Trim().Replace(',', '.').TrimStart('+')
    $v = 0.0
    if (-not [double]::TryParse($t, [Globalization.NumberStyles]::Float, $Invariant, [ref]$v)) { return $null }
    if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return $null }
    $v = Get-RoundedLod $v
    return [math]::Max($LodRange.Min, [math]::Min($LodRange.Max, $v))
}

# ---------------------------------------------------------------- JSON files
function Read-JsonFile([string]$Path, [switch]$Strict) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $text = [IO.File]::ReadAllText($Path)
        if (-not $text.Trim()) { throw 'the file is empty' }
        return (ConvertFrom-Json -InputObject $text)
    } catch {
        if ($Strict) { throw "Cannot read '$Path': $(Get-ErrorMessage $_)" }
        return $null
    }
}
# Writes to a temp file first, then swaps it in -> no half-written backup on a crash.
function Write-JsonFile([string]$Path, $Object) {
    Initialize-DataDir
    $tmp = "$Path.tmp"
    $json = ConvertTo-Json -InputObject $Object -Depth 6
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Get-Config {
    $c = Read-JsonFile $Paths.Config
    $h = @{}
    if ($c) { foreach ($p in $c.PSObject.Properties) { $h[$p.Name] = $p.Value } }
    return $h
}
function Set-ConfigValue([string]$Name, $Value) {
    $h = Get-Config
    $h[$Name] = $Value
    Write-JsonFile $Paths.Config $h
}

# ---------------------------------------------------------------- finding benchmarks
function Get-SteamLibraries {
    $libs = @()
    try {
        $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath
        if ($steam) {
            $steam = $steam -replace '/', '\'
            $libs += $steam
            $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
            if (Test-Path -LiteralPath $vdf) {
                foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
                    $libs += ($m.Groups[1].Value -replace '\\\\', '\')
                }
            }
        }
    } catch { }
    # unique (case-insensitive) and only folders that exist - a library can sit on a removed drive
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    return @($libs | Where-Object { $_ -and $seen.Add($_.TrimEnd('\')) -and (Test-Path -LiteralPath $_ -PathType Container) })
}

# Returns the path with the real upper/lower case of every folder (Steam stores it lowercase).
function Resolve-PathCase([string]$Path) {
    try {
        $dir = New-Object System.IO.DirectoryInfo -ArgumentList $Path
        if (-not $dir.Exists) { return $Path }
        $parts = New-Object System.Collections.Generic.List[string]
        while ($dir.Parent) {
            $real = @($dir.Parent.GetDirectories($dir.Name))
            $parts.Insert(0, $(if ($real.Count -eq 1) { $real[0].Name } else { $dir.Name }))
            $dir = $dir.Parent
        }
        $parts.Insert(0, $dir.Name.TrimEnd('\').ToUpperInvariant())
        return ($parts -join '\')
    } catch {
        return $Path
    }
}

# The install folder for a folder inside it: "...\3DMark\dlc\x\bin\x64" -> "...\3DMark".
# Picking any .exe of a benchmark therefore ends up in the same folder.
function Resolve-InstallRoot([string]$Path) {
    $p = $Path.TrimEnd('\') -replace '\\bin(\\(x64|x86|win32|win64|arm64))?$', '' -replace '\\dlc(\\[^\\]+)?$', ''
    if (-not $p -or $p -match '^[A-Za-z]:$' -or $p -match '^\\\\[^\\]+\\[^\\]+$') { return $Path }   # never widen to a whole drive or share
    return $p
}

# Does the folder really hold this suite? (a saved folder can be stale or wrong)
function Test-SuiteFolder([string]$Suite, [string]$Folder) {
    if ($Suite -eq '3DMark' -and (Test-Path -LiteralPath ([IO.Path]::Combine($Folder, 'bin\x64\3DMark.exe')))) { return $true }
    foreach ($p in $Presets.Values) {
        if ($p.Suite -eq $Suite -and @(Get-BenchExes $Folder $p.ExeMatch).Count) { return $true }
    }
    return $false
}

function Find-SuiteFolder([string]$Suite) {
    $cfg = Get-Config
    $saved = [string]$cfg[$Suite]
    if ($saved -and (Test-Path -LiteralPath $saved -PathType Container)) {
        $saved = Resolve-InstallRoot $saved
        if (Test-SuiteFolder $Suite $saved) { return Resolve-PathCase $saved }
    }
    $s = $Suites[$Suite]
    foreach ($f in $s.Folders) { if ($f -and (Test-Path -LiteralPath $f -PathType Container)) { return Resolve-PathCase $f } }
    foreach ($lib in Get-SteamLibraries) {
        foreach ($name in $s.Steam) {
            $p = [IO.Path]::Combine($lib, 'steamapps\common', $name)
            if (Test-Path -LiteralPath $p -PathType Container) { return Resolve-PathCase $p }
        }
    }
    return $null
}

# Is the benchmark of a preset in this folder?
#   Installed    = its .exe files are there
#   NotInstalled = the folder exists, but the test is not in it
#   Unknown      = 3DMark without a dlc folder: its tests may be stored outside the install folder
#   NoFolder     = no such folder
function Get-InstallState([string]$PresetKey, [string]$Folder) {
    $p = Get-Preset $PresetKey
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return 'NoFolder' }
    if (@(Get-BenchExes $Folder $p.ExeMatch).Count) { return 'Installed' }
    if ($p.Profile -and (Test-SuiteFolder $p.Suite $Folder) -and -not (Test-Path -LiteralPath ([IO.Path]::Combine($Folder, 'dlc')))) { return 'Unknown' }
    return 'NotInstalled'
}

# Benchmark .exe files in a folder (installers, runtimes and ARM64 builds excluded).
# PathMatch = optional regex on the path relative to the folder.
function Get-BenchExes([string]$Folder, [string]$PathMatch) {
    $root = (Resolve-Path -LiteralPath $Folder).ProviderPath.TrimEnd('\')
    Get-ChildItem -LiteralPath $root -Recurse -Filter *.exe -File -ErrorAction SilentlyContinue |
        Where-Object {
            $rel = $_.FullName.Substring($root.Length)
            $_.Name -notmatch $ExcludeExe -and $rel -notmatch $ExcludeDir -and (-not $PathMatch -or $rel -match $PathMatch)
        } |
        Sort-Object FullName | Select-Object -First 100
}

function Get-TargetDescription([string]$PresetKey) {
    $p = $Presets[$PresetKey]
    if ($p.Profile) {
        return "Changes only the NVIDIA profile `"$($p.Profile)`" and the $($p.Name -replace '^3DMark ', '') .exe files. Time Spy and Port Royal stay untouched."
    }
    return "Changes only the $($p.Name) .exe files: their NVIDIA profile, or a new `"$CustomPrefix$PresetKey`" profile."
}

function Get-NvidiaGpuName {
    try {
        $n = Get-CimInstance Win32_VideoController -ErrorAction Stop |
            Where-Object { $_.Name -match 'NVIDIA' } | Select-Object -First 1 -ExpandProperty Name
        if ($n) { return ($n -replace '^NVIDIA\s+', '') }
    } catch { }
    return $null
}

# ---------------------------------------------------------------- driver seam (NVAPI DRS)
# Compiles NvDrs.cs once and caches the DLL by source hash -> fast start next time.
function Initialize-Nvapi {
    if ('LodTweak.NvDrs' -as [type]) { return }
    $src = Join-Path $SrcDir 'NvDrs.cs'
    $hash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.Substring(0, 12)
    $dll = Join-Path $Paths.Data "NvDrs-$hash.dll"
    try {
        if (-not (Test-Path -LiteralPath $dll)) {
            Initialize-DataDir
            Get-ChildItem -LiteralPath $Paths.Data -Filter 'NvDrs-*.dll' | Remove-Item -Force -ErrorAction SilentlyContinue
            Add-Type -Path $src -OutputAssembly $dll -OutputType Library
        }
        if (-not ('LodTweak.NvDrs' -as [type])) { Add-Type -Path $dll }
    } catch {
        if (-not ('LodTweak.NvDrs' -as [type])) { Add-Type -Path $src }   # fallback: in-memory compile
    }
}

function Open-Drs { Initialize-Nvapi; [LodTweak.NvDrs]::Open() }
function Close-Drs { if ('LodTweak.NvDrs' -as [type]) { [LodTweak.NvDrs]::Close() } }
function Save-Drs { [LodTweak.NvDrs]::Save() }
function Get-DrsDriverVersion { [LodTweak.NvDrs]::DriverVersion() }
function Test-DrsProfile([string]$ProfileName) { [LodTweak.NvDrs]::ProfileExists($ProfileName) }
function Get-DrsExeProfile([string]$ExePath) { [LodTweak.NvDrs]::ProfileForExe($ExePath) }
function Add-DrsExe([string]$ProfileName, [string]$ExeName) { [LodTweak.NvDrs]::AttachExe($ProfileName, $ExeName) }
function Get-DrsSetting([string]$ProfileName, [uint32]$Id) {
    $s = [LodTweak.NvDrs]::GetState($ProfileName, $Id)
    [pscustomobject]@{ Found = $s.Found; InProfile = $s.InProfile; UserModified = $s.UserModified; Value = [uint32]$s.Value }
}
function Set-DrsDword([string]$ProfileName, [uint32]$Id, [uint32]$Value) { [LodTweak.NvDrs]::SetDword($ProfileName, $Id, $Value) }
function Restore-DrsSetting([string]$ProfileName, [uint32]$Id, [bool]$InProfile, [bool]$UserModified, [uint32]$Value) {
    [LodTweak.NvDrs]::RestoreState($ProfileName, $Id, $InProfile, $UserModified, $Value)
}
function Remove-DrsProfile([string]$ProfileName) { [LodTweak.NvDrs]::DeleteProfile($ProfileName) }

# ---------------------------------------------------------------- backup
# A backup exists = Restore has something to do. Whether the tweak is really in the driver: Get-TweakState.
function Test-BackupExists { return (Test-Path -LiteralPath $Paths.Backup) }

# Original values of every setting the tweak touched. Throws if backup.json is damaged,
# so a broken backup is never mistaken for "nothing to restore".
function Get-Backup {
    $list = New-Object System.Collections.ArrayList
    $b = Read-JsonFile $Paths.Backup -Strict
    foreach ($e in @($b)) {
        if ($null -eq $e) { continue }
        if (-not $e.Profile -or $null -eq $e.SettingId) { throw "Damaged backup entry in '$($Paths.Backup)'." }
        [void]$list.Add($e)
    }
    return , $list
}

# Applied = the value the tweak is about to write (Get-TweakState compares it with the driver).
function Save-OriginalState([System.Collections.ArrayList]$Backup, [string]$ProfileName, [uint32]$Id, [uint32]$Applied) {
    foreach ($e in $Backup) {
        if ($e.Profile -eq $ProfileName -and [uint32]$e.SettingId -eq $Id) {   # keep the first (real) original
            $e | Add-Member -NotePropertyName Applied -NotePropertyValue $Applied -Force
            return
        }
    }
    $st = Get-DrsSetting $ProfileName $Id
    [void]$Backup.Add([pscustomobject]@{
            Profile = $ProfileName; SettingId = $Id
            InProfile = [bool]$st.InProfile; UserModified = [bool]$st.UserModified; Value = [uint32]$st.Value
            Applied = $Applied
        })
}

# ---------------------------------------------------------------- main actions
function Get-Preset([string]$PresetKey) {
    if (-not $PresetKey -or -not $Presets.Contains($PresetKey)) {
        throw "Unknown preset '$PresetKey'. Valid presets: $(@($Presets.Keys) -join ', ')."
    }
    return $Presets[$PresetKey]
}

# "a.exe, b.exe and 4 more"
function Format-NameList([string[]]$Names, [int]$Max = 5) {
    $s = @($Names | Select-Object -First $Max) -join ', '
    if ($Names.Count -gt $Max) { $s += " and $($Names.Count - $Max) more" }
    return $s
}

# Which NVIDIA profiles the preset changes. With -Preview nothing is created.
function Resolve-Profiles([string]$PresetKey, [string]$Folder, [switch]$Preview) {
    $p = Get-Preset $PresetKey
    $s = $Suites[$p.Suite]
    $custom = $CustomPrefix + $PresetKey
    $profiles = New-Object System.Collections.Generic.List[string]

    # 1) the test's own NVIDIA profile (e.g. "3DMark Fire Strike")
    if ($p.Profile -and (Test-DrsProfile $p.Profile)) {
        $profiles.Add($p.Profile)
        Write-Log "  = NVIDIA profile '$($p.Profile)'"
    }

    # 2) benchmark .exe files in the folder (for 3DMark only the selected test)
    $exes = @(Get-BenchExes $Folder $p.ExeMatch | Sort-Object Name -Unique)   # the driver matches .exe by name
    if (-not $p.Profile) {
        $ignored = @(Get-BenchExes $Folder | Where-Object { $exes.Name -notcontains $_.Name } | Select-Object -ExpandProperty Name -Unique)
        if ($ignored.Count) { Write-Log "  - Ignored, not part of $($p.Name): $(Format-NameList $ignored)" 'dim' }
    }
    foreach ($exe in $exes) {
        $owner = Get-DrsExeProfile $exe.FullName
        if (-not $owner) {
            if ($Preview) {
                Write-Log "  + $($exe.Name) -> new profile '$custom' (would be created)"
            } else {
                Add-DrsExe $custom $exe.Name
                Write-Log "  + $($exe.Name) -> new profile '$custom'"
            }
            $owner = $custom
        } elseif ($owner -match $ForbiddenProfile -or ($owner -notmatch $s.ProfileMatch -and $owner -notlike "$CustomPrefix*")) {
            Write-Log "  ! $($exe.Name) belongs to profile '$owner' - skipped (not related to the benchmark)" 'warn'
            continue
        } else {
            Write-Log "  = $($exe.Name) -> profile '$owner'"
        }
        if (-not $profiles.Contains($owner)) { $profiles.Add($owner) }
    }

    if ($profiles.Count -eq 0) {
        if ($exes.Count) { throw "The .exe files of $($p.Name) belong to unrelated driver profiles. Nothing was changed." }
        throw "$($p.Name) is not installed in '$Folder'. Install it first, or pick its own folder with Browse (GUI) or -Folder (CLI)."
    }
    return , $profiles
}

# One-line summary of the three settings. Each value can be a number, $null ("unchanged")
# or the output of Get-DrsSetting (a setting the driver does not know shows as "default").
function Format-SettingState($Lod, $TrSSAA, $AutoLod) {
    function Get-Shown($v, [scriptblock]$Format) {
        if ($null -eq $v) { return 'unchanged' }
        if ($v.PSObject.Properties['Found']) {
            if (-not $v.Found) { return 'default' }
            $v = $v.Value
        }
        return (& $Format $v)
    }
    $l = Get-Shown $Lod { param($x) Format-Lod ($(if ($x -is [uint32]) { ConvertFrom-LodRaw $x } else { [double]$x })) }
    $t = Get-Shown $TrSSAA { param($x) '0x{0:X2}' -f [uint32]$x }
    $a = Get-Shown $AutoLod { param($x) $(if ($x) { 'on' } else { 'off' }) }
    return 'LOD {0} | TrSSAA {1} | Driver LOD {2}' -f $l, $t, $a
}

<#
  Applies a preset. Backs up the original values first (only the first time a setting is touched).
  -Preview only shows what would change; it needs no admin rights and changes nothing.
#>
function Invoke-Apply {
    param(
        [Parameter(Mandatory = $true)][string]$PresetKey,
        [Parameter(Mandatory = $true)][double]$Lod,
        [Parameter(Mandatory = $true)][string]$Mode,
        [string]$Folder,
        [bool]$DisableAutoLod = $true,
        [switch]$Preview
    )
    $p = Get-Preset $PresetKey
    if (-not (Test-LodValue $Lod)) { throw "LOD must be between $(Format-Lod $LodRange.Min) and $(Format-Lod $LodRange.Max)." }
    if ($Mode -ne 'Keep' -and -not $ModeValues.ContainsKey($Mode)) { throw "Unknown Transparency SS mode '$Mode'." }
    if (-not $Folder) { $Folder = Find-SuiteFolder $p.Suite }
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) {
        throw "Install folder for $($p.Name) not found. Pick it with Browse (GUI) or -Folder (CLI)."
    }
    if ([IO.Path]::GetPathRoot($Folder).TrimEnd('\') -eq $Folder.TrimEnd('\')) { throw "'$Folder' is a whole drive. Pick the install folder of $($p.Name)." }
    $Folder = Resolve-PathCase (Resolve-InstallRoot $Folder)
    $asked = $Lod
    $Lod = Get-RoundedLod $Lod

    $raw = ConvertTo-LodRaw $Lod
    $newTr = $(if ($Mode -ne 'Keep') { $ModeValues[$Mode] } else { $null })
    $newAuto = $(if ($DisableAutoLod) { 0 } else { $null })
    $ids = @($SettingId.LodBias)
    if ($null -ne $newTr) { $ids += $SettingId.TrSSAA }
    if ($null -ne $newAuto) { $ids += $SettingId.AutoLod }
    $target = @{ ($SettingId.LodBias) = $raw; ($SettingId.TrSSAA) = $newTr; ($SettingId.AutoLod) = $newAuto }

    if (-not $Preview) { Sync-TweakHistory $PresetKey }   # confirms the previous setting up to this moment
    Open-Drs
    try {
        Write-Log "NVIDIA driver $(Get-DrsDriverVersion)" 'dim'
        Write-Log ("{0}: {1} | LOD {2} | TrSSAA: {3} | {4}" -f $(if ($Preview) { 'Preview' } else { 'Preset' }), $p.Name, (Format-Lod $Lod), $ModeLabels[$Mode], $Folder)
        if ($asked -ne $Lod) { Write-Log "  LOD $(Format-Lod $asked) rounded to $(Format-Lod $Lod) (the driver works in 0.125 steps)." 'warn' }
        if ($Lod -gt $LodRange.NvapiMax) { Write-Log '  LOD above +16 is outside the official NVAPI range - the driver may clamp it.' 'warn' }
        $profiles = Resolve-Profiles $PresetKey $Folder -Preview:$Preview

        if ($Preview) {
            foreach ($prof in $profiles) {
                if (-not (Test-DrsProfile $prof)) { Write-Log "  '$prof': new profile -> $(Format-SettingState $Lod $newTr $newAuto)"; continue }
                $cur = @{}
                foreach ($k in 'LodBias', 'TrSSAA', 'AutoLod') { $cur[$k] = Get-DrsSetting $prof $SettingId[$k] }
                $now = Format-SettingState $cur.LodBias $cur.TrSSAA $cur.AutoLod
                Write-Log "  '$prof': $now  ->  $(Format-SettingState $Lod $newTr $newAuto)"
            }
            Write-Log 'Preview only - nothing was changed.' 'ok'
            return
        }

        $backup = Get-Backup
        foreach ($prof in $profiles) { foreach ($id in $ids) { Save-OriginalState $backup $prof $id $target[$id] } }
        foreach ($prof in $profiles) { foreach ($id in $ids) { Set-DrsDword $prof $id $target[$id] } }   # in the session only
        # The backup is on disk before the driver really changes. If Save fails it stays there, just in case;
        # if anything fails earlier, the driver and the previous backup are both untouched.
        Write-JsonFile $Paths.Backup @($backup)
        Save-Drs
        foreach ($prof in $profiles) {
            Write-Log ("  OK  '{0}': {1} (raw 0x{2:X8})" -f $prof, (Format-SettingState $Lod $newTr $newAuto), $raw) 'ok'
        }
        try { Set-ConfigValue $p.Suite $Folder } catch { Write-Log "  Could not remember the folder: $(Get-ErrorMessage $_)" 'warn' }
        Write-Log 'Done. If the benchmark is running, restart it so it loads the new profile.' 'ok'
        if ($p.Profile) { Write-Log 'Only this test''s profiles were changed - Time Spy / Port Royal are untouched.' 'dim' }
    } finally {
        Close-Drs
    }
    Sync-TweakHistory $PresetKey
}

# Puts every touched setting back exactly as it was and deletes the custom profiles.
function Invoke-Restore {
    $backup = Get-Backup
    if ($backup.Count -eq 0) {
        if (Test-BackupExists) { Remove-Item -LiteralPath $Paths.Backup -Force }
        Write-Log 'Nothing to restore (no backup).'
        return
    }
    Sync-TweakHistory
    Open-Drs
    try {
        $customs = New-Object System.Collections.Generic.List[string]
        $missing = New-Object System.Collections.Generic.List[string]
        foreach ($e in $backup) {
            if ($e.Profile -like "$CustomPrefix*") { if (-not $customs.Contains($e.Profile)) { $customs.Add($e.Profile) }; continue }
            if (-not (Test-DrsProfile $e.Profile)) { if (-not $missing.Contains($e.Profile)) { $missing.Add($e.Profile) }; continue }
            Restore-DrsSetting $e.Profile ([uint32]$e.SettingId) ([bool]$e.InProfile) ([bool]$e.UserModified) ([uint32]$e.Value)
            Write-Log ("  Restored '{0}': {1}" -f $e.Profile, (Get-SettingName ([uint32]$e.SettingId)))
        }
        foreach ($c in $customs) {
            if (-not (Test-DrsProfile $c)) { $missing.Add($c); continue }
            Remove-DrsProfile $c
            Write-Log "  Deleted custom profile '$c'"
        }
        foreach ($m in $missing) { Write-Log "  '$m' no longer exists in the driver - nothing to restore there." 'warn' }
        Save-Drs
        Remove-Item -LiteralPath $Paths.Backup -Force
        Write-Log 'Everything is back to the original state.' 'ok'
    } finally {
        Close-Drs
    }
    Sync-TweakHistory
}

# Is the value the tweak wrote still in the driver? $null = this entry proves nothing.
function Test-EntryApplied($Entry, $Current) {
    if ($null -eq $Entry.Applied) {   # backup written by v3.2 or older: only the original value is known
        if (-not $Current.Found) { return $false }
        if ([uint32]$Current.Value -ne [uint32]$Entry.Value) { return $true }
        return $null
    }
    if (-not $Current.Found -or [uint32]$Current.Value -ne [uint32]$Entry.Applied) { return $false }
    if ([uint32]$Entry.Applied -eq [uint32]$Entry.Value) { return $null }   # it already had this value before the tweak
    return $true
}

# Current values of the profiles the tweak touched (read-only, no admin needed).
# State: Active = all values are in the driver, Inactive = none, Partial = some.
function Get-TweakStatus {
    $backup = Get-Backup
    if ($backup.Count -eq 0) { return @() }
    Open-Drs
    try {
        foreach ($prof in @($backup | ForEach-Object { $_.Profile } | Select-Object -Unique)) {
            if (-not (Test-DrsProfile $prof)) {
                [pscustomobject]@{ Profile = $prof; Exists = $false; State = 'Inactive'; Lod = $null; TrSSAA = $null; AutoLod = $null }
                continue
            }
            $entries = @($backup | Where-Object { $_.Profile -eq $prof })
            $checks = @(foreach ($e in $entries) { "$(Test-EntryApplied $e (Get-DrsSetting $prof ([uint32]$e.SettingId)))" })
            $oldFormat = @($entries | Where-Object { $null -ne $_.Applied }).Count -eq 0
            if ($checks -contains 'True') { $state = $(if ($checks -contains 'False') { 'Partial' } else { 'Active' }) }
            elseif ($checks -contains 'False' -or $oldFormat) { $state = 'Inactive' }
            else { $state = 'Active' }
            [pscustomobject]@{
                Profile = $prof; Exists = $true; State = $state
                Lod     = Get-DrsSetting $prof $SettingId.LodBias
                TrSSAA  = Get-DrsSetting $prof $SettingId.TrSSAA
                AutoLod = Get-DrsSetting $prof $SettingId.AutoLod
            }
        }
    } finally {
        Close-Drs
    }
}

# Overall state: None (no backup), Active, Partial, Inactive.
function Get-TweakState($Status = (Get-TweakStatus)) {
    $states = @($Status | Where-Object { $_ } | ForEach-Object { $_.State } | Select-Object -Unique)
    if ($states.Count -eq 0) { return 'None' }
    if ($states.Count -eq 1) { return $states[0] }
    return 'Partial'
}

function Invoke-Status {
    $status = @(Get-TweakStatus)
    switch (Get-TweakState $status) {
        'None' { Write-Log 'The tweak is not applied right now (no backup).'; return }
        'Active' { Write-Log 'The tweak is applied to these profiles:' 'ok' }
        'Partial' { Write-Log 'The tweak is only partly in place. Some values were changed outside this app:' 'warn' }
        'Inactive' { Write-Log 'The tweak is NOT in the driver (driver reinstalled, or changed elsewhere). Apply it again, or restore the defaults to clear the backup:' 'warn' }
    }
    foreach ($s in $status) {
        if (-not $s.Exists) { Write-Log "  '$($s.Profile)': profile does not exist" 'warn'; continue }
        Write-Log "  '$($s.Profile)': $(Format-SettingState $s.Lod $s.TrSSAA $s.AutoLod)"
    }
}

# ---------------------------------------------------------------- process helpers
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Quotes one command-line argument for powershell.exe (trailing backslashes must be doubled).
function ConvertTo-ProcessArgument([string]$Value) {
    $v = $Value -replace '(\\*)"', '$1$1\"'
    $v = $v -replace '(\\+)$', '$1$1'
    return '"' + $v + '"'
}

# Arguments that start this script again (elevated) with the same parameters.
function Get-RelaunchArguments([string]$ScriptPath, [System.Collections.IDictionary]$BoundParameters, [bool]$Gui) {
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($a in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA')) { $list.Add($a) }
    if ($Gui) { $list.Add('-WindowStyle'); $list.Add('Hidden') } else { $list.Add('-NoExit') }
    $list.Add('-File'); $list.Add((ConvertTo-ProcessArgument $ScriptPath))
    foreach ($kv in $BoundParameters.GetEnumerator()) {
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) {
            if ($kv.Value.IsPresent) { $list.Add("-$($kv.Key)") }
        } elseif ($kv.Value -is [double] -or $kv.Value -is [System.Nullable[double]]) {
            $list.Add("-$($kv.Key)"); $list.Add(([double]$kv.Value).ToString('R', $Invariant))
        } else {
            $list.Add("-$($kv.Key)"); $list.Add((ConvertTo-ProcessArgument ([string]$kv.Value)))
        }
    }
    return , $list.ToArray()
}
