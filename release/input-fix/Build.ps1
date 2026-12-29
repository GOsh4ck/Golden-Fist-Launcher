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
git -C $root archive --format=zip --output=$zip $revision -- . ':(exclude)docs/images/**' ':(exclude)launcher/ui/tests/ref/**'
if ($LASTEXITCODE) { exit $LASTEXITCODE }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try {
 $bad=$archive.Entries | Where-Object { $_.FullName -match '^(generated|build[^/]*|local|userdata|docs/images|launcher/ui/tests/ref)/|\.(exe|dll|rpx|rpl|wua|wud|wux|pak)$' }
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
