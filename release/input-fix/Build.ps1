param([Parameter(Mandatory=$true)][string]$ISCC,[string]$Output)
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if (!$Output) { $Output=Join-Path $root 'build-input-pack' }
New-Item -ItemType Directory -Force $Output | Out-Null
$Output=(Resolve-Path -LiteralPath $Output).Path
$stage=Join-Path $Output 'payload'
New-Item -ItemType Directory -Force $stage | Out-Null
$revision=git -C $root rev-parse HEAD
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$zip=Join-Path $stage 'source.zip'
$base='d755b1f8fce08d14af27e9e8f2720e8c98495ac0'
$changed=@(git -C $root diff --name-only --diff-filter=AM $base $revision -- . ':(exclude).gitattributes')
if ($LASTEXITCODE) { exit $LASTEXITCODE }
if ($changed | Where-Object { $_ -notmatch '^(cmake|launcher|release/input-fix|runtime|tests)/' -or $_ -match '\.(inc|png|jpg|webp|ttf|svg|rpx|exe|dll|wav|ogg)$' }) {
 throw 'Unexpected file in the input fix source overlay.'
}
$baseFiles=@(git -C $root ls-tree -r --name-only $base | Where-Object {
 $_ -notmatch '^(docs/images|launcher/ui/tests/ref)/' -and $_ -notin $changed
})
if ($LASTEXITCODE) { exit $LASTEXITCODE }
[IO.File]::WriteAllLines((Join-Path $stage 'base-files.txt'),[string[]]$baseFiles)
$overlay=$changed+@('LICENSE','THIRD_PARTY_NOTICES.md','licenses')
git -C $root archive --format=zip --output=$zip $revision -- @overlay
if ($LASTEXITCODE) { exit $LASTEXITCODE }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try {
 $bad=$archive.Entries | Where-Object { $_.FullName -match '^(generated|build[^/]*|local|userdata|docs/images|launcher/ui/tests/ref)/|\.(exe|dll|rpx|rpl|wua|wud|wux|pak|inc|svg|png|jpg|webp|ttf|wav|ogg)$' }
 if ($bad) { throw ('Unexpected payload files: '+ ($bad.FullName -join ', ')) }
} finally { $archive.Dispose() }
[IO.File]::WriteAllText((Join-Path $stage 'revision.txt'),$revision)
foreach ($name in 'Install.ps1','PackLauncher.py') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $stage -Force }
Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination $stage -Force
& $ISCC "/DPayload=$stage" "/DOutput=$Output" (Join-Path $PSScriptRoot 'InputFixPack.iss')
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$exe=Join-Path $Output 'TTT2UE-Input-Fix-Pack-0.11.0.exe'
Get-Item -LiteralPath $exe | Select-Object FullName,Length
Get-FileHash -LiteralPath $exe -Algorithm SHA256
