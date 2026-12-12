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
    [switch]$StreamOutput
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
    [void]$errTask.GetAwaiter().GetResult()
    return @{ Code = $p.ExitCode; Out = $out }
}

function Resolve-GitPath([string]$Dir, [string]$Rel) {
    $r = Invoke-GitRaw $Dir "rev-parse --git-path `"$Rel`""
    if ($r.Code -ne 0 -or [string]::IsNullOrWhiteSpace($r.Out)) { return $null }
    $p = ($r.Out -split "`r?`n")[0].Trim()
    return [System.IO.Path]::GetFullPath($(if ([System.IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $Dir $p }))
}

function Get-DirtyPaths([string]$GitRoot) {
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    try {
        $r = Invoke-GitRaw $GitRoot "status --porcelain -uall -z"
        if ($r.Code -eq 0 -and $r.Out) {
            $toks = $r.Out -split "`0"
            for ($i = 0; $i -lt $toks.Length; $i++) {
                if ($toks[$i].Length -lt 4) { continue }
                [void]$set.Add($toks[$i].Substring(3))
                if (($toks[$i][0] -eq 'R' -or $toks[$i][0] -eq 'C') -and ($i + 1) -lt $toks.Length -and $toks[$i + 1]) {
                    $i++; [void]$set.Add($toks[$i])
                }
            }
        }
    } catch { }
    return $set
}

function Get-TreeSnapshot([string]$GitRoot, [string]$TmpDir, [int64]$MaxBytes = 1048576) {
    $id = [System.Guid]::NewGuid().ToString("N")
    $tmpIdx = Join-Path $TmpDir "codex-snap-$id.idx"
    $psFile = Join-Path $TmpDir "codex-snap-$id.paths"
    $hadIdx = Test-Path Env:GIT_INDEX_FILE; $prevIdx = $env:GIT_INDEX_FILE
    try {
        $realIdx = Resolve-GitPath $GitRoot "index"
        if ($realIdx -and (Test-Path -LiteralPath $realIdx -PathType Leaf)) { [System.IO.File]::Copy($realIdx, $tmpIdx, $true) }
        $env:GIT_INDEX_FILE = $tmpIdx
        [void](Invoke-GitRaw $GitRoot "add -u --")

        $u = Invoke-GitRaw $GitRoot "ls-files --others --exclude-standard -z"
        if ($u.Code -eq 0 -and $u.Out) {
            $ms = [System.IO.MemoryStream]::new()
            try {
                foreach ($rel in ($u.Out -split "`0")) {
                    if (-not $rel) { continue }
                    $full = Join-Path $GitRoot ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar)
                    if ([System.IO.File]::Exists($full) -and ([System.IO.FileInfo]::new($full)).Length -le $MaxBytes) {
                        $b = $utf8NoBom.GetBytes($rel); $ms.Write($b, 0, $b.Length); $ms.WriteByte(0)
                    }
                }
                if ($ms.Length -gt 0) {
                    [System.IO.File]::WriteAllBytes($psFile, $ms.ToArray())
                    [void](Invoke-GitRaw $GitRoot "add --pathspec-from-file=`"$psFile`" --pathspec-file-nul")
                }
            } finally { $ms.Dispose() }
        }

        $w = Invoke-GitRaw $GitRoot "write-tree"
        if ($w.Code -eq 0 -and -not [string]::IsNullOrWhiteSpace($w.Out)) { return $w.Out.Trim() }
        return $null
    } catch { return $null }
    finally {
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
        (Join-Path $env:APPDATA "npm\codex.cmd")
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
        if (-not $ResumeLast) { $preDirty = Get-DirtyPaths $gitRoot }
        $beforeTree = Get-TreeSnapshot $gitRoot $summaryDir
    }
}

# 4. Build args & run Codex (offloading stdout/stderr to LogFile)
$codexArgs = @("exec", "--cd", $WorkDir, "--sandbox", $Sandbox, "--color", "never")
if ($ResumeLast)      { $codexArgs += @("resume", "--last") }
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

# 5. Concise receipt + net delta patch
if ($exitCode -ne 0) {
    Write-Host "[CODEX-WORKER] Status  : FAILED (exit $exitCode, ${sec}s)"
    Write-Host "[CODEX-WORKER] WorkDir : $WorkDir"
    Write-Host "[CODEX-WORKER] Log     : $LogFile"
    if (Test-Path -LiteralPath $LogFile -PathType Leaf) {
        Write-Host "--- Last 40 Lines of Log ---"
        Get-Content -LiteralPath $LogFile -Tail 40 -Encoding UTF8
    }
    exit $exitCode
}

Write-Host "[CODEX-WORKER] Status  : OK (exit 0, ${sec}s)"
Write-Host "[CODEX-WORKER] WorkDir : $WorkDir"
Write-Host "[CODEX-WORKER] Sandbox : $Sandbox | ResumeLast: $ResumeLast | Model: $(if ($Model) { $Model } else { '(default)' }) | Effort: $(if ($ReasoningEffort) { $ReasoningEffort } else { '(default)' })"
Write-Host "[CODEX-WORKER] Log     : $LogFile"
Write-Host "[CODEX-WORKER] Summary : $(if (Test-Path -LiteralPath $SummaryFile -PathType Leaf) { $SummaryFile } else { "(warning: not created at $SummaryFile)" })"

if ($beforeTree -and $gitRoot) {
    $afterTree = Get-TreeSnapshot $gitRoot $summaryDir
    if ($afterTree -eq $beforeTree) {
        Write-Host "[CODEX-WORKER] Diff    : (no workspace changes)"
    } elseif ($afterTree) {
        [void](Invoke-GitRaw $gitRoot "diff --no-ext-diff --no-color --output=`"$DiffFile`" $beforeTree $afterTree")
        $stat = (Invoke-GitRaw $gitRoot "diff --no-ext-diff --no-color --stat=100,80 $beforeTree $afterTree").Out.TrimEnd("`r", "`n")
        $statLines = if ($stat) { @($stat -split "`r?`n") } else { @() }
        Write-Host "[CODEX-WORKER] Diff    : $DiffFile ($(if ($statLines.Count) { $statLines[-1].Trim() } else { 'changes recorded' }))"
        if (-not $ResumeLast -and $preDirty -and $preDirty.Count -gt 0) {
            $ch = Invoke-GitRaw $gitRoot "diff --name-only --no-ext-diff -z $beforeTree $afterTree"
            $ov = @($ch.Out -split "`0" | Where-Object { $_ -and $preDirty.Contains($_) })
            if ($ov.Count -gt 0) { Write-Host "[CODEX-WORKER] Overlap : $($ov -join ', ') (had pre-existing uncommitted changes; pause auto-commit)" }
        }
        if ($statLines.Count -gt 0) {
            Write-Host "--- Net Delta vs Pre-Run Snapshot ---"
            if ($statLines.Count -gt 41) {
                $statLines[0..39] | ForEach-Object { Write-Host $_ }
                Write-Host " ... ($($statLines.Count - 41) more files; see $DiffFile)"
                Write-Host $statLines[-1]
            } else { $statLines | ForEach-Object { Write-Host $_ } }
        }
    }
}
exit 0
