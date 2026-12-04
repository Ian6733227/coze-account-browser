param([string]$DataRoot = (Join-Path $env:TEMP ("native-compare-harness-" + [guid]::NewGuid().ToString('N'))))
$ErrorActionPreference = 'Stop'
if (Test-Path $DataRoot) { throw 'Refusing preexisting test root' }
New-Item -ItemType Directory $DataRoot | Out-Null
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$dist = & "$root/scripts/build.ps1" -DistId ("win-harness-" + [guid]::NewGuid().ToString('N'))
$exe = Join-Path $dist 'app/智进化AI聚合工作台-原生对照版.exe'
$cli = Join-Path $dist 'cli/zhijinhua-native-compare.exe'
$env:NATIVE_COMPARE_APP_EXE = $exe
$sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
$acl = [System.Security.AccessControl.DirectorySecurity]::new()
$acl.SetOwner($sid); $acl.SetAccessRuleProtection($true, $false)
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
Set-Acl -Path $DataRoot -AclObject $acl
function Write-OwnedFile([string]$Path, [string]$Text) {
  [System.IO.File]::WriteAllText($Path, $Text)
  $fileAcl = [System.Security.AccessControl.FileSecurity]::new()
  $fileAcl.SetOwner($sid); $fileAcl.SetAccessRuleProtection($true, $false)
  $fileAcl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'Allow'))
  Set-Acl -Path $Path -AclObject $fileAcl
}
Write-OwnedFile (Join-Path $DataRoot 'self-test.marker') "owned-native-qa"
Write-OwnedFile (Join-Path $DataRoot 'ownership-manifest.json') (@{ root = $DataRoot; synthetic = $true; scope = 'native-comparison-ci'; createdAt = [DateTimeOffset]::UtcNow.ToString('o') } | ConvertTo-Json)
function Start-OwnedApp([string[]]$Arguments) {
  $info = [System.Diagnostics.ProcessStartInfo]::new($exe)
  $info.UseShellExecute = $false
  foreach ($word in $Arguments) { $info.ArgumentList.Add($word) }
  return [System.Diagnostics.Process]::Start($info)
}
$invalidBench = Start-OwnedApp -Arguments @('--bench-mode', '--data-root', $DataRoot)
if (!$invalidBench.WaitForExit(8000) -or $invalidBench.ExitCode -ne 2 -or (Test-Path (Join-Path $DataRoot 'accounts.json'))) {
  throw 'Invalid benchmark launch did not fail closed'
}
Write-Host 'Invalid benchmark launch rejected before opening a window or writing accounts'
$fixture = Start-OwnedApp -Arguments @('--fixture-only','--data-root',$DataRoot)
$stop = Join-Path $DataRoot 'fixture-stop.signal'
try {
  $deadline = [DateTime]::UtcNow.AddSeconds(30); $baseUrl = $null
  while ([DateTime]::UtcNow -lt $deadline) {
    $marker = Join-Path $DataRoot 'fixture-base-url.marker'
    if (Test-Path $marker) { $baseUrl = (Get-Content $marker -Raw | ConvertFrom-Json).baseUrl; if ($baseUrl) { break } }
    if ($fixture.HasExited) { throw "fixture host exited $($fixture.ExitCode)" }
    Start-Sleep -Milliseconds 200
  }
  if (-not $baseUrl) { throw 'No loopback fixture ready' }
  foreach ($phase in @(0,1,2)) {
    $manifest = Join-Path $DataRoot "self-test-phase$phase.json"
    $process = Start-OwnedApp -Arguments @('--self-test-root',$DataRoot,'--synthetic','--self-test','--self-test-phase',"$phase",'--fixture-base-url',$baseUrl,'--qa-manifest',$manifest)
    if (-not $process.WaitForExit(180000)) { throw 'Native synthetic test timeout; not accepted' }
    if ($process.ExitCode -ne 0) { throw "Native phase $phase exited $($process.ExitCode)" }
    if (-not (Test-Path $manifest)) { throw 'Missing native results' }
    $report = Get-Content $manifest -Raw | ConvertFrom-Json
    if (-not $report.results -or @($report.results | Where-Object { $_.ok -ne $true }).Count -gt 0) { throw "Native phase $phase cases failed" }
  }
} finally {
  Write-OwnedFile $stop 'stop'
  if (-not $fixture.WaitForExit(15000)) { Write-Error 'Owned fixture did not exit normally' }
}
& "$root/scripts/updater-harness.ps1" -PublishedApp (Join-Path $dist 'app') -Output (Join-Path $DataRoot 'updater-report.json')
Write-Host "Scoped native Windows synthetic smoke completed; root $DataRoot (retained)"
