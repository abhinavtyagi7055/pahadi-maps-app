param(
  [string]$EmulatorId = 'Pixel_9a',
  [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$backend = Join-Path $root 'backend'
$frontend = Join-Path $root 'frontend'
$apiHealthUrl = 'http://127.0.0.1:8080/health'
$emulatorApiUrl = 'http://10.0.2.2:8080'
$androidSdk = if ($env:ANDROID_SDK_ROOT) {
  $env:ANDROID_SDK_ROOT
} elseif ($env:ANDROID_HOME) {
  $env:ANDROID_HOME
} else {
  Join-Path $env:LOCALAPPDATA 'Android\Sdk'
}
$script:adbPath = Join-Path $androidSdk 'platform-tools\adb.exe'

function Write-Step([string]$Message) {
  Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Test-ApiHealth {
  try {
    $result = Invoke-RestMethod -Uri $apiHealthUrl -TimeoutSec 3
    return $result.status -eq 'ok'
  } catch {
    return $false
  }
}

function Invoke-AdbDevices {
  $previousErrorActionPreference = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $output = & $script:adbPath devices 2>$null
    $exitCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $previousErrorActionPreference
  }

  return [pscustomobject]@{
    Output = @($output)
    ExitCode = $exitCode
  }
}

function Get-AndroidEmulator {
  if (-not (Test-Path -LiteralPath $script:adbPath)) {
    throw "Android Debug Bridge was not found at '$script:adbPath'. Install Android Studio and the Android SDK Platform Tools."
  }
  $result = Invoke-AdbDevices
  if ($result.ExitCode -ne 0) {
    throw 'Android Debug Bridge could not list devices. Check the Android SDK Platform Tools installation.'
  }

  foreach ($line in $result.Output) {
    if ($line -match '^\s*(?<id>emulator-\d+)\s+device\b') {
      return [pscustomobject]@{
        name = 'Android emulator'
        id = $Matches.id
      }
    }
  }

  return $null
}

function Get-OfflineEmulatorIds {
  if (-not (Test-Path -LiteralPath $script:adbPath)) {
    return @()
  }
  $result = Invoke-AdbDevices
  if ($result.ExitCode -ne 0) {
    return @()
  }
  return @(
    foreach ($line in $result.Output) {
      if ($line -match '^\s*(emulator-\d+)\s+offline\b') {
        $Matches[1]
      }
    }
  )
}

function Test-AndroidBootCompleted([string]$DeviceId) {
  $previousErrorActionPreference = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $output = & $script:adbPath -s $DeviceId shell getprop sys.boot_completed 2>$null
    $exitCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $previousErrorActionPreference
  }

  return $exitCode -eq 0 -and (($output | Out-String).Trim() -eq '1')
}

$preferredFlutter = 'C:\Users\Buster\flutter\bin\flutter.bat'
if (Test-Path -LiteralPath $preferredFlutter) {
  $script:flutterPath = $preferredFlutter
} else {
  $flutterCommand = Get-Command flutter.bat -ErrorAction SilentlyContinue
  if (-not $flutterCommand) {
    throw 'Flutter was not found. Install Flutter and add flutter\bin to PATH.'
  }
  $script:flutterPath = $flutterCommand.Source
}

$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) {
  throw 'Node.js was not found. Install Node.js 22 or newer.'
}
$nodeVersion = (& $node.Source --version).Trim().TrimStart('v')
$nodeMajor = [int]($nodeVersion.Split('.')[0])
if ($nodeMajor -lt 22) {
  throw "Node.js 22 or newer is required; found version $nodeMajor."
}

Write-Step 'Checking local PostgreSQL'
$postgres = Get-Service -Name 'postgresql-x64-17' -ErrorAction SilentlyContinue
if (-not $postgres) {
  throw 'PostgreSQL 17 service was not found. Install PostgreSQL 17 and PostGIS first; see README.md.'
}
if ($postgres.Status -ne 'Running') {
  if ($CheckOnly) {
    throw 'PostgreSQL 17 is stopped. Start the postgresql-x64-17 service, then rerun this command.'
  }
  try {
    Start-Service -Name $postgres.Name
  } catch {
    throw 'Could not start PostgreSQL. Start the postgresql-x64-17 service in Windows Services (administrator permission may be required), then rerun.'
  }
}
Write-Host 'PostgreSQL 17 is running.'

if (-not (Test-Path -LiteralPath (Join-Path $backend '.env'))) {
  throw 'backend\.env is missing. Follow the one-time database and environment setup in README.md; do not commit this file.'
}

if (-not (Test-Path -LiteralPath (Join-Path $backend 'node_modules'))) {
  Write-Step 'Installing backend dependencies'
  Push-Location $backend
  try {
    & npm.cmd ci
    if ($LASTEXITCODE -ne 0) {
      throw 'npm ci failed while installing backend dependencies.'
    }
  } finally {
    Pop-Location
  }
}

$neonEnvRunner = Join-Path $root 'node_modules\.bin\neon-env.cmd'
$hasNeonProject = Test-Path -LiteralPath (Join-Path $root '.neon')
if ($hasNeonProject -and -not (Test-Path -LiteralPath (Join-Path $root 'node_modules'))) {
  Write-Step 'Installing Neon environment dependencies'
  Push-Location $root
  try {
    & npm.cmd ci
    if ($LASTEXITCODE -ne 0) {
      throw 'npm ci failed while installing Neon environment dependencies.'
    }
  } finally {
    Pop-Location
  }
}
$useNeonDatabase = $hasNeonProject -and (Test-Path -LiteralPath $neonEnvRunner)
if ($hasNeonProject -and -not $useNeonDatabase) {
  throw 'The Neon environment runner is missing. Run npm ci in the repository root, then retry.'
}

if (-not (Test-Path -LiteralPath (Join-Path $frontend '.dart_tool\package_config.json'))) {
  Write-Step 'Restoring Flutter dependencies'
  Push-Location $frontend
  try {
    & $script:flutterPath pub get
    if ($LASTEXITCODE -ne 0) {
      throw 'flutter pub get failed while restoring Flutter dependencies.'
    }
  } finally {
    Pop-Location
  }
}

Write-Step 'Checking the Pahadi Maps API and database connection'
# Reuse a healthy backend instead of starting another one on port 8080.
if (-not (Test-ApiHealth)) {
  if ($CheckOnly) {
    throw 'The backend is not responding at http://localhost:8080/health. Start it with the manual instructions in README.md.'
  }
  if (-not (Test-Path -LiteralPath (Join-Path $backend 'node_modules'))) {
    throw 'Backend dependencies are missing; npm ci did not complete.'
  }

  Write-Host 'Starting the backend in a separate PowerShell window.'
  $backendWorkingDirectory = $backend
  $backendCommand = 'npm.cmd run dev'
  if ($useNeonDatabase) {
    Write-Host 'Using the linked Neon database for this local session.'
    $backendWorkingDirectory = $root
    $backendCommand = "& '$neonEnvRunner' run -- cmd.exe /c npm.cmd --prefix backend run dev"
  }
  Start-Process `
    -FilePath 'powershell.exe' `
    -WorkingDirectory $backendWorkingDirectory `
    -ArgumentList @('-NoExit', '-Command', $backendCommand) | Out-Null

  $deadline = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $deadline -and -not (Test-ApiHealth)) {
    Start-Sleep -Seconds 2
  }
  if (-not (Test-ApiHealth)) {
    throw 'The backend did not become healthy. Check its PowerShell window, backend\.env, the database schema, and README.md.'
  }
}
Write-Host 'Backend health check passed; the API can reach its database.'

if ($CheckOnly) {
  $connectedEmulator = Get-AndroidEmulator
  if ($connectedEmulator) {
    Write-Host "Android emulator is ready: $($connectedEmulator.name) ($($connectedEmulator.id))."
  } elseif ((Get-OfflineEmulatorIds).Count -gt 0) {
    $offlineIds = (Get-OfflineEmulatorIds) -join ', '
    Write-Host "Android Debug Bridge reports offline emulator(s): $offlineIds. Recover them in Android Studio Device Manager before launching."
  } else {
    Write-Host "Android emulator '$EmulatorId' is not running; the normal run command will start it."
  }
  Write-Host 'Checks passed. Run .\run.ps1 to open Pahadi Maps.'
  exit 0
}

Write-Step 'Finding an Android emulator'
$device = Get-AndroidEmulator
if (-not $device) {
  $offlineIds = Get-OfflineEmulatorIds
  if ($offlineIds.Count -gt 0) {
    & $script:adbPath reconnect offline | Out-Null
    $reconnectDeadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $reconnectDeadline) {
      Start-Sleep -Seconds 3
      $device = Get-AndroidEmulator
      if ($device) { break }
    }
    if (-not $device) {
      throw "Android Debug Bridge reports offline emulator(s): $($offlineIds -join ', '). In Android Studio > Device Manager, use the device menu > Cold Boot Now. When flutter devices lists the emulator as connected, run this command again."
    }
  }
}
if (-not $device) {
  Write-Host "Launching emulator '$EmulatorId'."
  $emulatorPath = Join-Path $androidSdk 'emulator\emulator.exe'
  if (-not (Test-Path -LiteralPath $emulatorPath)) {
    throw "Android Emulator was not found at '$emulatorPath'. Install the Android Emulator component in Android Studio."
  }
  try {
    Start-Process `
      -FilePath $emulatorPath `
      -ArgumentList @('-avd', $EmulatorId, '-no-snapshot-load') | Out-Null
  } catch {
    throw "Could not launch emulator '$EmulatorId'. Run flutter emulators to see available emulator IDs, then use .\run.ps1 -EmulatorId <ID>."
  }

  $deadline = (Get-Date).AddSeconds(180)
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 5
    $device = Get-AndroidEmulator
    if ($device) { break }
  }
  if (-not $device) {
    throw "Emulator '$EmulatorId' did not become ready within 180 seconds. Start it from Android Studio and run .\run.ps1 again."
  }
}
Write-Host "Using $($device.name) ($($device.id))."

Write-Step 'Waiting for Android to finish booting'
# ADB can see the emulator before Android is ready to install apps.
$bootDeadline = (Get-Date).AddSeconds(240)
while ((Get-Date) -lt $bootDeadline -and
    -not (Test-AndroidBootCompleted $device.id)) {
  Start-Sleep -Seconds 3
}
if (-not (Test-AndroidBootCompleted $device.id)) {
  throw "Android emulator '$($device.id)' did not finish booting within 240 seconds. Wait for the home screen to appear, then run the launcher again."
}
Write-Host 'Android has finished booting.'

Write-Step 'Launching Pahadi Maps'
Push-Location $frontend
try {
  & $script:flutterPath run `
    -d $device.id `
    --dart-define="API_BASE_URL=$emulatorApiUrl"
  if ($LASTEXITCODE -ne 0) {
    throw 'flutter run failed. Review its output and run flutter doctor if the problem persists.'
  }
} finally {
  Pop-Location
}
