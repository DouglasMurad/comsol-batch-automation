# Run the same engine with a fake solver in an isolated, newly created folder.
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('comsol-batch-demo-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $root 'models/blank') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $root 'models/blank/demo_a.mph') 'demo_ok'
Set-Content -LiteralPath (Join-Path $root 'models/blank/demo_b.mph') 'demo_licence_once'
$run=Join-Path (Split-Path $PSScriptRoot -Parent) 'src/Run-Queue.ps1'
& $run -Root $root -Queue (Join-Path $PSScriptRoot 'queue.csv') -MockSolver -Yes -PollSeconds 1 -RetrySeconds 1 -LicenceWaitMinutes 1 -OutputGiBPerJob 0 -ReserveGiB 0 -RequirePointCount
Write-Host "Synthetic demo files: $root"
