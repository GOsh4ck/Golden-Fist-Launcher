# TTT2UE Input Fix Pack 0.11.0

A Windows add-on for the official Golden Fist Launcher 0.11.0, commit d755b1f8. It adds fighter-scoped Practice Select shortcuts, independent D-pad and analog movement, and a Gamepad tab for per-device profiles. Gamepad bindings support capture, right-click or F / west-face-button clearing, and Reset Defaults.

## Requirements

- Windows 10 22H2 or Windows 11 on x64, with the CPU and graphics support required by the original port.
- A complete original 0.11.0 installation made by the launcher and its existing per-user build cache. Keep its original cached runtime, Python, Clang, CMake, Ninja, recompiler, graphics dependencies and shaderc library.
- The installed European Wii U title with update v16. Setup validates its executable and regenerates the Windows game code locally. Allow several GB of temporary working space. Build time varies by CPU.

## Installation and rollback

Close the game and launcher. Run the setup EXE, verify the detected game folder, and choose **Build and install input fixes**. Setup builds only the necessary executables locally. It keeps saves, settings and existing fighter packs. It retains original installation files under %LOCALAPPDATA%\TTT2Ultimate\input-fix-0.11.0. Running the same setup again detects an intact installation and keeps those backups.

To undo the update, run the same installer, choose the same directory and select **Restore the original files**. The setup log is in that same per-user input-fix folder.

## Building the installer

From a checkout of the intended release commit, run PowerShell with Inno Setup 6.4.3 installed.

    powershell -NoProfile -File release/input-fix/Build.ps1 -ISCC "C:\path\to\ISCC.exe"

The default output directory is build-input-pack. The command packages tracked sources from HEAD and prints the binary size and SHA-256. It checks the archive for game images, binaries and generated or local content. The original LICENSE and THIRD_PARTY_NOTICES.md are retained. The source archive includes the original notices for bundled dependencies.

## Existing input fixes

The installer recognizes the previously deployed combined build at 9ad2acb1 by its component hashes. For rollback, keep the original TTT2 0.11.0 Rollback folder beside the game directory. The installer copies only verified originals from that folder. If the folder is missing, it reports the fixes as installed and leaves the files intact.

Running Install again checks the registered files and repairs missing or original components using the matching local build cache. If that cache is unavailable, choose Restore first and then Install. If unrelated binaries have replaced the recorded files, the installer refuses to overwrite them.
