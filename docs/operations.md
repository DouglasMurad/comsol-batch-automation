# Operating guide

## Before running

Use a fresh working folder, separate from this source repository. Retain a backup of source models. Use one queue per machine unless you have independently established that parallel jobs are permitted and safe. The runner refuses to start real jobs when it detects common COMSOL process names. This is a conservative local check, not a system-wide licence reservation.

The default capacity estimate is 12 GiB per pending case plus 50 GiB reserve. Adjust these with -OutputGiBPerJob and -ReserveGiB based on actual output sizes. This check covers the output drive, not a separate scratch drive, and is not a guarantee of adequate storage. Create temporary and recovery directories in advance and supply -TempDirectory and -RecoveryDirectory. Check that your COMSOL installation supports these command-line flags. Use a local non-volatile drive, not a cloud-sync folder, for simulation data.

## While running

The register (batch-register by default) contains:

- Current_Run.json: latest case and status.
- Live_Progress.json: reported overall and per-case progress.
- Runtime_History.csv: completed attempts and failures.
- Per-attempt batch logs and per-case success records.
- queue.lock: a file held exclusively while the queue runs.

Progress is inferred from distinct logged sweep values, excluding the current value until the solver exits. ETA uses the observed average rate and is initially unknown. Launcher memory is not total solver memory. The console and register may contain private absolute paths; do not publish them.

## Restart

Run the same manifest and options again after confirming no previous solver remains active. Verified completed cases are skipped. A verified staged result can be promoted after interruption. Failed or unverified staged files remain for inspection. An unexpected finished file, changed input or mismatched record is a stop condition. Do not fabricate success records or delete simulation results to silence an error. Inspect the log and move suspect files to a separate backup directory before a deliberate rerun. Retain scientific validation results outside the repository.

Recognised licence failures retry after -RetrySeconds, up to the -LicenceWaitMinutes wait window. Other errors stop immediately. The launcher does not restart Windows, bypass licence requirements or kill solver processes. If the machine reboots, restart manually or use an IT-approved scheduled task with the same command and a supported local account.

## Handoff

Supply -UpstreamRoot and -UpstreamQueue (and -UpstreamRegister if different). The downstream runner waits for the upstream queue lock to release, then requires every upstream case to have a valid finished result and marker. A timeout or incomplete upstream queue stops the handoff. This is intended for queues produced by this toolkit, not older register formats.

## Release checklist

- Verify author rights and supervisor/institution permission where applicable.
- Choose a licence only after clearance.
- Keep models, simulation logs, exported results, material tables, parameter values, coordinates, credentials and institution-specific configuration outside Git.
- Review every tracked file and commit identity before publishing.
- Run synthetic tests on Windows and perform a separate small real COMSOL smoke test.
