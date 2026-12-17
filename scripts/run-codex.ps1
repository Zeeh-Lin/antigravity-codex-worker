[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SpecFile,
    [Parameter(Mandatory = $true)][string]$SummaryFile,
    [string]$WorkDir = (Get-Location).Path,
    [ValidateSet("read-only", "workspace-write", "danger-full-access")][string]$Sandbox = "workspace-write",
    [string]$Model = "gpt-6.3-astra",
    [ValidateSet("", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent")][string]$ReasoningEffort = "medium",
    [switch]$ResumeLast,
    [switch]$SkipGitCheck,
    [string[]]$Image = @(),
    [string]$LogFile = "",
    [string]$DiffFile = "",
    [switch]$StreamOutput,
    [string]$ResumeSession = ""
)

$ErrorActionPreference = "Stop"
if (Test-Path Variable:PSNativeCommandUseErrorActionPreference) { $PSNativeCommandUseErrorActionPreference = $false }

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8NoBom
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom

function Get-CompanionPath([string]$Base, [string]$Ext) {
    if ($Base -match '-summary\.md$') { return ($Base -replace '-summary\.md$', $Ext) }
    if ($Base -match '\.md$') { return ($Base -replace '\.md$', $Ext) }
    return ($Base + $Ext)
}

function Invoke-GitRaw([string]$Dir, [string]$ArgsStr) {
    $psi = [System.Diagnostics.ProcessStartInfo]::new("git", "-C `"$Dir`" -c core.quotepath=false $ArgsStr")
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $utf8NoBom
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    $errText = $errTask.GetAwaiter().GetResult()
    return @{ Code = $p.ExitCode; Out = $out; Error = $errText }
}

function Resolve-GitPath([string]$Dir, [string]$Rel) {
    $r = Invoke-GitRaw $Dir "rev-parse --git-path `"$Rel`""
    if ($r.Code -ne 0 -or [string]::IsNullOrWhiteSpace($r.Out)) { return $null }
    $p = ($r.Out -split "`r?`n")[0].Trim()
    return [System.IO.Path]::GetFullPath($(if ([System.IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $Dir $p }))
}

function Read-Git([string]$CommandLine) {
    $r = Invoke-GitRaw $gitRoot $CommandLine
    if ($r.Code -ne 0) { throw "git $CommandLine failed ($($r.Code)): $($r.Error)" }
    return $r.Out
}

function Block-Commit([string]$Reason) {
    if (-not $script:blockReason) { $script:blockReason = $Reason }
}

function Get-DirtyPaths {
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($item in ((Read-Git "status --porcelain --no-renames -uall -z") -split "`0")) {
        if ($item.Length -ge 4) { [void]$set.Add($item.Substring(3)) }
    }
    return ,$set
}

function Get-TreeSnapshot([string]$GitRoot, [string]$TmpDir, [int64]$MaxBytes = 1048576) {
    $id = [System.Guid]::NewGuid().ToString("N")
    $tmpIdx = Join-Path $TmpDir "codex-snap-$id.idx"
    $psFile = Join-Path $TmpDir "codex-snap-$id.paths"
    $hadIdx = Test-Path Env:GIT_INDEX_FILE; $prevIdx = $env:GIT_INDEX_FILE
    try {
        $realIdx = Resolve-GitPath $GitRoot "index"
        if (-not $realIdx) { throw "Cannot resolve index" }
        if ((Test-Path -LiteralPath $realIdx -PathType Leaf)) { [System.IO.File]::Copy($realIdx, $tmpIdx, $true) }
        $env:GIT_INDEX_FILE = $tmpIdx
        [void](Read-Git "add -u --")

        $u = Read-Git "ls-files --others --exclude-standard -z"
        if ($u) {
            $ms = [System.IO.MemoryStream]::new()
            try {
                foreach ($rel in ($u -split "`0")) {
                    if (-not $rel) { continue }
                    $full = Join-Path $GitRoot ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar)
                    $file = Get-Item -LiteralPath $full -Force
                    if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                        (-not $file.PSIsContainer -and $file.Length -le $MaxBytes)) {
                        $b = $utf8NoBom.GetBytes($rel); $ms.Write($b, 0, $b.Length); $ms.WriteByte(0)
                    } else {
                        Write-Warning "Omitted untracked path (> 1 MiB or unsupported): $rel"
                        $script:incomplete = $true
                    }
                }
                if ($ms.Length -gt 0) {
                    [System.IO.File]::WriteAllBytes($psFile, $ms.ToArray())
                    [void](Read-Git "--literal-pathspecs add --pathspec-from-file=`"$psFile`" --pathspec-file-nul")
                }
            } finally { $ms.Dispose() }
        }

        $tree = (Read-Git "write-tree").Trim()
        if (-not $tree) { throw "Missing tree hash" }
        return $tree
    } finally {
        if ($hadIdx) { $env:GIT_INDEX_FILE = $prevIdx } else { Remove-Item Env:GIT_INDEX_FILE -ErrorAction SilentlyContinue }
        Remove-Item -LiteralPath $tmpIdx, $psFile -Force -ErrorAction SilentlyContinue
    }
}

function Resolve-CodexExecutable {
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $candidates = [System.Collections.Generic.List[string]]::new()
    $addCandidate = {
        param([string]$Path)
        if ([string]::IsNullOrWhiteSpace($Path)) { return }
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            $full = [System.IO.Path]::GetFullPath($Path)
            if ($seen.Add($full)) { $candidates.Add($full) }
        }
    }

    foreach ($c in @(Get-Command codex -All -ErrorAction SilentlyContinue)) {
        if ($c.Source) { & $addCandidate $c.Source }
    }
    foreach ($p in @(
        (Join-Path $HOME ".codex\packages\app-server-daemon\current\bin\codex.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex\bin\codex.exe"),
        (Join-Path $HOME ".codex\packages\standalone\current\bin\codex.exe"),
        $(if ($env:APPDATA) { Join-Path $env:APPDATA "npm\codex.cmd" })
    )) {
        & $addCandidate $p
    }

    # Fast path: check Codex Desktop bundled CLI recorded in ~/.codex/config.toml
    $foundAppCli = $false
    $cfgPath = Join-Path $HOME ".codex\config.toml"
    if (Test-Path -LiteralPath $cfgPath -PathType Leaf) {
        try {
            $cfgRaw = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($cfgRaw) {
                $m = [regex]::Match($cfgRaw, '(?m)CODEX_CLI_PATH\s*=\s*([''"])([^''"]+)\1')
                if ($m.Success) {
                    $cfgCli = $m.Groups[2].Value
                    if ($m.Groups[1].Value -eq '"') { $cfgCli = $cfgCli -replace '\\\\', '\' }
                    if (Test-Path -LiteralPath $cfgCli -PathType Leaf) {
                        & $addCandidate $cfgCli
                        $foundAppCli = $true
                    }
                }
            }
        } catch { }
    }

    # Fallback: query Appx package only if config.toml path was absent/stale
    if (-not $foundAppCli -and (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
        try {
            foreach ($pkg in @(Get-AppxPackage -Name OpenAI.Codex -ErrorAction SilentlyContinue)) {
                if ($pkg.InstallLocation) {
                    & $addCandidate (Join-Path $pkg.InstallLocation "app\resources\codex.exe")
                }
            }
        } catch { }
    }

    if ($candidates.Count -eq 0) { return $null }
    if ($candidates.Count -eq 1) { return $candidates[0] }

    $bestPath = $candidates[0]
    $bestVer = [version]"0.0.0"
    $bestIsExe = $bestPath.EndsWith(".exe", [System.StringComparison]::OrdinalIgnoreCase)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        foreach ($cand in $candidates) {
            $ver = [version]"0.0.0"
            try {
                $out = (& $cand --version 2>$null | Out-String)
                $vm = [regex]::Match($out, '(\d+\.\d+\.\d+(?:\.\d+)?)')
                if ($vm.Success) { $ver = [version]$vm.Groups[1].Value }
            } catch { }
            $isExe = $cand.EndsWith(".exe", [System.StringComparison]::OrdinalIgnoreCase)
            if ($ver -gt $bestVer -or ($ver -eq $bestVer -and $isExe -and -not $bestIsExe)) {
                $bestVer = $ver
                $bestPath = $cand
                $bestIsExe = $isExe
            }
        }
    } finally { $ErrorActionPreference = $prevEap }
    return $bestPath
}

$uuid = '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12} Codex CLI (prefer highest installed version)
$codexExe = Resolve-CodexExecutable
if (-not $codexExe) { Write-Error "[CODEX-WORKER] Could not locate codex executable."; exit 127 }

# 2. Validate & prepare paths
$WorkDir     = [System.IO.Path]::GetFullPath($WorkDir)
$SpecFile    = [System.IO.Path]::GetFullPath($SpecFile)
$SummaryFile = [System.IO.Path]::GetFullPath($SummaryFile)
$LogFile     = [System.IO.Path]::GetFullPath($(if ($LogFile) { $LogFile } else { Get-CompanionPath $SummaryFile ".log" }))
$DiffFile    = [System.IO.Path]::GetFullPath($(if ($DiffFile) { $DiffFile } else { Get-CompanionPath $SummaryFile ".patch" }))
if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) { Write-Error "[CODEX-WORKER] WorkDir not found: $WorkDir"; exit 2 }
if (-not (Test-Path -LiteralPath $SpecFile -PathType Leaf))     { Write-Error "[CODEX-WORKER] SpecFile not found: $SpecFile"; exit 2 }

$specContent = Get-Content -LiteralPath $SpecFile -Raw -Encoding UTF8
if ([string]::IsNullOrWhiteSpace($specContent)) { Write-Error "[CODEX-WORKER] SpecFile is empty: $SpecFile"; exit 2 }

$summaryDir = Split-Path -Parent $SummaryFile
foreach ($outPath in @($SummaryFile, $LogFile, $DiffFile)) {
    $d = Split-Path -Parent $outPath
    if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
}


if ($ResumeSession -and ($ResumeLast -or $ResumeSession -notmatch $uuid)) {
    [Console]::Error.WriteLine("Use one resume option and a session UUID")
    exit 2
}

# 1. Resolve Codex CLI (prefer highest installed version)
$codexExe = Resolve-CodexExecutable
if (-not $codexExe) { Write-Error "[CODEX-WORKER] Could not locate codex executable."; exit 127 }

# 2. Validate & prepare paths
$WorkDir     = [System.IO.Path]::GetFullPath($WorkDir)
$SpecFile    = [System.IO.Path]::GetFullPath($SpecFile)
$SummaryFile = [System.IO.Path]::GetFullPath($SummaryFile)
$LogFile     = [System.IO.Path]::GetFullPath($(if ($LogFile) { $LogFile } else { Get-CompanionPath $SummaryFile ".log" }))
$DiffFile    = [System.IO.Path]::GetFullPath($(if ($DiffFile) { $DiffFile } else { Get-CompanionPath $SummaryFile ".patch" }))
if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) { Write-Error "[CODEX-WORKER] WorkDir not found: $WorkDir"; exit 2 }
if (-not (Test-Path -LiteralPath $SpecFile -PathType Leaf))     { Write-Error "[CODEX-WORKER] SpecFile not found: $SpecFile"; exit 2 }

$specContent = Get-Content -LiteralPath $SpecFile -Raw -Encoding UTF8
if ([string]::IsNullOrWhiteSpace($specContent)) { Write-Error "[CODEX-WORKER] SpecFile is empty: $SpecFile"; exit 2 }

$summaryDir = Split-Path -Parent $SummaryFile
foreach ($outPath in @($SummaryFile, $LogFile, $DiffFile)) {
    $d = Split-Path -Parent $outPath
    if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
}

$blockReason = ""; $incomplete = $false
$delta = "UNKNOWN"
try {
    # 3. Git setup: auto-exclude .codex-tasks/, record pre-run dirty paths & tree snapshot
    $gitRoot = $null; $beforeTree = $null; $preDirty = $null
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $inTree = Invoke-GitRaw $WorkDir "rev-parse --is-inside-work-tree"
        if ($inTree.Code -eq 0 -and $inTree.Out.Trim() -eq "true") {
            $top = Invoke-GitRaw $WorkDir "rev-parse --show-toplevel"
            if ($top.Code -eq 0 -and -not [string]::IsNullOrWhiteSpace($top.Out)) {
                $gitRoot = [System.IO.Path]::GetFullPath($top.Out.Trim())
            }
        }
    }
    if ($gitRoot) {
        $excl = Resolve-GitPath $gitRoot "info/exclude"
        if ($excl) {
            $ed = Split-Path -Parent $excl
            if ($ed -and -not (Test-Path -LiteralPath $ed)) { New-Item -ItemType Directory -Path $ed -Force | Out-Null }
            $lines = if (Test-Path -LiteralPath $excl -PathType Leaf) { Get-Content -LiteralPath $excl -Encoding UTF8 -ErrorAction SilentlyContinue } else { @() }
            if ($lines -notcontains ".codex-tasks/") { Add-Content -LiteralPath $excl -Value "`n# Antigravity codex-worker task artifacts`n.codex-tasks/" -Encoding UTF8 }
        }
        if ($Sandbox -ne "read-only") {
            $preDirty = Get-DirtyPaths
            $headBefore = (Invoke-GitRaw $gitRoot "rev-parse --verify HEAD").Out.Trim()
            if (-not $headBefore) { Block-Commit no-head }
            if (Read-Git "diff --cached --name-only -z") { Block-Commit staged }
            $beforeTree = Get-TreeSnapshot $gitRoot ([IO.Path]::GetTempPath())
        }
    } else { Block-Commit no-repo }
} catch {
    Write-Warning "Git preflight incomplete: $_"
    Block-Commit preflight
}

# 4. Build args & run Codex (offloading stdout/stderr to LogFile)
$codexArgs = @("exec", "--cd", $WorkDir, "--sandbox", $Sandbox, "--color", "never")
if ($ResumeLast)      { $codexArgs += @("resume", "--last") }
if ($ResumeSession)   { $codexArgs += @("resume", $ResumeSession) }
$codexArgs += "--json"
if ($SkipGitCheck)    { $codexArgs += "--skip-git-repo-check" }
if ($Model)           { $codexArgs += @("--model", $Model) }
if ($ReasoningEffort) { $codexArgs += @("-c", "model_reasoning_effort=`"$ReasoningEffort`"") }
foreach ($img in $Image) { if ($img) { $codexArgs += @("--image", [System.IO.Path]::GetFullPath($img)) } }
$codexArgs += @("--output-last-message", $SummaryFile, "-")

$sw = [System.Diagnostics.Stopwatch]::StartNew()
Push-Location -LiteralPath $WorkDir
try {
    $prevEap = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try {
        if ($StreamOutput) {
            $specContent | & $codexExe @codexArgs 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $LogFile
        } else {
            $specContent | & $codexExe @codexArgs 2>&1 | ForEach-Object { "$_" } | Out-File -LiteralPath $LogFile -Encoding utf8
        }
        $exitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prevEap }
} finally { Pop-Location; $sw.Stop() }

$sec = [int][Math]::Round($sw.Elapsed.TotalSeconds)

# Preserve the worker exit code even when a partial edit needs inspection.
$worker = "OK"
if ($exitCode -ne 0) { $worker = "FAIL($exitCode)"; $blockReason = "worker-failed" }
if ($Sandbox -eq "read-only") {
    $delta = "SKIPPED(read-only)"
    Block-Commit read-only
} elseif ($beforeTree) {
    try {
        $afterTree = Get-TreeSnapshot $gitRoot ([IO.Path]::GetTempPath())
        if (Read-Git "diff --cached --name-only -z") { Block-Commit staged }
        if ((Invoke-GitRaw $gitRoot "rev-parse --verify HEAD").Out.Trim() -ne $headBefore) { Block-Commit head-changed }
        if ($afterTree -eq $beforeTree) {
            Write-Host "[CODEX-WORKER] Diff    : (no captured changes)"
            Block-Commit no-changes
        } else {
            $diffCmd = "diff --no-ext-diff --no-color"
            [void](Read-Git "$diffCmd --output=`"$DiffFile`" $beforeTree $afterTree")
            $paths = Read-Git "$diffCmd --no-renames --name-only -z $beforeTree $afterTree"
            Write-Host "[CODEX-WORKER] Diff    : $DiffFile"
            foreach ($path in ($paths -split "`0")) {
                if (-not $path) { continue }
                if ($exitCode -ne 0) { Write-Host "Residual: $path" }
                if ($preDirty.Contains($path)) {
                    Write-Host "[CODEX-WORKER] Overlap : $path"
                    Block-Commit overlap
                }
            }
            Write-Host (Read-Git "$diffCmd --stat=100,80,40 $beforeTree $afterTree")
        }
        if (-not $incomplete) { $delta = "OK" }
    } catch { Write-Warning "Delta incomplete: $_" }
}
if ($delta -eq "UNKNOWN") {
    if ($blockReason -eq "no-changes") { $blockReason = "" }
    Block-Commit delta-unknown
    Write-Warning "Current status may include pre-existing files"
    if ($gitRoot) {
        try { Write-Host (Read-Git "status --short -uall") } catch { Write-Warning "Status unavailable: $_" }
    }
}
if (-not (Test-Path -LiteralPath $SummaryFile -PathType Leaf) -or
    (Get-Item -LiteralPath $SummaryFile).Length -eq 0) { Block-Commit missing-summary }

$session = "UNKNOWN"
if (Test-Path -LiteralPath $LogFile -PathType Leaf) {
    $eventLine = Select-String -LiteralPath $LogFile -Pattern '^\{"type":"thread\.started","thread_id":"([^"]+)"' |
        Select-Object -First 1
    if ($eventLine) {
        $candidate = $eventLine.Matches[0].Groups[1].Value
        if ($candidate -match $uuid) { $session = $candidate }
    }
} else { Block-Commit log-failed }
if ($ResumeSession -and $session -ne $ResumeSession) { Block-Commit session-mismatch }
if ($specContent -cmatch '^\[TASK: [a-zA-Z0-9_-]+\] \[ROUTE: [A-Z_]+\]( \[ATTEMPT: [0-9]+\] \[EFFORT: [a-z]+\])?') {
    Write-Host $Matches[0]
    $titleLine = ($specContent -split "`r?`n", 3)[1]
    if ($titleLine -cmatch '^Title: ') { Write-Host $titleLine }
}
$eligible = if ($blockReason) { "BLOCKED($blockReason)" } else { "YES" }
$status = if ($exitCode -eq 0) { "OK" } else { "FAILED" }
Write-Host "[CODEX-WORKER] Status  : $status (exit $exitCode, ${sec}s)"
Write-Host "[CODEX-WORKER] Worker: $worker | Delta: $delta | AutoCommitEligible: $eligible"
Write-Host "[CODEX-WORKER] Session: $session | Elapsed: ${sec}s"
Write-Host "[CODEX-WORKER] WorkDir : $WorkDir"
Write-Host "[CODEX-WORKER] Sandbox : $Sandbox | ResumeLast: $ResumeLast | Model: $Model | Effort: $ReasoningEffort"
Write-Host "[CODEX-WORKER] Log     : $LogFile"
Write-Host "[CODEX-WORKER] Summary : $SummaryFile"
if ($exitCode -ne 0 -and (Test-Path -LiteralPath $LogFile -PathType Leaf)) {
    $tail = (Get-Content -LiteralPath $LogFile -Tail 40) -join "`n"
    Write-Host $tail.Substring([Math]::Max(0, $tail.Length - 4096))
}
exit $exitCode
