param(
  [string]$WorkRoot = "$env:TEMP\native-updater-qa-$PID"
)
$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$coreTests = Join-Path $repoRoot "tests/ZhijinhuaNativeCompare.Core.Tests/ZhijinhuaNativeCompare.Core.Tests.csproj"
$appProj = Join-Path $repoRoot "src/ZhijinhuaNativeCompare.App/ZhijinhuaNativeCompare.App.csproj"
$sharedIdentity = Join-Path $repoRoot "..\shared\app-identity.json"

Write-Host "== Updater unit tests =="
Push-Location $repoRoot
dotnet test $coreTests --filter "FullyQualifiedName~UpdaterTests"
if ($LASTEXITCODE -ne 0) { Pop-Location; exit $LASTEXITCODE }

Write-Host "== Publish app (Windows CI) =="
$dist = Join-Path $WorkRoot "dist/app"
dotnet publish $appProj -c Release -r win-x64 --self-contained true -o $dist
if ($LASTEXITCODE -ne 0) { Pop-Location; exit $LASTEXITCODE }
Pop-Location

$appExe = Get-ChildItem $dist -Filter "*.exe" | Where-Object { $_.Name -notmatch "Cli|test" } | Select-Object -First 1
if (-not $appExe) { throw "App exe not found under $dist" }

$owned = Join-Path $WorkRoot "owned"
New-Item -ItemType Directory -Force -Path $owned | Out-Null
"qa" | Set-Content (Join-Path $owned "OWNED.marker")
@{ owner = "harness-$PID"; root = $owned } | ConvertTo-Json | Set-Content (Join-Path $owned "ownership-manifest.json")
@{ allowedOrigin = "http://127.0.0.1:49201" } | ConvertTo-Json | Set-Content (Join-Path $owned "qa-download.marker")

$dataRoot = Join-Path $owned "data"
$target = Join-Path $owned "install/target"
$incoming = Join-Path $owned "incoming-011"
$backup = Join-Path $owned "backup-010"
$quarantine = Join-Path $owned "quarantine"
$helperDir = Join-Path $owned "helper-outside"
foreach ($d in @($dataRoot, $target, $incoming, $quarantine, $helperDir)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

function Install-FixtureApp([string]$dir, [string]$version) {
  Copy-Item $appExe.FullName (Join-Path $dir $appExe.Name) -Force
  $id = Get-Content $sharedIdentity -Raw | ConvertFrom-Json
  $id.version = $version
  $id.bundleId = "$($id.bundleId).qa.fixture"
  $id | ConvertTo-Json | Set-Content (Join-Path $dir "app-identity.json")
  if ($version -eq "0.1.0") { "cookie=preserved" | Set-Content (Join-Path $dir "fixture-data.txt") }
}
Install-FixtureApp $target "0.1.0"
Install-FixtureApp $incoming "0.1.1"

$fingerprintFile = Join-Path $owned "expected-fingerprint.txt"
$env:UPDATER_FP_DIR = $target
$env:UPDATER_FP_OUT = $fingerprintFile
dotnet test $coreTests --filter "FullyQualifiedName~UpdaterTests.ExportFingerprint_for_harness"
if (-not (Test-Path $fingerprintFile)) { throw "expected-fingerprint.txt not written" }
$expectedFp = (Get-Content $fingerprintFile -Raw).Trim()

$planPath = Join-Path $owned "update-plan.json"
$nonce = [guid]::NewGuid().ToString("N")
$started = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$identity = Get-Content $sharedIdentity -Raw | ConvertFrom-Json

$plan = [ordered]@{
  target = $target
  incoming = $incoming
  backup = $backup
  quarantineRoot = $quarantine
  helperPath = (Join-Path $helperDir $appExe.Name)
  readyMarker = (Join-Path $dataRoot "update-ready.json")
  lockPath = (Join-Path $owned "install.lock")
  candidateDataRoot = $dataRoot
  oldVersion = "0.1.0"
  version = "0.1.1"
  expectedFingerprint = $expectedFp
  pid = 0
  shutdownStartedAt = $started
  shutdown = (Join-Path $dataRoot "shutdown-receipt.json")
  nonce = $nonce
  result = (Join-Path $owned "helper-result.json")
  relaunchArgs = @("--data-root", $dataRoot)
  appId = $identity.appId
  qaFixture = $true
}
$plan | ConvertTo-Json -Depth 6 | Set-Content $planPath

Copy-Item $appExe.FullName (Join-Path $helperDir $appExe.Name) -Force
Get-ChildItem $appExe.DirectoryName -Filter "*.dll" | Copy-Item -Destination $helperDir -Force -ErrorAction SilentlyContinue
Get-ChildItem $appExe.DirectoryName -Filter "*.json" | Copy-Item -Destination $helperDir -Force -ErrorAction SilentlyContinue

$old = Start-Process -FilePath $appExe.FullName -ArgumentList @("--qa-old-app-shutdown", $planPath) -PassThru -Wait
if ($old.ExitCode -ne 0) { throw "qa old app shutdown failed $($old.ExitCode)" }

$helper = Start-Process -FilePath (Join-Path $helperDir $appExe.Name) -ArgumentList @("--update-helper", $planPath) -PassThru -Wait
if ($helper.ExitCode -ne 0) { throw "helper failed $($helper.ExitCode)" }
if (-not (Test-Path (Join-Path $target "fixture-data.txt"))) { throw "fixture data not preserved" }
Write-Host "Outside-helper E2E harness OK"
exit 0