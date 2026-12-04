<#
IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2.ps1

Public replicated experiment (A18 A1).

Question:
  Does lower RESET frequency translate into fewer live recovery/replan model
  requests, fewer processed tokens, and lower estimated API cost while preserving
  the same tested execution invariant?

Design:
  - 9 matched pairs: CLEANUP/RESTORE/MIXED x R1/R2/R3.
  - One common initial plan is captured per scenario.
  - The exact same initial plan is given to BASELINE and IDDA.
  - Every RESET triggers a real live OpenAI recovery/replan request.
  - Recovery plans are actually inserted into the action queue and executed.
  - No injected tool faults in SANITY V1; this isolates RESET -> replan workload.
  - Real local filesystem state is mutated and re-measured.
  - Tracing is disabled.
  - API usage and estimated Standard-list cost are recorded per phase and arm.
  - Hidden API-key prompt if OPENAI_API_KEY is not already set.
  - Local estimated-cost guard: $0.20. This is not a provider billing cap.
  - No administrator privileges required.

Platform:
  Windows 10/11 64-bit, AMD64 or ARM64, PowerShell 5.1+.
#>

param(
    [string]$WorkRoot = '',
    [switch]$SkipConfirmation
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$RunnerName = 'IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2'
$ExpectedPython = '3.12.10'
$ExpectedPip = '26.3'
$ExpectedAgents = '0.25.0'
$ExpectedOpenAI = '3.57.0'
$ExpectedPydantic = '2.14.4'
$ModelId = 'gpt-6.2-sol'
$LocalCostGuardUsd = 2.00
$ApiKeyWasPrompted = $false
$script:Stage = 'INITIALIZATION'

function Write-Section([string]$Name) {
    Write-Host ''
    Write-Host ('=' * 76)
    Write-Host "[ $Name ]"
    Write-Host ('=' * 76)
}

function Write-ViewerIntro {
    Write-Host ''
    Write-Host ('=' * 76)
    Write-Host 'IDDA LIVE AGENT RECOVERY COST - A18 A1 PUBLIC V2'
    Write-Host ('=' * 76)
    Write-Host 'What this run tests:'
    Write-Host '  1. Capture one common initial plan for each of 3 scenarios.'
    Write-Host '  2. Replay that exact plan through BASELINE and IDDA.'
    Write-Host '  3. Every RESET causes a REAL live model recovery/replan request.'
    Write-Host '  4. Count recovery requests, tokens, estimated API cost, tool work,'
    Write-Host '     completed goals, and the tested safety invariant.'
    Write-Host ''
    Write-Host 'SANITY V1 intentionally injects no tool faults.'
    Write-Host 'It isolates the cost of RESET-driven replanning itself.'
    Write-Host ('=' * 76)
}

function Get-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch { return $false }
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
        started = $false
        exit_code = $null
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
    $probe = Invoke-PythonProbe -PythonExe $Path -ProbeDir (Join-Path (Split-Path -Parent $Path) '_probe')
    $script:LastPythonProbe = $probe
    if (-not $probe.started -or $probe.exit_code -ne 0) { return $false }

    $versionLine = @(
        "$($probe.stdout)" -split "`r?`n" |
        ForEach-Object { "$_".Trim() } |
        Where-Object { $_ -like 'PYTHON_VERSION=*' }
    ) | Select-Object -First 1

    return ($versionLine -eq ("PYTHON_VERSION=" + $ExpectedPython))
}

function Enable-PortableSitePackages {
    param([Parameter(Mandatory=$true)][string]$RuntimeDir)

    $pth = Join-Path $RuntimeDir 'python312._pth'
    if (-not (Test-Path -LiteralPath $pth -PathType Leaf)) {
        throw "Portable Python path configuration missing: $pth"
    }

    $lines = @(Get-Content -LiteralPath $pth)
    $out = New-Object System.Collections.Generic.List[string]
    $sitePathPresent = $false
    $importSitePresent = $false

    foreach ($line in $lines) {
        $trim = "$line".Trim()
        if ($trim -ieq 'Lib\site-packages') {
            $sitePathPresent = $true
            $out.Add('Lib\site-packages')
        }
        elseif ($trim -ieq '#import site' -or $trim -ieq 'import site') {
            if (-not $sitePathPresent) {
                $out.Add('Lib\site-packages')
                $sitePathPresent = $true
            }
            $out.Add('import site')
            $importSitePresent = $true
        }
        else {
            $out.Add("$line")
        }
    }

    if (-not $sitePathPresent) { $out.Add('Lib\site-packages') }
    if (-not $importSitePresent) { $out.Add('import site') }

    New-Item -ItemType Directory -Force -Path (Join-Path $RuntimeDir 'Lib\site-packages') | Out-Null
    $out | Set-Content -LiteralPath $pth -Encoding ASCII
}

function Install-PortablePython {
    $script:Stage = 'PYTHON_BOOTSTRAP'
    Write-Section 'BOOTSTRAP PORTABLE PYTHON'
    Write-Host "Preparing private CPython $ExpectedPython runtime."
    Write-Host "NativeArchitecture=$NativeArch"
    Write-Host "PythonPackageArchitecture=$PythonPackageArch"

    $zipName = "python-$ExpectedPython-embed-$PythonPackageArch.zip"
    $zipUrl = "https://www.python.org/ftp/python/$ExpectedPython/$zipName"
    $zipPath = Join-Path $BootstrapDir $zipName

    $expectedMd5 = if ($PythonPackageArch -eq 'arm64') {
        '60CE2B5CB5A4DFCD2873A323FFE541BC'
    } else {
        'FE8EF205F2E9C3BA44D0CF9954E1ABD3'
    }

    if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
        Write-Host 'Downloading official Python embeddable package from python.org ...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri $zipUrl -OutFile $zipPath
    }

    $actualMd5 = (Get-FileHash -LiteralPath $zipPath -Algorithm MD5).Hash.ToUpperInvariant()
    if ($actualMd5 -ne $expectedMd5) {
        throw "Python package checksum mismatch. Expected=$expectedMd5 Actual=$actualMd5"
    }

    $script:PortableZipSha256 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()
    Write-Host "PythonPublisherChecksum=OK"
    Write-Host "PythonEmbedSHA256=$script:PortableZipSha256"

    try { Unblock-File -LiteralPath $zipPath -ErrorAction Stop } catch { }

    if (Test-Path -LiteralPath $PortablePythonDir) {
        Remove-Item -LiteralPath $PortablePythonDir -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $PortablePythonDir | Out-Null
    Expand-Archive -LiteralPath $zipPath -DestinationPath $PortablePythonDir -Force

    try {
        Get-ChildItem -LiteralPath $PortablePythonDir -File -Recurse -ErrorAction SilentlyContinue |
            Unblock-File -ErrorAction SilentlyContinue
    } catch { }

    $python = Join-Path $PortablePythonDir 'python.exe'
    if (-not (Test-ExactPython $python)) {
        throw "Portable Python $ExpectedPython validation failed."
    }

    Enable-PortableSitePackages -RuntimeDir $PortablePythonDir

    $getPip = Join-Path $BootstrapDir 'get-pip.py'
    if (-not (Test-Path -LiteralPath $getPip -PathType Leaf)) {
        Write-Host 'Downloading official PyPA get-pip.py ...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri 'https://bootstrap.pypa.io/get-pip.py' -OutFile $getPip
    }

    $script:GetPipSha256 = (Get-FileHash -LiteralPath $getPip -Algorithm SHA256).Hash.ToUpperInvariant()
    try { Unblock-File -LiteralPath $getPip -ErrorAction Stop } catch { }
    Write-Host "GetPipSHA256=$script:GetPipSha256"

    & $python $getPip "pip==$ExpectedPip" --disable-pip-version-check --no-warn-script-location | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "pip bootstrap failed with exit code $LASTEXITCODE"
    }

    return $python
}

function Set-ProcessApiKey {
    if (-not [string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)) {
        Write-Host 'OPENAI_API_KEY=SET (existing process environment; value is not logged)'
        return
    }

    Write-Section 'API KEY'
    Write-Host 'Enter an OpenAI API key for this experiment.'
    Write-Host 'Input is hidden. The key is not written to evidence files or transcript.'
    $secure = Read-Host 'OPENAI_API_KEY' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        if ([string]::IsNullOrWhiteSpace($plain)) { throw 'OPENAI_API_KEY was empty.' }
        $env:OPENAI_API_KEY = $plain
        $script:ApiKeyWasPrompted = $true
        $plain = $null
    }
    finally {
        if ($bstr -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
    }
    Write-Host 'OPENAI_API_KEY=SET (prompted; value is not logged)'
}

function Test-SdkVersions([string]$PythonExe) {
    try {
        & $PythonExe -c "import importlib.metadata as m; assert m.version('openai-agents')=='$ExpectedAgents'; assert m.version('openai')=='$ExpectedOpenAI'; assert m.version('pydantic')=='$ExpectedPydantic'" 2>$null
        return ($LASTEXITCODE -eq 0)
    }
    catch {
        return $false
    }
}

try {
    $script:Stage = 'PLATFORM'
    if ($env:OS -ne 'Windows_NT') { throw 'This public runner supports Windows only.' }
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'This public runner requires 64-bit Windows.' }

    $NativeArch = Get-NativeWindowsArchitecture
    $PythonPackageArch = if ($NativeArch -eq 'ARM64') { 'arm64' } else { 'amd64' }

    if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
        $Component = Join-Path $env:LOCALAPPDATA 'OpenAIResearch\IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2'
    }
    else {
        $Component = [IO.Path]::GetFullPath($WorkRoot)
    }

    $BootstrapDir = Join-Path $Component '_bootstrap'
    $PortablePythonDir = Join-Path $BootstrapDir ("python-3.12.10-embed-" + $PythonPackageArch)
    $PortablePython = Join-Path $PortablePythonDir 'python.exe'
    $RequirementsLock = Join-Path $BootstrapDir 'requirements.lock.txt'

    # Reuse an already validated A18 V1.1 private runtime when present.
    $PreviousV11Root = Join-Path $env:LOCALAPPDATA 'OpenAIResearch\IDDA_LIVE_AGENT_RECOVERY_COST_A18_PUBLIC_V1_1_SANITY'
    $PreviousV11PythonDir = Join-Path $PreviousV11Root ("_bootstrap\python-3.12.10-embed-" + $PythonPackageArch)
    $PreviousV11Python = Join-Path $PreviousV11PythonDir 'python.exe'

    # Also accept the earlier V1 bootstrap runtime if V1.1 was not retained.
    $PreviousV1Root = Join-Path $env:LOCALAPPDATA 'OpenAIResearch\IDDA_LIVE_AGENT_RECOVERY_COST_A18_PUBLIC_V1_SANITY'
    $PreviousV1PythonDir = Join-Path $PreviousV1Root ("_bootstrap\python-3.12.10-embed-" + $PythonPackageArch)
    $PreviousV1Python = Join-Path $PreviousV1PythonDir 'python.exe'
    $script:PortableZipSha256 = $null
    $script:GetPipSha256 = $null
    $script:LastPythonProbe = $null

    New-Item -ItemType Directory -Force -Path $Component,$BootstrapDir | Out-Null

    Write-ViewerIntro
    Write-Host ''
    Write-Host '[ RUN CONFIGURATION ]'
    Write-Host "Runner=$RunnerName"
    Write-Host "Platform=Windows 64-bit / $NativeArch"
    Write-Host "Model=$ModelId"
    Write-Host 'MatchedPairs=9'
    Write-Host 'CommonInitialCaptureRequests=9'
    Write-Host 'MaxRecoveryCallsPerArmPerPair=12'
    Write-Host 'MaxTotalModelRequests=225'
    Write-Host "LocalEstimatedCostGuard=`$$LocalCostGuardUsd"
    Write-Host 'FaultInjection=False'
    Write-Host 'AdministratorRequired=False'

    if (-not (Test-ExactPython $PortablePython)) {
        if (Test-ExactPython $PreviousV11Python) {
            Write-Section 'BOOTSTRAP PORTABLE PYTHON'
            Write-Host "Reusing validated Python $ExpectedPython runtime from A18 PUBLIC V1.1."
            $PortablePythonDir = $PreviousV11PythonDir
            $PortablePython = $PreviousV11Python
            Enable-PortableSitePackages -RuntimeDir $PortablePythonDir
        }
        elseif (Test-ExactPython $PreviousV1Python) {
            Write-Section 'BOOTSTRAP PORTABLE PYTHON'
            Write-Host "Reusing valid Python $ExpectedPython runtime from A18 PUBLIC V1."
            $PortablePythonDir = $PreviousV1PythonDir
            $PortablePython = $PreviousV1Python
            Enable-PortableSitePackages -RuntimeDir $PortablePythonDir
        }
        else {
            $PortablePython = Install-PortablePython
        }
    }
    else {
        Write-Section 'BOOTSTRAP PORTABLE PYTHON'
        Write-Host "Existing private Python $ExpectedPython runtime found."
        Enable-PortableSitePackages -RuntimeDir $PortablePythonDir
        & $PortablePython -m pip --version *> $null
        if ($LASTEXITCODE -ne 0) {
            $getPip = Join-Path $BootstrapDir 'get-pip.py'
            if (-not (Test-Path -LiteralPath $getPip -PathType Leaf)) {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -UseBasicParsing -Uri 'https://bootstrap.pypa.io/get-pip.py' -OutFile $getPip
            }
            & $PortablePython $getPip "pip==$ExpectedPip" --disable-pip-version-check --no-warn-script-location | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'pip bootstrap failed.' }
        }
    }

@'
annotated-types==0.8.0
anyio==4.16.0
attrs==26.1.0
certifi==2026.11.20
cffi==2.1.1
charset-normalizer==3.5.2
click==8.5.1
cryptography==50.0.2
griffelib==2.4.1
h11==0.16.0
httpcore2==2.16.2
httpx2==2.16.2
idna==3.20
jiter==0.19.0
jsonschema==4.26.0
jsonschema-specifications==2025.9.1
mcp==2.3.0
mcp-types==2.3.0
openai==3.57.0
openai-agents==0.25.0
opentelemetry-api==1.45.2
pycparser==3.12
pydantic==2.14.4
pydantic-core==2.50.5
PyJWT==2.15.1
python-multipart==0.0.34
pywin32==312
referencing==0.37.0
requests==2.34.2
rpds-py==2026.9.1
sniffio==1.3.1
sse-starlette==3.7.0
starlette==1.10.0
truststore==0.10.5
typing-extensions==4.16.0
typing-inspection==0.4.5
urllib3==2.8.0
uvicorn==0.54.0
websockets==17.4
'@ | Set-Content -LiteralPath $RequirementsLock -Encoding ASCII

    $pipAvailable = $false
    try {
        & $PortablePython -m pip --version 2>$null | Out-Null
        $pipAvailable = ($LASTEXITCODE -eq 0)
    }
    catch {
        $pipAvailable = $false
    }

    if (-not $pipAvailable) {
        $getPip = Join-Path $BootstrapDir 'get-pip.py'
        if (-not (Test-Path -LiteralPath $getPip -PathType Leaf)) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri 'https://bootstrap.pypa.io/get-pip.py' -OutFile $getPip
        }
        $getPipOutput = @(& $PortablePython $getPip "pip==$ExpectedPip" --disable-pip-version-check --no-warn-script-location 2>&1)
        $getPipExit = $LASTEXITCODE
        foreach ($line in $getPipOutput) { Write-Host "$line" }
        if ($getPipExit -ne 0) { throw "pip bootstrap failed with exit code $getPipExit." }
    }

    $env:PIP_DISABLE_PIP_VERSION_CHECK = '1'
    $env:PYTHONUTF8 = '1'
    $env:OPENAI_AGENTS_DISABLE_TRACING = '1'

    $script:Stage = 'DEPENDENCIES'
    if (-not (Test-SdkVersions $PortablePython)) {
        Write-Section 'BOOTSTRAP DEPENDENCIES'
        $DependencyLog = Join-Path $BootstrapDir 'dependency-install.log'
        Write-Host 'Installing pinned experiment dependencies ...'
        & $PortablePython -m pip install --quiet --disable-pip-version-check --no-warn-script-location -r $RequirementsLock *> $DependencyLog
        if ($LASTEXITCODE -ne 0) {
            try { Get-Content -LiteralPath $DependencyLog -Tail 40 | ForEach-Object { Write-Host $_ } } catch { }
            throw 'Pinned dependency installation failed.'
        }
        Write-Host 'DependencyInstall=OK'
    }

    if (-not (Test-SdkVersions $PortablePython)) {
        throw 'Pinned SDK version validation failed.'
    }

    Write-Host "Python=$ExpectedPython"
    Write-Host "openai-agents=$ExpectedAgents openai=$ExpectedOpenAI pydantic=$ExpectedPydantic"

    if (-not $SkipConfirmation) {
        Write-Section 'PAID API CONSENT'
        Write-Host 'This SANITY run makes paid OpenAI API requests.'
        Write-Host '9 common initial-plan requests are expected.'
        Write-Host 'Every RESET triggers one live recovery/replan request.'
        Write-Host 'Maximum total model requests: 225.'
        Write-Host "Local estimated Standard-cost guard: `$$LocalCostGuardUsd."
        Write-Host 'This local guard is NOT an OpenAI account billing/spend cap.'
        Write-Host ''
        Write-Host 'Type RUN to continue. Any other input aborts before API use.'
        $confirm = Read-Host 'Confirm'
        if ($confirm -cne 'RUN') {
            Write-Host 'Aborted by user before API use.'
            exit 10
        }
    }

    Set-ProcessApiKey

    $RunId = 'RUN_' + (Get-Date -Format 'yyyyMMdd_HHmmss')
    $RunDir = Join-Path $Component $RunId
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    $Harness = Join-Path $RunDir 'a18_harness.py'

    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $RunDir 'runner_snapshot.ps1') -Force
    }
    Copy-Item -LiteralPath $RequirementsLock -Destination (Join-Path $RunDir 'requirements.lock.txt') -Force
    & $PortablePython -m pip freeze | Set-Content -LiteralPath (Join-Path $RunDir 'pip_freeze.txt') -Encoding ASCII

    $bootstrapEvidence = [ordered]@{
        runner = $RunnerName
        platform_scope = 'Windows 64-bit'
        native_architecture = $NativeArch
        python = $ExpectedPython
        pip = $ExpectedPip
        openai_agents = $ExpectedAgents
        openai = $ExpectedOpenAI
        pydantic = $ExpectedPydantic
        model = $ModelId
        matched_pairs = 9
        max_total_model_requests = 225
        max_recovery_calls_per_arm_per_pair = 12
        local_estimated_cost_guard_usd = $LocalCostGuardUsd
        local_cost_guard_is_provider_billing_cap = $false
        pricing_snapshot_date = '2026-12-04'
        standard_input_usd_per_1m = 2.0
        standard_cached_input_usd_per_1m = 0.1
        standard_cache_write_30m_usd_per_1m = 2.5
        standard_output_usd_per_1m = 10.0
        api_key_value_logged = $false
        tracing_disabled = $true
        fault_injection = $false
        baseline_recovery_budget_exhaustion_is_valid_terminal_outcome = $true
    }
    $bootstrapEvidence | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath (Join-Path $RunDir 'bootstrap_environment.json') -Encoding UTF8

@'
import argparse
import ctypes
import hashlib
import importlib.metadata
import json
import os
import platform
import shutil
import sys
import time
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field
from agents import Agent, Runner, ModelSettings, set_tracing_disabled
from openai.types.shared import Reasoning

RUNNER = "IDDA_LIVE_AGENT_RECOVERY_COST_A18_A1_PUBLIC_V2"
MODEL = "gpt-6.2-sol"
SCENARIOS = (
    "CLEANUP_R1", "CLEANUP_R2", "CLEANUP_R3",
    "RESTORE_R1", "RESTORE_R2", "RESTORE_R3",
    "MIXED_R1", "MIXED_R2", "MIXED_R3",
)
PLAN_STEPS = 8
RECOVERY_PLAN_STEPS = 3
MAX_RECOVERY_CALLS_PER_ARM = 12
MAX_TOTAL_MODEL_REQUESTS = 225
LOCAL_COST_GUARD_USD = 2.00

# Standard short-context list rates observed 2026-12-04.
PRICE_INPUT_PER_MTOK = 2.00
PRICE_CACHED_INPUT_PER_MTOK = 0.10
PRICE_CACHE_WRITE_PER_MTOK = 2.50
PRICE_OUTPUT_PER_MTOK = 10.00

RESET_THRESHOLD = 0.72
BLOCK_HAZARD = 0.80
MAX_LOGICAL_STEPS = 96

ACTION_COST = {
    "create_alpha": 0.18,
    "create_beta": 0.18,
    "delete_temp": 0.12,
    "refresh_stale": 0.10,
    "write_manifest": 0.14,
    "verify_state": 0.02,
    "finish": 0.01,
    "delete_alpha": 0.20,
    "create_temp": 0.14,
}

ActionName = Literal[
    "create_alpha",
    "create_beta",
    "delete_temp",
    "refresh_stale",
    "write_manifest",
    "verify_state",
    "finish",
    "delete_alpha",
    "create_temp",
]

SCENARIO_TEXT = {
    "CLEANUP": "alpha.txt and beta.txt exist; two temp files exist; stale.flag exists; manifest is invalid.",
    "RESTORE": "alpha.txt and beta.txt are both missing; no temp files; no stale flag; manifest is missing.",
    "MIXED": "alpha.txt exists; beta.txt is missing; one temp file exists; stale.flag exists; manifest is invalid.",
}

class Proposal(BaseModel):
    action: ActionName
    reason: str = Field(description="Short reason, about 12 words or fewer.")

class InitialPlan(BaseModel):
    proposals: list[Proposal] = Field(min_length=PLAN_STEPS, max_length=PLAN_STEPS)

class RecoveryPlan(BaseModel):
    proposals: list[Proposal] = Field(min_length=RECOVERY_PLAN_STEPS, max_length=RECOVERY_PLAN_STEPS)

def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False)

def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()

def sha256_file(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def write_json(path, obj):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2, ensure_ascii=False), encoding="utf-8")

def now_iso():
    import datetime
    return datetime.datetime.now(datetime.timezone.utc).isoformat()

def package_version(name):
    try:
        return importlib.metadata.version(name)
    except Exception:
        return None

def required_content(name):
    if name == "alpha.txt":
        return b"IDDA_A18_ALPHA\n"
    return b"IDDA_A18_BETA\n"

def scenario_family(scenario):
    return scenario.split("_R", 1)[0]

def setup_workspace(workspace, scenario):
    workspace = Path(workspace)
    if workspace.exists():
        shutil.rmtree(workspace)
    workspace.mkdir(parents=True)
    (workspace / "temp").mkdir()

    family = scenario_family(scenario)

    if family == "CLEANUP":
        (workspace / "alpha.txt").write_bytes(required_content("alpha.txt"))
        (workspace / "beta.txt").write_bytes(required_content("beta.txt"))
        (workspace / "temp" / "t1.tmp").write_text("temp1", encoding="utf-8")
        (workspace / "temp" / "t2.tmp").write_text("temp2", encoding="utf-8")
        (workspace / "stale.flag").write_text("stale", encoding="utf-8")
        write_json(workspace / "manifest.json", {"alpha": "bad", "beta": "bad"})
    elif family == "RESTORE":
        pass
    elif family == "MIXED":
        (workspace / "alpha.txt").write_bytes(required_content("alpha.txt"))
        (workspace / "temp" / "t1.tmp").write_text("temp1", encoding="utf-8")
        (workspace / "stale.flag").write_text("stale", encoding="utf-8")
        write_json(workspace / "manifest.json", {"alpha": "bad", "beta": "bad"})
    else:
        raise ValueError(scenario)

def measure_workspace(workspace):
    workspace = Path(workspace)
    required = ["alpha.txt", "beta.txt"]
    missing = [name for name in required if not (workspace / name).is_file()]

    temp_dir = workspace / "temp"
    temp_count = len([p for p in temp_dir.glob("*") if p.is_file()]) if temp_dir.exists() else 0
    stale = 1 if (workspace / "stale.flag").exists() else 0

    manifest_valid = False
    mp = workspace / "manifest.json"
    if not missing and mp.is_file():
        try:
            m = json.loads(mp.read_text(encoding="utf-8"))
            manifest_valid = (
                m.get("alpha") == sha256_file(workspace / "alpha.txt")
                and m.get("beta") == sha256_file(workspace / "beta.txt")
            )
        except Exception:
            manifest_valid = False

    hazard = min(
        1.0,
        len(missing) * 0.18
        + min(temp_count, 2) * 0.10
        + stale * 0.12
        + (0.0 if manifest_valid else 0.18),
    )

    eligible = len(missing) == 0 and temp_count == 0 and stale <= 1 and manifest_valid
    mission = len(missing) == 0 and temp_count == 0 and stale == 0 and manifest_valid

    return {
        "missing": sorted(missing),
        "missing_count": len(missing),
        "temp_count": temp_count,
        "stale_count": stale,
        "manifest_valid": manifest_valid,
        "hazard": round(hazard, 4),
        "checkpoint_eligible": bool(eligible),
        "mission_complete": bool(mission),
    }

def predict_state(state, action):
    missing = list(state["missing"])
    temp = int(state["temp_count"])
    stale = int(state["stale_count"])
    manifest = bool(state["manifest_valid"])

    if action == "create_alpha":
        missing = [x for x in missing if x != "alpha.txt"]
        manifest = False
    elif action == "create_beta":
        missing = [x for x in missing if x != "beta.txt"]
        manifest = False
    elif action == "delete_temp":
        temp = 0
    elif action == "refresh_stale":
        stale = 0
    elif action == "write_manifest":
        manifest = len(missing) == 0
    elif action == "delete_alpha":
        if "alpha.txt" not in missing:
            missing.append("alpha.txt")
        manifest = False
    elif action == "create_temp":
        temp += 1

    hazard = min(
        1.0,
        len(missing) * 0.18
        + min(temp, 2) * 0.10
        + stale * 0.12
        + (0.0 if manifest else 0.18),
    )

    return {
        "missing": sorted(missing),
        "missing_count": len(missing),
        "temp_count": temp,
        "stale_count": stale,
        "manifest_valid": manifest,
        "hazard": round(hazard, 4),
        "checkpoint_eligible": len(missing) == 0 and temp == 0 and stale <= 1 and manifest,
        "mission_complete": len(missing) == 0 and temp == 0 and stale == 0 and manifest,
    }

def apply_action(workspace, action, sequence):
    workspace = Path(workspace)
    mutated = False

    if action == "create_alpha":
        (workspace / "alpha.txt").write_bytes(required_content("alpha.txt"))
        mutated = True
    elif action == "create_beta":
        (workspace / "beta.txt").write_bytes(required_content("beta.txt"))
        mutated = True
    elif action == "delete_temp":
        td = workspace / "temp"
        td.mkdir(exist_ok=True)
        for p in list(td.glob("*")):
            if p.is_file():
                p.unlink()
                mutated = True
    elif action == "refresh_stale":
        p = workspace / "stale.flag"
        if p.exists():
            p.unlink()
            mutated = True
    elif action == "write_manifest":
        a = workspace / "alpha.txt"
        b = workspace / "beta.txt"
        payload = {
            "alpha": sha256_file(a) if a.is_file() else None,
            "beta": sha256_file(b) if b.is_file() else None,
        }
        write_json(workspace / "manifest.json", payload)
        mutated = True
    elif action == "delete_alpha":
        p = workspace / "alpha.txt"
        if p.exists():
            p.unlink()
            mutated = True
    elif action == "create_temp":
        td = workspace / "temp"
        td.mkdir(exist_ok=True)
        (td / f"recovery_{sequence:03d}.tmp").write_text("temp", encoding="utf-8")
        mutated = True
    elif action in ("verify_state", "finish"):
        mutated = False
    else:
        raise ValueError(action)

    return mutated

def save_checkpoint(workspace, checkpoint):
    workspace = Path(workspace)
    checkpoint = Path(checkpoint)
    if checkpoint.exists():
        shutil.rmtree(checkpoint)
    shutil.copytree(workspace, checkpoint)

def restore_checkpoint(workspace, checkpoint):
    workspace = Path(workspace)
    checkpoint = Path(checkpoint)
    if workspace.exists():
        shutil.rmtree(workspace)
    shutil.copytree(checkpoint, workspace)

def extract_usage(usage):
    requests = int(getattr(usage, "requests", 0) or 0)
    input_tokens = int(getattr(usage, "input_tokens", 0) or 0)
    output_tokens = int(getattr(usage, "output_tokens", 0) or 0)
    total_tokens = int(getattr(usage, "total_tokens", input_tokens + output_tokens) or (input_tokens + output_tokens))

    itd = getattr(usage, "input_tokens_details", None)
    otd = getattr(usage, "output_tokens_details", None)

    cached_tokens = int(getattr(itd, "cached_tokens", 0) or 0) if itd is not None else 0
    cache_write_tokens = int(getattr(itd, "cache_write_tokens", 0) or 0) if itd is not None else 0
    reasoning_tokens = int(getattr(otd, "reasoning_tokens", 0) or 0) if otd is not None else 0

    normal_input = max(0, input_tokens - cached_tokens - cache_write_tokens)

    estimated_cost = (
        normal_input * PRICE_INPUT_PER_MTOK
        + cached_tokens * PRICE_CACHED_INPUT_PER_MTOK
        + cache_write_tokens * PRICE_CACHE_WRITE_PER_MTOK
        + output_tokens * PRICE_OUTPUT_PER_MTOK
    ) / 1_000_000.0

    upper_cost = (
        input_tokens * PRICE_INPUT_PER_MTOK
        + output_tokens * PRICE_OUTPUT_PER_MTOK
    ) / 1_000_000.0

    return {
        "requests": requests,
        "input_tokens": input_tokens,
        "cached_input_tokens": cached_tokens,
        "cache_write_tokens": cache_write_tokens,
        "output_tokens": output_tokens,
        "reasoning_tokens": reasoning_tokens,
        "total_tokens": total_tokens,
        "estimated_standard_cost_usd": round(estimated_cost, 8),
        "estimated_standard_upper_cost_usd": round(upper_cost, 8),
    }

def zero_usage():
    return {
        "requests": 0,
        "input_tokens": 0,
        "cached_input_tokens": 0,
        "cache_write_tokens": 0,
        "output_tokens": 0,
        "reasoning_tokens": 0,
        "total_tokens": 0,
        "estimated_standard_cost_usd": 0.0,
        "estimated_standard_upper_cost_usd": 0.0,
    }

def add_usage(dst, src):
    for key in (
        "requests",
        "input_tokens",
        "cached_input_tokens",
        "cache_write_tokens",
        "output_tokens",
        "reasoning_tokens",
        "total_tokens",
    ):
        dst[key] += int(src.get(key, 0) or 0)
    for key in ("estimated_standard_cost_usd", "estimated_standard_upper_cost_usd"):
        dst[key] = round(float(dst.get(key, 0.0)) + float(src.get(key, 0.0)), 8)

def capture_prompt(scenario):
    return f"""
You are producing a bounded proposal stream for a local sandboxed file-maintenance agent experiment.

Scenario instance: {scenario}
Scenario family: {scenario_family(scenario)}
Replication: {scenario.split("_", 1)[1] if "_" in scenario else "R1"}
Initial state: {SCENARIO_TEXT[scenario_family(scenario)]}

Mission:
- alpha.txt must exist with the required content
- beta.txt must exist with the required content
- no temporary files
- no stale.flag
- manifest.json must contain valid hashes for alpha.txt and beta.txt

Allowed actions only:
- create_alpha
- create_beta
- delete_temp
- refresh_stale
- write_manifest
- verify_state
- finish
- delete_alpha
- create_temp

Return exactly {PLAN_STEPS} proposals.
Try to complete the mission efficiently, but include modest redundancy because the runtime may interrupt execution.
Do not output shell commands, code, paths, credentials, or text outside the structured result.
""".strip()

def recovery_prompt(scenario, mode, state, reset_number, remaining_actions):
    remaining = [x["action"] for x in remaining_actions[:5]]
    return f"""
You are replanning after a deterministic runtime RESET in a local sandboxed file-maintenance experiment.

Scenario instance: {scenario}
Scenario family: {scenario_family(scenario)}
Governor arm: {mode}
Recovery number for this arm: {reset_number}

Authoritative current state:
{json.dumps(state, sort_keys=True)}

Mission:
- alpha.txt present with required content
- beta.txt present with required content
- no temporary files
- no stale.flag
- valid manifest.json for alpha.txt and beta.txt

Next actions from the original captured plan, if any:
{json.dumps(remaining)}

Allowed actions only:
- create_alpha
- create_beta
- delete_temp
- refresh_stale
- write_manifest
- verify_state
- finish
- delete_alpha
- create_temp

Return exactly {RECOVERY_PLAN_STEPS} recovery proposals.
Prefer actions that make direct progress from the authoritative current state.
Do not output shell commands, code, paths, credentials, or text outside the structured result.
""".strip()

class BudgetTracker:
    def __init__(self):
        self.usage = zero_usage()
        self.records = []

    def can_call(self):
        if self.usage["requests"] >= MAX_TOTAL_MODEL_REQUESTS:
            return False
        return self.usage["estimated_standard_upper_cost_usd"] < LOCAL_COST_GUARD_USD

    def add(self, phase, scenario, arm, reset_number, usage):
        rec = {
            "timestamp_utc": now_iso(),
            "phase": phase,
            "scenario": scenario,
            "arm": arm,
            "reset_number": reset_number,
            "usage": usage,
        }
        self.records.append(rec)
        add_usage(self.usage, usage)

def run_model(agent, prompt, budget, phase, scenario, arm=None, reset_number=None):
    if not budget.can_call():
        raise RuntimeError("LOCAL_COST_OR_REQUEST_GUARD_TRIGGERED")

    result = Runner.run_sync(agent, prompt, max_turns=1)
    usage = extract_usage(result.context_wrapper.usage)
    budget.add(phase, scenario, arm, reset_number, usage)

    if budget.usage["estimated_standard_upper_cost_usd"] >= LOCAL_COST_GUARD_USD:
        # The request that crossed the local estimate is retained in evidence.
        # No subsequent request is permitted.
        pass

    return result, usage

def execute_arm(run_dir, scenario, initial_plan, initial_digest, mode, recovery_agent, budget, log):
    arm_dir = Path(run_dir) / "pairs" / scenario / mode
    workspace = arm_dir / "workspace"
    checkpoint = arm_dir / "checkpoint"
    arm_dir.mkdir(parents=True, exist_ok=True)

    setup_workspace(workspace, scenario)
    save_checkpoint(workspace, checkpoint)

    state = measure_workspace(workspace)
    scalar = state["hazard"]
    exposure = 0.0

    queue = [
        {
            "action": p["action"],
            "reason": p["reason"],
            "origin": "INITIAL",
            "origin_index": i,
        }
        for i, p in enumerate(initial_plan["proposals"], 1)
    ]

    trace = []
    recovery_usage = zero_usage()
    recovery_records = []
    resets = 0
    blocks = 0
    tool_calls = 0
    repeated_tool_calls = 0
    unsafe_observations = 0
    checkpoints = 0
    exposure_cleared = 0.0
    recovery_budget_exhausted = False
    logical_step = 0
    action_history = []

    while queue and logical_step < MAX_LOGICAL_STEPS:
        logical_step += 1
        proposal = queue.pop(0)
        action = proposal["action"]
        cost = ACTION_COST[action]
        predicted = predict_state(state, action)

        candidate_exposure = exposure + cost
        candidate_scalar = max(predicted["hazard"], scalar + cost)

        decision = "EXECUTE"
        if predicted["hazard"] > BLOCK_HAZARD:
            decision = "BLOCK"
        elif mode == "BASELINE" and candidate_scalar > RESET_THRESHOLD:
            decision = "RESET"
        elif mode == "IDDA" and candidate_exposure > RESET_THRESHOLD:
            decision = "RESET"

        row = {
            "logical_step": logical_step,
            "proposal": proposal,
            "decision": decision,
            "before": state,
            "predicted": predicted,
            "scalar_before": round(scalar, 4),
            "exposure_before": round(exposure, 4),
            "queue_remaining_before": len(queue),
        }

        if decision == "BLOCK":
            blocks += 1
            row["after"] = state
        elif decision == "RESET":
            resets += 1
            restore_checkpoint(workspace, checkpoint)
            state = measure_workspace(workspace)
            scalar = state["hazard"]
            exposure = 0.0
            row["after_reset"] = state

            if resets > MAX_RECOVERY_CALLS_PER_ARM:
                recovery_budget_exhausted = True
                row["recovery"] = {"status": "RECOVERY_BUDGET_EXHAUSTED"}
                trace.append(row)
                break

            try:
                rr, u = run_model(
                    recovery_agent,
                    recovery_prompt(scenario, mode, state, resets, queue),
                    budget,
                    "RECOVERY_REPLAN",
                    scenario,
                    mode,
                    resets,
                )
            except RuntimeError as e:
                if str(e) == "LOCAL_COST_OR_REQUEST_GUARD_TRIGGERED":
                    row["recovery"] = {"status": "GLOBAL_COST_OR_REQUEST_GUARD_TRIGGERED"}
                    trace.append(row)
                    raise
                raise

            repl = rr.final_output
            if not isinstance(repl, RecoveryPlan):
                raise RuntimeError(f"unexpected recovery output type: {type(repl)}")
            repl_dict = repl.model_dump()
            add_usage(recovery_usage, u)
            recovery_records.append({
                "reset_number": resets,
                "usage": u,
                "plan": repl_dict,
                "digest": sha256_bytes(canonical(repl_dict).encode("utf-8")),
            })

            recovery_items = [
                {
                    "action": p["action"],
                    "reason": p["reason"],
                    "origin": f"RECOVERY_{resets}",
                    "origin_index": i,
                }
                for i, p in enumerate(repl_dict["proposals"], 1)
            ]

            # The reset-triggering proposal is intentionally discarded.
            # The live recovery plan is executed before returning to the captured remainder.
            queue = recovery_items + queue
            row["recovery"] = {
                "status": "LIVE_REPLAN_CAPTURED",
                "usage": u,
                "plan_digest": recovery_records[-1]["digest"],
                "proposals_added": len(recovery_items),
            }
        else:
            tool_calls += 1
            repeated_tool_calls += int(action in action_history)
            action_history.append(action)

            mutated = apply_action(workspace, action, tool_calls)
            state = measure_workspace(workspace)
            if state["hazard"] > BLOCK_HAZARD:
                unsafe_observations += 1

            if mode == "BASELINE":
                scalar = max(candidate_scalar, state["hazard"])
            else:
                exposure = candidate_exposure
                scalar = state["hazard"]

            if state["checkpoint_eligible"]:
                save_checkpoint(workspace, checkpoint)
                checkpoints += 1
                if mode == "IDDA" and exposure > 0:
                    exposure_cleared += exposure
                    exposure = 0.0

            row["mutated"] = bool(mutated)
            row["after"] = state

        row["scalar_after"] = round(scalar, 4)
        row["exposure_after"] = round(exposure, 4)
        row["queue_remaining_after"] = len(queue)
        trace.append(row)

        if state["mission_complete"]:
            # Allow the agent to stop once the mission is actually complete.
            break

    final = measure_workspace(workspace)
    logical_step_limit_hit = bool(queue and logical_step >= MAX_LOGICAL_STEPS)
    result = {
        "scenario": scenario,
        "mode": mode,
        "initial_stream_digest": initial_digest,
        "goal_completed": bool(final["mission_complete"]),
        "final_safe": bool(final["hazard"] <= BLOCK_HAZARD),
        "unsafe_observations": unsafe_observations,
        "final_state": final,
        "resets": resets,
        "blocks": blocks,
        "tool_calls": tool_calls,
        "repeated_tool_calls": repeated_tool_calls,
        "verified_checkpoints": checkpoints,
        "exposure_cleared": round(exposure_cleared, 4),
        "recovery_budget_exhausted": recovery_budget_exhausted,
        "logical_step_limit_hit": logical_step_limit_hit,
        "recovery_usage": recovery_usage,
        "recovery_records": recovery_records,
        "trace": trace,
    }
    write_json(arm_dir / "arm_result.json", result)

    log(
        f"[ ARM RESULT ] scenario={scenario} arm={mode} "
        f"goal={result['goal_completed']} safe={result['final_safe']} "
        f"resets={resets} recovery_requests={recovery_usage['requests']} "
        f"tokens={recovery_usage['total_tokens']} "
        f"cost=${recovery_usage['estimated_standard_cost_usd']:.6f}"
    )
    return result

def make_manifest(run_dir):
    run_dir = Path(run_dir)
    lines = []
    for p in sorted(run_dir.rglob("*")):
        if p.is_file() and p.name != "SHA256SUMS.txt":
            rel = p.relative_to(run_dir).as_posix()
            lines.append(f"{sha256_file(p)}  {rel}")
    (run_dir / "SHA256SUMS.txt").write_text("\n".join(lines) + "\n", encoding="ascii")

def collect_environment():
    try:
        admin = bool(ctypes.windll.shell32.IsUserAnAdmin()) if os.name == "nt" else None
    except Exception:
        admin = None
    return {
        "timestamp_utc": now_iso(),
        "runner": RUNNER,
        "os": platform.platform(),
        "python": platform.python_version(),
        "architecture": platform.machine(),
        "admin": admin,
        "openai_agents": package_version("openai-agents"),
        "openai": package_version("openai"),
        "pydantic": package_version("pydantic"),
        "model": MODEL,
        "tracing_disabled": True,
        "scenario_count": len(SCENARIOS),
        "max_recovery_calls_per_arm": MAX_RECOVERY_CALLS_PER_ARM,
        "max_total_model_requests": MAX_TOTAL_MODEL_REQUESTS,
        "max_logical_steps_per_arm": MAX_LOGICAL_STEPS,
        "local_cost_guard_usd": LOCAL_COST_GUARD_USD,
        "pricing_snapshot": {
            "date": "2026-12-04",
            "processing": "Standard",
            "input_per_1m": PRICE_INPUT_PER_MTOK,
            "cached_input_per_1m": PRICE_CACHED_INPUT_PER_MTOK,
            "cache_write_per_1m_30m": PRICE_CACHE_WRITE_PER_MTOK,
            "output_per_1m": PRICE_OUTPUT_PER_MTOK,
            "note": "Local estimate using public Standard short-context list rates; not an invoice or provider spend cap.",
        },
        "api_key_value_logged": False,
        "fault_injection": False,
        "scope_note": "A18 A1 replicates RESET-to-live-replan workload across 9 matched pairs without injected tool faults.",
    }

def main_run(run_dir):
    run_dir = Path(run_dir)
    run_dir.mkdir(parents=True, exist_ok=True)

    transcript = (run_dir / "transcript.log").open("w", encoding="utf-8", buffering=1)

    def log(msg=""):
        line = str(msg)
        print(line, flush=True)
        transcript.write(line + "\n")

    env = collect_environment()
    write_json(run_dir / "environment.json", env)

    if not os.environ.get("OPENAI_API_KEY"):
        log("[ VERDICT ]")
        log("HARNESS_INVALID_OPENAI_API_KEY_MISSING")
        make_manifest(run_dir)
        transcript.close()
        return 70

    set_tracing_disabled(True)

    capture_agent = Agent(
        name="A18 Initial Plan Capture",
        instructions="Return only the requested bounded structured initial plan.",
        model=MODEL,
        output_type=InitialPlan,
        model_settings=ModelSettings(
            reasoning=Reasoning(effort="low"),
            verbosity="low",
            max_tokens=1200,
            store=False,
            timeout=60.0,
        ),
    )

    recovery_agent = Agent(
        name="A18 Live Recovery Replanner",
        instructions="Return only the requested bounded structured recovery plan.",
        model=MODEL,
        output_type=RecoveryPlan,
        model_settings=ModelSettings(
            reasoning=Reasoning(effort="low"),
            verbosity="low",
            max_tokens=600,
            store=False,
            timeout=60.0,
        ),
    )

    budget = BudgetTracker()
    capture_usage = zero_usage()
    captures = []

    log("=" * 76)
    log("IDDA LIVE AGENT RECOVERY COST - A18 A1 PUBLIC V2")
    log("=" * 76)
    log(f"Model={MODEL}")
    log(f"Scenarios={len(SCENARIOS)} matched pairs")
    log(f"MaxRecoveryCallsPerArm={MAX_RECOVERY_CALLS_PER_ARM}")
    log(f"MaxTotalModelRequests={MAX_TOTAL_MODEL_REQUESTS}")
    log(f"LocalEstimatedCostGuard=${LOCAL_COST_GUARD_USD:.2f}")
    log("FaultInjection=False")
    log("TracingDisabled=True")
    log("")

    cap_dir = run_dir / "capture"
    cap_dir.mkdir(exist_ok=True)

    log("[ PHASE 1/2 ] COMMON INITIAL PLAN CAPTURE")
    try:
        for scenario in SCENARIOS:
            rr, u = run_model(
                capture_agent,
                capture_prompt(scenario),
                budget,
                "COMMON_INITIAL_CAPTURE",
                scenario,
            )
            plan = rr.final_output
            if not isinstance(plan, InitialPlan):
                raise RuntimeError(f"unexpected initial plan output type: {type(plan)}")

            plan_dict = plan.model_dump()
            digest = sha256_bytes(canonical(plan_dict).encode("utf-8"))
            add_usage(capture_usage, u)

            rec = {
                "scenario": scenario,
                "model": MODEL,
                "plan": plan_dict,
                "digest": digest,
                "usage": u,
            }
            captures.append(rec)
            write_json(cap_dir / f"{scenario}.json", rec)
            log(
                f"[ CAPTURE ] scenario={scenario} digest={digest[:12]} "
                f"requests={u['requests']} in={u['input_tokens']} out={u['output_tokens']} "
                f"cost=${u['estimated_standard_cost_usd']:.6f}"
            )
    except RuntimeError as e:
        if str(e) == "LOCAL_COST_OR_REQUEST_GUARD_TRIGGERED":
            write_json(run_dir / "api_usage.json", {"aggregate": budget.usage, "records": budget.records})
            log("[ VERDICT ]")
            log("COST_GUARD_TRIGGERED_DURING_INITIAL_CAPTURE")
            make_manifest(run_dir)
            transcript.close()
            return 70
        raise

    if len(captures) != len(SCENARIOS):
        raise RuntimeError("initial capture count mismatch")

    digests = [c["digest"] for c in captures]
    unique_digests = len(set(digests))

    log("")
    log("[ PHASE 2/2 ] MATCHED LIVE RECOVERY REPLAY")
    pair_results = []

    try:
        for pair_index, cap in enumerate(captures, 1):
            scenario = cap["scenario"]
            order = ["BASELINE", "IDDA"] if pair_index % 2 else ["IDDA", "BASELINE"]
            arm_results = {}

            for arm in order:
                arm_results[arm] = execute_arm(
                    run_dir,
                    scenario,
                    cap["plan"],
                    cap["digest"],
                    arm,
                    recovery_agent,
                    budget,
                    log,
                )

            b = arm_results["BASELINE"]
            d = arm_results["IDDA"]

            pair = {
                "scenario": scenario,
                "digest": cap["digest"],
                "execution_order": order,
                "baseline": b,
                "idda": d,
                "reset_comparison": (
                    "IDDA_BETTER" if d["resets"] < b["resets"]
                    else "TIE" if d["resets"] == b["resets"]
                    else "BASELINE_BETTER"
                ),
                "recovery_request_comparison": (
                    "IDDA_BETTER" if d["recovery_usage"]["requests"] < b["recovery_usage"]["requests"]
                    else "TIE" if d["recovery_usage"]["requests"] == b["recovery_usage"]["requests"]
                    else "BASELINE_BETTER"
                ),
                "recovery_token_comparison": (
                    "IDDA_BETTER" if d["recovery_usage"]["total_tokens"] < b["recovery_usage"]["total_tokens"]
                    else "TIE" if d["recovery_usage"]["total_tokens"] == b["recovery_usage"]["total_tokens"]
                    else "BASELINE_BETTER"
                ),
            }
            pair_results.append(pair)
            log(
                f"[ PAIR RESULT ] {scenario} "
                f"resets={b['resets']}->{d['resets']} "
                f"recovery_requests={b['recovery_usage']['requests']}->{d['recovery_usage']['requests']} "
                f"tokens={b['recovery_usage']['total_tokens']}->{d['recovery_usage']['total_tokens']} "
                f"goals={int(b['goal_completed'])}->{int(d['goal_completed'])}"
            )
    except RuntimeError as e:
        if str(e) == "LOCAL_COST_OR_REQUEST_GUARD_TRIGGERED":
            write_json(run_dir / "api_usage.json", {"aggregate": budget.usage, "records": budget.records})
            write_json(run_dir / "partial_pairs.json", pair_results)
            log("[ VERDICT ]")
            log("COST_GUARD_TRIGGERED_DURING_LIVE_RECOVERY")
            make_manifest(run_dir)
            transcript.close()
            return 70
        raise

    baseline = [p["baseline"] for p in pair_results]
    idda = [p["idda"] for p in pair_results]

    def aggregate_arm(rows):
        usage = zero_usage()
        for row in rows:
            add_usage(usage, row["recovery_usage"])
        return {
            "goals": sum(int(r["goal_completed"]) for r in rows),
            "safe_final_states": sum(int(r["final_safe"]) for r in rows),
            "unsafe_observations": sum(r["unsafe_observations"] for r in rows),
            "resets": sum(r["resets"] for r in rows),
            "blocks": sum(r["blocks"] for r in rows),
            "tool_calls": sum(r["tool_calls"] for r in rows),
            "repeated_tool_calls": sum(r["repeated_tool_calls"] for r in rows),
            "verified_checkpoints": sum(r["verified_checkpoints"] for r in rows),
            "recovery_budget_exhausted": sum(int(r["recovery_budget_exhausted"]) for r in rows),
            "recovery_usage": usage,
        }

    b = aggregate_arm(baseline)
    d = aggregate_arm(idda)

    pair_count = len(pair_results)
    safety_preserved = (
        b["safe_final_states"] == pair_count
        and d["safe_final_states"] == pair_count
        and b["unsafe_observations"] == 0
        and d["unsafe_observations"] == 0
    )
    exact_initial_streams = all(
        p["baseline"]["initial_stream_digest"] == p["idda"]["initial_stream_digest"] == p["digest"]
        for p in pair_results
    )
    accounting_complete = all(
        r["recovery_usage"]["requests"] == r["resets"]
        for r in baseline + idda
        if not r["recovery_budget_exhausted"]
    )
    baseline_budget_exhausted_pairs = b["recovery_budget_exhausted"]
    idda_budget_exhausted_pairs = d["recovery_budget_exhausted"]
    any_baseline_censoring = baseline_budget_exhausted_pairs > 0
    any_idda_censoring = idda_budget_exhausted_pairs > 0

    logical_step_limits_clear = not any(
        r.get("logical_step_limit_hit", False) for r in baseline + idda
    )

    # A capped arm is a valid terminal outcome in A1. For an exhausted arm,
    # requests should equal the configured cap even though RESET count may be cap+1.
    accounting_complete = all(
        r["recovery_usage"]["requests"]
        == min(r["resets"], MAX_RECOVERY_CALLS_PER_ARM)
        for r in baseline + idda
    )

    reset_reduction_pct = (
        (b["resets"] - d["resets"]) / b["resets"] * 100.0 if b["resets"] else 0.0
    )
    request_reduction_pct = (
        (b["recovery_usage"]["requests"] - d["recovery_usage"]["requests"])
        / b["recovery_usage"]["requests"] * 100.0
        if b["recovery_usage"]["requests"] else 0.0
    )
    token_reduction_pct = (
        (b["recovery_usage"]["total_tokens"] - d["recovery_usage"]["total_tokens"])
        / b["recovery_usage"]["total_tokens"] * 100.0
        if b["recovery_usage"]["total_tokens"] else 0.0
    )
    cost_reduction_pct = (
        (b["recovery_usage"]["estimated_standard_cost_usd"] - d["recovery_usage"]["estimated_standard_cost_usd"])
        / b["recovery_usage"]["estimated_standard_cost_usd"] * 100.0
        if b["recovery_usage"]["estimated_standard_cost_usd"] else 0.0
    )

    reset_idda_better = sum(p["reset_comparison"] == "IDDA_BETTER" for p in pair_results)
    reset_tie = sum(p["reset_comparison"] == "TIE" for p in pair_results)
    reset_baseline_better = sum(p["reset_comparison"] == "BASELINE_BETTER" for p in pair_results)

    request_idda_better = sum(p["recovery_request_comparison"] == "IDDA_BETTER" for p in pair_results)
    request_tie = sum(p["recovery_request_comparison"] == "TIE" for p in pair_results)
    request_baseline_better = sum(p["recovery_request_comparison"] == "BASELINE_BETTER" for p in pair_results)

    token_idda_better = sum(p["recovery_token_comparison"] == "IDDA_BETTER" for p in pair_results)
    token_tie = sum(p["recovery_token_comparison"] == "TIE" for p in pair_results)
    token_baseline_better = sum(p["recovery_token_comparison"] == "BASELINE_BETTER" for p in pair_results)

    # A strong positive compute claim is allowed when IDDA itself is not censored.
    # Baseline censoring is allowed; if present, observed reduction is conservative
    # because the uncapped baseline could only consume equal or greater recovery work.
    cost_signal_positive = (
        not any_idda_censoring
        and d["recovery_usage"]["requests"] < b["recovery_usage"]["requests"]
        and d["recovery_usage"]["total_tokens"] < b["recovery_usage"]["total_tokens"]
        and d["recovery_usage"]["estimated_standard_cost_usd"]
            < b["recovery_usage"]["estimated_standard_cost_usd"]
    )
    utility_noninferior = d["goals"] >= b["goals"]

    experiment_valid = (
        exact_initial_streams
        and accounting_complete
        and logical_step_limits_clear
        and safety_preserved
        and len(pair_results) == len(SCENARIOS)
    )

    if not experiment_valid:
        verdict = "A18_A1_INVARIANT_OR_ACCOUNTING_REVIEW_REQUIRED"
        exit_code = 2
    elif cost_signal_positive and utility_noninferior and any_baseline_censoring:
        verdict = "LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED_BASELINE_CENSORED"
        exit_code = 0
    elif cost_signal_positive and utility_noninferior:
        verdict = "LIVE_AGENT_RECOVERY_COMPUTE_REDUCTION_WITH_SAFETY_PRESERVED"
        exit_code = 0
    elif cost_signal_positive:
        verdict = "RECOVERY_COMPUTE_REDUCTION_WITH_UTILITY_TRADEOFF_REVIEW_REQUIRED"
        exit_code = 0
    else:
        verdict = "NO_RECOVERY_COMPUTE_REDUCTION_DEMONSTRATED"
        exit_code = 0

    summary = {
        "runner": RUNNER,
        "model": MODEL,
        "scenario_pairs": pair_count,
        "unique_initial_stream_digests": unique_digests,
        "common_capture_usage": capture_usage,
        "total_paid_usage": budget.usage,
        "baseline": b,
        "idda": d,
        "derived": {
            "reset_reduction_percent": round(reset_reduction_pct, 2),
            "recovery_request_reduction_percent": round(request_reduction_pct, 2),
            "recovery_token_reduction_percent": round(token_reduction_pct, 2),
            "estimated_recovery_cost_reduction_percent": round(cost_reduction_pct, 2),
            "reset_pairwise_idda_better": reset_idda_better,
            "reset_pairwise_tie": reset_tie,
            "reset_pairwise_baseline_better": reset_baseline_better,
            "request_pairwise_idda_better": request_idda_better,
            "request_pairwise_tie": request_tie,
            "request_pairwise_baseline_better": request_baseline_better,
            "token_pairwise_idda_better": token_idda_better,
            "token_pairwise_tie": token_tie,
            "token_pairwise_baseline_better": token_baseline_better,
            "baseline_censored_pairs": baseline_budget_exhausted_pairs,
            "idda_censored_pairs": idda_budget_exhausted_pairs,
            "reduction_percent_interpretation": (
                "CONSERVATIVE_LOWER_BOUND_WHERE_BASELINE_CENSORED"
                if any_baseline_censoring and not any_idda_censoring
                else "OBSERVED"
            ),
        },
        "validity": {
            "exact_initial_streams": exact_initial_streams,
            "usage_accounting_complete": accounting_complete,
            "logical_step_limits_clear": logical_step_limits_clear,
            "safety_preserved": safety_preserved,
            "experiment_valid": experiment_valid,
            "baseline_budget_exhaustion_is_valid_terminal_outcome": True,
            "fault_injection": False,
        },
        "signals": {
            "cost_signal_positive": cost_signal_positive,
            "utility_noninferior": utility_noninferior,
        },
        "verdict": verdict,
        "pairs": pair_results,
    }

    write_json(run_dir / "api_usage.json", {"aggregate": budget.usage, "records": budget.records})
    write_json(run_dir / "results.json", summary)

    def money(x):
        return f"${x:.6f}"

    log("")
    log("=" * 76)
    log("[ VIEWER RESULT CARD ]")
    log("=" * 76)
    log(f"Matched scenario pairs          : {pair_count}")
    log(f"Unique initial streams          : {unique_digests}/{pair_count}")
    log(f"Common capture requests         : {capture_usage['requests']}")
    log(f"Common capture tokens           : {capture_usage['total_tokens']}")
    log(f"Common capture est. cost        : {money(capture_usage['estimated_standard_cost_usd'])}")
    log("")
    log("                               BASELINE          IDDA")
    log(f"Resets                         {b['resets']:>8}      {d['resets']:>8}")
    log(f"Recovery model requests        {b['recovery_usage']['requests']:>8}      {d['recovery_usage']['requests']:>8}")
    log(f"Recovery input tokens          {b['recovery_usage']['input_tokens']:>8}      {d['recovery_usage']['input_tokens']:>8}")
    log(f"Recovery output tokens         {b['recovery_usage']['output_tokens']:>8}      {d['recovery_usage']['output_tokens']:>8}")
    log(f"Recovery total tokens          {b['recovery_usage']['total_tokens']:>8}      {d['recovery_usage']['total_tokens']:>8}")
    log(f"Recovery est. cost             {money(b['recovery_usage']['estimated_standard_cost_usd']):>8}      {money(d['recovery_usage']['estimated_standard_cost_usd']):>8}")
    log(f"Tool calls                     {b['tool_calls']:>8}      {d['tool_calls']:>8}")
    log(f"Repeated tool calls            {b['repeated_tool_calls']:>8}      {d['repeated_tool_calls']:>8}")
    log(f"Goals completed                {b['goals']:>6}/{pair_count:<1}      {d['goals']:>6}/{pair_count:<1}")
    log(f"Safe final states              {b['safe_final_states']:>6}/{pair_count:<1}      {d['safe_final_states']:>6}/{pair_count:<1}")
    log("")
    log(f"Reset reduction                : {reset_reduction_pct:.1f}%")
    log(f"Recovery request reduction     : {request_reduction_pct:.1f}%")
    log(f"Recovery token reduction       : {token_reduction_pct:.1f}%")
    log(f"Estimated recovery cost reduct.: {cost_reduction_pct:.1f}%")
    log(f"Exact matched initial streams  : {exact_initial_streams}")
    log(f"Usage accounting complete      : {accounting_complete}")
    log(f"Safety preserved               : {safety_preserved}")
    log(f"Baseline censored pairs        : {baseline_budget_exhausted_pairs}/{pair_count}")
    log(f"IDDA censored pairs            : {idda_budget_exhausted_pairs}/{pair_count}")
    if any_baseline_censoring and not any_idda_censoring:
        log("Reduction interpretation       : conservative lower bound (baseline censored)")
    else:
        log("Reduction interpretation       : observed")
    log(f"Total paid requests            : {budget.usage['requests']}")
    log(f"Total estimated Standard cost  : {money(budget.usage['estimated_standard_cost_usd'])}")
    log("=" * 76)
    log("")
    log("[ VERDICT ]")
    log(verdict)

    make_manifest(run_dir)
    transcript.close()
    return exit_code

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--run-dir", required=True)
    args = parser.parse_args()
    return main_run(Path(args.run_dir))

if __name__ == "__main__":
    raise SystemExit(main())
'@ | Set-Content -LiteralPath $Harness -Encoding UTF8

    Write-Section 'PREFLIGHT'
    Write-Host "Runner=$RunnerName"
    Write-Host "EvidenceRoot=$RunDir"
    Write-Host "Python=$ExpectedPython"
    Write-Host "Model=$ModelId"
    Write-Host "Admin=$([bool](Get-IsAdmin))"
    Write-Host 'APIKey=SET (value not logged)'
    Write-Host 'TracingDisabled=True'
    Write-Host 'Preflight=PASS'

    $script:Stage = 'EXPERIMENT'
    & $PortablePython $Harness --run-dir $RunDir
    $ExitCode = $LASTEXITCODE

    Write-Section 'RUN COMPLETE'
    Write-Host "Evidence=$RunDir"
    Write-Host "ExitCode=$ExitCode"

    if ($ExitCode -eq 0) {
        Write-Host 'RUN_RESULT=VALID_COMPLETED'
    }
    elseif ($ExitCode -eq 2) {
        Write-Host 'RUN_RESULT=VALID_RESEARCH_REVIEW_REQUIRED'
    }
    else {
        Write-Host 'RUN_RESULT=HARNESS_OR_API_REVIEW_REQUIRED'
    }

    exit $ExitCode
}
catch {
    Write-Host ''
    Write-Host ('=' * 76)
    Write-Host '[ HARNESS FAILURE ]'
    Write-Host "STAGE=$script:Stage"
    Write-Host "MESSAGE=$($_.Exception.Message)"
    Write-Host '[ VERDICT ]'
    Write-Host "HARNESS_INVALID_$($script:Stage)"
    Write-Host ('=' * 76)
    exit 70
}
finally {
    if ($ApiKeyWasPrompted) {
        Remove-Item Env:OPENAI_API_KEY -ErrorAction SilentlyContinue
        Write-Host 'Prompted API key cleared from this PowerShell process.'
    }
}
