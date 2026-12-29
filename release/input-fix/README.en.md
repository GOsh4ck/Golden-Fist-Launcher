# TTT2UE Input Fix Pack 0.11.0

An **unofficial** add-on for the Windows x64 edition of [Petexy/Golden-Fist-Launcher](https://github.com/Petexy/Golden-Fist-Launcher) 0.11.0.

## Changes

- Practice Select shortcuts work on simultaneous or repeated presses without triggering attacks.
- The D-pad and analog sticks work independently.
- The launcher has a Gamepad tab for per-controller profiles, button and stick-direction remapping, right-click to clear a binding, and Reset Defaults. To clear a binding without a mouse, press F or the west face button on the selected row.
- Setup backs up the replaced components and can restore them. Saves, settings, and existing imported characters stay in place.

## Requirements

- Windows 10 22H2 or Windows 11, x64, with the CPU and Vulkan support required by the original port.
- The original 0.11.0 Windows installation at d755b1f8 and its local build cache, including the original cached runtime, Python, Clang, CMake, Ninja, the recompiler, graphics dependencies, and shaderc.
- An installed European Wii U copy of Tekken Tag Tournament 2 with update v16. Setup validates the user's RPX and generates the game code locally.
- A free drive letter for the build and at least 2 GiB of free working space. The initial local build took roughly 5–6 minutes on the test PC and can take longer on other systems. Subsequent runs with an intact cache are faster.

## Install, repair, and remove

1. Close the game and launcher. Run the setup EXE and verify the detected game folder, or browse to it.
2. Select **Build and install input fixes**. Setup verifies compatibility and builds locally using the existing tools and stock launcher source cache. The public EXE contains only the input-fix source overlay and notices. The Polish interface and game translations are reused from the stock launcher files on your PC.
3. To verify or repair the installation, run the same installer again. Repair uses matching local build files for missing components or components restored to their original versions.
4. To remove the fixes, run the installer, select the same game folder, and choose **Restore the original files**.

Each installation has its own backup directory under %LOCALAPPDATA%\TTT2Ultimate\input-fix-0.11.0. The exact path is in setup.log on the line beginning with “Installed locally. Rollback manifest:”. The rollback.json file records the paths and SHA-256 hashes. The files 0.original, 1.original, and 3.original contain the original game executable, launcher, and version marker. The file 2.original exists only if SDL3.dll was already present beside the launcher. A successful rollback archives the manifest and leaves the original backup files in that folder.

## Testing and known limitations

- The Windows build and installer lifecycle were tested on an isolated stock 0.11.0 copy. First installation, repeat installation, repair of a missing DLL, rollback, and installation after rollback passed. The original backup hashes and user-data fixtures were preserved.
- Manual Windows testing passed for the input fixes, gamepad configuration, and installer lifecycle. Version 0.10.0 and an altered build marker were rejected. Existing upstream automated test failures were outside this release's scope.
- The installer targets Windows x64 and the supported 0.11.0 build. It also recognizes the verified previously deployed combined build at 9ad2acb1. Rolling back that build requires its original TTT2 0.11.0 Rollback folder beside the game directory.
- If the build cache is missing after package installation, restore the original files before reinstalling. The installer refuses to overwrite an unrelated replacement executable.

## Build the installer

Use Inno Setup 6.4.3 and run the following from the intended checkout.

    powershell -NoProfile -File release/input-fix/Build.ps1 -ISCC "C:\path\to\ISCC.exe"

The default output directory is build-input-pack. The project keeps the original MIT license, THIRD_PARTY_NOTICES.md, and the notices for bundled dependencies.
