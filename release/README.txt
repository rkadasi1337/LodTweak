Slovak LOD Tweak {VERSION}
by IG @hwslovak_killer  -  https://www.instagram.com/hwslovak_killer/
==========================================================================

One-click LOD bias tweak for NVIDIA cards, for benchmark runs (3DMark Fire Strike,
3DMark 11, ...). It sets the same things you would click in NVIDIA Profile Inspector,
only in the benchmark's own driver profile, and puts everything back with one click.


QUICK START
-----------
1. Extract the whole ZIP (right-click > Extract All...). Don't run it from inside the ZIP.
2. Double-click "Slovak LOD Tweak.bat" and allow the admin prompt
   (the NVIDIA driver only lets admins change profiles).
   If Windows says "Windows protected your PC", click More info > Run anyway.
3. Pick the benchmark. LOD, mode and install folder are filled in for you
   (Program Files and all Steam libraries are searched; otherwise use Browse...).
   "not installed" in the list means the benchmark was not found.
4. Optional: click Preview to see what would change.
5. Click Apply tweak, then start (or restart) the benchmark.
6. When you are done benching, click Restore defaults.

Tip: "Create shortcuts" (bottom right) adds a Desktop + Start menu shortcut
that opens the app without a console window.


DOES IT HELP? (Results page)
----------------------------
The app reads the runs 3DMark saves in Documents\3DMark and compares them with and
without the tweak (Fire Strike, Sky Diver, Cloud Gate).
1. Open Results. The LOD finder says what to run next (3 runs per setting).
2. Set it with the green button, run the benchmark, come back. The run shows up by itself.
3. At the end you see which LOD was the fastest, or that none was.
Runs made before v3.4 are listed, but not compared. The files are only read, never sent.


WHAT IT CHANGES
---------------
  Antialiasing - Transparency Supersampling   -> REPLAY_MODE_ALL (or 2x SGSSAA)
  Texture filtering - LOD Bias (DX)           -> the chosen value
  Texture filtering - Driver Controlled LOD   -> Off

* Only the benchmark's profile is changed, never the global profile.
  For Fire Strike only the "3DMark Fire Strike" profile is touched;
  Time Spy and Port Royal stay as they are, whatever folder you pick.
* The original values are backed up first. Restore defaults puts them back exactly.
* Check that it works: textures should look clearly blurry in the benchmark.
  If they don't, try "2x Sparse Grid Supersampling".


RULES - READ BEFORE SUBMITTING
------------------------------
* HWBOT allows the LOD tweak in Fire Strike (default run only, no custom run)
  and in 3DMark 11. It is NOT allowed in Time Spy or Port Royal.
* On 3dmark.com such a result shows as "not valid".
* Always Restore defaults before gaming.


REQUIREMENTS
------------
* Windows 10 or 11, NVIDIA graphics card with a current driver.
* Nothing to install (it uses the Windows PowerShell that comes with Windows).


COMMAND LINE (optional)
-----------------------
  "Slovak LOD Tweak.bat" -ListPresets
  "Slovak LOD Tweak.bat" -Preset FireStrike
  "Slovak LOD Tweak.bat" -Preset FireStrike -Preview
  "Slovak LOD Tweak.bat" -Preset FireStrike -Lod 3.5 -Mode SGSSAA2x
  "Slovak LOD Tweak.bat" -Preset 3DMark11 -Folder "D:\Bench\3DMark 11"
  "Slovak LOD Tweak.bat" -Status
  "Slovak LOD Tweak.bat" -Results FireStrike
  "Slovak LOD Tweak.bat" -Restore


FILES
-----
  Slovak LOD Tweak.bat   start here
  app\                   the program (PowerShell + a small C# NVAPI wrapper, readable source)
  Settings, backup and log: %LOCALAPPDATA%\LodTweak\
  To remove it: Restore defaults, then delete this folder, the shortcuts and %LOCALAPPDATA%\LodTweak.


Use at your own risk. Not affiliated with NVIDIA, UL or HWBOT.
