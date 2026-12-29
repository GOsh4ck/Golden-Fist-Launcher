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
if (!(Test-Path -LiteralPath $launcher -PathType Leaf)) { $launcher=Join-Path $gameRoot 'Golden_Fist_Launcher-x86_64.exe' }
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
 for ($i=0;$i -lt $paths.Count;$i++) {
    if ($records[$i].Target -ine $paths[$i]) { throw 'Rollback manifest targets do not match this installation.' }
    if ($records[$i].Original -and (Hash (Join-Path $root "$i.original")) -ne $records[$i].Original) {
       throw "Invalid backup for $($paths[$i])."
    }
 }
} else { $records=@() }
if ($Rollback) {
 if (!$records.Count) { throw 'No input fix backup exists for this installation.' }
 for ($i=0;$i -lt $paths.Count;$i++) {
    if (Test-Path -LiteralPath $paths[$i]) {
       $current=Hash $paths[$i]
       if ($current -ne $records[$i].Original -and $current -ne $records[$i].Patched) {
          throw "Cannot restore because a component has changed since installation: $($paths[$i])."
       }
    }
 }
 Write-Output 'Restoring saved components...'
 for ($i=0;$i -lt $paths.Count;$i++) {
    if ($records[$i].Original) { Put (Join-Path $root "$i.original") $paths[$i] }
    elseif (Test-Path -LiteralPath $paths[$i]) { Remove-Item -LiteralPath $paths[$i] }
 }
 Move-Item -LiteralPath $manifest -Destination (Join-Path $root ('restored-'+[guid]::NewGuid().ToString('N')+'.json'))
 exit 0
}
if (!(Test-Path -LiteralPath $target -PathType Leaf) -or !(Test-Path -LiteralPath $launcher -PathType Leaf) -or
    !(Test-Path -LiteralPath (Join-Path $gameRoot '.ttt2-install') -PathType Leaf) -or !(Test-Path -LiteralPath $version -PathType Leaf)) {
 throw 'Choose the folder containing TTT2 Ultimate.exe and a complete Golden Fist Launcher installation.'
}
$installed=(Get-Content -Raw -LiteralPath $version).Trim()
if ($installed -ne $base -and ($installed -ne $patched -or !$records.Count)) {
 throw "Incompatible installed build: $installed. This package requires official 0.11.0 ($base)."
}
$originalRuntime=Join-Path $launcherRoot 'build-windows-tools\ttt2-ultimate.exe'
if ($installed -eq $base -and (!(Test-Path -LiteralPath $originalRuntime) -or (Hash $target) -ne (Hash $originalRuntime))) {
 throw 'The selected game executable does not match the cached original 0.11.0 build.'
}
$rpx=Join-Path $gameRoot 'game\code\Tekken.rpx'
if ((Hash $rpx) -ne 'fc0270465d384386f67804e48716e30bfbe85a5a1004e3a6bfe3ac75f9de5019') { throw 'Unsupported Wii U game executable.' }
if ($installed -eq $patched -and !$($records | Where-Object { !(Test-Path -LiteralPath $_.Target) -or (Hash $_.Target) -ne $_.Patched })) {
 Write-Output 'Already installed. Original backups retained.'
 exit 0
}
if ($records.Count) { throw 'An earlier installation is incomplete or modified. Restore its backup before retrying.' }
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
 if (!(Test-Path (Join-Path $short 'CMakeLists.txt'))) {
    & tar.exe -xf (Join-Path $Payload 'source.zip') -C $short
    Check-Native 'Source extraction'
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
 & $python (Join-Path $Payload 'PackLauncher.py') $short (Join-Path $Payload 'source.zip') (Join-Path $build 'launcher\ttt2-launcher.exe') $newLauncher $release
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
 $records | ConvertTo-Json | Set-Content -LiteralPath ($manifest+'.part') -Encoding UTF8
 [IO.File]::Move($manifest+'.part',$manifest)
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
