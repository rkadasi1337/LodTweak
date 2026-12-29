<#
.SYNOPSIS
  Slovak LOD Tweak - NVIDIA LOD bias + Transparency Supersampling for benchmark runs
  (3DMark Fire Strike, 3DMark 11, ...). Writes the benchmark's driver profile through NVAPI,
  backs up the original values and restores them exactly.

.EXAMPLE
  LodTweak.ps1                                     # GUI
  LodTweak.ps1 -Preset FireStrike                  # apply a preset
  LodTweak.ps1 -Preset FireStrike -Preview         # show what would change (no admin needed)
  LodTweak.ps1 -Preset 3DMark11 -Lod 12.5 -Mode SGSSAA2x -Folder "D:\Bench\3DMark 11"
  LodTweak.ps1 -Status                             # no admin needed
  LodTweak.ps1 -Results                            # compares your 3DMark runs with and without the tweak
  LodTweak.ps1 -Results FireStrike -Csv runs.csv
  LodTweak.ps1 -Restore
  LodTweak.ps1 -ListPresets
  LodTweak.ps1 -CreateShortcut                     # Desktop + Start menu shortcut
#>
[CmdletBinding(DefaultParameterSetName = 'Gui')]
param(
    [Parameter(ParameterSetName = 'Apply', Mandatory = $true)]
    [string]$Preset,
    [Parameter(ParameterSetName = 'Apply')]
    [Nullable[double]]$Lod,
    [Parameter(ParameterSetName = 'Apply')]
    [ValidateSet('ReplayAll', 'SGSSAA2x', 'Off', 'Keep')]
    [string]$Mode,
    [Parameter(ParameterSetName = 'Apply')]
    [string]$Folder,
    [Parameter(ParameterSetName = 'Apply')]
    [switch]$KeepDriverAutoLod,
    [Parameter(ParameterSetName = 'Apply')]
    [switch]$Preview,
    [Parameter(ParameterSetName = 'Restore', Mandatory = $true)]
    [switch]$Restore,
    [Parameter(ParameterSetName = 'Status', Mandatory = $true)]
    [switch]$Status,
    [Parameter(ParameterSetName = 'Results', Mandatory = $true)]
    [switch]$Results,
    [Parameter(ParameterSetName = 'Results', Position = 0)]
    [string]$Test = 'FireStrike',
    [Parameter(ParameterSetName = 'Results')]
    [string]$Csv,
    [Parameter(ParameterSetName = 'List', Mandatory = $true)]
    [switch]$ListPresets,
    [Parameter(ParameterSetName = 'Shortcut', Mandatory = $true)]
    [switch]$CreateShortcut
)

$ErrorActionPreference = 'Stop'
$Action = $PSCmdlet.ParameterSetName
$IsGui = $Action -eq 'Gui'

. (Join-Path $PSScriptRoot 'src\LodTweak.Core.ps1')
. (Join-Path $PSScriptRoot 'src\LodTweak.Results.ps1')
if ($IsGui -or $Action -eq 'Shortcut') { . (Join-Path $PSScriptRoot 'src\LodTweak.Gui.ps1') }

try {
    switch ($Action) {
        'List' {
            foreach ($k in $Presets.Keys) {
                $p = $Presets[$k]
                '{0,-13} {1,-24} LOD {2,-4} TrSSAA: {3}' -f $k, $p.Name, (Format-Lod $p.Lod), $ModeLabels[$p.Mode]
            }
            return
        }
        'Shortcut' { New-Shortcuts; return }
        'Apply' {
            # validate before asking for admin rights, so typos fail fast in this window
            $p = Get-Preset $Preset
            # "C:\Bench\" typed in cmd arrives as C:\Bench" (the \" escapes the quote) -> clean it up
            if ($Folder) { $Folder = $Folder.Trim().Trim('"').TrimEnd('\'); if ($Folder -match '^[A-Za-z]:$') { $Folder += '\' }; $PSBoundParameters['Folder'] = $Folder }
            if ($null -ne $Lod -and -not (Test-LodValue $Lod)) { throw "LOD must be between $(Format-Lod $LodRange.Min) and $(Format-Lod $LodRange.Max)." }
            if ($Folder -and -not (Test-Path -LiteralPath $Folder -PathType Container)) { throw "Folder '$Folder' does not exist." }
        }
    }

    # writing driver profiles needs admin rights; reading (Status, Preview) does not
    $needsAdmin = $IsGui -or $Action -eq 'Restore' -or ($Action -eq 'Apply' -and -not $Preview)
    if ($needsAdmin -and -not (Test-Admin)) {
        $argList = Get-RelaunchArguments $PSCommandPath $PSBoundParameters $IsGui
        try {
            Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
        } catch {
            throw "$AppName needs administrator rights to write NVIDIA driver profiles (the UAC prompt was cancelled)."
        }
        return
    }

    Initialize-Log
    switch ($Action) {
        'Apply' {
            $l = $(if ($null -ne $Lod) { [double]$Lod } else { [double]$p.Lod })
            $m = $(if ($Mode) { $Mode } else { $p.Mode })
            Invoke-Apply -PresetKey $Preset -Lod $l -Mode $m -Folder $Folder -DisableAutoLod (-not $KeepDriverAutoLod) -Preview:$Preview
        }
        'Restore' { Invoke-Restore }
        'Status' { Invoke-Status }
        'Results' {
            if ($Csv) { $Csv = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Csv) }   # relative to the current folder
            Invoke-Results $Test $Csv
        }
        'Gui' { Show-Gui }
    }
} catch {
    $msg = Get-ErrorMessage $_
    Write-Log "ERROR: $msg" 'error'
    if ($IsGui) { Show-FatalError "$AppName could not start:`n`n$msg`n`nLog: $($Paths.Log)" }
    exit 1
}
