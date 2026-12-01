<#
.SYNOPSIS
  Builds the NSIS installer for the development identity ("Drifting Next"),
  or with -ReleaseIdentity for the release client's ("Drifting").

.DESCRIPTION
  script/bundle-windows.ps1 [-BuildProfile release|dist|debug] [-Target <triple>]
                            [-Output <dir>] [-SkipBuild] [-ReleaseIdentity]
                            [-InstallNsis]

  `dist` is the shipped build: release with line tables, whose drifting.pdb
  (beside the executable, printed as `pdb=`) the release workflow uploads
  to Sentry. The installer never carries it.

  The installer is unsigned (decision D10). By default it carries the
  development identity from script/windows/drifting.nsi, so it installs
  beside a Tauri Drifting without touching its folder, registry keys or
  `drifting:` links.

  -ReleaseIdentity is the release workflow's build (needs -BuildProfile dist
  and a version without `-dev`): the app's `release-identity` feature, built
  without its default features as the macOS release is (on Windows
  `runtime-shaders` changes nothing), and the 0.1 Tauri installer's product
  name, bundle id and `drifting:` scheme, so it installs over a Tauri
  Drifting (the hand-over; docs/rust-rewrite/foundations/f7-platform.md).
  Never run such an installer on a machine whose Drifting is not throwaway.
  `cargo xtask check-binary --release-identity <exe>` checks the executable.

  Needs NSIS 3 (`makensis` on PATH or in Program Files). Windows only.
  CI can pass -InstallNsis to provision a missing compiler with Chocolatey.
#>
param(
  [ValidateSet('release', 'dist', 'debug')]
  [string]$BuildProfile = 'release',
  [string]$Target = '',
  [string]$Output = '',
  [switch]$NextAlpha,
  [switch]$SkipBuild,
  [switch]$ReleaseIdentity,
  [switch]$InstallNsis
)
$ErrorActionPreference = 'Stop'

function Find-Makensis {
  $command = Get-Command makensis.exe -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($command) { return $command.Source }
  foreach ($root in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
    if (-not $root) { continue }
    $candidate = Join-Path $root 'NSIS\makensis.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
  }
}

function Install-Makensis {
  $PSNativeCommandUseErrorActionPreference = $false
  $options = @('install', 'nsis', '--no-progress', '--yes', '--execution-timeout=180', '--ignore-package-exit-codes')
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    # Keep the installer log visible without sending it into the caller's
    # installer= output.
    & choco @options | Out-Host
    $installExit = $LASTEXITCODE
    if ($installExit -eq 0) {
      $compiler = Find-Makensis
      if ($compiler) { return $compiler }
      Write-Warning "NSIS attempt $attempt reported success without installing makensis.exe"
      if ($options -notcontains '--force') { $options += '--force' }
    } else {
      Write-Warning "NSIS attempt $attempt failed with Chocolatey exit code $installExit"
    }
    if ($attempt -lt 3) { Start-Sleep -Seconds (5 * $attempt) }
  }
  throw 'makensis.exe was unavailable after three NSIS installation attempts'
}

# The release identity (dr-platform's `RELEASE`, the 0.1 Tauri installer's;
# identity.rs checks these lines). The development one is drifting.nsi's
# defaults.
$releaseProductName = 'Drifting'
$releaseBundleId = 'cc.drifting.client'
$releaseUrlScheme = 'drifting'
if ($NextAlpha -and $ReleaseIdentity) {
  throw 'Choose one installer identity: -NextAlpha or -ReleaseIdentity'
}
if ($ReleaseIdentity -and $BuildProfile -ne 'dist') {
  throw '-ReleaseIdentity builds the shipped build only: add -BuildProfile dist'
}

$next = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $Output) { $Output = Join-Path $next 'target\bundle' }
$Output = [System.IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null

$manifest = Get-Content (Join-Path $next 'app\drifting\Cargo.toml')
$version = ($manifest | Select-String -Pattern '^version = "(.*)"$' | Select-Object -First 1).Matches[0].Groups[1].Value
if (-not $version) { throw 'no version in app/drifting/Cargo.toml' }
# VIProductVersion takes four numbers: 0.2.0-dev -> 0.2.0.0
$numeric = "$($version.Split('-')[0]).0"
if ($ReleaseIdentity -and $version -like '*-dev*') {
  throw "-ReleaseIdentity: app/drifting/Cargo.toml says $version; a release has a release version"
}

$makensis = Find-Makensis
if (-not $makensis -and $InstallNsis) { $makensis = Install-Makensis }
if (-not $makensis) { throw 'makensis (NSIS 3) is not installed' }

if (-not $SkipBuild) {
  $cargo = @('build', '--locked', '-p', 'drifting')
  if ($BuildProfile -eq 'release') { $cargo += '--release' }
  if ($BuildProfile -eq 'dist') { $cargo += @('--profile', 'dist') }
  if ($Target) { $cargo += @('--target', $Target) }
  if ($NextAlpha) { $cargo += @('--features', 'next-alpha') }
  if ($ReleaseIdentity) { $cargo += @('--no-default-features', '--features', 'release-identity') }
  Push-Location $next
  try { & cargo @cargo; if ($LASTEXITCODE -ne 0) { throw 'cargo build failed' } } finally { Pop-Location }
}
$targetDir = if ($Target) { Join-Path $next "target\$Target\$BuildProfile" } else { Join-Path $next "target\$BuildProfile" }
$exe = Join-Path $targetDir 'drifting.exe'
if (-not (Test-Path $exe)) { throw "no executable at $exe" }

$arch = switch -Wildcard ($Target) {
  'aarch64*' { 'arm64' }
  'x86_64*'  { 'x64' }
  ''         { if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' } }
  default    { throw "unsupported Windows target '$Target' (expected x86_64-pc-windows-msvc or aarch64-pc-windows-msvc)" }
}
$fontsDir = if ($env:DRIFTING_FONTS_DIR) { $env:DRIFTING_FONTS_DIR } else { Join-Path $next '.cache\fonts' }
$faces = @(
  'DriftingSans-Regular.ttf',
  'DriftingSans-Medium.ttf',
  'DriftingSans-SemiBold.ttf',
  'DriftingSerif-Regular.ttf',
  'DriftingSerif-Bold.ttf',
  'SarasaMonoSC-Regular.ttf',
  'OFL-1.1.txt'
)
$hasAllFonts = ($faces | Where-Object { -not (Test-Path (Join-Path $fontsDir $_)) }).Count -eq 0
$productName = if ($ReleaseIdentity) { $releaseProductName } elseif ($NextAlpha) { 'Drifting Next Alpha' } else { 'Drifting Next' }
$installer = Join-Path $Output "$($productName.Replace(' ', '_'))_${version}_windows_${arch}-setup.exe"
$nsisArgs = @(
  '/V2',
  '/INPUTCHARSET', 'UTF8',
  "/DVERSION=$version",
  "/DVERSION_NUMERIC=$numeric",
  "/DEXE_SOURCE=$exe",
  "/DOUTFILE=$installer"
)
if ($ReleaseIdentity) {
  $nsisArgs += @(
    "/DPRODUCT_NAME=$releaseProductName",
    "/DBUNDLE_ID=$releaseBundleId",
    "/DURL_SCHEME=$releaseUrlScheme"
  )
}
if ($hasAllFonts) {
  $nsisArgs += "/DFONTS_DIR=$fontsDir"
}
if ($NextAlpha) {
  $whisperDir = Join-Path $next '.cache\whisper\runtime'
  if (-not (Test-Path (Join-Path $whisperDir 'whisper-cli.exe'))) { throw 'Build the CPU dictation runtime with script/build-whisper.py first' }
  $nsisArgs += "/DWHISPER_DIR=$whisperDir"
  $nsisArgs += @('/DPRODUCT_NAME=Drifting Next Alpha', '/DBUNDLE_ID=cc.drifting.next.alpha', '/DURL_SCHEME=drifting-next-alpha')
}
$nsisArgs += (Join-Path $PSScriptRoot 'windows\drifting.nsi')
& $makensis @nsisArgs
if ($LASTEXITCODE -ne 0) { throw 'makensis failed' }
$size = [math]::Round((Get-Item $installer).Length / 1MB, 1)
Write-Output "bundle-windows: $installer ($size MiB)"
Write-Output "installer=$installer"
$pdb = Join-Path $targetDir 'drifting.pdb'
if ($BuildProfile -eq 'dist' -and (Test-Path $pdb)) { Write-Output "pdb=$pdb" }
