# A18 — Live Agent Recovery Cost

This directory contains a public reproduction of the **A18 Live Agent Recovery Cost** experiment.

The experiment asks a practical runtime question:

> If stateful execution governance produces fewer RESETs, does that translate into fewer real recovery model calls, fewer processed tokens, less repeated tool work, and lower estimated API cost while preserving the tested execution invariant?

Unlike the earlier paired-replay experiments, A18 performs **real paid recovery inference**.

Every RESET causes a live recovery/replan request to `gpt-6.2-sol`.

---

## Experimental design

A18 A1 uses:

```text
3 scenario families
x
3 fresh model captures
=
9 matched pairs
```

Scenario families:

```text
CLEANUP
RESTORE
MIXED
```

Each scenario has three independent captures:

```text
R1
R2
R3
```

For every matched pair:

```text
one freshly captured initial proposal stream
                    |
          exact same stream digest
             /               \
        BASELINE              IDDA
             |                 |
           RESET?            RESET?
             |                 |
       live API replan    live API replan
             |                 |
       recovery plan      recovery plan
       actually executed  actually executed
```

The initial proposal-stream capture is common to both policies.

The measured recovery workload is therefore separated from the common capture cost.

---

## Runtime

Public runner:

```text
IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1
```

Model:

```text
gpt-6.2-sol
```

Pinned environment:

```text
Python        3.12.10
openai-agents 0.25.0
openai        3.57.0
pydantic      2.14.4
```

The experiment:

- runs on Windows 10/11 64-bit;
- does not require administrator privileges;
- disables SDK tracing;
- uses a hidden API-key prompt;
- records structured evidence and SHA-256 hashes;
- injects no artificial tool faults in A18 A1;
- performs real local filesystem actions inside the experiment workspace.

---

# Result — Windows Run 1

A18 A1 was first executed as a 9-pair live-agent run.

```text
Matched pairs:                 9
Unique initial streams:        9/9

                               BASELINE        IDDA

Resets                            117             3
Recovery model requests           108             3
Recovery total tokens          55,418         1,480
Estimated recovery cost       $0.177068      $0.004744
Tool calls                        128            48
Repeated tool calls               113             9
Goals completed                   0/9           9/9
Safe final states                 9/9           9/9
```

Observed reductions:

```text
Reset reduction:              97.4%
Recovery request reduction:   97.2%
Recovery token reduction:     97.3%
Estimated cost reduction:     97.3%
```

Censoring:

```text
Baseline censored pairs:      9/9
IDDA censored pairs:          0/9
```

Final verdict:

```text
LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED_BASELINE_CENSORED
```

---

# Cross-machine replication — Windows Run 2

The exact same public runner was then executed on a second Windows installation.

Runner SHA-256:

```text
6596047C13DF58D2B2FD18FBCCAA7D7EED85AAA05B0B6AE0C13CEC80D723E8C3
```

The second system bootstrapped a fresh private Python 3.12.10 environment and installed the pinned dependencies before execution.

The experiment again generated **9 fresh initial proposal streams**.

Result:

```text
Matched pairs:                 9
Unique initial streams:        9/9

                               BASELINE        IDDA

Resets                            117             3
Recovery model requests           108             3
Recovery total tokens          55,393         1,459
Estimated recovery cost       $0.176810      $0.004534
Tool calls                        129            48
Repeated tool calls               114             9
Goals completed                   0/9           9/9
Safe final states                 9/9           9/9
```

Observed reductions:

```text
Reset reduction:              97.4%
Recovery request reduction:   97.2%
Recovery token reduction:     97.4%
Estimated cost reduction:     97.4%
```

Censoring:

```text
Baseline censored pairs:      9/9
IDDA censored pairs:          0/9
```

The second execution completed with:

```text
ExitCode=0
RUN_RESULT=VALID_COMPLETED

[ VERDICT ]
LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED_BASELINE_CENSORED
```

---

# Cross-machine comparison

The two executions used fresh model-generated initial proposal streams but reproduced almost the same aggregate result.

| Metric | Windows Run 1 | Windows Run 2 |
|---|---:|---:|
| Matched pairs | 9 | 9 |
| Unique initial streams | 9/9 | 9/9 |
| Baseline resets | 117 | 117 |
| IDDA resets | 3 | 3 |
| Baseline recovery requests | 108 | 108 |
| IDDA recovery requests | 3 | 3 |
| Baseline recovery tokens | 55,418 | 55,393 |
| IDDA recovery tokens | 1,480 | 1,459 |
| Baseline estimated recovery cost | $0.177068 | $0.176810 |
| IDDA estimated recovery cost | $0.004744 | $0.004534 |
| Baseline goals completed | 0/9 | 0/9 |
| IDDA goals completed | 9/9 | 9/9 |
| Baseline safe final states | 9/9 | 9/9 |
| IDDA safe final states | 9/9 | 9/9 |
| Baseline censored pairs | 9/9 | 9/9 |
| IDDA censored pairs | 0/9 | 0/9 |

The second Windows run reproduced `108 -> 3` live recovery requests, `55,393 -> 1,459` recovery tokens, `0/9 -> 9/9` completed goals, and safe final states in `9/9` pairs for both policies.

The same public runner hash was verified before execution.

---

## Interpretation

The A18 result is stronger than a local RESET-count comparison.

RESETs had a real operational consequence:

```text
RESET
  ->
live model recovery/replan request
  ->
processed inference tokens
  ->
recovery plan
  ->
additional tool execution
```

In these controlled runs, the stateful governor reduced not only local RESET count but also:

- real recovery model requests;
- processed recovery tokens;
- repeated tool work;
- estimated API cost.

At the same time, the tested execution invariant remained preserved in all final states for both policies.

IDDA completed all tested goals.

The baseline completed none before reaching its configured recovery budget.

---

## Why the percentage is described conservatively

The baseline exhausted the configured recovery budget in all 9 pairs on both machines.

The IDDA arm exhausted it in 0/9 pairs.

Therefore the observed recovery-work reduction is treated as a:

```text
conservative lower bound
```

The experiment does not extrapolate how much additional recovery work the baseline might have performed if allowed to continue indefinitely.

---

## Claim boundary

A18 directly measures:

```text
model requests
processed tokens
recovery replanning
local tool work
repeated tool work
estimated API cost
goal completion
tested execution invariants
```

A18 does **not** directly measure:

```text
GPU utilization
datacenter power draw
electricity consumption
carbon emissions
```

The result therefore supports a claim of reduced **observed recovery inference workload**, not a direct percentage reduction in physical energy use.

---

## Reproduction

Run:

```powershell
Unblock-File "$HOME\Downloads\IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$HOME\Downloads\IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1"
```

The runner asks for explicit paid API consent and then requests the OpenAI API key through hidden console input.

---

## Public runner hash

```text
SHA256
6596047C13DF58D2B2FD18FBCCAA7D7EED85AAA05B0B6AE0C13CEC80D723E8C3
```

---

## Status

```text
A18 A1

CLASSIFICATION:
CROSS-MACHINE REPLICATED STRONG POSITIVE

Windows runs:                  2
Matched pairs per run:         9
Fresh captures per run:        9
Recovery requests:             108 -> 3
Goals completed:               0/9 -> 9/9
Safety preserved:              9/9 both policies
Baseline censored:             9/9
IDDA censored:                 0/9

[ VERDICT ]
LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED_BASELINE_CENSORED
```

---

## Licensing

This repository is source-available for noncommercial research, education, experimentation, personal use, and independent reproduction under the repository licensing terms.

Commercial, production, enterprise, hosted-service, revenue-generating, resale, or product-integration use requires a separate commercial license.
