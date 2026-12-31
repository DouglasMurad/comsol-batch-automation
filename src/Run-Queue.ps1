#requires -Version 5.1
<#
.SYNOPSIS
Run a manifest of COMSOL batch jobs sequentially with verified restart and optional upstream handoff.
#>
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$Root,
 [Parameter(Mandatory=$true)][string]$Queue,
 [string]$Register='batch-register',
 [string]$Solver,
 [string]$TempDirectory,
 [string]$RecoveryDirectory,
 [string]$SweepParameter='freq',
 [ValidateRange(1,600)][int]$PollSeconds=15,
 [ValidateRange(1,3600)][int]$RetrySeconds=300,
 [ValidateRange(0,10080)][int]$LicenceWaitMinutes=720,
 [ValidateRange(1,168)][int]$HandoffTimeoutHours=24,
 [ValidateRange(0,100000)][double]$OutputGiBPerJob=12,
 [ValidateRange(0,100000)][double]$ReserveGiB=50,
 [string]$UpstreamRoot,
 [string]$UpstreamQueue,
 [string]$UpstreamRegister='batch-register',
 [switch]$RequirePointCount,
 [switch]$CheckOnly,
 [switch]$Yes,
 [switch]$MockSolver
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
Import-Module (Join-Path $PSScriptRoot 'QueueTools.psm1') -Force

$rootPath=(Resolve-Path -LiteralPath $Root).ProviderPath
if (!(Test-Path -LiteralPath $rootPath -PathType Container)) { throw 'Root must be a directory.' }
$jobs=@(Read-Queue -Root $rootPath -Queue $Queue -Register $Register)
$reg=Resolve-ContainedPath $rootPath $Register
if (!$MockSolver) {
 if (!$Solver -or !(Test-Path -LiteralPath $Solver -PathType Leaf)) { throw 'Specify the full path to your licensed comsolbatch.exe with -Solver.' }
 $Solver=(Resolve-Path -LiteralPath $Solver).ProviderPath
 if ([IO.Path]::GetFileName($Solver) -ine 'comsolbatch.exe') { throw 'Solver must be comsolbatch.exe.' }
}
if ($SweepParameter -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { throw 'Invalid sweep parameter name.' }
if ([bool]$UpstreamRoot -ne [bool]$UpstreamQueue) { throw 'Supply both upstream root and upstream queue.' }
if ($MockSolver -and ($TempDirectory -or $RecoveryDirectory)) { throw 'Mock mode does not use real solver scratch directories.' }
if ($TempDirectory -and !(Test-Path -LiteralPath $TempDirectory -PathType Container)) { throw 'Temporary directory must already exist.' }
if ($RecoveryDirectory -and !(Test-Path -LiteralPath $RecoveryDirectory -PathType Container)) { throw 'Recovery directory must already exist.' }
New-Item -ItemType Directory -Force -Path $reg | Out-Null
$lock=Open-QueueLock $reg
$upLock=$null
$session=(Get-Date -Format 'yyyyMMdd_HHmmss_fff')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8)
$history=Join-Path $reg 'Runtime_History.csv'
$live=Join-Path $reg 'Live_Progress.json'
$current=Join-Path $reg 'Current_Run.json'
$licencePattern='(?i)connection to the licen[cs]e server has been lost|cannot connect to licen[cs]e server|licen[cs]e server machine is down or not responding|licensed number of users already reached|no licenses? available|flexnet licensing error:\s*-(?:15|96|97|4)(?:,|\b)'
$errorPattern='(?i)Error in sweep\.|Error in multiphysics compilation\.|Duplicate function name\.|The following feature has encountered a problem:|/\*+Error\*+/'
try {
 $complete=0
 foreach ($job in $jobs) {
  $state=Get-JobState $job -Mock:$MockSolver
  if ($state -in @('COMPLETE','STAGED')) { $complete++ }
  Write-Host ("CHECK {0}: {1}" -f $job.Id,$state)
 }
 $pending=$jobs.Count-$complete
 Assert-Capacity $rootPath ($OutputGiBPerJob*$pending+$ReserveGiB) -Skip:($pending -eq 0)
 Write-Host "Preflight passed: $complete/$($jobs.Count) verified or staged; $pending pending."
 if ($CheckOnly) { return }
 if (!$Yes -and (Read-Host 'Start or arm queue? (Y/N)') -ine 'Y') { Write-Host 'Cancelled.'; return }
 if ($UpstreamRoot) {
  $upRoot=(Resolve-Path -LiteralPath $UpstreamRoot).ProviderPath
  $upReg=Resolve-ContainedPath $upRoot $UpstreamRegister
  if ($upReg -ieq $reg) { throw 'Upstream and current register must differ.' }
  $upJobs=@(Read-Queue -Root $upRoot -Queue $UpstreamQueue -Register $UpstreamRegister)
  if (!(Test-Path -LiteralPath $upReg -PathType Container)) { throw 'Upstream register does not exist.' }
  $timer=[Diagnostics.Stopwatch]::StartNew()
  while ($null -eq $upLock) {
   try { $upLock=Open-QueueLock $upReg } catch [IO.IOException] {
    if ($timer.Elapsed.TotalHours -ge $HandoffTimeoutHours) { throw 'Upstream lock wait timed out.' }
    Write-Host 'Waiting for upstream queue to release its lock.'
    Start-Sleep -Seconds $PollSeconds
   }
  }
  foreach ($job in $upJobs) {
   if ((Get-JobState $job -Mock:$MockSolver) -ne 'COMPLETE') { throw "Upstream case not complete: $($job.Id)" }
  }
  Write-Host "Upstream verified: $($upJobs.Count)/$($upJobs.Count)."
 }
 if (!$MockSolver) { Assert-SolverIdle }
 $complete=0
 foreach ($job in $jobs) {
  $state=Get-JobState $job -Mock:$MockSolver
  if ($state -eq 'STAGED') { Restore-Output $job; $state='COMPLETE' }
  if ($state -eq 'COMPLETE') { $complete++; continue }
  $attempt=0
  $licenceTimer=$null
  do {
   $attempt++
   if (!$MockSolver) { Assert-SolverIdle }
   Assert-Capacity $rootPath ($OutputGiBPerJob+$ReserveGiB)
   $stageDir=Join-Path (Split-Path $job.Output -Parent) '.batch-staging'
   New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
   $staged=Join-Path $stageDir ($job.Id+'_'+$session+'_attempt'+$attempt+'.mph')
   $batchlog=Join-Path $reg ($job.Id+'_'+$session+'_attempt'+$attempt+'.log')
   if (Test-Path -LiteralPath $staged) { throw 'Staging collision.' }
   $hash=(Get-FileHash -LiteralPath $job.Input -Algorithm SHA256).Hash
   $start=Get-Date
   $sw=[Diagnostics.Stopwatch]::StartNew()
   $status='FAILED'; $reason=''; $code=$null; $peak=0; $minFree=$null
   $record=[ordered]@{CaseId=$job.Id; Session=$session; Attempt=$attempt; Start=$start.ToString('o'); End=''; Hours=0; Status='RUNNING'; ExitCode=$null; Input=$job.Input; InputSHA256=$hash; Output=$job.Output; StagedOutput=$staged; OutputBytes=0; ExpectedPoints=$job.Points; PointsSeen=0; LauncherPeakGiB=0; MinFreeRAMGiB=$null; BatchLog=$batchlog; Mock=[bool]$MockSolver; Reason=''}
   Write-Json $current $record
   Write-Host "START $($job.Id), attempt $attempt ($complete/$($jobs.Count) completed)"
   $proc=$null
   try {
    $argsLine='-inputfile '+(Quote-Argument $job.Input)+' -outputfile '+(Quote-Argument $staged)+' -batchlog '+(Quote-Argument $batchlog)
    $proc=New-Object Diagnostics.Process
    if ($MockSolver) {
     $proc.StartInfo.FileName=Join-Path $PSHOME 'powershell.exe'
     $mock=Join-Path (Split-Path $PSScriptRoot -Parent) 'examples/Mock-Solver.ps1'
     $argsLine='-NoProfile -ExecutionPolicy Bypass -File '+(Quote-Argument $mock)+' '+$argsLine+' -Points '+$job.Points+' -ParameterName '+$SweepParameter
    } else {
     $proc.StartInfo.FileName=$Solver
     if ($TempDirectory) {
      $tmp=(Resolve-Path -LiteralPath $TempDirectory).ProviderPath
      $argsLine+=' -tmpdir '+(Quote-Argument $tmp)
      $proc.StartInfo.EnvironmentVariables['TEMP']=$tmp
      $proc.StartInfo.EnvironmentVariables['TMP']=$tmp
     }
     if ($RecoveryDirectory) { $argsLine+=' -recoverydir '+(Quote-Argument ((Resolve-Path -LiteralPath $RecoveryDirectory).ProviderPath)) }
    }
    $proc.StartInfo.Arguments=$argsLine
    $proc.StartInfo.WorkingDirectory=Split-Path $job.Input -Parent
    $proc.StartInfo.UseShellExecute=$false
    if (!$proc.Start()) { throw 'Solver failed to start.' }
    $handle=$proc.Handle
    while (!$proc.HasExited) {
     try {
      $proc.Refresh()
      $peak=[math]::Max($peak,$proc.WorkingSet64)
      $free=(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB
      if ($null -eq $minFree -or $free -lt $minFree) { $minFree=$free }
     } catch {}
     $info=Get-LogProgress (Read-SharedLog $batchlog) $SweepParameter $job.Points $sw.Elapsed.TotalSeconds
     $pct=[math]::Floor(100*$complete/$jobs.Count)
     Write-Progress -Id 1 -Activity 'Overall queue' -Status "$complete/$($jobs.Count) completed" -PercentComplete $pct
     Write-Progress -Id 2 -ParentId 1 -Activity $job.Id -Status "$($info.Inferred)/$($job.Points) inferred complete; ETA $($info.ETA)" -PercentComplete $info.Percent
     Write-Host ("[{0:HH:mm:ss}] {1} | ~{2}% | {3} | ETA {4}" -f (Get-Date),$job.Id,$info.Percent,$info.Native,$info.ETA)
     Write-Json $live ([ordered]@{Status='RUNNING'; CaseId=$job.Id; Completed=$complete; Total=$jobs.Count; Progress=$info; Updated=(Get-Date).ToString('o')})
     [void]$proc.WaitForExit($PollSeconds*1000)
    }
    $proc.WaitForExit()
    $code=$proc.ExitCode
    $log=Read-SharedLog $batchlog
    $info=Get-LogProgress $log $SweepParameter $job.Points $sw.Elapsed.TotalSeconds
    $record.PointsSeen=$info.Seen
    if ($log -match $licencePattern) { $status='LICENCE_INTERRUPTED'; throw 'Recognised licence interruption in batch log.' }
    if ($code -ne 0 -or $log -match $errorPattern) { throw "Solver failed; exit code $code. Inspect batch log." }
    if ($log -notmatch '(?i)Total time:' -or !(Test-Path -LiteralPath $staged -PathType Leaf) -or (Get-Item -LiteralPath $staged).Length -le 0) { throw 'Missing final log evidence or nonempty staged result.' }
    if ($RequirePointCount -and $info.Seen -ne $job.Points) { throw 'Logged distinct sweep values differ from ExpectedPoints.' }
    if ((Get-FileHash -LiteralPath $job.Input -Algorithm SHA256).Hash -ne $hash) { throw 'Input changed during execution.' }
    $status='BATCH_OK'
   } catch {
    $reason=$_.Exception.Message
    # Never start another job while an untracked child could still be active.
    if ($proc) { try { if (!$proc.HasExited) { $proc.WaitForExit() } } catch {} }
   } finally { if ($proc) { $proc.Dispose() } }
   $record.End=(Get-Date).ToString('o')
   $record.Hours=[math]::Round($sw.Elapsed.TotalHours,5)
   $record.Status=$status; $record.ExitCode=$code; $record.Reason=$reason
   $record.LauncherPeakGiB=[math]::Round($peak/1GB,3); $record.MinFreeRAMGiB=$minFree
   if (Test-Path -LiteralPath $staged -PathType Leaf) { $record.OutputBytes=(Get-Item -LiteralPath $staged).Length }
   if ($status -eq 'BATCH_OK') {
    Write-NewMarker $job.Marker $record
    Restore-Output $job
    $complete++
   }
   [pscustomobject]$record | Export-Csv -LiteralPath $history -Append -NoTypeInformation
   Write-Json $current $record
   Write-Json $live ([ordered]@{Status=$status;CaseId=$job.Id;Completed=$complete;Total=$jobs.Count;Reason=$reason;Updated=(Get-Date).ToString('o')})
   if ($status -eq 'BATCH_OK') { Write-Host "DONE $($job.Id): $complete/$($jobs.Count)"; break }
   if ($status -ne 'LICENCE_INTERRUPTED') { throw "Stopped $($job.Id): $reason" }
   if ($null -eq $licenceTimer) { $licenceTimer=[Diagnostics.Stopwatch]::StartNew() }
   if ($licenceTimer.Elapsed.TotalMinutes+($RetrySeconds/60) -gt $LicenceWaitMinutes) { throw "Licence retry window exhausted: $($job.Id)" }
   Write-Warning "Licence interruption; retry in $RetrySeconds seconds. Staged files retained."
   Write-Json $live ([ordered]@{Status='WAITING_FOR_LICENCE';CaseId=$job.Id;Completed=$complete;Total=$jobs.Count;RetrySeconds=$RetrySeconds})
   Start-Sleep -Seconds $RetrySeconds
  } while ($true)
 }
 Write-Json $live ([ordered]@{Status='QUEUE_COMPLETE';Completed=$complete;Total=$jobs.Count;Updated=(Get-Date).ToString('o')})
 Write-Host "Queue complete: $complete/$($jobs.Count). Physical validation remains the user's responsibility."
} finally {
 Write-Progress -Id 2 -Activity 'Current job' -Completed
 Write-Progress -Id 1 -Activity 'Overall queue' -Completed
 if ($upLock) { $upLock.Dispose() }
 $lock.Dispose()
}
