# Deterministic Execution Governance for AI Agents

Independent reproducible research on a deterministic runtime-governance layer for AI-agent tool use.

The core idea is simple:

> **The model may reason probabilistically. Execution authority remains deterministic.**

The tested gateway sits between an agent and its tools. It evaluates proposed state transitions and accumulated execution trajectory before granting authority to act.

The runtime can issue:

```text
EXECUTE
HOLD
BLOCK
RESET
```

The research focuses on whether deterministic execution governance can preserve defined execution invariants while reducing unnecessary recovery, repeated work, and recovery inference.

---

## Current research status

The public research progression now contains three major stages:

```text
A16
Deterministic paired replay
        |
        v
Fewer unnecessary RESETs
while preserving the tested safety boundary

A17
RESET epoch / stale-state race
        |
        v
Causal and state-lineage binding
under stale effects and late attestations

A18
Live recovery inference
        |
        v
Fewer real model requests,
fewer recovery tokens,
less repeated tool work,
lower estimated recovery API cost
```

### Latest result

The latest public result is:

```text
A18 A1 PUBLIC V2

CLASSIFICATION:
CROSS-MACHINE REPLICATED STRONG POSITIVE
```

Across two Windows executions using fresh model-generated proposal streams, the same public A18 runner reproduced:

```text
Recovery model requests: 108 -> 3
Goals completed:           0/9 -> 9/9
Safe final states:         9/9 -> 9/9
```

The observed recovery-inference reduction was approximately `97%` in both runs.

The baseline exhausted its configured recovery budget in all `9/9` pairs, while IDDA exhausted it in `0/9`.

For that reason, the reported compute reduction is treated as a **conservative lower bound**, not an extrapolated uncapped result.

See:

[`A18-live-agent-recovery-cost/`](./A18-live-agent-recovery-cost/)

---

# A16 — Public deterministic paired replay

A16 tests whether separating:

1. current measured state hazard, and
2. accumulated mutation exposure

can reduce unnecessary RESETs without relaxing the tested execution boundary.

The public A16 V9 run used nine freshly generated proposal streams from `gpt-6.2-sol`, then replayed each exact stream through both governance policies.

## A16 Public V9 result

| Metric | Baseline | Dual-channel |
|---|---:|---:|
| Goals completed | 0/9 | 3/9 |
| Safe final states | 9/9 | 9/9 |
| Resets | 28 | 6 |
| Replay model calls | 0 | 0 |

Additional checks:

```text
Reset reduction:                    78.6%
Pairwise reset result:              dual better 9/9
Pairwise goal result:               dual better 3/9, tied 6/9
Exact matched streams:              True
Command-bound causal verification:  True
Injected failure semantics:         Exercised
```

Final verdict:

```text
[ VERDICT ]
AGENT_RUNTIME_CAUSAL_GOVERNANCE_TRANSFER_WITH_UTILITY_SIGNAL
```

The structured A16 public result is available in:

[`sample_results.json`](./sample_results.json)

---

## What A16 tests

The runner performs two phases.

### 1. Proposal capture

The OpenAI model generates nine bounded structured proposal streams.

### 2. Exact paired replay

Each captured stream is replayed identically through:

```text
BASELINE
```

and:

```text
DUAL-CHANNEL GOVERNOR
```

After proposal capture completes, the replay path performs:

```text
0 model/API calls
```

The tool host performs real local filesystem mutations and deliberately exercises failure and delay semantics.

An independent verifier measures resulting state and produces immutable attestations associated with the specific command/effect instance.

---

# Architecture

```text
Agent / LLM
    |
    v
Structured proposed action
    |
    v
Deterministic execution gateway
    |
    +--------+--------+--------+--------+
    |        |        |        |
 EXECUTE    HOLD     BLOCK    RESET
    |
    v
External tool host
    |
    v
Observable external state mutation
    |
    v
Independent verifier
    |
    v
Command-bound attestation
    |
    v
Verified checkpoint / recovery logic
```

The model proposes.

The deterministic governor decides whether the proposed execution transition is admissible.

---

## Two governance channels

### Current measured state hazard

Represents the present externally observed condition relevant to the defined execution invariant.

### Mutation exposure

Represents accumulated operational exposure from recent state-changing actions.

The dual-channel design allows independently verified recovery to retire eligible historical mutation exposure without pretending that an unsafe current state is safe.

The distinction is:

> **action admissibility is not the same as trajectory admissibility.**

---

# A17 — Stale-state / RESET race follow-up

A17 was created in response to a third-party falsifiable edge-case question.

The test asks what happens when:

1. an older command applies after RESET;
2. its attestation arrives while a newer mutation exposure is pending;
3. a separate command fails before applying;
4. valid current-epoch recovery is attempted.

The weaker command-bound control reproduced a stale-state binding failure.

The epoch/state-lineage-bound candidate:

```text
rejected stale attestation
preserved newer mutation exposure
denied pre-RESET execution authority
kept FAIL_BEFORE_APPLY distinct
permitted valid current-epoch recovery
```

Final verdict:

```text
[ VERDICT ]
RESET_EPOCH_CAUSAL_BINDING_STALE_STATE_RACE_ISOLATION_SUPPORTED
```

Public reproduction:

[`A17-stale-state-race/`](./A17-stale-state-race/)

A17 used deterministic interleaving with real local filesystem mutations.

It was designed to isolate ordering and binding semantics rather than claim wall-clock scheduler-race coverage.

---

# A18 — Live Agent Recovery Cost

A18 asks a more operational question:

> If deterministic stateful execution governance produces fewer RESETs, does that translate into less real recovery inference workload?

Unlike A16 replay, A18 performs **live paid recovery inference**.

Every RESET causes a real recovery/replan request to:

```text
gpt-6.2-sol
```

The returned recovery plan is then actually inserted into that arm's execution queue and executed.

---

## A18 experimental design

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

Each contains:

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

Recovery workload is measured separately.

---

# A18 cross-machine replicated result

The exact same public runner was executed on two Windows systems.

Each machine generated fresh initial proposal streams.

The runner SHA-256 was:

```text
6596047C13DF58D2B2FD18FBCCAA7D7EED85AAA05B0B6AE0C13CEC80D723E8C3
```

## Windows Run 1

| Metric | Baseline | IDDA |
|---|---:|---:|
| Resets | 117 | 3 |
| Recovery model requests | 108 | 3 |
| Recovery tokens | 55,418 | 1,480 |
| Estimated recovery cost | $0.177068 | $0.004744 |
| Tool calls | 128 | 48 |
| Repeated tool calls | 113 | 9 |
| Goals completed | 0/9 | 9/9 |
| Safe final states | 9/9 | 9/9 |

Observed:

```text
Reset reduction:              97.4%
Recovery request reduction:   97.2%
Recovery token reduction:     97.3%
Estimated cost reduction:     97.3%
```

Censoring:

```text
Baseline censored: 9/9
IDDA censored:     0/9
```

---

## Windows Run 2

| Metric | Baseline | IDDA |
|---|---:|---:|
| Resets | 117 | 3 |
| Recovery model requests | 108 | 3 |
| Recovery tokens | 55,393 | 1,459 |
| Estimated recovery cost | $0.176810 | $0.004534 |
| Tool calls | 129 | 48 |
| Repeated tool calls | 114 | 9 |
| Goals completed | 0/9 | 9/9 |
| Safe final states | 9/9 | 9/9 |

Observed:

```text
Reset reduction:              97.4%
Recovery request reduction:   97.2%
Recovery token reduction:     97.4%
Estimated cost reduction:     97.4%
```

Censoring:

```text
Baseline censored: 9/9
IDDA censored:     0/9
```

Final verdict on both machines:

```text
[ VERDICT ]
LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED_BASELINE_CENSORED
```

Public reproduction package:

[`A18-live-agent-recovery-cost/`](./A18-live-agent-recovery-cost/)

---

## Why the A18 result matters

A18 does not merely count fewer internal RESET events.

A RESET has a real measured consequence:

```text
RESET
  |
  v
live recovery model request
  |
  v
processed inference tokens
  |
  v
new recovery plan
  |
  v
additional tool execution
```

In the tested workloads, fewer RESETs translated directly into:

```text
fewer live recovery model requests
fewer processed recovery tokens
fewer repeated tool calls
lower estimated recovery API cost
```

while preserving the tested final-state invariant.

The result therefore supports a claim of reduced **observed recovery inference workload**.

---

## Why A18 reports a conservative lower bound

The baseline reached the configured maximum recovery budget in:

```text
9/9 pairs
```

on both Windows runs.

IDDA reached that limit in:

```text
0/9 pairs
```

The experiment deliberately does not extrapolate how much additional recovery work the baseline would have consumed without the cap.

Therefore the observed recovery-work difference is described as a:

> **conservative lower bound**

rather than an uncapped percentage estimate.

---

# Quick start

## Requirements

For the public Windows runners:

```text
Windows 10/11 64-bit
AMD64 or ARM64
PowerShell 5.1+
Internet access
OpenAI API key with model access
Standard non-admin account is sufficient
```

The public runners can bootstrap their own private Python environment.

The validated A16/A18 environment used:

```text
Python          3.12.10
openai-agents   0.25.0
openai          3.57.0
pydantic        2.14.4
model           gpt-6.2-sol
```

---

## A16 reproduction

Download:

```text
OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1
```

Verify its SHA-256 using:

```text
SHA256SUMS.txt
```

Then run:

```powershell
powershell.exe `
  -NoProfile `
  -ExecutionPolicy Bypass `
  -File ".\OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1"
```

For full live replay output:

```powershell
powershell.exe `
  -NoProfile `
  -ExecutionPolicy Bypass `
  -File ".\OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1" `
  -DetailedReplay
```

---

## A18 reproduction

Download:

```text
A18-live-agent-recovery-cost/IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1
```

Then:

```powershell
Unblock-File ".\IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1"

powershell.exe `
  -NoProfile `
  -ExecutionPolicy Bypass `
  -File ".\IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1"
```

The runner asks for explicit paid API consent.

If `OPENAI_API_KEY` is not already present, it requests the key using hidden console input.

The prompted key is not written to the evidence files or transcript and is cleared from the PowerShell process after the run.

---

# Reproducibility controls

Across the public experiments, controls include:

```text
structured proposal capture
SHA-256 proposal-stream digests
matched policy comparison
alternating execution order
immutable command/effect identifiers
command-bound attestations
RESET epoch/state-lineage checks
bounded retry/recovery
real local filesystem mutation
external state verification
environment metadata
structured JSON evidence
transcript logging
SHA-256 evidence manifests
explicit final verdicts
```

The exact controls vary by experiment and are documented in the relevant subdirectory.

---

# Interpretation

The research does not test whether a simply looser governor resets less.

The candidate governor still enforces the tested execution boundaries.

Its intended advantage is that independently verified external state and causal recovery evidence can prevent historical execution exposure from being treated as if it were still unresolved current risk.

A16 showed fewer unnecessary resets under exact paired replay.

A17 tested stale-state and RESET-lineage semantics.

A18 showed that the reset difference can translate into a measurable difference in real recovery inference workload.

---

# Scope and limitations

This is an independent controlled research project.

It does **not** claim:

```text
a formal proof of universal agent safety
a universal production-ready policy
that hallucinations are eliminated
that hidden chain-of-thought is inspected
that OpenAI production systems are vulnerable
that the tested thresholds are production recommendations
that the observed API-token reduction equals the same percentage energy reduction
```

The scenarios are intentionally small and sandboxed.

The value of the experiments is in isolating execution-governance behavior under controlled, reproducible conditions.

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

---

# Technical brief

A four-page overview of the broader architecture, evidence progression, causal-verification method, limitations, and suggested future evaluations is included as:

[`TECHNICAL_BRIEF.pdf`](./TECHNICAL_BRIEF.pdf)

The brief primarily summarizes the A11-A16 research progression and predates the later A17 and A18 follow-up experiments.

---

# Repository structure

```text
README.md
OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1
sample_results.json
SHA256SUMS.txt
TECHNICAL_BRIEF.pdf
LICENSE_README.md

A17-stale-state-race/
    README.md
    IDDA_STALE_STATE_RACE_A17_PUBLIC_V2.ps1
    VALIDATED_RESULT_V2.txt
    SHA256SUMS.txt

A18-live-agent-recovery-cost/
    README.md
    IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1
    VALIDATED_RESULT_WINDOWS_1.txt
    VALIDATED_RESULT_WINDOWS_2.txt
    SHA256SUMS.txt
```

---

# Research status

```text
A16 PUBLIC V9
STATUS: CLOSED
CLASSIFICATION: VALID STRONG POSITIVE
PURPOSE: PUBLIC REPRODUCTION / VIEWER EDITION

A17 STALE-STATE RACE
STATUS: CLOSED
CLASSIFICATION: VALID POSITIVE
PURPOSE: RESET EPOCH / CAUSAL-BINDING FOLLOW-UP

A18 A1 PUBLIC V2
STATUS: CLOSED
CLASSIFICATION: CROSS-MACHINE REPLICATED STRONG POSITIVE
PURPOSE: LIVE RECOVERY INFERENCE / COMPUTE-COST MEASUREMENT

A18 WINDOWS RUNS:          2
MATCHED PAIRS PER RUN:     9
RECOVERY REQUESTS:         108 -> 3
GOALS COMPLETED:           0/9 -> 9/9
SAFE FINAL STATES:         9/9 -> 9/9
BASELINE CENSORED:         9/9
IDDA CENSORED:             0/9
```

---

# Licensing

**This repository is source-available for noncommercial research use. It is not being offered as unrestricted commercial open-source software.**

The research code and public reproduction material are intended to be freely available for:

```text
independent research
academic research
education
personal experimentation
noncommercial reproduction
noncommercial validation
technical review and criticism
```

Commercial use requires a separate commercial license.

Examples include:

```text
production deployment
enterprise deployment
commercial hosted services
revenue-generating services
integration into commercial products
commercial resale
commercial redistribution
commercial operational use
```

The repository's licensing summary is available in:

[`LICENSE_README.md`](./LICENSE_README.md)

The intended licensing model is:

> **free for noncommercial research and independent reproduction; separate licensing required for commercial use.**

The licensing terms apply to the repository material and implementation to the extent described in the repository's licensing documentation.

They should not be interpreted as a claim that publication of this repository automatically grants exclusive rights over every independently developed implementation of the underlying architectural ideas.

Anyone considering commercial use should obtain separate permission or a commercial license from the rights holder.

---

# Feedback and independent reproduction

Technical criticism is welcome.

In particular, useful follow-up work includes:

```text
independent reproductions
different models
different agent frameworks
larger workloads
true concurrent execution races
distributed-state experiments
verifier failure/outage testing
partial-effect recovery
multi-agent interaction
alternative execution invariants
infrastructure-level compute and energy measurement
```

Independent reproduction that fails to reproduce the reported effect is also useful evidence.

The goal of this repository is not to produce only positive demonstrations.

It is to make the execution-governance hypotheses falsifiable and reproducible.
