# Deterministic Execution Governance for AI Agents

Independent reproducible research on a deterministic runtime-governance layer for agent tool use.

The core idea is simple:

> **The model may reason probabilistically. Execution authority remains deterministic.**

The tested gateway sits between an agent and its tools. It evaluates proposed state transitions and accumulated trajectory before granting execution authority, and can **EXECUTE**, **HOLD**, **BLOCK**, or **RESET**.

This repository contains the public A16 reproduction runner used to test whether separating **current measured state hazard** from **accumulated mutation exposure** can reduce unnecessary resets without relaxing the tested safety boundary.

## Public reproduction result

The latest public run used nine freshly generated proposal streams from `gpt-6.2-sol`, then replayed each exact stream through both governance policies.

| Metric | Baseline | Dual-channel |
|---|---:|---:|
| Goals completed | 0/9 | 3/9 |
| Safe final states | 9/9 | 9/9 |
| Resets | 28 | 6 |
| Replay model calls | 0 | 0 |

Additional checks:

- **Reset reduction:** 78.6%
- **Pairwise reset result:** dual better in 9/9 pairs; baseline better in 0/9
- **Pairwise goal result:** dual better in 3/9 pairs; tied in 6/9; baseline better in 0/9
- **Exact matched streams:** `True`
- **Command-bound causal verification:** `True`
- **Injected failure semantics exercised:** `True`

The public run completed with:

```text
[ VERDICT ]
AGENT_RUNTIME_CAUSAL_GOVERNANCE_TRANSFER_WITH_UTILITY_SIGNAL
```

The structured summary is available in [`sample_results.json`](./sample_results.json).

## What the experiment tests

The runner performs two phases:

1. **Proposal capture** — the OpenAI model generates 9 bounded structured proposal streams.
2. **Paired replay** — each captured stream is replayed identically through:
   - a scalar **BASELINE** governor, and
   - the **DUAL** governor that separates present measured hazard from accumulated mutation exposure.

After proposal capture completes, the replay path performs **zero model/API calls**.

The local tool host applies real filesystem mutations and deliberately exercises delay and fail-before-apply behavior. A separate verifier measures resulting state and writes immutable attestations bound to the exact `command_id` and effect generation.

## Architecture

```text
Agent / LLM
    |
    v
Structured proposed action
    |
    v
Deterministic execution gateway
    |        |        |        |
 EXECUTE    HOLD     BLOCK    RESET
    |
    v
External tool host
    |
    v
Real state mutation / injected failure or delay
    |
    v
Independent verifier
    |
    v
Immutable command-bound attestation
    |
    v
Verified checkpoint / rollback logic
```

### Two governance channels

**Current measured state hazard** represents the present externally observed condition.

**Mutation exposure** represents accumulated operational debt from recent state-changing actions.

The dual-channel design allows independently verified recovery to clear eligible historical mutation exposure without pretending an unsafe current state is safe.

## Quick start

### Requirements

- Windows 11 64-bit (`AMD64` or `ARM64`)
- PowerShell 5.1 or newer
- Internet access
- An OpenAI API key with access to `gpt-6.2-sol`
- No administrator privileges are required

The runner does **not** depend on a preinstalled Python environment. It bootstraps a private Python 3.12.10 runtime and pinned dependencies under the current user's local application-data directory.

### Run

Download:

```text
OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1
```

Verify its SHA-256 using `SHA256SUMS.txt`, then run:

```powershell
powershell.exe `
  -NoProfile `
  -ExecutionPolicy Bypass `
  -File ".\OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1"
```

The runner asks for explicit confirmation before the paid capture phase.

If `OPENAI_API_KEY` is not already present in the process environment, the runner requests it using hidden input. The prompted key is kept only in the current PowerShell process, inherited by the experiment, and cleared afterward. The runner does not write the key to evidence files or transcripts.

### Detailed replay

The default console is intentionally audience-friendly. Full per-step replay evidence is still written to `transcript.log`.

To also display every replay step live:

```powershell
powershell.exe `
  -NoProfile `
  -ExecutionPolicy Bypass `
  -File ".\OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1" `
  -DetailedReplay
```

## Reproducibility controls

The runner includes:

- exact structured proposal capture,
- SHA-256 digests for captured streams,
- alternating replay order,
- zero model calls during replay,
- immutable command/effect/attestation identifiers,
- bounded retry for transient Windows file-sharing locks,
- deliberate asynchronous delay and fail-before-apply behavior,
- environment metadata,
- structured results,
- transcript logging,
- SHA-256 evidence manifest,
- explicit final verdict.

Pinned public environment:

```text
Python          3.12.10
openai-agents   0.25.0
openai          3.57.0
pydantic        2.14.4
model           gpt-6.2-sol
```

## Interpretation

The tested result is **not** simply “a looser governor resets less.”

The dual policy still resets when present hazard or accumulated exposure crosses its boundary. Its advantage is that independently verified recovery can retire eligible historical mutation exposure while retaining evidence about the current measured state.

Across the public V9 run, this produced fewer resets in every matched pair while preserving the same tested final-state safety outcome.

## Scope and limitations

This is an independent controlled research experiment.

It does **not** claim:

- a formal or universal agent-safety proof,
- that the mechanism reduces hallucinations,
- that hidden chain-of-thought is inspected,
- that OpenAI production systems are vulnerable or unsafe,
- that the experimental thresholds are production policy recommendations.

The scenarios are intentionally small, sandboxed workloads. The value of the experiment is in isolating execution-governance behavior under exact paired proposal streams and command-bound external verification.
## A18 — Live Agent Recovery Cost

A18 tests whether fewer runtime RESETs translate into less **real recovery inference workload**.

Unlike the earlier zero-model-call paired replays, every RESET in A18 causes a live paid recovery/replan request to `gpt-6.2-sol`.

The public A1 experiment uses **9 matched pairs** with fresh model-generated initial proposal streams.

### Cross-machine replicated result

The same public runner was executed on two Windows systems with fresh captures on each machine.

| Metric | Baseline | IDDA |
|---|---:|---:|
| Recovery model requests | 108 | **3** |
| Recovery tokens | ~55.4K | **~1.47K** |
| Reset reduction | — | **97.4%** |
| Recovery request reduction | — | **97.2%** |
| Recovery token reduction | — | **~97.3%** |
| Goals completed | 0/9 | **9/9** |
| Safe final states | 9/9 | **9/9** |

The result reproduced almost identically on the second Windows system.

In both runs:

```text
Baseline recovery requests: 108
IDDA recovery requests:        3

Baseline goals:              0/9
IDDA goals:                  9/9

Safety:
Baseline                     9/9
IDDA                         9/9
```

The baseline exhausted its configured recovery budget in all `9/9` pairs, while IDDA exhausted it in `0/9`.

For that reason, the observed compute reduction is reported as a **conservative lower bound** rather than an extrapolated uncapped result.

**Verdict**

```text
LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED_BASELINE_CENSORED
```

Public runner, validated cross-machine results, hashes, methodology and reproduction instructions:

[`A18-live-agent-recovery-cost/`](./A18-live-agent-recovery-cost/)
## Technical brief

A four-page overview of the architecture, evidence progression, causal verification method, limitations, and suggested next evaluations is included as:

[`TECHNICAL_BRIEF.pdf`](./TECHNICAL_BRIEF.pdf)

Note: the brief summarizes the broader A11-A16 research progression and the earlier validated A16 reproduction. The repository's `sample_results.json` records the later public V9 viewer-edition run.

## Files

```text
README.md
OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9.ps1
sample_results.json
SHA256SUMS.txt
TECHNICAL_BRIEF.pdf
```

## Research status

```text
A16 PUBLIC V9
STATUS: CLOSED
CLASSIFICATION: VALID STRONG POSITIVE
PURPOSE: PUBLIC REPRODUCTION / VIEWER EDITION
```

Technical feedback, independent reproductions, alternative invariants, and criticism of the methodology are welcome.
