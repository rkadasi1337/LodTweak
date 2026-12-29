# Slovak LOD Tweak

by IG [@hwslovak_killer](https://www.instagram.com/hwslovak_killer/)

NVIDIA LOD bias + Transparency Supersampling for benchmark runs (3DMark Fire Strike, 3DMark 11, ...),
without clicking through NVIDIA Profile Inspector.

## What it does

It sets the same things you would set by hand in NVIDIA Profile Inspector:

| Setting | Value |
|---|---|
| Antialiasing - Transparency Supersampling | `AA_MODE_REPLAY_MODE_ALL` (0x08) or 2x SGSSAA (0x18) |
| Texture filtering - LOD Bias (DX) | the chosen value (the driver stores it as LOD x 8) |
| Texture filtering - Driver Controlled LOD Bias | Off (optional) |

Only the benchmark's profile is changed, never the GLOBAL profile:

* 3DMark presets (Fire Strike, Sky Diver, Cloud Gate) change only that test's NVIDIA profile.
  Time Spy and Port Royal stay untouched.
* Other presets change only the `.exe` files of that benchmark (matched by name): their existing
  NVIDIA profile, or a new `LOD Tweak - <preset>` profile. Other programs in the folder are ignored.
* Profiles of Time Spy, Port Royal and the newer 3DMark tests are never changed, whatever folder you pick.

Before the first change the original values are backed up to `%LOCALAPPDATA%\LodTweak\backup.json`.
**Restore defaults** puts them back exactly and deletes the custom profiles.

## Starting it

1. Keep the whole folder together (`LodTweak.bat`, `LodTweak.ps1` and the `src` folder).
2. Double-click `LodTweak.bat`. Windows asks for administrator rights, because the driver
   only allows profile changes with them.
3. Optional: click **Create shortcuts** in the app (or run `LodTweak.bat -CreateShortcut`).
   You get a **Slovak LOD Tweak** shortcut on the Desktop and in the Start menu. It opens without a
   console window and asks for admin rights by itself.

## Using it

1. Pick a benchmark. The recommended LOD, TrSSAA mode and install folder are filled in.
   The app searches Program Files and all Steam libraries.
2. Adjust the LOD (slider, or type it into the box: arrow keys step by 0.125) or the folder
   (**Browse...**, then pick any `.exe` of the benchmark). Benchmarks marked "not installed" cannot
   be applied until you pick their folder. The LOD you applied last is remembered for each preset;
   **Reset to ...** goes back to the recommended value.
3. Optional: click **Preview**. It lists which driver profiles would change, with their
   current and new values, without changing anything.
4. Click **Apply tweak**, then start or restart the benchmark.
5. When you are done benching, click **Restore defaults**.

The status chip in the top-right corner shows what is really in the driver:

| Chip | Meaning |
|---|---|
| Not applied | original values, nothing to restore |
| Tweak active | all values of the tweak are in the driver |
| Partly active | some values were changed outside this app |
| Not in driver | a backup exists, but the driver no longer has the tweak (e.g. after a driver reinstall) |
| Status unknown | the backup or the driver could not be read |

## Does it help? The Results page

The **Results** page reads the runs 3DMark saves in `Documents\3DMark` (Fire Strike, Sky Diver, Cloud Gate)
and compares the graphics score with and without the tweak.

* Each run gets the setting that was in the driver while it ran. Runs from before v3.4, or during which the
  setting may have changed, are marked "not recorded" and left out.
* Per setting you see the median, the spread, GT1 / GT2 and the difference to the runs without the tweak. It says
  "faster" or "slower" only with 3 runs of each and when the scores do not overlap. Only runs with the current driver
  are compared; Extreme, Ultra and custom runs are kept separate.
* **LOD finder** leads you through no tweak, +1, +2, +3, +5, +8 and +15, 3 runs each. The button sets the next value,
  you start the benchmark. At the end it shows the best LOD. "Remove the tweak" restores everything the app changed.
* **Export CSV** saves all runs for Excel.

Keep the app open or come back later, new runs are found either way. The result files are only read and never sent anywhere.

## Command line

`-Preview`, `-Status`, `-Results` and `-ListPresets` never change the driver, so they need no admin rights.
Errors end with exit code 1.

```
LodTweak.bat -ListPresets
LodTweak.bat -Preset FireStrike
LodTweak.bat -Preset FireStrike -Preview
LodTweak.bat -Preset FireStrike -Lod 3.5 -Mode SGSSAA2x
LodTweak.bat -Preset 3DMark11 -Folder "D:\Bench\3DMark 11"
LodTweak.bat -Status
LodTweak.bat -Results FireStrike
LodTweak.bat -Results FireStrike -Csv runs.csv
LodTweak.bat -Restore
LodTweak.bat -CreateShortcut
```

## Presets

| Preset | LOD | Transparency SS |
|---|---|---|
| FireStrike | +3 | REPLAY_MODE_ALL |
| SkyDiver | +15 | REPLAY_MODE_ALL |
| CloudGate | +15 | REPLAY_MODE_ALL |
| 3DMark11 | +15 | REPLAY_MODE_ALL |
| Vantage | +5 | REPLAY_MODE_ALL |
| 3DMark03 | +27 | unchanged (DX9) |
| HeavenXtreme | +15 | REPLAY_MODE_ALL |
| HeavenBasic | +15 | unchanged |
| Aquamark | +27 | unchanged (DX9) |

## Notes

* On 3dmark.com such a result shows as "not valid". HWBOT allows the LOD tweak in Fire Strike
  (default run only, no custom run) and in 3DMark 11. It is not allowed in Time Spy or Port Royal.
* Check that the tweak took effect: textures should look clearly blurry. If they don't, try SGSSAA2x.
* Values above +16 are outside the official NVAPI range. Old-school benchers used them, but a new
  driver may clamp them.
* Data: `%LOCALAPPDATA%\LodTweak\` (`backup.json`, `config.json`, `history.json`, `lodtweak.log`, cached `NvDrs-*.dll`).
  The `LODTWEAK_DATA` environment variable points it somewhere else, `LODTWEAK_RESULTS` does the same for the 3DMark results folder.

## Project layout

| File | Purpose |
|---|---|
| `LodTweak.bat` | Launcher: unblocks the files, starts the GUI without a console (or the CLI with arguments) |
| `LodTweak.ps1` | Entry point: parameters, validation, admin elevation |
| `src\LodTweak.Core.ps1` | Presets, finding benchmarks, backup, Apply / Restore / Status (no UI) |
| `src\LodTweak.Results.ps1` | Tweak history, reading 3DMark results, comparison, LOD finder (no UI) |
| `src\LodTweak.Gui.ps1` | WPF window logic, app icon, shortcuts |
| `src\MainWindow.xaml` | Window layout, styles and colors |
| `src\NvDrs.cs` | Minimal NVAPI DRS wrapper (compiled once and cached) |
| `tests\Run-Tests.ps1` | Test suite |
| `release\Build-Release.ps1` | Builds and smoke-tests the portable ZIP |
| `release\README.txt` | User README shipped in the ZIP |

## Release

```
powershell -NoProfile -ExecutionPolicy Bypass -STA -File release\Build-Release.ps1
```

It checks the sources, runs the tests and writes `dist\SlovakLODTweak-v<version>.zip`.
The ZIP contains `Slovak LOD Tweak.bat` (start here), `README.txt` (for users,
template in `release\README.txt`) and the program in `app\`. Then it extracts the ZIP to a
temp folder with an awkward path, marks the files as downloaded and smoke-tests the launcher there.

## Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -STA -File tests\Run-Tests.ps1
```

They need no admin rights and never write the real driver profiles. Apply and Restore run
against an in-memory fake driver that models the NVAPI session (changes count only after Save).
The real driver is only read, and the GUI is opened off-screen and rendered to a PNG
(`-ScreenshotDir <folder>` keeps it). `-SkipDriver`, `-SkipGui` and `-Filter '*Restore*'` are available.

## License

MIT, see [LICENSE](LICENSE).
