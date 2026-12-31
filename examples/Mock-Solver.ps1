# Synthetic test helper. Never calls COMSOL or reads a real model.
param([string]$inputfile,[string]$outputfile,[string]$batchlog,[int]$Points,[string]$ParameterName)
$ErrorActionPreference='Stop'
$mode=(Get-Content -LiteralPath $inputfile -Raw).Trim()
# Slow only the demonstration fixtures, so progress and ETA are observable.
$demo=$mode.StartsWith('demo_')
if ($demo) { $mode=$mode.Substring(5) }
if ($mode -notin @('ok','fail','licence_once','licence_always','short')) { throw 'Not a recognised synthetic fixture.' }
if ($mode -eq 'fail') { Set-Content -LiteralPath $outputfile 'partial'; Set-Content -LiteralPath $batchlog 'Error in sweep.'; exit 1 }
if ($mode -eq 'licence_always' -or ($mode -eq 'licence_once' -and $batchlog -match '_attempt1\.log$')) {
 Set-Content -LiteralPath $outputfile 'partial'; Set-Content -LiteralPath $batchlog 'No licenses available'; exit 1
}
$n=$Points
if ($mode -eq 'short') { $n=[math]::Max(0,$Points-1) }
for ($i=1;$i -le $n;$i++) {
 Add-Content -LiteralPath $batchlog "Parameter $ParameterName = $i"
 Add-Content -LiteralPath $batchlog "Current Progress: $([math]::Floor(100*$i/$Points)) % - Evaluating"
 if ($demo) { Start-Sleep -Milliseconds 650 }
}
Set-Content -LiteralPath $outputfile 'synthetic result, not a COMSOL model'
Add-Content -LiteralPath $batchlog 'Total time: 0.1 s'
exit 0
