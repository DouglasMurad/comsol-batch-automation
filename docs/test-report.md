# Synthetic test report

- **Environment:** Windows PowerShell 5.1
- **Test command:** powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/Test-Queue.ps1
- **Result:** 16 assertions passed; exit code 0.
- **Demo:** two synthetic cases completed; the second recovered after one simulated licence failure.

The checks were run on Windows against the generalised queue engine. No real COMSOL models, solver licences or research results were used.

| Check | Result |
| --- | --- |
| Successful result promotion | Pass |
| Skip verified completed case on restart | Pass |
| Restore verified staged result | Pass |
| Handoff after verified upstream completion | Pass |
| Reject modified input / invalid success record | Pass |
| Retry simulated licence failure | Pass |
| Reject solver failure | Pass |
| Prevent failed output promotion | Pass |
| Reject incomplete upstream queue | Pass |
| Reject unverified existing output | Pass |
| Reject incomplete logged sweep | Pass |
| Check-only mode launches no solver | Pass |
| Reject simultaneous queue lock | Pass |
| Reject paths outside simulation root | Pass |
| Reject duplicate case IDs | Pass |
| Count distinct sweep values for progress | Pass |

The [initial GitHub Actions workflow](https://github.com/DouglasMurad/comsol-batch-automation/actions/workflows/tests.yml) completed successfully on the Windows runner. A real COMSOL smoke test remains pending. The rendered demonstration images use actual synthetic console lines with paths and unrelated warnings omitted; they are not raw desktop screenshots.
