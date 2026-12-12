[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SpecFile,

    [Parameter(Mandatory = $true)]
    [string]$SummaryFile,

    [string]$WorkDir = (Get-Location).Path,

    [ValidateSet("read-only", "workspace-write", "danger-full-access")]
    [string]$Sandbox = "workspace-write",

    [string]$Model = "gpt-6.3-astra",

    [ValidateSet("", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent")]
    [string]$ReasoningEffort = "medium",

    [switch]$ResumeLast,

    [switch]$SkipGitCheck,

    [string[]]$Image = @(),

    [string]$LogFile = "",

    [string]$DiffFile = "",

    [switch]$StreamOutput
)

$ErrorActionPreference = "Stop"

# Ensure clean UTF-8 (no BOM) for both stdin piping to native binaries and console output
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8NoBom
[Console]::InputEncoding  = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom

function Derive-CompanionPath {
    param(
        [string]$BasePath,
        [string]$NewExtension
    )
    if ($BasePath -match '-summary\.md$') {
        return ($BasePath -replace '-summary\.md$', $NewExtension)
    }
    if ($BasePath -match '\.md$') {
        return ($BasePath -replace '\.md$', $NewExtension)
    }
    return ($BasePath + $NewExtension)
}

function Resolve-GitPath {
    param(
        [string]$RepoDir,
        [string]$GitRelPath
    )
    $lines = @(& git -C $RepoDir rev-parse --git-path $GitRelPath 2>$null)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0 -or [string]::IsNullOrWhiteSpace($lines[0])) {
        return $null
    }
    $raw = $lines[0].Trim()
    if ([System.IO.Path]::IsPathRooted($raw)) {
        return [System.IO.Path]::GetFullPath($raw)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $RepoDir $raw))
}

function Get-WorkspaceTreeSnapshot {
    param(
        [string]$GitRoot,
        [string]$TempDir,
        [int64]$MaxUntrackedBytes = 1048576
    )
    $tmpIdx = Join-Path $TempDir ("codex-snap-" + [System.Guid]::NewGuid().ToString("N") + ".idx")
    $pathspecFile = Join-Path $TempDir ("codex-snap-" + [System.Guid]::NewGuid().ToString("N") + ".paths")
    $hadPrevIdx = Test-Path Env:GIT_INDEX_FILE
    $prevIdx = $env:GIT_INDEX_FILE

    $prevEap = $ErrorActionPreference
    $hasNativeEap = Test-Path Variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativeEap) {
        $prevNativeEap = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    $ErrorActionPreference = "Continue"

    try {
        # Seed temporary index from real git index without modifying user's staging area or HEAD
        $realIdx = Resolve-GitPath -RepoDir $GitRoot -GitRelPath "index"
        if ($realIdx -and (Test-Path -LiteralPath $realIdx -PathType Leaf)) {
            [System.IO.File]::Copy($realIdx, $tmpIdx, $true)
        }

        $env:GIT_INDEX_FILE = $tmpIdx

        # Stage modifications & deletions to tracked/staged files into the temporary index
        & git -C $GitRoot add -u -- 2>$null | Out-Null

        # Stage small untracked non-ignored files (skip large binaries/databases > MaxUntrackedBytes)
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = "git"
        $psi.Arguments = "-C `"$GitRoot`" -c core.quotepath=false ls-files --others --exclude-standard -z"
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = $utf8NoBom
        $proc = [System.Diagnostics.Process]::Start($psi)
        $rawUntracked = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()

        if ($proc.ExitCode -eq 0 -and -not [string]::IsNullOrEmpty($rawUntracked)) {
            $eligible = [System.Collections.Generic.List[string]]::new()
            foreach ($rel in ($rawUntracked -split "`0")) {
                if ([string]::IsNullOrEmpty($rel)) { continue }
                $full = Join-Path $GitRoot ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar)
                if ([System.IO.File]::Exists($full)) {
                    try {
                        $info = [System.IO.FileInfo]::new($full)
                        if ($info.Length -le $MaxUntrackedBytes) {
                            $eligible.Add($rel)
                        }
                    } catch { }
                }
            }
            if ($eligible.Count -gt 0) {
                $ms = [System.IO.MemoryStream]::new()
                try {
                    foreach ($item in $eligible) {
                        $bytes = $utf8NoBom.GetBytes($item)
                        $ms.Write($bytes, 0, $bytes.Length)
                        $ms.WriteByte(0)
                    }
                    [System.IO.File]::WriteAllBytes($pathspecFile, $ms.ToArray())
                } finally {
                    $ms.Dispose()
                }
                & git -C $GitRoot add --pathspec-from-file="$pathspecFile" --pathspec-file-nul 2>$null | Out-Null
            }
        }

        $treeLines = @(& git -C $GitRoot write-tree 2>$null)
        if ($LASTEXITCODE -eq 0 -and $treeLines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($treeLines[0])) {
            return $treeLines[0].Trim()
        }
        return $null
    }
    catch {
        return $null
    }
    finally {
        if ($hadPrevIdx) {
            $env:GIT_INDEX_FILE = $prevIdx
        } else {
            Remove-Item Env:GIT_INDEX_FILE -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $tmpIdx) { Remove-Item -LiteralPath $tmpIdx -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $pathspecFile) { Remove-Item -LiteralPath $pathspecFile -Force -ErrorAction SilentlyContinue }
        $ErrorActionPreference = $prevEap
        if ($hasNativeEap) { $PSNativeCommandUseErrorActionPreference = $prevNativeEap }
    }
}

# 1. Resolve Codex CLI executable
$codexExe = $null
$cmd = Get-Command codex -ErrorAction SilentlyContinue
if ($cmd) {
    $codexExe = $cmd.Source
}
if (-not $codexExe) {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex\bin\codex.exe"),
        (Join-Path $HOME ".codex\packages\standalone\current\bin\codex.exe"),
        (Join-Path $env:APPDATA "npm\codex.cmd")
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            $codexExe = $candidate
            break
        }
    }
}
if (-not $codexExe) {
    Write-Error "[CODEX-WORKER] Could not locate codex executable. Ensure OpenAI Codex CLI is installed."
    exit 127
}

# 2. Validate paths and ensure output directories exist
$WorkDir     = [System.IO.Path]::GetFullPath($WorkDir)
$SpecFile    = [System.IO.Path]::GetFullPath($SpecFile)
$SummaryFile = [System.IO.Path]::GetFullPath($SummaryFile)
if ([string]::IsNullOrWhiteSpace($LogFile)) {
    $LogFile = Derive-CompanionPath -BasePath $SummaryFile -NewExtension ".log"
} else {
    $LogFile = [System.IO.Path]::GetFullPath($LogFile)
}
if ([string]::IsNullOrWhiteSpace($DiffFile)) {
    $DiffFile = Derive-CompanionPath -BasePath $SummaryFile -NewExtension ".patch"
} else {
    $DiffFile = [System.IO.Path]::GetFullPath($DiffFile)
}

if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) {
    Write-Error "[CODEX-WORKER] WorkDir does not exist: $WorkDir"
    exit 2
}
if (-not (Test-Path -LiteralPath $SpecFile -PathType Leaf)) {
    Write-Error "[CODEX-WORKER] SpecFile does not exist: $SpecFile"
    exit 2
}

$summaryDir = Split-Path -Parent $SummaryFile
foreach ($outPath in @($SummaryFile, $LogFile, $DiffFile)) {
    $dir = Split-Path -Parent $outPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $outPath) {
        Remove-Item -LiteralPath $outPath -Force
    }
}

# 3. Detect Git repository, auto-exclude .codex-tasks/, and capture pre-run workspace tree snapshot
$gitRoot = $null
$beforeTree = $null
$hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
if ($hasGit) {
    $prevEap = $ErrorActionPreference
    $hasNativeEap = Test-Path Variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativeEap) {
        $prevNativeEap = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    $ErrorActionPreference = "Continue"
    try {
        $inLines = @(& git -C $WorkDir rev-parse --is-inside-work-tree 2>$null)
        if ($LASTEXITCODE -eq 0 -and $inLines.Count -gt 0 -and $inLines[0].Trim() -eq "true") {
            $topLines = @(& git -C $WorkDir rev-parse --show-toplevel 2>$null)
            if ($LASTEXITCODE -eq 0 -and $topLines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($topLines[0])) {
                $gitRoot = [System.IO.Path]::GetFullPath($topLines[0].Trim())
            }
        }
    } finally {
        $ErrorActionPreference = $prevEap
        if ($hasNativeEap) { $PSNativeCommandUseErrorActionPreference = $prevNativeEap }
    }
}

if ($gitRoot) {
    $excludeFile = Resolve-GitPath -RepoDir $gitRoot -GitRelPath "info/exclude"
    if ($excludeFile) {
        $excludeDir = Split-Path -Parent $excludeFile
        if ($excludeDir -and -not (Test-Path -LiteralPath $excludeDir)) {
            New-Item -ItemType Directory -Path $excludeDir -Force | Out-Null
        }
        $existing = if (Test-Path -LiteralPath $excludeFile -PathType Leaf) {
            Get-Content -LiteralPath $excludeFile -Encoding UTF8 -ErrorAction SilentlyContinue
        } else { @() }
        if ($existing -notcontains ".codex-tasks/") {
            Add-Content -LiteralPath $excludeFile -Value "`n# Antigravity codex-worker task artifacts`n.codex-tasks/" -Encoding UTF8
        }
    }

    if ($Sandbox -ne "read-only") {
        $beforeTree = Get-WorkspaceTreeSnapshot -GitRoot $gitRoot -TempDir $summaryDir
    }
}

# 4. Build codex exec argument list
$codexArgs = @(
    "exec",
    "--cd", $WorkDir,
    "--sandbox", $Sandbox,
    "--color", "never"
)

if ($ResumeLast) {
    $codexArgs += @("resume", "--last")
}
if ($SkipGitCheck) {
    $codexArgs += "--skip-git-repo-check"
}
if ($Model -ne "") {
    $codexArgs += @("--model", $Model)
}
if ($ReasoningEffort -ne "") {
    $codexArgs += @("-c", "model_reasoning_effort=`"$ReasoningEffort`"")
}
foreach ($img in $Image) {
    if ($img) {
        $codexArgs += @("--image", ([System.IO.Path]::GetFullPath($img)))
    }
}

$codexArgs += @("--output-last-message", $SummaryFile, "-")

$specContent = Get-Content -LiteralPath $SpecFile -Raw -Encoding UTF8
if ([string]::IsNullOrWhiteSpace($specContent)) {
    Write-Error "[CODEX-WORKER] SpecFile is empty: $SpecFile"
    exit 2
}

# 5. Run Codex with stdout/stderr offloaded to LogFile (keeps caller context lean)
$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$exitCode = 0
Push-Location -LiteralPath $WorkDir
try {
    $prevEap = $ErrorActionPreference
    $hasNativeEap = Test-Path Variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativeEap) {
        $prevNativeEap = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    $ErrorActionPreference = "Continue"
    try {
        if ($StreamOutput) {
            $specContent | & $codexExe @codexArgs 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $LogFile
        } else {
            $specContent | & $codexExe @codexArgs 2>&1 | ForEach-Object { "$_" } | Out-File -LiteralPath $LogFile -Encoding utf8
        }
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prevEap
        if ($hasNativeEap) { $PSNativeCommandUseErrorActionPreference = $prevNativeEap }
    }
}
finally {
    Pop-Location
    $stopwatch.Stop()
}

$elapsedSec = [int][Math]::Round($stopwatch.Elapsed.TotalSeconds)

# 6. Emit concise structured completion receipt (+ automatic net delta patch when modified)
if ($exitCode -ne 0) {
    Write-Host "[CODEX-WORKER] Status  : FAILED (exit $exitCode, ${elapsedSec}s)"
    Write-Host "[CODEX-WORKER] WorkDir : $WorkDir"
    Write-Host "[CODEX-WORKER] Log     : $LogFile"
    if (Test-Path -LiteralPath $LogFile -PathType Leaf) {
        Write-Host "--- Last 40 Lines of Log ---"
        Get-Content -LiteralPath $LogFile -Tail 40 -Encoding UTF8
    }
    exit $exitCode
}

Write-Host "[CODEX-WORKER] Status  : OK (exit 0, ${elapsedSec}s)"
Write-Host "[CODEX-WORKER] WorkDir : $WorkDir"
Write-Host "[CODEX-WORKER] Sandbox : $Sandbox | ResumeLast: $ResumeLast | Model: $(if ($Model) { $Model } else { '(default)' }) | Effort: $(if ($ReasoningEffort) { $ReasoningEffort } else { '(default)' })"
Write-Host "[CODEX-WORKER] Log     : $LogFile"
if (Test-Path -LiteralPath $SummaryFile -PathType Leaf) {
    Write-Host "[CODEX-WORKER] Summary : $SummaryFile"
} else {
    Write-Host "[CODEX-WORKER] Summary : (warning: file not created at $SummaryFile)"
}

if ($beforeTree -and $gitRoot) {
    $afterTree = Get-WorkspaceTreeSnapshot -GitRoot $gitRoot -TempDir $summaryDir
    if ($afterTree) {
        if ($afterTree -eq $beforeTree) {
            Write-Host "[CODEX-WORKER] Diff    : (no workspace changes)"
        } else {
            $prevEap = $ErrorActionPreference
            $hasNativeEap = Test-Path Variable:PSNativeCommandUseErrorActionPreference
            if ($hasNativeEap) {
                $prevNativeEap = $PSNativeCommandUseErrorActionPreference
                $PSNativeCommandUseErrorActionPreference = $false
            }
            $ErrorActionPreference = "Continue"
            try {
                & git -C $gitRoot -c core.quotepath=false diff --no-ext-diff --no-color --output="$DiffFile" $beforeTree $afterTree 2>$null
                $statLines = @(& git -C $gitRoot -c core.quotepath=false diff --no-ext-diff --no-color --stat=100,80 $beforeTree $afterTree 2>$null)
            } finally {
                $ErrorActionPreference = $prevEap
                if ($hasNativeEap) { $PSNativeCommandUseErrorActionPreference = $prevNativeEap }
            }
            $summaryStat = if ($statLines.Count -gt 0) { $statLines[-1].Trim() } else { "changes recorded" }
            Write-Host "[CODEX-WORKER] Diff    : $DiffFile ($summaryStat)"
            if ($statLines.Count -gt 0) {
                Write-Host "--- Net Delta vs Pre-Run Snapshot ---"
                $maxStatFiles = 40
                if ($statLines.Count -gt ($maxStatFiles + 1)) {
                    $statLines[0..($maxStatFiles - 1)] | ForEach-Object { Write-Host $_ }
                    Write-Host " ... ($($statLines.Count - 1 - $maxStatFiles) more files; see $DiffFile)"
                    Write-Host $statLines[-1]
                } else {
                    $statLines | ForEach-Object { Write-Host $_ }
                }
            }
        }
    }
}

exit 0
