<#
  Slovak LOD Tweak - WPF user interface, app icon and shortcuts.
  Dot-source after LodTweak.Core.ps1. The window layout and colors live in MainWindow.xaml.
#>

# Checked = the last folder whose content was checked, with its result (Get-InstallState)
$Gui = @{ Window = $null; Ui = @{}; Keys = @(); ModeKeys = @(); Items = @(); Busy = $false; Started = $false; Checked = @{ Key = ''; Folder = ''; State = '' }
    Runs = @(); Test = ''; Step = $null; Known = $null; DirTime = $null; Timer = $null }

function Initialize-Wpf { Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase }

# ---------------------------------------------------------------- icon + shortcuts
# App icon: a dark rounded tile with a green mipmap chain (big -> small).
function New-AppIconImage([int]$Size) {
    $s = [double]$Size
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $bg = New-Object System.Windows.Media.LinearGradientBrush -ArgumentList ([System.Windows.Media.Color]::FromRgb(0x33, 0x36, 0x3D)), ([System.Windows.Media.Color]::FromRgb(0x15, 0x16, 0x19)), 90.0
    $dc.DrawRoundedRectangle($bg, $null, (New-Object System.Windows.Rect -ArgumentList 0, 0, $s, $s), $s * 0.22, $s * 0.22)
    $green = [System.Windows.Media.Color]::FromRgb(0x76, 0xB9, 0x00)
    # x, y, size, opacity (fractions of the icon size)
    foreach ($q in @(@(0.16, 0.30, 0.44, 1.0), @(0.64, 0.52, 0.22, 0.75), @(0.64, 0.37, 0.11, 0.5))) {
        $b = New-Object System.Windows.Media.SolidColorBrush -ArgumentList $green
        $b.Opacity = $q[3]
        $r = New-Object System.Windows.Rect -ArgumentList ($q[0] * $s), ($q[1] * $s), ($q[2] * $s), ($q[2] * $s)
        $dc.DrawRoundedRectangle($b, $null, $r, $s * 0.04, $s * 0.04)
    }
    $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap -ArgumentList $Size, $Size, 96.0, 96.0, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    $bmp.Freeze()
    return $bmp
}

function ConvertTo-PngBytes([System.Windows.Media.Imaging.BitmapSource]$Bitmap) {
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($Bitmap))
    $ms = New-Object System.IO.MemoryStream
    $enc.Save($ms)
    return , $ms.ToArray()
}

# Writes a multi-size .ico (PNG-compressed frames, supported since Windows Vista).
function Save-AppIcon([string]$Path) {
    $sizes = @(16, 24, 32, 48, 256)
    $pngs = @(foreach ($sz in $sizes) { , (ConvertTo-PngBytes (New-AppIconImage $sz)) })
    $out = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter -ArgumentList $out
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)   # ICONDIR
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {                                     # ICONDIRENTRY
        $d = [byte[]]$pngs[$i]
        $w.Write([byte]($sizes[$i] % 256)); $w.Write([byte]($sizes[$i] % 256)); $w.Write([byte]0); $w.Write([byte]0)
        $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$d.Length); $w.Write([uint32]$offset)
        $offset += $d.Length
    }
    foreach ($d in $pngs) { $w.Write([byte[]]$d) }
    $w.Flush()
    [System.IO.File]::WriteAllBytes($Path, $out.ToArray())
}

# Desktop + Start menu shortcut: no console window, asks for admin rights by itself.
function New-Shortcuts {
    Initialize-Wpf
    Initialize-DataDir
    Save-AppIcon $Paths.Icon
    $entry = Join-Path $AppRoot 'LodTweak.ps1'
    $folders = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))
    $shell = New-Object -ComObject WScript.Shell

    # shortcuts from older versions were called "LOD Tweak" -> remove them, but only if they start this script
    foreach ($dir in $folders) {
        $old = Join-Path $dir 'LOD Tweak.lnk'
        if ((Test-Path -LiteralPath $old) -and $shell.CreateShortcut($old).Arguments -like "*$entry*") {
            Remove-Item -LiteralPath $old -Force
            Write-Log "  Removed old shortcut: $old"
        }
    }

    foreach ($dir in $folders) {
        $lnk = Join-Path $dir "$AppName.lnk"
        $sc = $shell.CreateShortcut($lnk)
        $sc.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File $(ConvertTo-ProcessArgument $entry)"
        $sc.WorkingDirectory = $AppRoot
        $sc.IconLocation = "$($Paths.Icon),0"
        $sc.Description = "$AppName - NVIDIA LOD bias for benchmarks"
        $sc.WindowStyle = 7   # minimized: no console flash
        $sc.Save()
        $bytes = [System.IO.File]::ReadAllBytes($lnk)
        $bytes[0x15] = $bytes[0x15] -bor 0x20   # LinkFlags: RunAsUser ("Run as administrator")
        [System.IO.File]::WriteAllBytes($lnk, $bytes)
        Write-Log "  Shortcut created: $lnk" 'ok'
    }
    Write-Log "Start $AppName from the Desktop or by typing `"$AppName`" in the Start menu." 'ok'
}

function Show-FatalError([string]$Message) {
    try {
        Initialize-Wpf
        [void][System.Windows.MessageBox]::Show($Message, $AppName, 'OK', 'Error')
    } catch {
        Write-Host $Message -ForegroundColor Red
    }
}

# ---------------------------------------------------------------- window
function New-MainWindow {
    $xaml = [IO.File]::ReadAllText((Join-Path $SrcDir 'MainWindow.xaml'))
    $win = [Windows.Markup.XamlReader]::Parse($xaml)
    $ui = @{}
    foreach ($m in [regex]::Matches($xaml, 'x:Name="(\w+)"')) {
        $el = $win.FindName($m.Groups[1].Value)   # template parts (Bd, Track, ...) are not found -> skipped
        if ($el) { $ui[$m.Groups[1].Value] = $el }
    }
    $Gui.Window = $win
    $Gui.Ui = $ui
    $Gui.Keys = @($Presets.Keys)
    $Gui.ModeKeys = @($ModeLabels.Keys)
    $Gui.Busy = $false
    $Gui.Started = $false

    $icon = New-AppIconImage 256
    $win.Icon = $icon
    $ui.imgIcon.Source = $icon
    $win.Title = $AppName
    $ui.txtAppName.Text = $AppName
    $ui.txtVersion.Text = "v$AppVersion"
    $ui.runInstagram.Text = "@$AppInstagram"
    $wa = [System.Windows.SystemParameters]::WorkArea
    if ($win.Height -gt $wa.Height - 16) { $win.Height = $wa.Height - 16 }

    $folders = @{}
    $Gui.Items = @(foreach ($k in $Gui.Keys) {
            $p = $Presets[$k]
            if (-not $folders.ContainsKey($p.Suite)) { $folders[$p.Suite] = Find-SuiteFolder $p.Suite }
            [pscustomobject]@{ Name = $p.Name; Detail = Get-PresetDetail $k (Get-InstallState $k $folders[$p.Suite]) }
        })
    $ui.cbPreset.ItemsSource = $Gui.Items
    $ui.cbMode.ItemsSource = @($ModeLabels.Values)
    $ui.slLod.Minimum = $LodRange.Min
    $ui.slLod.Maximum = $LodRange.Max
    $ui.slLod.TickFrequency = $LodRange.Step
    $ui.slLod.SmallChange = $LodRange.Step
    return $win
}

# Right-hand text in the preset list.
function Get-PresetDetail([string]$PresetKey, [string]$State) {
    if ($State -in 'NoFolder', 'NotInstalled') { return 'not installed' }
    return 'LOD ' + (Format-Lod $Presets[$PresetKey].Lod)
}

# The LOD the user applied last with this preset, otherwise the recommended one.
function Get-PreferredLod([string]$PresetKey) {
    $v = ConvertFrom-LodText ([string](Get-Config)["Lod.$PresetKey"])
    if ($null -ne $v) { return $v }
    return [double]$Presets[$PresetKey].Lod
}

function Get-GuiBrush([string]$Key) { return $Gui.Window.FindResource($Key) }

function Add-GuiLogLine([string]$Message, [string]$Level) {
    $brushKey = @{ info = 'LogTextBrush'; ok = 'OkBrush'; warn = 'WarnBrush'; error = 'ErrorBrush'; dim = 'DimBrush' }[$Level]
    if (-not $brushKey) { $brushKey = 'LogTextBrush' }
    $para = New-Object System.Windows.Documents.Paragraph
    $para.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 1, 0, 1
    $time = New-Object System.Windows.Documents.Run -ArgumentList ('{0:HH:mm:ss}  ' -f (Get-Date))
    $time.Foreground = Get-GuiBrush 'DimBrush'
    $text = New-Object System.Windows.Documents.Run -ArgumentList $Message
    $text.Foreground = Get-GuiBrush $brushKey
    $para.Inlines.Add($time)
    $para.Inlines.Add($text)
    $box = $Gui.Ui.rtbLog
    $box.Document.Blocks.Add($para)
    $box.ScrollToEnd()
    Invoke-DispatcherPump   # repaint now, so long operations show progress live
}

# Processes pending UI work (layout, rendering) - like DoEvents.
function Invoke-DispatcherPump {
    if ($Gui.Window) {
        $Gui.Window.Dispatcher.Invoke([Action] {}, [System.Windows.Threading.DispatcherPriority]::Background)
    }
}

function Set-GuiBusy([bool]$Busy) {
    $Gui.Busy = $Busy
    $ui = $Gui.Ui
    foreach ($b in @($ui.btRestore, $ui.btStatus, $ui.btShortcut, $ui.tabTweak, $ui.tabResults)) { $b.IsEnabled = -not $Busy }
    foreach ($c in @($ui.cardBenchmark, $ui.cardSettings, $ui.pageResults)) { $c.IsEnabled = -not $Busy }   # blocks mouse and keyboard
    Update-ApplyEnabled
    $Gui.Window.Cursor = $(if ($Busy) { [System.Windows.Input.Cursors]::Wait } else { $null })
}

# Runs a button action: one at a time, errors go to the log, the status chip is refreshed.
function Invoke-GuiAction([scriptblock]$Action) {
    if ($Gui.Busy) { return }
    Set-GuiBusy $true
    try { & $Action }
    catch { Write-Log ('ERROR: ' + (Get-ErrorMessage $_)) 'error' }
    finally {
        Set-GuiBusy $false
        Update-StatusChip
    }
}

# Everything Invoke-Apply needs, read from the form (keys match its parameters -> splatting).
function Get-GuiSelection {
    Confirm-LodText
    $ui = $Gui.Ui
    return @{
        PresetKey      = $Gui.Keys[$ui.cbPreset.SelectedIndex]
        Lod            = [double]$ui.slLod.Value
        Mode           = $Gui.ModeKeys[$ui.cbMode.SelectedIndex]
        Folder         = $ui.tbFolder.Text.Trim().Trim('"')
        DisableAutoLod = [bool]$ui.chkAutoLod.IsChecked
    }
}

# The chip shows what is really in the driver, not just whether a backup exists.
function Update-StatusChip {
    $ui = $Gui.Ui
    try { $state = Get-TweakState } catch { $state = 'Unknown' }
    $look = @{
        None     = @('Not applied', 'DimBrush', 'LineBrush', 'The driver profiles have their original values.')
        Active   = @('Tweak active', 'AccentBrush', 'AccentBrush', 'The tweak is in the driver. Click Restore defaults when you are done.')
        Partial  = @('Partly active', 'WarnBrush', 'WarnBrush', 'Some values were changed outside this app. Check status shows the details.')
        Inactive = @('Not in driver', 'WarnBrush', 'WarnBrush', 'A backup exists, but the driver no longer has the tweak. Apply it again, or click Restore defaults to clear the backup.')
        Unknown  = @('Status unknown', 'WarnBrush', 'WarnBrush', 'The backup or the driver could not be read. Check status shows the error.')
    }[$state]
    $ui.txtStatus.Text = $look[0]
    $ui.dotStatus.Fill = Get-GuiBrush $look[1]
    $ui.chipStatus.BorderBrush = Get-GuiBrush $look[2]
    $ui.chipStatus.ToolTip = $look[3]
}

function Get-GuiFolder { return $Gui.Ui.tbFolder.Text.Trim().Trim('"') }

# Looks for the selected benchmark in the folder. Scans the disk, so it runs only when a preset
# or a folder is picked, not on every typed character.
function Update-InstallState {
    $i = $Gui.Ui.cbPreset.SelectedIndex
    if ($i -lt 0) { return }
    $key = $Gui.Keys[$i]
    $folder = Get-GuiFolder
    $Gui.Checked = @{ Key = $key; Folder = $folder; State = (Get-InstallState $key $folder) }
    $detail = Get-PresetDetail $key $Gui.Checked.State
    if ($Gui.Items[$i].Detail -ne $detail) { $Gui.Items[$i].Detail = $detail; $Gui.Ui.cbPreset.Items.Refresh() }
    Update-FolderHint
}

# Apply and Preview make sense only when the benchmark can be there.
function Update-ApplyEnabled {
    $ui = $Gui.Ui
    $folder = Get-GuiFolder
    $ok = [bool]$folder -and (Test-Path -LiteralPath $folder -PathType Container)
    if ($ok -and $Gui.Checked.Folder -eq $folder -and $Gui.Checked.State -eq 'NotInstalled') { $ok = $false }
    foreach ($b in @($ui.btApply, $ui.btPreview)) { $b.IsEnabled = $ok -and -not $Gui.Busy }
}

function Update-FolderHint {
    $ui = $Gui.Ui
    $t = Get-GuiFolder
    if (-not $t) {
        $ui.txtFolderHint.Text = 'Not installed, or not found. If you have it, use Browse... and pick its .exe.'
        $ui.txtFolderHint.Foreground = Get-GuiBrush 'WarnBrush'
    } elseif ($Gui.Checked.Folder -eq $t -and $Gui.Checked.State -eq 'NotInstalled') {
        $ui.txtFolderHint.Text = "$($Presets[$Gui.Checked.Key].Name) is not installed in this folder."
        $ui.txtFolderHint.Foreground = Get-GuiBrush 'WarnBrush'
    } elseif (Test-Path -LiteralPath $t -PathType Container) {
        $ui.txtFolderHint.Text = 'Install folder found.'
        $ui.txtFolderHint.Foreground = Get-GuiBrush 'OkBrush'
    } else {
        $ui.txtFolderHint.Text = 'This folder does not exist.'
        $ui.txtFolderHint.Foreground = Get-GuiBrush 'WarnBrush'
    }
    Update-ApplyEnabled
}

function Update-LodInfo {
    $ui = $Gui.Ui
    $v = [double]$ui.slLod.Value
    if (-not $ui.tbLod.IsKeyboardFocused) { $ui.tbLod.Text = Format-Lod $v }
    $ui.txtRaw.Text = '0x{0:X8}' -f (ConvertTo-LodRaw $v)
    if ($v -gt $LodRange.NvapiMax) {
        $ui.txtLodHint.Text = 'Above +16 is outside the official NVAPI range - the driver may clamp it.'
        $ui.txtLodHint.Foreground = Get-GuiBrush 'WarnBrush'
    } else {
        $ui.txtLodHint.Text = 'Step 0.125 (the driver stores LOD x 8). Arrow keys in the box change it by 0.125.'
        $ui.txtLodHint.Foreground = Get-GuiBrush 'SubBrush'
    }
    if ($ui.cbPreset.SelectedIndex -ge 0) {
        $rec = [double]$Presets[$Gui.Keys[$ui.cbPreset.SelectedIndex]].Lod
        $ui.btLodReset.Content = "Reset to $(Format-Lod $rec)"
        $ui.btLodReset.Visibility = $(if ($v -eq $rec) { 'Hidden' } else { 'Visible' })
    }
}

# Takes the typed value (if valid) into the slider and normalizes the text.
function Confirm-LodText {
    $ui = $Gui.Ui
    $v = ConvertFrom-LodText $ui.tbLod.Text
    if ($null -ne $v) { $ui.slLod.Value = $v }
    $ui.tbLod.Text = Format-Lod $ui.slLod.Value
    Update-LodInfo
}

function Step-Lod([double]$Delta) {
    Confirm-LodText
    $ui = $Gui.Ui
    $ui.slLod.Value = [math]::Max($LodRange.Min, [math]::Min($LodRange.Max, $ui.slLod.Value + $Delta))
    $ui.tbLod.Text = Format-Lod $ui.slLod.Value
}

function Select-Preset {
    $ui = $Gui.Ui
    if ($ui.cbPreset.SelectedIndex -lt 0) { return }
    $key = $Gui.Keys[$ui.cbPreset.SelectedIndex]
    $p = $Presets[$key]
    $lod = Get-PreferredLod $key
    $ui.slLod.Value = $lod
    $ui.tbLod.Text = Format-Lod $lod
    Update-LodInfo
    $ui.cbMode.SelectedIndex = [array]::IndexOf($Gui.ModeKeys, $p.Mode)
    $fd = Find-SuiteFolder $p.Suite
    $ui.tbFolder.Text = $(if ($fd) { $fd } else { '' })
    $ui.txtTarget.Text = Get-TargetDescription $key
    Update-InstallState
}

function Select-FolderFromExe {
    $ui = $Gui.Ui
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Pick the benchmark .exe (its install folder is used)'
    $dlg.Filter = 'Programs (*.exe)|*.exe'
    $t = $ui.tbFolder.Text.Trim().Trim('"')
    if ($t -and (Test-Path -LiteralPath $t -PathType Container)) { $dlg.InitialDirectory = $t }
    if ($dlg.ShowDialog($Gui.Window)) {
        $ui.tbFolder.Text = Resolve-InstallRoot (Split-Path -Parent $dlg.FileName)
        Update-InstallState
    }
}

# ---------------------------------------------------------------- results page
function Get-GuiPreset { return $Gui.Keys[[math]::Max(0, $Gui.Ui.cbPreset.SelectedIndex)] }

function Show-Page([bool]$Results) {
    $ui = $Gui.Ui
    foreach ($e in @($ui.cardBenchmark, $ui.cardSettings, $ui.pageActions)) { $e.Visibility = $(if ($Results) { 'Collapsed' } else { 'Visible' }) }
    $ui.pageResults.Visibility = $(if ($Results) { 'Visible' } else { 'Collapsed' })
    if ($Results) { Invoke-GuiAction { Update-Results } }
}

# Reads the results again and fills the page.
function Update-Results {
    $ui = $Gui.Ui
    $key = Get-GuiPreset
    $p = $Presets[$key]
    $ui.txtResultsTitle.Text = "RESULTS - $($p.Name.ToUpperInvariant())"
    $res = $null
    if ($p.Results) {
        Sync-TweakHistory $key
        $res = Get-BenchRuns $key
        $Gui.Runs = @($res.Runs)
    } else { $Gui.Runs = @() }
    $tests = @($Gui.Runs | ForEach-Object { $_.Test } | Select-Object -Unique)   # newest first
    if ($tests -notcontains $Gui.Test) { $Gui.Test = $(if ($tests.Count) { $tests[0] } else { '' }) }
    $Gui.Tests = $tests
    $Gui.FillingTests = $true
    $ui.cbTest.ItemsSource = @($tests | ForEach-Object { Get-TestLabel $_ })
    $ui.cbTest.SelectedIndex = [array]::IndexOf($tests, $Gui.Test)
    $Gui.FillingTests = $false
    $ui.cbTest.Visibility = $(if ($tests.Count) { 'Visible' } else { 'Hidden' })
    $ui.btExport.IsEnabled = $tests.Count -gt 0
    Show-Results $res
}

function Show-Results($Res) {
    $ui = $Gui.Ui
    $key = Get-GuiPreset
    $p = $Presets[$key]
    $last = $null
    if ($p.Results) { foreach ($e in (Get-TweakHistory)) { if ($e.Preset -eq $key) { $last = $e } } }
    $driver = $(if ($last) { $last.Driver } else { '' })
    $runs = @($Gui.Runs | Where-Object { $_.Test -eq $Gui.Test })
    $groups = @(Get-RunGroups $runs $Gui.Test $driver)

    $brush = @{ faster = 'OkBrush'; slower = 'ErrorBrush' }
    $ui.icGroups.ItemsSource = @(foreach ($g in $groups) {
            [pscustomobject]@{
                Label = $g.Label; Runs = $g.Runs; Median = Format-Number $g.Median; Spread = (Format-Number $g.Spread '0.0') + ' %'
                Gt1 = Format-Number $g.Gt1 '0.00'; Gt2 = Format-Number $g.Gt2 '0.00'; Delta = Format-Delta $g.Delta; Verdict = $g.Verdict
                Brush = Get-GuiBrush $(if ($brush[$g.Verdict]) { $brush[$g.Verdict] } else { 'SubBrush' })
            }
        })
    $ui.gridGroupHead.Visibility = $(if ($groups.Count) { 'Visible' } else { 'Collapsed' })
    $ui.icRuns.ItemsSource = @(foreach ($r in ($runs | Select-Object -First 20)) {
            [pscustomobject]@{
                Time = $r.Finish.LocalDateTime.ToString('yyyy-MM-dd HH:mm', $Invariant)
                Label = $(if ($r.Known) { Get-SettingLabel $r } else { 'not recorded' }); Graphics = Format-Number $r.Graphics
                Gt1 = Format-Number $r.Gt1 '0.00'; Gt2 = Format-Number $r.Gt2 '0.00'
                Brush = Get-GuiBrush $(if ($r.Known) { 'TextBrush' } else { 'DimBrush' })
            }
        })
    $ui.cardRuns.Visibility = $(if ($runs.Count) { 'Visible' } else { 'Collapsed' })

    $note = New-Object System.Collections.Generic.List[string]
    if (-not $p.Results) { $note.Add('Results can be read only for tests of the current 3DMark (Fire Strike, Sky Diver, Cloud Gate). Pick one on the Tweak page.') }
    elseif (-not $runs.Count) { $note.Add("No finished $($p.Name) runs yet. New runs appear here by themselves (read from $(Get-ResultsDir)).") }
    else {
        $unknown = @($runs | Where-Object { -not $_.Known }).Count
        $other = @($runs | Where-Object { $_.Known -and $_.Driver -ne $driver }).Count
        $note.Add("Compared: runs with driver $driver.")
        if ($other) { $note.Add("$other with another driver left out.") }
        if ($unknown) { $note.Add("$unknown left out, because the setting was not recorded (before v3.4, or changed outside this app).") }
    }
    if ($Res -and $Res.Unreadable) { $note.Add("$($Res.Unreadable) result file(s) could not be read.") }
    $ui.txtResultsNote.Text = $note -join ' '
    Show-LodStep $groups $last
}

# LOD finder card: which setting to run next, based on the runs that already exist.
function Show-LodStep($Groups, $Current) {
    $ui = $Gui.Ui
    $key = Get-GuiPreset
    $Gui.Step = $null
    $ui.btStep.Visibility = 'Collapsed'
    if (-not $Presets[$key].Results) { $ui.txtStep.Text = 'Not available for this benchmark.'; $ui.txtStepHint.Text = ''; return }

    $mode = $Gui.ModeKeys[$ui.cbMode.SelectedIndex]
    $tr = $(if ($mode -ne 'Keep') { $ModeValues[$mode] } else { $null })
    $auto = $(if ($ui.chkAutoLod.IsChecked) { [uint32]0 } else { $null })
    $step = Get-LodStep $Groups $tr $auto
    if ($step.Finished) {
        if ($step.Best) {
            $ui.txtStep.Text = "Finished. Best: LOD $(Format-Lod $step.Best.Lod) with $(Format-Delta $step.Best.Delta) graphics score."
            $ui.txtStepHint.Text = 'You can set it with the button and submit your run.'
            $isSet = $Current -and $Current.Tweak -and $Current.Lod -eq $step.Best.Lod -and $Current.TrSSAA -eq $step.Best.TrSSAA -and $Current.AutoLod -eq $step.Best.AutoLod
            if (-not $isSet) { $Gui.Step = @{ Lod = $step.Best.Lod }; $ui.btStep.Content = "Set LOD $(Format-Lod $step.Best.Lod)"; $ui.btStep.Visibility = 'Visible' }
        } else {
            $ui.txtStep.Text = 'Finished. No LOD was clearly faster than running without the tweak.'
            $ui.txtStepHint.Text = 'Check that the textures look blurry with the tweak. If not, try 2x SGSSAA on the Tweak page.'
        }
        return
    }
    $what = $(if ($null -eq $step.Lod) { 'without the tweak' } else { "with LOD $(Format-Lod $step.Lod)" })
    $isSet = $Current -and $(if ($null -eq $step.Lod) { -not $Current.Tweak } else {
            $Current.Tweak -and $Current.Lod -eq $step.Lod -and ($null -eq $tr -or $Current.TrSSAA -eq $tr) -and ($null -eq $auto -or $Current.AutoLod -eq $auto)
        })
    $ui.txtStep.Text = "Step $($step.Step) of $($step.Steps): run it $what ($($step.Done) of $RunsPerStep runs done)."
    if ($isSet) {
        $ui.txtStepHint.Text = "The driver is set. Start $($Presets[$key].Name) now; the result appears here when it ends. Always use the same test and the same clocks."
    } else {
        $Gui.Step = @{ Lod = $step.Lod }
        $ui.txtStepHint.Text = 'Set it with the button, then start the benchmark.'
        $ui.btStep.Content = $(if ($null -eq $step.Lod) { 'Remove the tweak' } else { "Set LOD $(Format-Lod $step.Lod)" })
        $ui.btStep.Visibility = 'Visible'
    }
}

function Invoke-LodStep {
    if (-not $Gui.Step) { return }
    if ($null -eq $Gui.Step.Lod) { Invoke-Restore }
    else {
        $sel = Get-GuiSelection
        $sel.Lod = [double]$Gui.Step.Lod
        Invoke-Apply @sel
    }
    Update-Results
}

# Logs runs that finished since the last look. Checks only the folder time, so it costs nothing while benching.
function Find-NewResults {
    if ($Gui.Busy -or -not $Gui.Window) { return }
    $key = Get-GuiPreset
    if (-not $Presets[$key].Results) { return }
    $dir = New-Object System.IO.DirectoryInfo -ArgumentList (Get-ResultsDir)
    if (-not $dir.Exists -or $dir.LastWriteTimeUtc -eq $Gui.DirTime) { return }
    Invoke-GuiAction {
        $stamp = $dir.LastWriteTimeUtc
        Sync-TweakHistory $key
        $res = Get-BenchRuns $key
        if (-not $Gui.Known.ContainsKey($key)) { $Gui.Known[$key] = @{}; foreach ($r in $res.Runs) { if ($r.Finish -lt $Gui.Opened) { $Gui.Known[$key][$r.File] = $true } } }
        foreach ($r in @($res.Runs | Sort-Object Finish)) {
            if ($Gui.Known[$key].ContainsKey($r.File)) { continue }
            $Gui.Known[$key][$r.File] = $true
            $Gui.Test = $r.Test
            Write-Log "New result: $(Format-Run $r)" 'ok'
        }
        $Gui.DirTime = $(if ($res.Unreadable) { $null } else { $stamp })   # unreadable = maybe still being written, look again
        if ($Gui.Ui.pageResults.Visibility -eq 'Visible') { Update-Results }
    }
}

function Export-GuiResults {
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Export all runs'
    $dlg.Filter = 'CSV (*.csv)|*.csv'
    $dlg.FileName = "$($Presets[(Get-GuiPreset)].Name) runs.csv"
    if ($dlg.ShowDialog($Gui.Window)) { Export-Runs $Gui.Runs $dlg.FileName; Write-Log "Saved $($Gui.Runs.Count) runs to $($dlg.FileName)" 'ok' }
}

# GPU name + driver version in the header (runs once, after the window is visible).
function Initialize-SystemInfo {
    if ($Gui.Started) { return }
    $Gui.Started = $true
    $ui = $Gui.Ui
    $gpu = Get-NvidiaGpuName
    $drv = $null
    try { Open-Drs; $drv = Get-DrsDriverVersion } catch { } finally { try { Close-Drs } catch { } }
    if ($drv -and $drv -ne '?') {
        $ui.txtSystem.Text = '{0}   |   Driver {1}' -f $(if ($gpu) { $gpu } else { 'NVIDIA GPU' }), $drv
    } else {
        $ui.txtSystem.Text = 'NVIDIA driver not found - the tweak cannot be applied.'
        $ui.txtSystem.Foreground = Get-GuiBrush 'ErrorBrush'
    }
}

function Set-ClipboardText([string]$Text) { [System.Windows.Clipboard]::SetText($Text) }

# Opens a web link. Stripped-down Windows (e.g. tiny11 core) has no browser:
# then the link goes to the clipboard instead of crashing the click handler.
function Open-Link([string]$Url) {
    try {
        Start-Process $Url
    } catch {
        try { Set-ClipboardText $Url; $copied = ' It was copied to the clipboard.' } catch { $copied = '' }
        Write-Log "No web browser is available to open $Url.$copied" 'warn'
    }
}

# Opens the log in Notepad, or with whatever opens .log files, or shows it in Explorer.
function Open-LogFile {
    if (-not (Test-Path -LiteralPath $Paths.Log)) { Write-Log 'No log file yet.'; return }
    $arg = ConvertTo-ProcessArgument $Paths.Log
    $attempts = @(
        { Start-Process notepad.exe -ArgumentList $arg },
        { Start-Process -FilePath $Paths.Log },
        { Start-Process explorer.exe -ArgumentList "/select,$arg" }
    )
    foreach ($a in $attempts) {
        try { & $a; return } catch { }
    }
    Write-Log "Cannot open the log. It is here: $($Paths.Log)" 'warn'
}

function Register-GuiEvents {
    $ui = $Gui.Ui
    $win = $Gui.Window
    $ui.cbPreset.add_SelectionChanged({ Select-Preset })
    $ui.tbFolder.add_TextChanged({ Update-FolderHint })
    $ui.slLod.add_ValueChanged({ Update-LodInfo })
    $ui.tbLod.add_LostKeyboardFocus({ Confirm-LodText })
    $ui.tbLod.add_PreviewKeyDown({
            param($s, $e)
            switch ($e.Key) {
                'Return' { Confirm-LodText; $e.Handled = $true }
                'Up' { Step-Lod $LodRange.Step; $e.Handled = $true }
                'Down' { Step-Lod (-$LodRange.Step); $e.Handled = $true }
            }
        })
    $ui.btBrowse.add_Click({ Select-FolderFromExe })
    $ui.btApply.add_Click({
            Invoke-GuiAction {
                $sel = Get-GuiSelection
                Set-ConfigValue 'LastPreset' $sel.PresetKey
                Invoke-Apply @sel
                Set-ConfigValue "Lod.$($sel.PresetKey)" $sel.Lod   # offered again next time
            }
        })
    $ui.btLodReset.add_Click({
            $ui = $Gui.Ui
            $ui.slLod.Value = [double]$Presets[$Gui.Keys[$ui.cbPreset.SelectedIndex]].Lod
            $ui.tbLod.Text = Format-Lod $ui.slLod.Value
            Update-LodInfo
        })
    $ui.tabTweak.add_Checked({ Show-Page $false })
    $ui.tabResults.add_Checked({ Show-Page $true })
    $ui.cbTest.add_SelectionChanged({
            if ($Gui.FillingTests -or $Gui.Ui.cbTest.SelectedIndex -lt 0) { return }
            $Gui.Test = $Gui.Tests[$Gui.Ui.cbTest.SelectedIndex]
            Show-Results $null
        })
    $ui.btRefresh.add_Click({ Invoke-GuiAction { Update-Results } })
    $ui.btExport.add_Click({ Invoke-GuiAction { Export-GuiResults } })
    $ui.btStep.add_Click({ Invoke-GuiAction { Invoke-LodStep } })
    # closing in the middle of a driver write is not allowed (the window pumps events while it works)
    $win.add_Closing({ param($s, $e) if ($Gui.Busy) { $e.Cancel = $true } })
    $ui.btPreview.add_Click({ Invoke-GuiAction { $sel = Get-GuiSelection; Invoke-Apply @sel -Preview } })
    $ui.btRestore.add_Click({ Invoke-GuiAction { Invoke-Restore } })
    $ui.btStatus.add_Click({ Invoke-GuiAction { Invoke-Status } })
    $ui.btShortcut.add_Click({ Invoke-GuiAction { New-Shortcuts } })
    $ui.btOpenLog.add_Click({ Open-LogFile })
    $ui.btClearLog.add_Click({ $Gui.Ui.rtbLog.Document.Blocks.Clear() })
    $ui.btInstagram.add_Click({ Open-Link "https://www.instagram.com/$AppInstagram/" })
    $win.add_SourceInitialized({
            try {
                $h = (New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $Gui.Window).Handle
                [LodTweak.Win32]::UseDarkTitleBar($h, 0x001B1817)   # COLORREF of the window background #17181B
            } catch { }
        })
    $win.add_ContentRendered({ Initialize-SystemInfo })
}

# Renders the window content to a PNG (used by the tests; no admin rights needed).
function Save-WindowImage([string]$Path) {
    $win = $Gui.Window
    $content = $win.Content
    $m = $content.Margin
    $w = [int][math]::Ceiling($content.ActualWidth + $m.Left + $m.Right)
    $h = [int][math]::Ceiling($content.ActualHeight + $m.Top + $m.Bottom)
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle($win.Background, $null, (New-Object System.Windows.Rect -ArgumentList 0, 0, $w, $h))
    $inner = New-Object System.Windows.Rect -ArgumentList $m.Left, $m.Top, $content.ActualWidth, $content.ActualHeight
    $dc.DrawRectangle((New-Object System.Windows.Media.VisualBrush -ArgumentList $content), $null, $inner)
    $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap -ArgumentList $w, $h, 96.0, 96.0, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    [IO.File]::WriteAllBytes($Path, (ConvertTo-PngBytes $bmp))
}

<#
  Shows the main window. With -ScreenshotPath the window is opened off-screen,
  rendered to a PNG and closed (for automated checks). -BeforeScreenshot runs
  after the window is up, e.g. to select a preset or write sample log lines.
#>
function Show-Gui([string]$ScreenshotPath, [scriptblock]$BeforeScreenshot) {
    Initialize-Wpf
    $startupError = $null
    try {
        Initialize-Nvapi
        if (-not $ScreenshotPath) { [LodTweak.Win32]::HideOwnConsole() }
    } catch { $startupError = Get-ErrorMessage $_ }

    $Gui.Known = @{}; $Gui.DirTime = $null; $Gui.Test = ''; $Gui.Tests = @(); $Gui.Runs = @(); $Gui.Opened = [DateTimeOffset]::Now
    $win = New-MainWindow
    Register-GuiEvents
    $Log.Sink = { param($Message, $Level) Add-GuiLogLine $Message $Level }
    try {
        $last = [string](Get-Config)['LastPreset']
        $Gui.Ui.cbPreset.SelectedIndex = [math]::Max(0, [array]::IndexOf($Gui.Keys, $last))
        Update-StatusChip
        Write-Log "$AppName $AppVersion started." 'dim'
        Write-Log 'Pick a benchmark, adjust the LOD if needed and click Apply tweak.' 'dim'
        Write-Log 'Preview shows what would change. When you are done benching, click Restore defaults.' 'dim'
        if ($startupError) { Write-Log "ERROR: NVAPI wrapper could not be loaded: $startupError" 'error' }
        switch ($Gui.Ui.txtStatus.Text) {
            'Not applied' { }
            'Tweak active' { Write-Log 'The tweak is currently applied.' 'warn' }
            default { Write-Log "$($_): $($Gui.Ui.chipStatus.ToolTip)" 'warn' }
        }

        if ($ScreenshotPath) {
            $win.WindowStartupLocation = 'Manual'
            $win.Left = -10000; $win.Top = 0; $win.ShowActivated = $false; $win.ShowInTaskbar = $false
            $win.Show()
            for ($i = 0; $i -lt 20; $i++) { $win.Dispatcher.Invoke([Action] {}, [System.Windows.Threading.DispatcherPriority]::ApplicationIdle) }
            if ($BeforeScreenshot) { & $BeforeScreenshot }
            $win.UpdateLayout()
            Invoke-DispatcherPump
            Save-WindowImage $ScreenshotPath
            $win.Close()
        } else {
            Sync-TweakHistory
            $Gui.Timer = New-Object System.Windows.Threading.DispatcherTimer
            $Gui.Timer.Interval = [TimeSpan]::FromSeconds(10)
            $Gui.Timer.add_Tick({ try { Find-NewResults } catch { } })
            $Gui.Timer.Start()
            [void]$win.ShowDialog()
        }
    } finally {
        if ($Gui.Timer) { $Gui.Timer.Stop(); $Gui.Timer = $null }
        $Log.Sink = $null
        $Gui.Window = $null
    }
}
