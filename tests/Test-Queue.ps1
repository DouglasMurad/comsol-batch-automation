#requires -Version 5.1
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$run=Join-Path $repo 'src/Run-Queue.ps1'
Import-Module (Join-Path $repo 'src/QueueTools.psm1') -Force
$root=Join-Path ([IO.Path]::GetTempPath()) ('batch test '+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
function Assert($Condition,[string]$Message) { if (!$Condition) { throw "ASSERT: $Message" }; Write-Host "PASS: $Message" }
function Expect-Failure([scriptblock]$Script,[string]$Pattern) {
 $caught=$false
 try { & $Script } catch { if ($_.Exception.Message -notmatch $Pattern) {throw}; $caught=$true }
 Assert $caught "Expected rejection: $Pattern"
}
function Fixture([string]$Name,[string]$Mode='ok') {
 $p=Join-Path $root $Name
 New-Item -ItemType Directory -Path (Join-Path $p 'models/blank') -Force | Out-Null
 Set-Content -LiteralPath (Join-Path $p 'models/blank/case.mph') -Value $Mode
 Set-Content -LiteralPath (Join-Path $p 'queue.csv') -Value @('CaseId,Input,ExpectedPoints','case,models/blank/case.mph,4')
 $p
}
function Run([string]$Path,[hashtable]$Extra=@{}) {
 & $run -Root $Path -Queue (Join-Path $Path 'queue.csv') -MockSolver -Yes -PollSeconds 1 -RetrySeconds 1 -LicenceWaitMinutes 1 -OutputGiBPerJob 0 -ReserveGiB 0 -RequirePointCount @Extra
}
try {
 $a=Fixture 'normal'
 Run $a
 $out=Join-Path $a 'models/case_finished.mph'
 $reg=Join-Path $a 'batch-register'
 Assert (Test-Path -LiteralPath $out) 'Result promoted'
 Run $a
 Assert (@(Import-Csv (Join-Path $reg 'Runtime_History.csv')).Count -eq 1) 'Verified restart skips completed case'
 $m=Get-Content (Join-Path $reg 'case.success.json') -Raw | ConvertFrom-Json
 Move-Item -LiteralPath $out -Destination $m.StagedOutput
 Run $a
 Assert (Test-Path -LiteralPath $out) 'Interrupted promotion restored'
 $b=Fixture 'handoff'
 Run $b @{UpstreamRoot=$a;UpstreamQueue=(Join-Path $a 'queue.csv')}
 Assert (Test-Path (Join-Path $b 'models/case_finished.mph')) 'Verified upstream handoff'
 Set-Content (Join-Path $a 'models/blank/case.mph') -Value 'changed'
 Expect-Failure {Run $a} 'Invalid success record'
 $c=Fixture 'licence' 'licence_once'
 Run $c
 Assert (@(Import-Csv (Join-Path $c 'batch-register/Runtime_History.csv')).Count -eq 2) 'Licence retry'
 $d=Fixture 'fail' 'fail'
 Expect-Failure {Run $d} 'Solver failed'
 Assert (!(Test-Path (Join-Path $d 'models/case_finished.mph'))) 'Failed output not promoted'
 $e=Fixture 'blocked'
 Expect-Failure {Run $e @{UpstreamRoot=$d;UpstreamQueue=(Join-Path $d 'queue.csv')}} 'Upstream case not complete'
 $f=Fixture 'orphan'
 Set-Content (Join-Path $f 'models/case_finished.mph') -Value 'unknown'
 Expect-Failure {Run $f} 'Unverified output'
 $g=Fixture 'short' 'short'
 Expect-Failure {Run $g} 'distinct sweep values'
 $h=Fixture 'check'
 Run $h @{CheckOnly=$true}
 Assert (!(Test-Path (Join-Path $h 'models/case_finished.mph'))) 'Check-only no solve'
 $l=Open-QueueLock (Join-Path $h 'batch-register')
 try { Expect-Failure {Run $h} 'another process|being used|access' } finally {$l.Dispose()}
 Expect-Failure {Resolve-ContainedPath $h '../escape.mph'} 'escapes root'
 Add-Content (Join-Path $h 'queue.csv') 'case,models/blank/case.mph,4'
 Expect-Failure {Run $h} 'duplicate CaseId'
 $progress=Get-LogProgress (@('Parameter freq = 1','Parameter freq = 2','Parameter freq = 2','Parameter freq = 3','Current Progress: 25% - Solving') -join [Environment]::NewLine) 'freq' 4 20
 Assert ($progress.Seen -eq 3 -and $progress.Inferred -eq 2 -and $progress.Percent -eq 50) 'Distinct sweep progress'
 Write-Host 'ALL TESTS PASSED'
} finally {
 Remove-Item -LiteralPath $root -Recurse -Force
}
