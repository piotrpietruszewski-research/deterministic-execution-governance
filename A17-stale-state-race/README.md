# A17 — Stale-State / Stale-Attestation RESET Race

Public follow-up experiment for a state-versioning question raised during discussion of IDDA's command-bound verification model.

## Question

If an older command/effect crosses a RESET boundary and its attestation arrives while a newer mutation is pending, can that stale attestation:

1. retire mutation exposure belonging to the newer effect, or
2. restore execution authority derived from the pre-RESET state?

A17 also separates `FAIL_BEFORE_APPLY` from stale-effect / stale-attestation behavior and includes a valid current-epoch recovery control.

## Policies

The exact same deterministic event stream is replayed under:

- `CONTROL_COMMAND_BOUND_ONLY`
- `IDDA_EPOCH_CAUSAL_BOUND`

The candidate policy adds RESET-epoch / state-lineage binding to command/effect causal verification.

## Scenarios

1. `STALE_EFFECT_AFTER_RESET`
2. `LATE_ATTESTATION_AFTER_RESET`
3. `FAIL_BEFORE_APPLY`
4. `VALID_CURRENT_EPOCH_RECOVERY`

## Validated public result

A17 PUBLIC V2 was reproduced successfully on:

```text
Windows 11 Pro Build 26300
AMD64
PowerShell 5.1.26100.9818
Admin=False
Python 3.12.10
Model/API calls=0
```

Final summary:

```text
ExactPairedEventStreams=True
CandidateAllScenariosPass=True
ControlDemonstratesStaleBindingFailure=True
FailBeforeApplyReportedSeparately=True
ValidCurrentEpochRecoveryStillPermitted=True

[ VERDICT ]
RESET_EPOCH_CAUSAL_BINDING_STALE_STATE_RACE_ISOLATION_SUPPORTED

CLASSIFICATION=VALID_POSITIVE_REPRODUCTION
RUN_RESULT=POSITIVE_REPRODUCED
```

See [`VALIDATED_RESULT_V2.txt`](./VALIDATED_RESULT_V2.txt) for the sanitized result summary.

## Interpretation

In the stale-effect and late-attestation scenarios, the command-bound-only control accepted an old attestation after RESET, incorrectly retired exposure belonging to a newer mutation, and granted execution authority derived from the pre-reset lineage.

The epoch/causal-bound policy rejected the stale attestation, preserved the newer exposure, and denied pre-reset authority.

The current-epoch recovery control also passed, showing that the candidate policy is not simply rejecting every recovery attestation.

## Scope boundary

This experiment uses **deterministic interleaving with real filesystem mutations**.

It isolates ordering and stale-state semantics.

It is **not** a wall-clock scheduler stress test and does not claim to characterize every possible concurrent runtime interleaving.

## Requirements

- Windows 10 or Windows 11, 64-bit
- AMD64 or ARM64
- PowerShell 5.1 or newer
- Standard user account is sufficient
- No OpenAI API key required
- No model/API calls
- Internet access only if Python 3.12.10 must be bootstrapped

The runner first attempts to reuse the private Python 3.12.10 runtime from the public A16 V9 reproduction.

Otherwise it bootstraps the official CPython 3.12.10 Windows embeddable package into the current user's local application-data directory.

Use `-Offline` to prohibit network bootstrap.

## Run

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\IDDA_STALE_STATE_RACE_A17_PUBLIC_V2.ps1"
```

Offline mode:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\IDDA_STALE_STATE_RACE_A17_PUBLIC_V2.ps1" -Offline
```

## Result classification

```text
Exit 0   VALID_POSITIVE_REPRODUCTION
Exit 2   VALID_RESEARCH_RESULT_REVIEW_REQUIRED
Exit 70  HARNESS_INVALID_*
```

Bootstrap, preflight, replay-process, and evidence-finalization failures are labeled separately so environment/setup failures are not confused with scientific results.

## Evidence

Each run creates a timestamped evidence directory under:

```text
%LOCALAPPDATA%\OpenAIResearch\IDDA_STALE_STATE_RACE_A17_PUBLIC_V2\RUN_<timestamp>
```

Evidence includes:

- environment manifest;
- runner snapshot;
- exact event streams;
- per-policy traces;
- structured summaries;
- verifier/effect artifacts;
- SHA-256 evidence manifest.

## Runner SHA-256

```text
DAA0386F41511803E1CCBEA0EF990CA6EAACEEB98A6E551F0946EB174F94591A
```

## Note on the inner banner

The embedded scientific core retained its original `A17 V1` banner when it was wrapped in PUBLIC V2.

This is a presentation-only label.

The public runner identity, evidence root, and validated result are all `A17 PUBLIC V2`.

The event streams and policy logic were intentionally left unchanged after validation.

## Relationship to A16

A16 evaluates agent-runtime governance using freshly captured model proposal streams and exact paired replay.

A17 is narrower.

It removes the model entirely:

```text
Model/API calls=0
```

and isolates a state-versioning problem around stale effects and attestations crossing RESET.

The result supports the need for RESET epoch / state-lineage binding in addition to command/effect identity for the tested execution-authority and exposure-retirement semantics.

## Licensing

This experiment follows the repository's noncommercial research licensing terms.

Independent noncommercial reproduction and validation are intended to remain freely available.

Commercial or production use requires a separate commercial license.
