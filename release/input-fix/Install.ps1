param(
 [Parameter(Mandatory=$true)][string]$Game,
 [Parameter(Mandatory=$true)][string]$Payload,
 [string]$LogPath,
 [switch]$Rollback
)
$ErrorActionPreference='Stop'
if ($LogPath) { Start-Transcript -LiteralPath $LogPath -Force | Out-Null }
function Check-Native { param([string]$Step) if ($LASTEXITCODE) { throw "$Step exited with $LASTEXITCODE" } }
function Hash([string]$File) {
 $stream=[IO.File]::OpenRead($File)
 try { [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($stream)).Replace('-','') }
 finally { $stream.Dispose() }
}
function Put([string]$From,[string]$To) {
 $temp=$To+'.input-fix-part'
 Copy-Item -LiteralPath $From -Destination $temp -Force
 if (Test-Path -LiteralPath $To) {
    $old=$To+'.input-fix-swap-'+[guid]::NewGuid().ToString('N')
    [IO.File]::Replace($temp,$To,$old)
    Remove-Item -LiteralPath $old
 } else { [IO.File]::Move($temp,$To) }
}
$data=Join-Path $env:LOCALAPPDATA 'TTT2Ultimate'
$launcherRoot=Join-Path $data 'launcher'
$gameRoot=(Resolve-Path -LiteralPath $Game).Path.TrimEnd('\')
$target=Join-Path $gameRoot 'TTT2 Ultimate.exe'
$launcher=Join-Path (Split-Path $gameRoot) 'Golden_Fist_Launcher-x86_64.exe'
$insideLauncher=Join-Path $gameRoot 'Golden_Fist_Launcher-x86_64.exe'
if (!(Test-Path -LiteralPath $launcher -PathType Leaf) -and (Test-Path -LiteralPath $insideLauncher -PathType Leaf)) { $launcher=$insideLauncher }
$version=Join-Path $launcherRoot 'build-windows-tools\ttt2-installed-version.txt'
$key=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($gameRoot.ToUpperInvariant()))).Replace('-','').Substring(0,16)
$root=Join-Path $data "input-fix-0.11.0\$key"
$manifest=Join-Path $root 'rollback.json'
$base='0.11.0 d755b1f8fce08d14af27e9e8f2720e8c98495ac0'
$release=(Get-Content -Raw -LiteralPath (Join-Path $Payload 'revision.txt')).Trim()
if ($release -notmatch '^[a-f0-9]{40}$') { throw 'Invalid source revision.' }
$patched="0.11.0 $release"
$paths=@($target,$launcher,(Join-Path (Split-Path $launcher) 'SDL3.dll'),$version)
if (Get-Process 'TTT2 Ultimate','Golden_Fist_Launcher-x86_64' -ErrorAction SilentlyContinue) { throw 'Close Golden Fist Launcher and the game first.' }
if (Test-Path -LiteralPath $manifest) {
 $records=Get-Content -Raw -LiteralPath $manifest | ConvertFrom-Json
 if ($records.Count -ne $paths.Count) { throw 'Invalid rollback manifest.' }
 if ($records[1].Target -ieq $insideLauncher -and !(Test-Path -LiteralPath $launcher -PathType Leaf)) {
    $paths[1]=$insideLauncher
    $paths[2]=Join-Path $gameRoot 'SDL3.dll'
 }
 for ($i=0;$i -lt $paths.Count;$i++) {
    if ($records[$i].Target -ine $paths[$i]) { throw 'Rollback manifest targets do not match this installation.' }
    if ($records[$i].Original -and (Hash (Join-Path $root "$i.original")) -ne $records[$i].Original) {
       throw "Invalid backup for $($paths[$i])."
    }
 }
} else { $records=@() }
function Save-Manifest($Entries) {
 $Entries | ConvertTo-Json | Set-Content -LiteralPath ($manifest+'.part') -Encoding UTF8
 [IO.File]::Move($manifest+'.part',$manifest)
}
function Build-Components([string]$Directory) {
 @((Join-Path $Directory 'build-windows-tools\ttt2-ultimate.exe'),
   (Join-Path $Directory 'Golden_Fist_Launcher_Input_Pack.exe'),
   (Join-Path $Directory 'build-windows-tools\SDL3.dll'),
   (Join-Path $Directory 'installed-version.txt'))
}
function Assert-KnownComponents($Entries,[string]$Operation) {
 foreach ($entry in $Entries) {
    if (Test-Path -LiteralPath $entry.Target) {
       $current=Hash $entry.Target
       if ($current -ne $entry.Original -and $current -ne $entry.Patched) {
          throw "Cannot $Operation because a component does not match the recorded original or patched file: $($entry.Target)."
       }
    }
 }
}
function Find-LegacyBackup {
 $names=@('TTT2 Ultimate.exe','Golden_Fist_Launcher-x86_64.exe',$null,'ttt2-installed-version.txt')
 $originalHashes=@(
    '2C82B39A6A84E7AC0DCC694B38EA5E8C76896C5407604B8DF8DE4206C4FDC25E',
    '53D6F7BCCC4BEBC3554C7AD9F09A91C1940C2FC785D04846E603C64B7BE3F796',
    $null,
    'EE57CBB15CB4261B25FCD301A088F4DB7A93316A244FA989D6B1498B5A413CFA'
 )
 foreach ($folder in Get-ChildItem -LiteralPath (Split-Path $gameRoot) -Directory -Filter 'TTT2 0.11.0 Rollback *') {
    $backups=@(for ($i=0;$i -lt $paths.Count;$i++) {
       if ($names[$i]) { Join-Path $folder.FullName $names[$i] } else { $null }
    })
    $valid=$true
    for ($i=0;$i -lt $paths.Count;$i++) {
       if ($backups[$i] -and (!(Test-Path -LiteralPath $backups[$i] -PathType Leaf) -or (Hash $backups[$i]) -ne $originalHashes[$i])) { $valid=$false; break }
    }
    if ($valid) {
       New-Item -ItemType Directory -Force $root | Out-Null
       for ($i=0;$i -lt $paths.Count;$i++) {
          if ($backups[$i]) {
             $copy=Join-Path $root "$i.original"
             Copy-Item -LiteralPath $backups[$i] -Destination $copy -Force
             if ((Hash $copy) -ne $originalHashes[$i]) { throw 'Legacy backup verification failed.' }
          }
          [pscustomobject]@{Target=$paths[$i];Original=$originalHashes[$i];Patched=$legacyHashes[$i]}
       }
       return
    }
 }
}
$legacy='0.11.0 9ad2acb1ec41a5e2afa39903cad75797ff3af909'
$legacyHashes=@(
 '91A990E05B3DF2E97D35AE1679502512ADD4518FE4F1E949942540DF5A7454D0',
 'EC2F9AC0B7847550090B947B15ADF601B816C282B5FD4AEF3190713FB5E4ECDA',
 '4659D5A1E240E7D58FB92808F84AFEB53395818CEC62385D4796B72977A7D859',
 'A1B440F4CFD469F47802A464033A2C9B8C18BBB6FD8A80914373BF270AF15F45'
)
$installed=$null
if (Test-Path -LiteralPath $version -PathType Leaf) { $installed=(Get-Content -Raw -LiteralPath $version).Trim() }
if (!(Test-Path -LiteralPath (Join-Path $gameRoot '.ttt2-install') -PathType Leaf)) {
 throw 'Choose the folder containing the Golden Fist Launcher game installation.'
}
$rpx=Join-Path $gameRoot 'game\code\Tekken.rpx'
if (!(Test-Path -LiteralPath $rpx -PathType Leaf) -or (Hash $rpx) -ne 'fc0270465d384386f67804e48716e30bfbe85a5a1004e3a6bfe3ac75f9de5019') {
 throw 'Unsupported or missing Wii U game executable.'
}
if (!$records.Count -and $installed -eq $legacy) {
 for ($i=0;$i -lt $paths.Count;$i++) {
    if (!(Test-Path -LiteralPath $paths[$i] -PathType Leaf) -or (Hash $paths[$i]) -ne $legacyHashes[$i]) {
       throw "Incompatible installed build: the $legacy marker is present, but $($paths[$i]) does not match the verified combined build."
    }
 }
 $records=@(Find-LegacyBackup)
 if ($records.Count) {
    Save-Manifest $records
    Write-Output 'Verified combined build detected. Original rollback backups imported.'
 } elseif ($Rollback) {
    throw 'The verified combined build was detected, but its original backup is missing. Restore the TTT2 0.11.0 Rollback folder beside the game and retry.'
 }
}
if ($Rollback) {
 if (!$records.Count) { throw 'No input fix backup exists for this installation.' }
 Assert-KnownComponents $records 'restore'
 Write-Output 'Restoring saved components...'
 for ($i=0;$i -lt $paths.Count;$i++) {
    if ($records[$i].Original) { Put (Join-Path $root "$i.original") $paths[$i] }
    elseif (Test-Path -LiteralPath $paths[$i]) { Remove-Item -LiteralPath $paths[$i] }
 }
 Move-Item -LiteralPath $manifest -Destination (Join-Path $root ('restored-'+[guid]::NewGuid().ToString('N')+'.json'))
 exit 0
}
if ($records.Count) {
 Assert-KnownComponents $records 'repair'
 $needsRepair=@(for ($i=0;$i -lt $paths.Count;$i++) {
    if (!(Test-Path -LiteralPath $paths[$i] -PathType Leaf) -or (Hash $paths[$i]) -ne $records[$i].Patched) { $i }
 })
 if (!$needsRepair.Count) {
    Write-Output 'Already installed. Original backups retained.'
    exit 0
 }
 # Locate the locally built files for the installed revision, even if a newer wizard was used.
 $repairSources=$null
 foreach ($workspace in Get-ChildItem -LiteralPath $root -Directory -Filter 'build-*') {
    $candidate=Build-Components $workspace.FullName
    $matched=$true
    foreach ($i in $needsRepair) {
       if (!(Test-Path -LiteralPath $candidate[$i] -PathType Leaf) -or (Hash $candidate[$i]) -ne $records[$i].Patched) { $matched=$false; break }
    }
    if ($matched) { $repairSources=$candidate; break }
 }
 if (!$repairSources) { throw 'Verified repair files are missing. Use Restore to recover the original components, then run Install again.' }
 foreach ($i in $needsRepair) { Put $repairSources[$i] $paths[$i] }
 Write-Output 'Input fixes repaired. Original backups retained.'
 exit 0
}
if ($installed -eq $legacy) {
 Write-Output 'The verified combined input fixes are already installed. No original backup was found, so rollback is unavailable until it is provided.'
 exit 0
}
if ($installed -ne $base) {
 throw "Incompatible installed build: $installed. This package requires official 0.11.0 ($base) or a verified installation of the input fixes."
}
$originalRuntime=Join-Path $launcherRoot 'build-windows-tools\ttt2-ultimate.exe'
if (!(Test-Path -LiteralPath $launcher -PathType Leaf) -or !(Test-Path -LiteralPath $target -PathType Leaf) -or
    !(Test-Path -LiteralPath $originalRuntime -PathType Leaf) -or (Hash $target) -ne (Hash $originalRuntime)) {
 throw 'The selected game executable does not match the cached original 0.11.0 build, or the launcher is missing.'
}

$tools=Join-Path $launcherRoot 'local\windows-tools'
$clang=Join-Path $tools 'llvm-mingw-20261020-ucrt-x86_64\bin'
$cmake=Join-Path $tools 'python\cmake\data\bin\cmake.exe'
$ninja=Join-Path $tools 'python\bin\ninja.exe'
$python=Join-Path $tools 'python-runtime\python\python.exe'
$recomp=Join-Path $launcherRoot 'build-windows-tools\recomp\cafe-recomp.exe'
$deps=Join-Path $launcherRoot 'build-windows-tools\_deps'
foreach ($required in @($cmake,$ninja,$python,$recomp,(Join-Path $clang 'clang++.exe'),(Join-Path $launcherRoot 'third_party\windows'),(Join-Path $launcherRoot 'build-windows-shaderc\libshaderc\libshaderc_shared.dll.a'))) {
 if (!(Test-Path -LiteralPath $required)) { throw "Required files from the original 0.11.0 setup are missing: $required" }
}
$work=Join-Path $root "build-$release"
New-Item -ItemType Directory -Force $work | Out-Null
$drive=90..68 | ForEach-Object { [string][char]$_+':' } | Where-Object { !(Test-Path "$_\") -and !(Get-PSDrive -Name $_.Substring(0,1) -ErrorAction SilentlyContinue) } | Select-Object -First 1
if (!$drive) { throw 'No drive letter is available for the Windows compiler.' }
& subst.exe $drive $work
Check-Native 'Temporary build drive'
try {
 $short="$drive\"
 $baseFiles=Join-Path $Payload 'base-files.txt'
 $ready=Join-Path $short '.input-fix-sources-ready'
 if (!(Test-Path -LiteralPath $ready)) {
    Write-Output 'Preparing local port sources and applying the input fix overlay...'
    foreach ($relative in Get-Content -LiteralPath $baseFiles) {
       $local=Join-Path $launcherRoot $relative
       if (!(Test-Path -LiteralPath $local -PathType Leaf)) {
          throw "Original launcher source cache is incomplete: $relative. Open the original 0.11.0 launcher to restore its files and retry."
       }
       $destination=Join-Path $short $relative
       $parent=Split-Path $destination
       if (!(Test-Path -LiteralPath $parent -PathType Container)) {
          [IO.Directory]::CreateDirectory($parent) | Out-Null
       }
       Copy-Item -LiteralPath $local -Destination $destination -Force
    }
    & tar.exe -xf (Join-Path $Payload 'source.zip') -C $short
    Check-Native 'Source overlay extraction'
    [IO.File]::WriteAllText($ready,$release)
 }
 foreach ($dir in 'third_party','build-windows-shaderc') {
    $where=Join-Path $short $dir
    if (!(Test-Path $where)) { New-Item -ItemType Junction -Path $where -Target (Join-Path $launcherRoot $dir) | Out-Null }
 }
 $generated=Join-Path $short 'generated\ttt2-windows'
 if (!(Test-Path (Join-Path $generated 'sources.cmake'))) {
    $env:PATH="$clang;"+$env:PATH
    Write-Output 'Generating game code locally from your Tekken.rpx...'
    & $recomp $rpx $generated
    Check-Native 'Game recompilation'
 }
 $build=Join-Path $short 'build-windows-tools'
 Write-Output 'Configuring Windows Release build...'
 $options=@()
 foreach($dep in 'zlib','zstd','volk') { if (Test-Path (Join-Path $deps "$dep-src")) { $options+=("-DFETCHCONTENT_SOURCE_DIR_"+$dep.ToUpperInvariant()+"="+(Join-Path $deps "$dep-src")) } }
 & $cmake -S $short -B $build -G Ninja '-DCMAKE_BUILD_TYPE=Release' '-DTTT2_TOOLS_ONLY=ON' '-DTTT2_WINDOWS_RUNTIME=ON' "-DCMAKE_MAKE_PROGRAM=$ninja" "-DCMAKE_C_COMPILER=$clang\clang.exe" "-DCMAKE_CXX_COMPILER=$clang\clang++.exe" "-DPython3_EXECUTABLE=$python" @options
 Check-Native 'CMake configure'
 Write-Output 'Building the game runtime and native launcher...'
 & $cmake --build $build --target ttt2-ultimate ttt2-launcher -j ([Math]::Min(8,[Environment]::ProcessorCount))
 Check-Native 'Windows Release build'
 $newLauncher=Join-Path $short 'Golden_Fist_Launcher_Input_Pack.exe'
 & $python (Join-Path $Payload 'PackLauncher.py') $short (Join-Path $Payload 'source.zip') $baseFiles (Join-Path $build 'launcher\ttt2-launcher.exe') $newLauncher $release
 Check-Native 'Launcher packaging'
 $newVersion=Join-Path $short 'installed-version.txt'
 [IO.File]::WriteAllText($newVersion,$patched+[Environment]::NewLine)
 $sources=@((Join-Path $build 'ttt2-ultimate.exe'),$newLauncher,(Join-Path $build 'SDL3.dll'),$newVersion)
 for ($i=0;$i -lt $paths.Count;$i++) {
    $original=$null
    if (Test-Path -LiteralPath $paths[$i]) {
       Copy-Item -LiteralPath $paths[$i] -Destination (Join-Path $root "$i.original") -Force
       $original=Hash $paths[$i]
       if ((Hash (Join-Path $root "$i.original")) -ne $original) { throw 'Backup verification failed.' }
    }
    $records += [pscustomobject]@{Target=$paths[$i];Original=$original;Patched=(Hash $sources[$i])}
 }
 Save-Manifest $records
 $done=0
 try {
    for ($i=0;$i -lt $paths.Count;$i++) { Put $sources[$i] $paths[$i]; $done++ }
 } catch {
    for ($i=0;$i -lt $done;$i++) {
       if ($records[$i].Original) { Put (Join-Path $root "$i.original") $paths[$i] }
       elseif (Test-Path -LiteralPath $paths[$i]) { Remove-Item -LiteralPath $paths[$i] }
    }
    throw
 }
 Write-Output "Installed locally. Rollback manifest: $manifest"
} finally { & subst.exe $drive /D }
