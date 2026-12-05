param([Parameter(Mandatory=$true)][string]$PublishedApp, [Parameter(Mandatory=$true)][string]$Output)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$identityPath = Join-Path $root '../shared/app-identity.json'
$sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
$binary = '智进化AI聚合工作台-原生对照版.exe'
if (!(Test-Path (Join-Path $PublishedApp $binary))) { throw 'Missing exact published candidate' }
function Own([string]$path, [bool]$directory) {
  $sec = Get-Acl -LiteralPath $path
  $sec.SetOwner($sid)
  Set-Acl -Path $path -AclObject $sec
}
function Write-Owned([string]$path, [string]$body) {
  [System.IO.File]::WriteAllText($path,$body)
  Own $path $false
}
function Run([string]$exe, [string[]]$words) {
  $info = [Diagnostics.ProcessStartInfo]::new($exe)
  $info.UseShellExecute = $false
  $info.RedirectStandardError = $true
  $info.RedirectStandardOutput = $true
  $info.StandardErrorEncoding = [System.Text.Encoding]::UTF8
  foreach ($w in $words) { $info.ArgumentList.Add($w) }
  $p = [Diagnostics.Process]::Start($info)
  $stderr = $p.StandardError.ReadToEndAsync()
  $stdout = $p.StandardOutput.ReadToEndAsync()
  try {
    if (!$p.WaitForExit(120000)) { throw 'Owned updater process timed out' }
    if ($stderr.Result) { Write-Host $stderr.Result }
    if ($stdout.Result) { Write-Host $stdout.Result }
    return $p.ExitCode
  } finally { $p.Dispose() }
}
$results = @()
foreach ($rollback in @($false,$true)) {
  $work = Join-Path $env:RUNNER_TEMP ('native-updater-qa-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory $work | Out-Null
  Own $work $true
  $nonce = [guid]::NewGuid().ToString('N')
  $meta = Get-Content $identityPath -Raw | ConvertFrom-Json
  Write-Owned (Join-Path $work 'OWNED.marker') $nonce
  Write-Owned (Join-Path $work 'self-test.marker') 'isolated-native-update'
  Write-Owned (Join-Path $work $meta.candidateRootMarker) (@{ appId=$meta.appId; owner=[Environment]::UserName } | ConvertTo-Json -Compress)
  Write-Owned (Join-Path $work 'ownership-manifest.json') (@{ root=$work; synthetic=$true; purpose='detached-update' } | ConvertTo-Json -Compress)
  Write-Owned (Join-Path $work 'persistence.txt') $nonce
  if ($rollback) { Write-Owned (Join-Path $work 'refuse-ready.marker') 'simulate readiness failure' }
  $target = Join-Path $work 'target'
  $incoming = Join-Path $work 'incoming'
  $helper = Join-Path $work 'helper'
  $quarantine = Join-Path $work 'quarantine'
  $backup = Join-Path $quarantine 'backup'
  foreach ($dest in @($target,$incoming,$helper)) {
    Copy-Item -LiteralPath $PublishedApp -Destination $dest -Recurse
  }
  $meta.bundleId += '.qa.fixture'
  $meta.version = '0.1.0'
  Write-Owned (Join-Path $target 'app-identity.json') ($meta | ConvertTo-Json -Compress)
  $meta.version = '0.1.1'
  Write-Owned (Join-Path $incoming 'app-identity.json') ($meta | ConvertTo-Json -Compress)
  $plan = [ordered]@{
    target=$target; incoming=$incoming; backup=$backup; quarantineRoot=$quarantine
    helperPath=(Join-Path $helper $binary); readyMarker=(Join-Path $work 'update-ready.json'); lockPath=(Join-Path $work 'update.lock')
    candidateDataRoot=$work; oldVersion='0.1.0'; version='0.1.1'; appId=$meta.appId
    pid=0; shutdownStartedAt=0; shutdown=(Join-Path $work 'update-shutdown-receipt.json'); nonce=$nonce
    result=(Join-Path $work 'helper-result.json'); qaFixture=$true
  }
  $planPath = Join-Path $work 'plan.json'
  Write-Owned $planPath ($plan | ConvertTo-Json -Compress)
  $downloadCode = Run (Join-Path $target $binary) @('--qa-stage-update', $planPath)
  if ($downloadCode -ne 0) { throw "Signed QA download failed $downloadCode" }
  $download = Get-Content (Join-Path $work 'download-proof.json') -Raw | ConvertFrom-Json
  if ($download.wrongBytesRejected -ne $true) { throw 'QA did not reject a wrong package digest' }
  $plan.incoming = $download.staged
  Write-Owned $planPath ($plan | ConvertTo-Json -Compress)
  $fixtureInfo = [Diagnostics.ProcessStartInfo]::new((Join-Path $PublishedApp $binary))
  $fixtureInfo.UseShellExecute = $false
  foreach ($word in @('--fixture-only', '--data-root', $work)) { $fixtureInfo.ArgumentList.Add($word) }
  $fixture = [Diagnostics.Process]::Start($fixtureInfo)
  try {
    $until = [DateTime]::UtcNow.AddSeconds(15)
    $origin = Join-Path $work 'fixture-base-url.marker'
    while (!(Test-Path $origin) -and !$fixture.HasExited -and [DateTime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 100 }
    if (!(Test-Path $origin)) {
      $state = if ($fixture.HasExited) { "exit $($fixture.ExitCode)" } else { 'startup timeout' }
      throw "No isolated update fixture origin ($state)"
    }
    $old = Run (Join-Path $target $binary) @('--qa-old-app-shutdown', $planPath)
    if ($old -ne 0) { throw "Old QA executable failed $old" }
    $until = [DateTime]::UtcNow.AddSeconds(45)
    while (!(Test-Path $plan.result) -and [DateTime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 100 }
  } finally {
    Write-Owned (Join-Path $work 'fixture-stop.signal') 'stop'
    if (!$fixture.WaitForExit(15000)) { throw 'Owned update fixture did not exit normally' }
    $fixture.Dispose()
  }
  $confirmed = Get-Content $planPath -Raw | ConvertFrom-Json
  $shutdown = Get-Content $plan.shutdown -Raw | ConvertFrom-Json
  if ($shutdown.nonce -ne $nonce -or $shutdown.pid -le 0 -or $shutdown.pid -ne $confirmed.pid -or $confirmed.incoming -ne $download.staged) {
    throw 'The confirmed old-window exit did not bind the downloaded package and shutdown receipt'
  }
  $actual = (Get-Content (Join-Path $target 'app-identity.json') -Raw | ConvertFrom-Json).version
  $result = Get-Content $plan.result -Raw | ConvertFrom-Json
  $dataKept = (Get-Content (Join-Path $work 'persistence.txt') -Raw) -eq $nonce
  if (!(Test-Path (Join-Path $work 'native-window-ready.marker'))) {
    $startupError = Join-Path $work 'startup-error.json'
    $detail = if (Test-Path $startupError) { Get-Content $startupError -Raw } else { $result | ConvertTo-Json -Compress }
    throw "Updated WinForms window did not report readiness: $detail"
  }
  $unreadyStopped = $null
  if ($rollback) {
    if ($result.phase -ne 'rolled_back' -or $actual -ne '0.1.0' -or !$dataKept -or (Get-Content (Join-Path $work 'rollback-launch.txt') -Raw) -ne '0.1.0') { throw 'Rollback or old version restart failed' }
    if ($result.rollback -notlike 'ready nonce*') { throw 'Rollback did not reject the mismatched readiness proof' }
    $unreadyPid = [int](Get-Content (Join-Path $work 'unready-child.pid') -Raw)
    $unreadyStopped = $null -eq (Get-Process -Id $unreadyPid -ErrorAction SilentlyContinue)
    if (!$unreadyStopped) { throw 'Unready child still running after rollback' }
  } else {
    if ($result.phase -ne 'installed' -or $actual -ne '0.1.1' -or !$dataKept -or !(Test-Path $backup)) { throw 'Detached install or persistence verification failed' }
    if ((Get-Content $plan.readyMarker -Raw | ConvertFrom-Json).nonce -ne $nonce) { throw 'New process did not publish matching ready' }
  }
  $results += @{ path=$work; phase=$result.phase; actualVersion=$actual; persisted=$dataKept; download=$download; windowReady=$true; webSessionKept=$true; menuConfirmed=$true; shutdownReceiptBound=$true; unreadyChildStopped=$unreadyStopped }
}
@{ cases=$results; scope='Isolated signed packages. The visible old window enters the update menu, cancels then confirms through its modal dialog, saves with normal quit, and launches the separate helper.' } | ConvertTo-Json -Depth 8 | Set-Content $Output
