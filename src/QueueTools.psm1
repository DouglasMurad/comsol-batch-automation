#requires -Version 5.1
Set-StrictMode -Version 2
function Resolve-ContainedPath([string]$Root,[string]$Relative) {
 if ([string]::IsNullOrWhiteSpace($Relative) -or [IO.Path]::IsPathRooted($Relative) -or $Relative -match '[:*?"<>|]') { throw "Expected a relative path: $Relative" }
 $base=[IO.Path]::GetFullPath($Root).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
 $full=[IO.Path]::GetFullPath((Join-Path $base $Relative))
 if (!$full.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)) { throw "Path escapes root: $Relative" }
 # Reject existing reparse points below the root, including junctions.
 $part=$full
 while ($part.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)) {
  if (Test-Path -LiteralPath $part) {
   if ((Get-Item -LiteralPath $part -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse point not supported: $part" }
  }
  $part=Split-Path $part -Parent
 }
 $full
}
function Read-Queue([string]$Root,[string]$Queue,[string]$Register) {
 $reg=Resolve-ContainedPath $Root $Register
 $rows=@(Import-Csv -LiteralPath $Queue)
 if (!$rows.Count) { throw 'Queue is empty.' }
 $ids=@{}; $outputs=@{}
 foreach ($row in $rows) {
  $id=[string]$row.CaseId
  if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$' -or $id -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$' -or $ids.ContainsKey($id)) { throw "Invalid or duplicate CaseId: $id" }
  $ids[$id]=$true
  $points=0
  if (![int]::TryParse([string]$row.ExpectedPoints,[ref]$points) -or $points -lt 1) { throw "Invalid ExpectedPoints: $id" }
  $in=Resolve-ContainedPath $Root ([string]$row.Input)
  if (!(Test-Path -LiteralPath $in -PathType Leaf) -or [IO.Path]::GetExtension($in) -ine '.mph' -or (Split-Path (Split-Path $in -Parent) -Leaf) -ine 'blank') { throw "Input must be an existing .mph in a blank folder: $in" }
  $out=Join-Path (Split-Path (Split-Path $in -Parent) -Parent) ([IO.Path]::GetFileNameWithoutExtension($in)+'_finished.mph')
  $out=Resolve-ContainedPath $Root ($out.Substring($Root.TrimEnd('\','/').Length+1))
  if ($outputs.ContainsKey($out)) { throw "Duplicate output: $out" }
  $outputs[$out]=$true
  [pscustomobject]@{Id=$id;Input=$in;Output=$out;Points=$points;Marker=(Join-Path $reg ($id+'.success.json'))}
 }
}
function Open-QueueLock([string]$Path) {
 [IO.File]::Open((Join-Path $Path 'queue.lock'),'OpenOrCreate','ReadWrite','None')
}
function Write-Json([string]$Path,$Value) {
 $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
 $Value | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $temp -Encoding UTF8
 if (Test-Path -LiteralPath $Path) {
  $backup=$Path+'.'+[guid]::NewGuid().ToString('N')+'.bak'
  [IO.File]::Replace($temp,$Path,$backup)
  Remove-Item -LiteralPath $backup -ErrorAction SilentlyContinue
 } else { [IO.File]::Move($temp,$Path) }
}
function Write-NewMarker([string]$Path,$Value) {
 $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
 $Value | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $temp -Encoding UTF8
 [IO.File]::Move($temp,$Path)
}
function Get-JobState($Job,[switch]$Mock) {
 $hasOut=Test-Path -LiteralPath $Job.Output -PathType Leaf
 if (!(Test-Path -LiteralPath $Job.Marker -PathType Leaf)) {
  if ($hasOut) { throw "Unverified output: $($Job.Output)" }
  return 'READY'
 }
 $m=Get-Content -LiteralPath $Job.Marker -Raw | ConvertFrom-Json
 if ($m.Status -ne 'BATCH_OK' -or $m.CaseId -ne $Job.Id -or $m.Input -ne $Job.Input -or $m.Output -ne $Job.Output -or $m.ExpectedPoints -ne $Job.Points -or $m.Mock -ne [bool]$Mock -or $m.OutputBytes -le 0 -or $m.InputSHA256 -ne (Get-FileHash -LiteralPath $Job.Input -Algorithm SHA256).Hash) { throw "Invalid success record: $($Job.Marker)" }
 if ($hasOut) {
  if ((Get-Item -LiteralPath $Job.Output).Length -ne $m.OutputBytes) { throw "Output size mismatch: $($Job.Output)" }
  return 'COMPLETE'
 }
 $stage=[IO.Path]::GetFullPath([string]$m.StagedOutput)
 $expected=Join-Path (Split-Path $Job.Output -Parent) '.batch-staging'
 if ([IO.Path]::GetDirectoryName($stage) -ine $expected -or !(Test-Path -LiteralPath $stage -PathType Leaf) -or (Get-Item -LiteralPath $stage).Length -ne $m.OutputBytes) { throw "Invalid staged result: $($Job.Marker)" }
 return 'STAGED'
}
function Restore-Output($Job) {
 $m=Get-Content -LiteralPath $Job.Marker -Raw | ConvertFrom-Json
 [IO.File]::Move($m.StagedOutput,$Job.Output)
}
function Assert-Capacity([string]$Root,[double]$GiB,[switch]$Skip) {
 if ($Skip -or $GiB -eq 0) { return }
 $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($Root))
 $free=$drive.AvailableFreeSpace/1GB
 Write-Host ("Free space: {0:N2} GiB; required: {1:N2} GiB" -f $free,$GiB)
 if ($free -lt $GiB) { throw 'Insufficient estimated output capacity.' }
}
function Assert-SolverIdle {
 if (Get-Process -Name 'comsolbatch','comsol','comsolmphserver' -ErrorAction SilentlyContinue) { throw 'Another COMSOL process is running. Close it or wait; no process will be killed.' }
}
function Quote-Argument([string]$Value) {
 if ($Value.Contains('"') -or $Value.EndsWith('\')) { throw 'Paths may not contain quotes or a trailing backslash.' }
 '"'+$Value+'"'
}
function Read-SharedLog([string]$Path) {
 if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
 $stream=[IO.File]::Open($Path,'Open','Read','ReadWrite')
 try { $reader=New-Object IO.StreamReader($stream); try { $reader.ReadToEnd() } finally { $reader.Dispose() } } finally { $stream.Dispose() }
}
function Get-LogProgress([string]$Text,[string]$Parameter,[int]$Expected,[double]$ElapsedSeconds) {
 $seen=@{}
 $pattern='(?mi)^\s*Parameter\s+'+[regex]::Escape($Parameter)+'\s*=\s*([+\-0-9.Ee]+)'
 $last=$null
 foreach ($m in [regex]::Matches($Text,$pattern)) {
  $value=0.0
  if ([double]::TryParse($m.Groups[1].Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$value)) { $seen[$value]=$true; $last=$value }
 }
 $inferred=[math]::Min($Expected-1,[math]::Max(0,$seen.Count-1))
 $eta='unknown'
 if ($inferred -ge 2) { $eta=[TimeSpan]::FromSeconds($ElapsedSeconds/$inferred*($Expected-$inferred)).ToString('d\.hh\:mm\:ss') }
 $native='waiting for solver log'
 $matches=[regex]::Matches($Text,'(?m)Current Progress:\s*(\d+)\s*%\s*-\s*([^\r\n]+)')
 if ($matches.Count) { $native=$matches[$matches.Count-1].Groups[1].Value+'% - '+$matches[$matches.Count-1].Groups[2].Value.Trim() }
 [pscustomobject]@{Seen=$seen.Count;Inferred=$inferred;Percent=[int][math]::Floor(100*$inferred/$Expected);CurrentValue=$last;Native=$native;ETA=$eta}
}
Export-ModuleMember -Function Resolve-ContainedPath,Read-Queue,Open-QueueLock,Write-Json,Write-NewMarker,Get-JobState,Restore-Output,Assert-Capacity,Assert-SolverIdle,Quote-Argument,Read-SharedLog,Get-LogProgress
