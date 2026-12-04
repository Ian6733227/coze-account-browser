param([string]$DataRoot = "$env:TEMP\native-compare-harness-$PID")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$runId = "win-harness-$PID"
$dist = & "$root/scripts/build.ps1" -DistId $runId
$exe = Join-Path $dist "app/智进化AI聚合工作台-原生对照版.exe"
$cli = Join-Path $dist "cli/zhijinhua-native-compare.exe"
$env:NATIVE_COMPARE_APP_EXE = $exe
New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null
"owned-by=harness-$PID" | Set-Content (Join-Path $DataRoot "self-test.marker")
@{ runId = $runId; paths = @($DataRoot); synthetic = $true } | ConvertTo-Json | Set-Content (Join-Path $DataRoot "ownership-manifest.json")
$manifest = Join-Path $DataRoot "self-test-results.json"
$stopSignal = Join-Path $DataRoot "fixture-stop.signal"
if (Test-Path $stopSignal) { Remove-Item $stopSignal -Force }
$fixture = Start-Process -FilePath $exe -ArgumentList @("--fixture-only", "--data-root", $DataRoot) -PassThru
$deadline = (Get-Date).AddSeconds(30)
$baseUrl = $null
while ((Get-Date) -lt $deadline) {
  $marker = Join-Path $DataRoot "fixture-base-url.marker"
  if (Test-Path $marker) {
    $baseUrl = (Get-Content $marker -Raw | ConvertFrom-Json).baseUrl
    if ($baseUrl) { break }
  }
  Start-Sleep -Milliseconds 200
}
if (-not $baseUrl) {
  if (-not $fixture.HasExited) { $fixture.CloseMainWindow() | Out-Null }
  throw "fixture server failed to publish base URL"
}
function Invoke-SelfTest([int]$Phase, [string]$OutManifest) {
  $argList = @(
    "--self-test-root", $DataRoot,
    "--synthetic",
    "--self-test",
    "--self-test-phase", "$Phase",
    "--fixture-base-url", $baseUrl,
    "--qa-manifest", $OutManifest
  )
  $p = Start-Process -FilePath $exe -ArgumentList $argList -PassThru -Wait
  if (-not (Test-Path $OutManifest)) { throw "Missing manifest $OutManifest" }
  $doc = Get-Content $OutManifest -Raw | ConvertFrom-Json
  if ($null -eq $doc.results) { throw "manifest missing results" }
  foreach ($c in $doc.results) {
    if (-not $c.ok) { throw "Case failed: $($c.caseName) $($c.detail)" }
  }
  return [int]$p.ExitCode
}
$code0 = Invoke-SelfTest -Phase 0 -OutManifest (Join-Path $DataRoot "self-test-phase0.json")
$code1 = Invoke-SelfTest -Phase 1 -OutManifest (Join-Path $DataRoot "self-test-phase1.json")
$code2 = Invoke-SelfTest -Phase 2 -OutManifest $manifest
if ($code0 -ne 0 -or $code1 -ne 0 -or $code2 -ne 0) { throw "Self-test exit codes phase0=$code0 phase1=$code1 phase2=$code2" }
& $cli --data-root $DataRoot status | Out-Null
"stop" | Set-Content $stopSignal
$fixture.WaitForExit(15000) | Out-Null
if (-not $fixture.HasExited) { throw "fixture host did not exit gracefully" }
Write-Host "Windows harness done."
exit 0