# COMSOL Batch Automation

**A Windows PowerShell toolkit for sequential COMSOL simulations, live progress monitoring and automatic restart with completion verification.**

PowerShell 5.1 · Version 0.1.0 · Windows synthetic tests: 16 passed · [GitHub Actions](https://github.com/DouglasMurad/comsol-batch-automation/actions)

Developed by **Douglas Murad** to manage long computational workloads. The toolkit is a generalised version of a research automation workflow, with no research models or datasets included.

## Overview

Large parameter sweeps can run for hours or days. This toolkit manages the simulation queue, monitors each running job and records the evidence needed to restart a queue after an interruption. Its staged-output approach keeps failed or partial results separate from verified finished files.

| Capability | What it does |
| --- | --- |
| Sequential batch execution | Reads a CSV manifest and launches one case at a time |
| Progress and ETA | Reports overall queue status, inferred sweep progress and estimated time remaining |
| Verified restart | Skips completed cases only when their recorded completion evidence matches |
| Licence retry | Retries recognised licence interruptions within a configurable wait window |
| Queue handoff | Waits for a separate upstream queue, then verifies its finished cases |
| Resource checks | Estimates output capacity and records launcher memory and available system RAM |
| Execution history | Records attempt status, time, input fingerprint and batch log |

## Workflow

![Workflow diagram showing preflight, case state checks, batch execution, success, retry and stop paths](docs/images/workflow.png)

On a successful run, a completion record is written before the staged file is promoted. If the process is interrupted between those steps, the next run can restore the verified staged result. A missing success record, modified input or unexpected output stops the queue for review.

## Demonstration

The included synthetic solver simulates eight sweep values per case without requiring COMSOL. The images below are rendered excerpts of an actual Windows PowerShell demo run. They omit unrelated console warnings and local paths.

### Live queue progress

![Recorded synthetic console output showing two ready cases, inferred progress and ETA for the first case](docs/images/progress-demo.png)

Progress is inferred from distinct logged sweep values. The solver's native progress is shown separately. The ETA becomes available after sufficient sweep transitions.

### Licence recovery

![Recorded synthetic console output showing a simulated licence interruption, a retry and both cases completing](docs/images/recovery-demo.png)

The second demonstration case intentionally fails once, waits and retries. Real solver errors outside recognised licence failures stop the queue. Recovery starts the affected case from its input; it does not resume at the interrupted wavelength.

## Quick start

Requirements: Windows PowerShell 5.1. The synthetic demo and tests require no separately installed packages.

Run from the repository directory:

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File examples/Run-Demo.ps1
~~~

The demo creates temporary text fixtures with an .mph extension, not real COMSOL models. It leaves its temporary working directory for inspection. The execution policy option is scoped to the launched PowerShell process.

### Run the test suite

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/Test-Queue.ps1
~~~

The suite creates and removes its own temporary fixtures. The [test report](docs/test-report.md) records the Windows test result. The [Windows GitHub Actions workflow](https://github.com/DouglasMurad/comsol-batch-automation/actions/workflows/tests.yml) also passed on the initial commit.

## Using real COMSOL models

Real execution requires a separately installed and licensed COMSOL Multiphysics with the relevant physics modules. Test the integration on a small model before a production run. Keep all actual models and output data in a separate directory outside this repository.

Example simulation folder:

~~~text
SimulationWork/
  queue.csv
  models/
    blank/
      model_a.mph
      model_b.mph
    model_a_finished.mph     # after verified completion
  batch-register/
~~~

The manifest defines one job per row:

~~~csv
CaseId,Input,ExpectedPoints
model_a,models/blank/model_a.mph,8
model_b,models/blank/model_b.mph,8
~~~

The input path must be relative to your simulation root. Each case maps to a finished file one level above the blank folder. ExpectedPoints is the planned number of distinct values of a single sweep parameter.

### Preflight

Edit the example paths to your installation, then run a check without launching a solver:

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File src/Run-Queue.ps1 -Root 'D:\SimulationWork' -Queue 'D:\SimulationWork\queue.csv' -Solver 'C:\path\to\Multiphysics\bin\win64\comsolbatch.exe' -CheckOnly
~~~

After reviewing the check, remove -CheckOnly to start the queue. Use -Yes only when intentionally launching unattended.

| Option | Purpose |
| --- | --- |
| -SweepParameter | Parameter name used in the solver log; default: freq |
| -RequirePointCount | Require the logged distinct sweep value count to match the manifest |
| -PollSeconds | Interval between progress updates |
| -RetrySeconds | Waiting time between recognised licence failures |
| -LicenceWaitMinutes | Maximum licence retry window |
| -TempDirectory / -RecoveryDirectory | Optional existing solver scratch directories |
| -OutputGiBPerJob / -ReserveGiB | Adjustable output capacity estimate |
| -UpstreamRoot / -UpstreamQueue | Optional queue dependency |

See the [operating guide](docs/operations.md) for configuration, recovery and handoff procedures.

## Validation and limitations

A BATCH_OK record requires a successful process exit, nonempty staged output, a final log timing line, no recognised solver errors and an unchanged input hash. Optional sweep-count validation checks the log. On restart, output size is checked against the record; an output hash is not calculated.

These checks do not validate the underlying physics, multidimensional sweeps, saved field content or the numerical accuracy of results. Model-specific scientific validation is still required. ETA is approximate, and recorded launcher memory is not the total solver memory.

The synthetic test suite passed on Windows PowerShell 5.1. The generalised runner has not yet been smoke-tested against a real COMSOL installation. Automatic reboot startup registration is outside the current release; after a reboot, resume manually or through an authorised scheduling setup.

## Repository structure

~~~text
src/              Queue runner and helper module
examples/         Synthetic solver, demo and sample CSV
tests/            Windows integration tests
docs/             Operating guide, test report and figures
.github/workflows Windows test automation
~~~

## Author and release status

Douglas Murad. Independent computational workflow automation project.

This repository contains no research models, proprietary solver binaries, licence credentials, unpublished simulation data or machine-specific configuration. The generalised code is provided for portfolio review. No open-source licence has been granted; contact the author regarding reuse. COMSOL is a trademark of its respective owner. This is not an official COMSOL product.
