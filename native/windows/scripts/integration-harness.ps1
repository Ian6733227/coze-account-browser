param([string]$DataRoot = "$env:TEMP\native-compare-harness-$PID")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$runId = "win-harness-$PID"
$dist = & "$root/scripts/build.ps1" -DistId $runId
$exe = Join-Path $dist "app/智进化AI聚合工作台-原生对照版.exe"
$cli = Join-Path $dist "cli/zhijinhua-native-compare.exe"
New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null
"owned-by=harness-$PID" | Set-Content (Join-Path $DataRoot "self-test.marker")
@{ runId = $runId; paths = @($DataRoot); synthetic = $true } | ConvertTo-Json | Set-Content (Join-Path $DataRoot "ownership-manifest.json")
$manifest = Join-Path $DataRoot "self-test-results.json"
$args = @(
  "--self-test-root", $DataRoot,
  "--synthetic",
  "--self-test",
  "--qa-manifest", $manifest
)
$p = Start-Process -FilePath $exe -ArgumentList $args -PassThru -Wait
if ($p.ExitCode -ne 0) {
  Write-Error "Self-test exit code $($p.ExitCode)"
}
if (-not (Test-Path $manifest)) {
  Write-Error "Missing self-test manifest at $manifest"
}
Get-Content $manifest | Write-Host
Write-Host "Windows harness done (exit $($p.ExitCode))."
exit $p.ExitCode