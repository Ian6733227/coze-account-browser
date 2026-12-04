import { spawnSync } from 'node:child_process';

export function sampleProcessTree(rootPid) {
  const script = `
$p = ${rootPid}
$all = Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId
$kids = @{}
foreach ($x in $all) { if (-not $kids.ContainsKey($x.ParentProcessId)) { $kids[$x.ParentProcessId] = @() }; $kids[$x.ParentProcessId] += $x.ProcessId }
$set = New-Object System.Collections.Generic.HashSet[int]
$q = New-Object System.Collections.Generic.Queue[int]
$q.Enqueue($p); $set.Add($p) | Out-Null
while ($q.Count -gt 0) {
  $n = $q.Dequeue()
  foreach ($c in ($kids[$n] | ForEach-Object { $_ })) { if ($set.Add($c)) { $q.Enqueue($c) } }
}
$obs = Get-Process -Id @($set) -ErrorAction SilentlyContinue
$sum = ($obs | Measure-Object WorkingSet64 -Sum).Sum
$obs | ForEach-Object { [PSCustomObject]@{ pid=$_.Id; rssKb=[int]($_.WorkingSet64/1024); name=$_.ProcessName; privateBytes=$_.PrivateMemorySize64; cpuMilliseconds=$_.TotalProcessorTime.TotalMilliseconds } } | ConvertTo-Json -Compress
Write-Output "SUM=$sum"
`;
  const r = spawnSync('powershell', ['-NoProfile', '-Command', script], { encoding: 'utf8' });
  if (r.status !== 0) throw new Error(r.stderr || 'Get-Process failed');
  const lines = r.stdout.trim().split('\n');
  const sumLine = lines.pop();
  const sumMatch = sumLine.match(/^SUM=(\d+)/);
  const jsonLine = lines.join('').trim();
  const observed = jsonLine ? JSON.parse(jsonLine.startsWith('[') ? jsonLine : `[${jsonLine}]`) : [];
  return {
    observed,
    summedRssBytes: sumMatch ? +sumMatch[1] : 0,
    privateBytesAvailable: true,
    note: 'WorkingSet64 summed; shared pages may double-count',
    closurePids: observed.map((o) => o.pid),
  };
}