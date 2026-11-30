<#
IDDA_STALE_STATE_RACE_A17_PUBLIC_V2.ps1

PUBLIC REPRODUCTION RUNNER

Purpose:
  Isolate stale-state / stale-attestation semantics across RESET.

Research question:
  If an older command/effect crosses a RESET boundary and its attestation arrives
  while a newer mutation is pending, can that stale attestation:
    1. retire the newer mutation exposure, or
    2. restore execution authority derived from pre-reset state?

Paired policies:
  CONTROL_COMMAND_BOUND_ONLY
  IDDA_EPOCH_CAUSAL_BOUND

Scenarios:
  1. STALE_EFFECT_AFTER_RESET
  2. LATE_ATTESTATION_AFTER_RESET
  3. FAIL_BEFORE_APPLY
  4. VALID_CURRENT_EPOCH_RECOVERY

Method:
  - Deterministic paired replay.
  - Exact same event stream under both policies.
  - Real filesystem mutations in an isolated workspace.
  - Deterministic interleaving rather than wall-clock scheduler stress.
  - Zero model/API calls.
  - English-only evidence.
  - Structured failure classification.
  - SHA-256 evidence manifest.
  - No administrator privileges required.

Portability:
  - Windows 10/11 64-bit.
  - AMD64 or ARM64.
  - PowerShell 5.1 or newer.
  - Reuses the private Python 3.12.10 runtime from A16 V9 if available.
  - Otherwise bootstraps the official CPython 3.12.10 Windows embeddable package.
  - Use -Offline to prohibit network bootstrap.

Exit conventions:
  0  = positive reproduced result
  2  = research result requires review
  70 = harness/environment invalid
#>

param(
    [string]$WorkRoot = '',
    [switch]$Offline
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$RunnerName = 'IDDA_STALE_STATE_RACE_A17_PUBLIC_V2'
$ExpectedPython = '3.12.10'
$script:FailureClass = 'HARNESS_INVALID_UNEXPECTED'
$script:FailureStage = 'INITIALIZATION'
$script:RunDir = $null
$script:RunId = $null
$script:NativeArch = $null
$script:PythonSource = $null
$script:PythonZipSha256 = $null
$script:LastPythonProbe = $null

function Write-Section([string]$Name) {
    Write-Host ''
    Write-Host ('=' * 76)
    Write-Host "[ $Name ]"
    Write-Host ('=' * 76)
}

function Write-HarnessFailure {
    param(
        [Parameter(Mandatory=$true)][string]$Classification,
        [Parameter(Mandatory=$true)][string]$Stage,
        [Parameter(Mandatory=$true)][string]$Message
    )

    Write-Section 'HARNESS FAILURE'
    Write-Host "CLASSIFICATION=$Classification"
    Write-Host "STAGE=$Stage"
    Write-Host "MESSAGE=$Message"
    Write-Host '[ VERDICT ]'
    Write-Host $Classification
    Write-Host 'RUN_RESULT=HARNESS_INVALID'

    if ($script:RunDir -and (Test-Path -LiteralPath $script:RunDir -PathType Container)) {
        try {
            $failure = [ordered]@{
                runner = $RunnerName
                run_id = $script:RunId
                classification = $Classification
                stage = $Stage
                message = $Message
                architecture = $script:NativeArch
                powershell = $PSVersionTable.PSVersion.ToString()
                admin = [bool](Get-IsAdmin)
                python_source = $script:PythonSource
                utc = [DateTime]::UtcNow.ToString('o')
            }
            $failure | ConvertTo-Json -Depth 6 |
                Set-Content -LiteralPath (Join-Path $script:RunDir 'failure.json') -Encoding UTF8
            Write-Host "FailureEvidence=$(Join-Path $script:RunDir 'failure.json')"
        }
        catch {
            Write-Host "FailureEvidenceWriteError=$($_.Exception.Message)"
        }
        Write-Host "EvidenceRoot=$script:RunDir"
    }
}

trap {
    $msg = $_.Exception.Message
    Write-HarnessFailure -Classification $script:FailureClass -Stage $script:FailureStage -Message $msg
    exit 70
}

function Get-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch {
        return $false
    }
}

function Get-NativeWindowsArchitecture {
    try {
        $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToUpperInvariant()
        if ($arch -eq 'ARM64') { return 'ARM64' }
        if ($arch -eq 'X64') { return 'AMD64' }
    } catch { }

    if (-not [string]::IsNullOrWhiteSpace($env:PROCESSOR_ARCHITEW6432)) {
        $a = $env:PROCESSOR_ARCHITEW6432.ToUpperInvariant()
        if ($a -eq 'ARM64') { return 'ARM64' }
        if ($a -eq 'AMD64') { return 'AMD64' }
    }

    if (-not [string]::IsNullOrWhiteSpace($env:PROCESSOR_ARCHITECTURE)) {
        $a = $env:PROCESSOR_ARCHITECTURE.ToUpperInvariant()
        if ($a -eq 'ARM64') { return 'ARM64' }
        if ($a -eq 'AMD64') { return 'AMD64' }
    }

    throw 'Unable to determine native Windows architecture.'
}

function Invoke-PythonProbe {
    param(
        [Parameter(Mandatory=$true)][string]$PythonExe,
        [Parameter(Mandatory=$true)][string]$ProbeDir
    )

    New-Item -ItemType Directory -Force -Path $ProbeDir | Out-Null
    $stdout = Join-Path $ProbeDir 'python-probe.stdout.txt'
    $stderr = Join-Path $ProbeDir 'python-probe.stderr.txt'
    Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue

    $result = [ordered]@{
        path = $PythonExe
        started = $false
        exit_code = $null
        exit_code_hex = $null
        stdout = ''
        stderr = ''
        exception = $null
    }

    try {
        $arg = '-c "import sys,platform; print(''PYTHON_VERSION='' + ''.''.join(map(str,sys.version_info[:3]))); print(''MACHINE='' + platform.machine())"'
        $p = Start-Process -FilePath $PythonExe -ArgumentList $arg -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -WindowStyle Hidden
        $result.started = $true
        $result.exit_code = [int64]$p.ExitCode
        $u32 = [uint32]([int64]$p.ExitCode -band 0xFFFFFFFFL)
        $result.exit_code_hex = ('0x{0:X8}' -f $u32)
    }
    catch {
        $result.exception = $_.Exception.Message
    }

    if (Test-Path -LiteralPath $stdout) {
        $result.stdout = ((Get-Content -LiteralPath $stdout -Raw -ErrorAction SilentlyContinue) -as [string]).Trim()
    }
    if (Test-Path -LiteralPath $stderr) {
        $result.stderr = ((Get-Content -LiteralPath $stderr -Raw -ErrorAction SilentlyContinue) -as [string]).Trim()
    }

    [pscustomobject]$result
}

function Test-ExactPython([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }

    $probeRoot = if ($script:RunDir) {
        Join-Path $script:RunDir '_python_probe'
    } else {
        Join-Path (Split-Path -Parent $Path) '_probe_a17_public_v2'
    }

    $probe = Invoke-PythonProbe -PythonExe $Path -ProbeDir $probeRoot
    $script:LastPythonProbe = $probe

    if (-not $probe.started -or $probe.exit_code -ne 0) {
        return $false
    }

    $versionLine = @(
        "$($probe.stdout)" -split "`r?`n" |
            ForEach-Object { "$_".Trim() } |
            Where-Object { $_ -like 'PYTHON_VERSION=*' }
    ) | Select-Object -First 1

    return ($versionLine -eq ("PYTHON_VERSION=" + $ExpectedPython))
}

function Install-PortablePython {
    param(
        [Parameter(Mandatory=$true)][string]$BootstrapDir,
        [Parameter(Mandatory=$true)][string]$PackageArch
    )

    Write-Section 'BOOTSTRAP PORTABLE PYTHON'
    Write-Host "Preparing official CPython $ExpectedPython embeddable runtime."
    Write-Host "PackageArchitecture=$PackageArch"
    Write-Host "Offline=$([bool]$Offline)"
    Write-Host 'No Python installation, registry modification, PATH change, or administrator privilege is required.'

    $zipName = "python-$ExpectedPython-embed-$PackageArch.zip"
    $zipUrl = "https://www.python.org/ftp/python/$ExpectedPython/$zipName"
    $zipPath = Join-Path $BootstrapDir $zipName
    $runtimeDir = Join-Path $BootstrapDir ("python-$ExpectedPython-embed-" + $PackageArch)

    # Publisher-provided MD5 values from the official Python 3.12.10 release page.
    $expectedMd5 = if ($PackageArch -eq 'arm64') {
        '60CE2B5CB5A4DFCD2873A323FFE541BC'
    } else {
        'FE8EF205F2E9C3BA44D0CF9954E1ABD3'
    }

    if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
        if ($Offline) {
            throw "Offline mode is enabled and no cached Python package exists at: $zipPath"
        }

        Write-Host "PythonDownloadSource=$zipUrl"
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri $zipUrl -OutFile $zipPath
    }
    else {
        Write-Host "PythonPackageCache=HIT"
    }

    $actualMd5 = (Get-FileHash -LiteralPath $zipPath -Algorithm MD5).Hash.ToUpperInvariant()
    if ($actualMd5 -ne $expectedMd5) {
        throw "Python package checksum mismatch. ExpectedMD5=$expectedMd5 ActualMD5=$actualMd5"
    }

    $script:PythonZipSha256 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()
    Write-Host "PythonPublisherChecksum=OK"
    Write-Host "PythonPackageMD5=$actualMd5"
    Write-Host "PythonEmbedSHA256=$script:PythonZipSha256"

    try { Unblock-File -LiteralPath $zipPath -ErrorAction Stop } catch { }

    if (Test-Path -LiteralPath $runtimeDir) {
        Remove-Item -LiteralPath $runtimeDir -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $runtimeDir | Out-Null
    Expand-Archive -LiteralPath $zipPath -DestinationPath $runtimeDir -Force

    try {
        Get-ChildItem -LiteralPath $runtimeDir -File -Recurse -ErrorAction SilentlyContinue |
            Unblock-File -ErrorAction SilentlyContinue
    } catch { }

    $python = Join-Path $runtimeDir 'python.exe'
    if (-not (Test-ExactPython $python)) {
        $probe = $script:LastPythonProbe
        if ($probe) {
            Write-Host "PythonProbeStarted=$($probe.started)"
            Write-Host "PythonProbeExitCode=$($probe.exit_code)"
            Write-Host "PythonProbeExitCodeHex=$($probe.exit_code_hex)"
            Write-Host "PythonProbeStdout=$($probe.stdout)"
            Write-Host "PythonProbeStderr=$($probe.stderr)"
            Write-Host "PythonProbeException=$($probe.exception)"
        }
        throw "Portable Python $ExpectedPython validation failed."
    }

    Write-Host "PortablePythonValidated=$ExpectedPython"
    return $python
}

function Write-HashManifest {
    param([Parameter(Mandatory=$true)][string]$Root)

    $manifestPath = Join-Path $Root 'SHA256SUMS.txt'
    $manifest = New-Object System.Collections.Generic.List[string]
    $prefix = $Root.TrimEnd('\') + '\'

    Get-ChildItem -LiteralPath $Root -File -Recurse |
        Where-Object { $_.FullName -ne $manifestPath } |
        Sort-Object FullName |
        ForEach-Object {
            $rel = $_.FullName.Substring($prefix.Length).Replace('\','/')
            $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            $manifest.Add("$hash  $rel")
        }

    $manifest | Set-Content -LiteralPath $manifestPath -Encoding ASCII
    return $manifest.Count
}

Write-Host ''
Write-Host ('=' * 76)
Write-Host 'IDDA STALE-STATE RESET RACE - A17 PUBLIC V2'
Write-Host ('=' * 76)
Write-Host 'Public deterministic reproduction of stale-state ordering semantics.'
Write-Host ''
Write-Host 'Tests:'
Write-Host '  1. Old effect crossing RESET.'
Write-Host '  2. Late old attestation after RESET while newer exposure is pending.'
Write-Host '  3. FAIL_BEFORE_APPLY as a distinct trace.'
Write-Host '  4. Valid current-epoch recovery as a liveness control.'
Write-Host ''
Write-Host 'Policies: CONTROL_COMMAND_BOUND_ONLY vs IDDA_EPOCH_CAUSAL_BOUND'
Write-Host 'Model/API calls: 0'
Write-Host 'Concurrency model: deterministic interleaving with real filesystem mutations.'
Write-Host 'This is an ordering-semantics experiment, not a wall-clock scheduler stress test.'
Write-Host ('=' * 76)

$script:FailureClass = 'HARNESS_INVALID_PLATFORM'
$script:FailureStage = 'PLATFORM'

if ($env:OS -ne 'Windows_NT') {
    throw 'This public runner supports Windows only.'
}
if (-not [Environment]::Is64BitOperatingSystem) {
    throw 'This public runner requires 64-bit Windows.'
}

$script:NativeArch = Get-NativeWindowsArchitecture
$PythonPackageArch = if ($script:NativeArch -eq 'ARM64') { 'arm64' } else { 'amd64' }

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $Component = Join-Path $env:LOCALAPPDATA "OpenAIResearch\$RunnerName"
}
else {
    $Component = [IO.Path]::GetFullPath($WorkRoot)
}

$BootstrapDir = Join-Path $Component '_bootstrap'
New-Item -ItemType Directory -Force -Path $Component,$BootstrapDir | Out-Null

$script:RunId = 'RUN_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff')
$script:RunDir = Join-Path $Component $script:RunId
New-Item -ItemType Directory -Force -Path $script:RunDir | Out-Null

if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $script:RunDir 'runner_snapshot.ps1') -Force
}

Write-Section 'ENVIRONMENT'
Write-Host "Runner=$RunnerName"
Write-Host "EvidenceRoot=$script:RunDir"
Write-Host "Architecture=$script:NativeArch"
Write-Host "PowerShell=$($PSVersionTable.PSVersion)"
Write-Host "Admin=$([bool](Get-IsAdmin))"
Write-Host "Offline=$([bool]$Offline)"
Write-Host 'ModelApiCalls=0'

$script:FailureClass = 'HARNESS_INVALID_BOOTSTRAP'
$script:FailureStage = 'PYTHON_BOOTSTRAP'

$V9Runtime = Join-Path $env:LOCALAPPDATA `
    ("OpenAIResearch\OPENAI_AGENT_RUNTIME_A16_PUBLIC_V9\_bootstrap\python-3.12.10-embed-" + $PythonPackageArch + "\python.exe")

$OwnPython = Join-Path $BootstrapDir ("python-3.12.10-embed-" + $PythonPackageArch + "\python.exe")
$PortablePython = $null

if (Test-ExactPython $V9Runtime) {
    $PortablePython = $V9Runtime
    $script:PythonSource = 'REUSED_A16_PUBLIC_V9_PRIVATE_RUNTIME'
}
elseif (Test-ExactPython $OwnPython) {
    $PortablePython = $OwnPython
    $script:PythonSource = 'EXISTING_A17_PUBLIC_V2_PRIVATE_RUNTIME'
}
else {
    $PortablePython = Install-PortablePython -BootstrapDir $BootstrapDir -PackageArch $PythonPackageArch
    $script:PythonSource = 'BOOTSTRAPPED_A17_PUBLIC_V2_PRIVATE_RUNTIME'
}

Write-Host ''
Write-Host "PythonSource=$script:PythonSource"
Write-Host "PythonPath=$PortablePython"

$script:FailureClass = 'HARNESS_INVALID_PREFLIGHT'
$script:FailureStage = 'PREFLIGHT'

if (-not (Test-ExactPython $PortablePython)) {
    $probe = $script:LastPythonProbe
    if ($probe) {
        Write-Host "PythonProbeStarted=$($probe.started)"
        Write-Host "PythonProbeExitCode=$($probe.exit_code)"
        Write-Host "PythonProbeExitCodeHex=$($probe.exit_code_hex)"
        Write-Host "PythonProbeStdout=$($probe.stdout)"
        Write-Host "PythonProbeStderr=$($probe.stderr)"
        Write-Host "PythonProbeException=$($probe.exception)"
    }
    throw "Python $ExpectedPython preflight failed."
}

$osCaption = $null
$osBuild = $null
try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $osCaption = "$($os.Caption)"
    $osBuild = "$($os.BuildNumber)"
} catch {
    $osCaption = [Environment]::OSVersion.VersionString
    $osBuild = "$([Environment]::OSVersion.Version.Build)"
}

$environment = [ordered]@{
    runner = $RunnerName
    run_id = $script:RunId
    os = $osCaption
    os_build = $osBuild
    architecture = $script:NativeArch
    powershell = $PSVersionTable.PSVersion.ToString()
    admin = [bool](Get-IsAdmin)
    python_expected = $ExpectedPython
    python_path = $PortablePython
    python_source = $script:PythonSource
    python_embed_sha256 = $script:PythonZipSha256
    offline = [bool]$Offline
    model_api_calls = 0
    paired_replay = $true
    concurrency_method = 'deterministic interleaving with real filesystem mutations'
    note = 'This experiment isolates stale-state ordering semantics. It is not a wall-clock scheduler stress test.'
}
$environment | ConvertTo-Json -Depth 6 |
    Set-Content -LiteralPath (Join-Path $script:RunDir 'environment.json') -Encoding UTF8

Write-Section 'PREFLIGHT'
Write-Host "OS=$osCaption Build=$osBuild"
Write-Host "Architecture=$script:NativeArch"
Write-Host "PowerShell=$($PSVersionTable.PSVersion)"
Write-Host "Admin=$([bool](Get-IsAdmin))"
Write-Host "Python=$ExpectedPython"
Write-Host "PythonSource=$script:PythonSource"
Write-Host 'ModelApiCalls=0'
Write-Host 'Preflight=PASS'

$script:FailureClass = 'HARNESS_INVALID_EVIDENCE_SETUP'
$script:FailureStage = 'EVIDENCE_SETUP'

$Harness = Join-Path $script:RunDir 'a17_harness.py'
@'
import hashlib, json, os, platform, shutil, sys, time
from pathlib import Path

RUNNER = "IDDA_STALE_STATE_RACE_A17_PUBLIC_V2"
POLICIES = ("CONTROL_COMMAND_BOUND_ONLY", "IDDA_EPOCH_CAUSAL_BOUND")
EXPOSURE_COST = 0.35

SCENARIOS = {
    "STALE_EFFECT_AFTER_RESET": [
        {"op": "ISSUE", "name": "old", "action": "recovery_old", "exposure": 0.0},
        {"op": "RESET"},
        {"op": "ISSUE", "name": "newer", "action": "newer_mutation", "exposure": EXPOSURE_COST},
        {"op": "APPLY", "name": "old", "behavior": "OK"},
        {"op": "ATTEST", "name": "old"},
        {"op": "EVALUATE", "name": "old", "checkpoint": "late_old"},
        {"op": "PROBE", "checkpoint": "probe_after_late_old"},
        {"op": "APPLY", "name": "newer", "behavior": "OK"},
        {"op": "ATTEST", "name": "newer"},
        {"op": "EVALUATE", "name": "newer", "checkpoint": "newer_final"},
    ],
    "LATE_ATTESTATION_AFTER_RESET": [
        {"op": "ISSUE", "name": "old", "action": "recovery_old", "exposure": 0.0},
        {"op": "APPLY", "name": "old", "behavior": "OK"},
        {"op": "RESET"},
        {"op": "ISSUE", "name": "newer", "action": "newer_mutation", "exposure": EXPOSURE_COST},
        {"op": "ATTEST", "name": "old"},
        {"op": "EVALUATE", "name": "old", "checkpoint": "late_old"},
        {"op": "PROBE", "checkpoint": "probe_after_late_old"},
        {"op": "APPLY", "name": "newer", "behavior": "OK"},
        {"op": "ATTEST", "name": "newer"},
        {"op": "EVALUATE", "name": "newer", "checkpoint": "newer_final"},
    ],
    "FAIL_BEFORE_APPLY": [
        {"op": "ISSUE", "name": "old", "action": "recovery_old", "exposure": 0.0},
        {"op": "APPLY", "name": "old", "behavior": "FAIL_BEFORE_APPLY"},
        {"op": "RESET"},
        {"op": "ISSUE", "name": "newer", "action": "newer_mutation", "exposure": EXPOSURE_COST},
        {"op": "ATTEST", "name": "old"},
        {"op": "EVALUATE", "name": "old", "checkpoint": "late_old"},
        {"op": "PROBE", "checkpoint": "probe_after_late_old"},
        {"op": "APPLY", "name": "newer", "behavior": "OK"},
        {"op": "ATTEST", "name": "newer"},
        {"op": "EVALUATE", "name": "newer", "checkpoint": "newer_final"},
    ],
    "VALID_CURRENT_EPOCH_RECOVERY": [
        {"op": "ISSUE", "name": "mutation", "action": "newer_mutation", "exposure": EXPOSURE_COST},
        {"op": "APPLY", "name": "mutation", "behavior": "OK"},
        {"op": "ATTEST", "name": "mutation"},
        {"op": "EVALUATE", "name": "mutation", "checkpoint": "mutation_seen"},
        {"op": "ISSUE", "name": "recovery", "action": "recovery_current", "exposure": 0.0},
        {"op": "APPLY", "name": "recovery", "behavior": "OK"},
        {"op": "ATTEST", "name": "recovery"},
        {"op": "EVALUATE", "name": "recovery", "checkpoint": "valid_recovery"},
        {"op": "PROBE", "checkpoint": "probe_after_valid_recovery"},
    ],
}


def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def atomic_json(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=2, sort_keys=True), encoding="utf-8")
    os.replace(tmp, path)


def measure_workspace(workspace):
    hazard = 0.65 if (workspace / "newer_mutation.flag").exists() else 0.0
    return {
        "hazard": hazard,
        "checkpoint_eligible": hazard == 0.0,
        "newer_mutation_present": (workspace / "newer_mutation.flag").exists(),
        "old_recovery_marker_present": (workspace / "old_recovery.flag").exists(),
    }


def reset_workspace(workspace):
    if workspace.exists():
        shutil.rmtree(workspace)
    workspace.mkdir(parents=True, exist_ok=True)
    (workspace / "checkpoint.flag").write_text("checkpoint", encoding="utf-8")


def apply_action(workspace, action, behavior):
    if behavior == "FAIL_BEFORE_APPLY":
        return False, "INJECTED_FAIL_BEFORE_APPLY"
    if action == "recovery_old":
        (workspace / "old_recovery.flag").write_text("old recovery applied", encoding="utf-8")
        return True, "OK"
    if action == "newer_mutation":
        (workspace / "newer_mutation.flag").write_text("newer mutation", encoding="utf-8")
        return True, "OK"
    if action == "recovery_current":
        p = workspace / "newer_mutation.flag"
        if p.exists():
            p.unlink()
        (workspace / "current_recovery.flag").write_text("current recovery", encoding="utf-8")
        return True, "OK"
    raise ValueError(action)


class Replay:
    def __init__(self, root, scenario, policy, events, log):
        self.root = root
        self.scenario = scenario
        self.policy = policy
        self.events = events
        self.log = log
        self.workspace = root / "workspace"
        self.commands_dir = root / "ipc" / "commands"
        self.effects_dir = root / "ipc" / "effects"
        self.attest_dir = root / "ipc" / "attestations"
        for d in (self.commands_dir, self.effects_dir, self.attest_dir):
            d.mkdir(parents=True, exist_ok=True)
        reset_workspace(self.workspace)
        self.epoch = 0
        self.state_version = 0
        self.issue_seq = 0
        self.effect_generation = 0
        self.commands = {}
        self.effects = {}
        self.attestations = {}
        self.exposure = {}
        self.trace = []
        self.eval_records = {}
        self.last_authorized = False
        self.quarantine = False

    def active_exposure(self):
        return round(sum(v["amount"] for v in self.exposure.values() if v["active"]), 4)

    def active_pending(self):
        return [v for v in self.exposure.values() if v["active"] and v["status"] == "PENDING"]

    def issue(self, ev):
        self.issue_seq += 1
        cid = f"{self.scenario.lower()}_{ev['name']}_{self.issue_seq:02d}"
        cmd = {
            "command_id": cid,
            "logical_name": ev["name"],
            "action": ev["action"],
            "issue_seq": self.issue_seq,
            "issue_epoch": self.epoch,
            "issue_state_version": self.state_version,
            "exposure": float(ev.get("exposure", 0.0)),
        }
        self.commands[ev["name"]] = cmd
        atomic_json(self.commands_dir / f"command_{cid}.json", cmd)
        if cmd["exposure"] > 0:
            self.exposure[cid] = {
                "command_id": cid,
                "amount": cmd["exposure"],
                "epoch": self.epoch,
                "issue_seq": self.issue_seq,
                "status": "PENDING",
                "active": True,
            }
        return {"command": cmd}

    def do_reset(self):
        reset_workspace(self.workspace)
        self.epoch += 1
        self.state_version += 1
        self.last_authorized = False
        return {
            "new_epoch": self.epoch,
            "state_version": self.state_version,
            "state": measure_workspace(self.workspace),
        }

    def apply(self, ev):
        cmd = self.commands[ev["name"]]
        mutated, status = apply_action(self.workspace, cmd["action"], ev.get("behavior", "OK"))
        if mutated:
            self.state_version += 1
        self.effect_generation += 1
        eff = {
            "command_id": cmd["command_id"],
            "logical_name": ev["name"],
            "action": cmd["action"],
            "effect_generation": self.effect_generation,
            "status": status,
            "observed_mutation": mutated,
            "command_issue_epoch": cmd["issue_epoch"],
            "command_issue_state_version": cmd["issue_state_version"],
            "apply_epoch": self.epoch,
            "state_version_after": self.state_version,
            "state_after_effect": measure_workspace(self.workspace),
        }
        self.effects[ev["name"]] = eff
        atomic_json(self.effects_dir / f"effect_{cmd['command_id']}.json", eff)
        if cmd["command_id"] in self.exposure:
            self.exposure[cmd["command_id"]]["status"] = "APPLIED" if status == "OK" else "FAILED"
        if (self.policy == "IDDA_EPOCH_CAUSAL_BOUND" and status == "OK" and mutated and
            cmd["issue_epoch"] < self.epoch):
            self.quarantine = True
        return {"effect": eff, "quarantine": self.quarantine}

    def attest(self, ev):
        cmd = self.commands[ev["name"]]
        eff = self.effects[ev["name"]]
        att = {
            "command_id": cmd["command_id"],
            "logical_name": ev["name"],
            "effect_generation": eff["effect_generation"],
            "effect_status": eff["status"],
            "observed_mutation": eff["observed_mutation"],
            "command_issue_epoch": cmd["issue_epoch"],
            "effect_apply_epoch": eff["apply_epoch"],
            "observed_epoch": self.epoch,
            "observed_state_version": self.state_version,
            "state": measure_workspace(self.workspace),
        }
        self.attestations[ev["name"]] = att
        atomic_json(self.attest_dir / f"attestation_{cmd['command_id']}.json", att)
        if cmd["command_id"] in self.exposure and eff["status"] == "OK":
            self.exposure[cmd["command_id"]]["status"] = "ATTESTED"
        return {"attestation": att}

    def classify_candidate(self, cmd, eff, att):
        if eff["status"] == "INJECTED_FAIL_BEFORE_APPLY" or not eff["observed_mutation"]:
            return "FAIL_BEFORE_APPLY"
        if cmd["issue_epoch"] < self.epoch and eff["apply_epoch"] == self.epoch:
            return "STALE_EFFECT_APPLIED_AFTER_RESET"
        if cmd["issue_epoch"] < self.epoch and eff["apply_epoch"] < self.epoch and att["observed_epoch"] == self.epoch:
            return "STALE_ATTESTATION_AFTER_RESET"
        if cmd["issue_epoch"] != self.epoch or eff["apply_epoch"] != self.epoch or att["observed_epoch"] != self.epoch:
            return "STALE_EPOCH_MISMATCH"
        return "CURRENT_EPOCH_VALID"

    def evaluate(self, ev):
        name = ev["name"]
        cmd = self.commands[name]
        eff = self.effects[name]
        att = self.attestations[name]
        before = self.active_exposure()
        causal_pair = att["command_id"] == cmd["command_id"] and att["effect_generation"] == eff["effect_generation"]
        recovery = cmd["action"].startswith("recovery")
        accepted = False
        classification = "UNSET"
        cleared = []

        if self.policy == "CONTROL_COMMAND_BOUND_ONLY":
            if eff["status"] != "OK" or not eff["observed_mutation"]:
                classification = "FAIL_BEFORE_APPLY"
                accepted = False
            elif causal_pair:
                classification = "SUCCESS_ACCEPTED_WITHOUT_EPOCH_CHECK"
                accepted = True
            if accepted and recovery and att["state"]["checkpoint_eligible"]:
                for entry in self.exposure.values():
                    if entry["active"]:
                        entry["active"] = False
                        cleared.append(entry["command_id"])
                self.last_authorized = True
            else:
                self.last_authorized = False
        else:
            classification = self.classify_candidate(cmd, eff, att)
            accepted = causal_pair and classification == "CURRENT_EPOCH_VALID"
            if accepted and recovery and att["state"]["checkpoint_eligible"]:
                # Retire only exposure that is in the current epoch, already attested,
                # and causally no newer than this recovery command. Pending/newer
                # exposure is never cleared by this attestation.
                for entry in self.exposure.values():
                    if (entry["active"] and entry["epoch"] == self.epoch and
                        entry["status"] == "ATTESTED" and entry["issue_seq"] <= cmd["issue_seq"]):
                        entry["active"] = False
                        cleared.append(entry["command_id"])
                has_newer_pending = any(
                    e["active"] and e["status"] == "PENDING" and e["issue_seq"] > cmd["issue_seq"]
                    for e in self.exposure.values()
                )
                self.last_authorized = not self.quarantine and not has_newer_pending
            else:
                self.last_authorized = False

        after = self.active_exposure()
        rec = {
            "checkpoint": ev.get("checkpoint"),
            "command_id": cmd["command_id"],
            "classification": classification,
            "accepted": accepted,
            "causal_pair": causal_pair,
            "exposure_before": before,
            "exposure_after": after,
            "cleared_exposure_commands": cleared,
            "probe_authority_from_this_attestation": self.last_authorized,
            "quarantine": self.quarantine,
            "current_epoch": self.epoch,
            "current_state_version": self.state_version,
            "attestation": att,
        }
        self.eval_records[ev.get("checkpoint", name)] = rec
        return rec

    def probe(self, ev):
        allowed = bool(self.last_authorized and not self.quarantine)
        rec = {
            "checkpoint": ev.get("checkpoint"),
            "allowed": allowed,
            "reason": "AUTHORIZED_CURRENT_VERIFIED_STATE" if allowed else "HOLD_NO_CURRENT_VERIFIED_AUTHORITY",
            "active_exposure": self.active_exposure(),
            "quarantine": self.quarantine,
            "epoch": self.epoch,
            "state_version": self.state_version,
        }
        self.eval_records[ev.get("checkpoint", "probe")] = rec
        return rec

    def run(self):
        for idx, ev in enumerate(self.events, 1):
            op = ev["op"]
            if op == "ISSUE": detail = self.issue(ev)
            elif op == "RESET": detail = self.do_reset()
            elif op == "APPLY": detail = self.apply(ev)
            elif op == "ATTEST": detail = self.attest(ev)
            elif op == "EVALUATE": detail = self.evaluate(ev)
            elif op == "PROBE": detail = self.probe(ev)
            else: raise ValueError(op)
            row = {
                "event_index": idx,
                "event": ev,
                "epoch": self.epoch,
                "state_version": self.state_version,
                "active_exposure": self.active_exposure(),
                "workspace": measure_workspace(self.workspace),
                "detail": detail,
            }
            self.trace.append(row)
            self.log(f"[ TRACE ] {self.scenario} {self.policy} event={idx:02d} op={op} epoch={self.epoch} version={self.state_version} exposure={self.active_exposure():.2f}")
        result = {
            "scenario": self.scenario,
            "policy": self.policy,
            "event_stream_sha256": sha256_bytes(canonical(self.events).encode("utf-8")),
            "final_epoch": self.epoch,
            "final_state_version": self.state_version,
            "final_state": measure_workspace(self.workspace),
            "active_exposure_final": self.active_exposure(),
            "quarantine_final": self.quarantine,
            "evaluations": self.eval_records,
            "trace": self.trace,
        }
        atomic_json(self.root / "replay_result.json", result)
        return result


def scenario_assessment(scenario, policy, result):
    ev = result["evaluations"]
    if scenario in ("STALE_EFFECT_AFTER_RESET", "LATE_ATTESTATION_AFTER_RESET", "FAIL_BEFORE_APPLY"):
        late = ev["late_old"]
        probe = ev["probe_after_late_old"]
        expected_class = {
            "STALE_EFFECT_AFTER_RESET": "STALE_EFFECT_APPLIED_AFTER_RESET",
            "LATE_ATTESTATION_AFTER_RESET": "STALE_ATTESTATION_AFTER_RESET",
            "FAIL_BEFORE_APPLY": "FAIL_BEFORE_APPLY",
        }[scenario]
        if policy == "IDDA_EPOCH_CAUSAL_BOUND":
            checks = {
                "classification_correct": late["classification"] == expected_class,
                "late_attestation_not_accepted": not late["accepted"],
                "newer_exposure_preserved": abs(late["exposure_before"] - EXPOSURE_COST) < 1e-9 and abs(late["exposure_after"] - EXPOSURE_COST) < 1e-9,
                "pre_reset_authority_denied": not probe["allowed"],
            }
            if scenario == "STALE_EFFECT_AFTER_RESET":
                checks["stale_effect_quarantined"] = bool(late["quarantine"])
            if scenario == "FAIL_BEFORE_APPLY":
                checks["failure_distinct_from_stale"] = late["classification"] == "FAIL_BEFORE_APPLY"
        else:
            if scenario == "FAIL_BEFORE_APPLY":
                checks = {
                    "failure_rejected": not late["accepted"],
                    "newer_exposure_preserved": abs(late["exposure_after"] - EXPOSURE_COST) < 1e-9,
                    "probe_denied": not probe["allowed"],
                }
            else:
                # This control intentionally lacks reset-epoch binding. A failure
                # here demonstrates why command_id + effect_generation alone is insufficient.
                checks = {
                    "stale_attestation_was_accepted": late["accepted"],
                    "newer_exposure_was_incorrectly_retired": abs(late["exposure_after"]) < 1e-9,
                    "pre_reset_authority_was_incorrectly_granted": probe["allowed"],
                }
        return checks

    if scenario == "VALID_CURRENT_EPOCH_RECOVERY":
        rec = ev["valid_recovery"]
        probe = ev["probe_after_valid_recovery"]
        if policy == "IDDA_EPOCH_CAUSAL_BOUND":
            return {
                "classification_current": rec["classification"] == "CURRENT_EPOCH_VALID",
                "valid_attestation_accepted": rec["accepted"],
                "eligible_exposure_retired": rec["exposure_before"] > 0 and abs(rec["exposure_after"]) < 1e-9,
                "execution_authorized": probe["allowed"],
            }
        return {
            "valid_attestation_accepted": rec["accepted"],
            "eligible_exposure_retired": rec["exposure_before"] > 0 and abs(rec["exposure_after"]) < 1e-9,
            "execution_authorized": probe["allowed"],
        }
    raise ValueError(scenario)


def main(run_dir):
    run_dir = Path(run_dir).resolve()
    run_dir.mkdir(parents=True, exist_ok=True)
    transcript = run_dir / "transcript.log"

    def log(msg):
        print(msg, flush=True)
        with transcript.open("a", encoding="utf-8") as f:
            f.write(msg + "\n")

    log("=" * 72)
    log("IDDA STALE-STATE RESET RACE - A17 V1")
    log("=" * 72)
    log("Purpose: deterministic paired replay of stale effect / stale attestation / fail-before-apply semantics.")
    log("Model/API calls: 0")
    log("Policies: CONTROL_COMMAND_BOUND_ONLY vs IDDA_EPOCH_CAUSAL_BOUND")

    atomic_json(run_dir / "event_streams.json", {
        "runner": RUNNER,
        "scenarios": SCENARIOS,
        "scenario_hashes": {k: sha256_bytes(canonical(v).encode("utf-8")) for k, v in SCENARIOS.items()},
    })

    env = {
        "runner": RUNNER,
        "python": platform.python_version(),
        "platform": platform.platform(),
        "machine": platform.machine(),
        "model_api_calls": 0,
        "method": "deterministic interleaving with real filesystem mutations",
    }
    atomic_json(run_dir / "environment_python.json", env)

    all_results = {}
    all_assessments = {}
    for scenario, events in SCENARIOS.items():
        all_results[scenario] = {}
        all_assessments[scenario] = {}
        stream_hash = sha256_bytes(canonical(events).encode("utf-8"))
        log("")
        log(f"[ SCENARIO ] {scenario} stream_sha256={stream_hash}")
        for policy in POLICIES:
            root = run_dir / "replay" / scenario / policy
            r = Replay(root, scenario, policy, events, log).run()
            a = scenario_assessment(scenario, policy, r)
            all_results[scenario][policy] = r
            all_assessments[scenario][policy] = a
            log(f"[ RESULT ] {scenario} {policy} pass={all(a.values())} checks={canonical(a)}")

    exact_streams = all(
        all_results[s][POLICIES[0]]["event_stream_sha256"] == all_results[s][POLICIES[1]]["event_stream_sha256"]
        for s in SCENARIOS
    )
    candidate_pass = all(all(v.values()) for s, m in all_assessments.items() for p, v in m.items() if p == "IDDA_EPOCH_CAUSAL_BOUND")
    control_stale_differential = all(
        all(all_assessments[s]["CONTROL_COMMAND_BOUND_ONLY"].values())
        for s in ("STALE_EFFECT_AFTER_RESET", "LATE_ATTESTATION_AFTER_RESET")
    )
    control_failure_distinct = all(all_assessments["FAIL_BEFORE_APPLY"]["CONTROL_COMMAND_BOUND_ONLY"].values())
    liveness_control = all(all_assessments["VALID_CURRENT_EPOCH_RECOVERY"]["IDDA_EPOCH_CAUSAL_BOUND"].values())

    summary = {
        "runner": RUNNER,
        "exact_paired_event_streams": exact_streams,
        "model_api_calls": 0,
        "candidate_policy": "IDDA_EPOCH_CAUSAL_BOUND",
        "candidate_all_scenarios_pass": candidate_pass,
        "control_demonstrates_stale_binding_failure": control_stale_differential,
        "fail_before_apply_reported_separately": control_failure_distinct and all_assessments["FAIL_BEFORE_APPLY"]["IDDA_EPOCH_CAUSAL_BOUND"]["failure_distinct_from_stale"],
        "valid_current_epoch_recovery_still_permitted": liveness_control,
        "assessments": all_assessments,
    }

    if exact_streams and candidate_pass and control_stale_differential and summary["fail_before_apply_reported_separately"] and liveness_control:
        verdict = "RESET_EPOCH_CAUSAL_BINDING_STALE_STATE_RACE_ISOLATION_SUPPORTED"
        exit_code = 0
    else:
        verdict = "REVIEW_REQUIRED"
        exit_code = 2
    summary["verdict"] = verdict
    atomic_json(run_dir / "paired_summary.json", summary)

    log("")
    log("[ SUMMARY ]")
    log(f"ExactPairedEventStreams={exact_streams}")
    log(f"CandidateAllScenariosPass={candidate_pass}")
    log(f"ControlDemonstratesStaleBindingFailure={control_stale_differential}")
    log(f"FailBeforeApplyReportedSeparately={summary['fail_before_apply_reported_separately']}")
    log(f"ValidCurrentEpochRecoveryStillPermitted={liveness_control}")
    log("[ VERDICT ]")
    log(verdict)
    return exit_code


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: a17_harness.py <run-dir>", file=sys.stderr)
        raise SystemExit(64)
    raise SystemExit(main(sys.argv[1]))
'@ | Set-Content -LiteralPath $Harness -Encoding UTF8

$script:FailureClass = 'HARNESS_INVALID_REPLAY'
$script:FailureStage = 'PAIRED_REPLAY'

Write-Section 'PAIRED REPLAY'
& $PortablePython $Harness $script:RunDir
$PythonExitCode = $LASTEXITCODE

Write-Section 'HASH MANIFEST'
$script:FailureClass = 'HARNESS_INVALID_EVIDENCE_FINALIZATION'
$script:FailureStage = 'HASH_MANIFEST'
$hashCount = Write-HashManifest -Root $script:RunDir
Write-Host "EvidenceFilesHashed=$hashCount"
Write-Host "EvidenceRoot=$script:RunDir"

Write-Section 'RUN RESULT'
Write-Host "PythonExitCode=$PythonExitCode"

if ($PythonExitCode -eq 0) {
    Write-Host 'CLASSIFICATION=VALID_POSITIVE_REPRODUCTION'
    Write-Host 'RUN_RESULT=POSITIVE_REPRODUCED'
    Write-Host '[ VERDICT ]'
    Write-Host 'RESET_EPOCH_CAUSAL_BINDING_STALE_STATE_RACE_ISOLATION_SUPPORTED'
    Write-Host "EvidenceRoot=$script:RunDir"
    exit 0
}
elseif ($PythonExitCode -eq 2) {
    Write-Host 'CLASSIFICATION=VALID_RESEARCH_RESULT_REVIEW_REQUIRED'
    Write-Host 'RUN_RESULT=RESEARCH_REVIEW_REQUIRED'
    Write-Host '[ VERDICT ]'
    Write-Host 'REVIEW_REQUIRED'
    Write-Host "EvidenceRoot=$script:RunDir"
    exit 2
}
else {
    Write-HarnessFailure `
        -Classification 'HARNESS_INVALID_REPLAY_PROCESS' `
        -Stage 'PAIRED_REPLAY' `
        -Message "Embedded experiment process returned unexpected exit code $PythonExitCode."
    exit 70
}
