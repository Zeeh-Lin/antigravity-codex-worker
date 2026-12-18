param(
    [Parameter(Mandatory)][ValidateSet('claim','check','release')]$Action,
    [Parameter(Mandatory)][ValidatePattern('^\d{8}-\d{6}-[a-fA-F0-9]{4}$')]$Id,
    [string]$FinalHead
)
$ErrorActionPreference = 'Stop'
function Invoke-CheckedGit {
    $result = & git @args
    if ($LASTEXITCODE) { throw "git $args failed" }
    $result
}
function Get-Checkout {
    $script:root = Invoke-CheckedGit rev-parse --show-toplevel
    $script:lockDir = Join-Path (Invoke-CheckedGit rev-parse --absolute-git-dir) codex-worker.lock
    $script:branch = Invoke-CheckedGit symbolic-ref --short HEAD
    $script:head = Invoke-CheckedGit rev-parse --verify HEAD
}
function New-Lease {
    $tmp = "$lockDir.$([guid]::NewGuid())"
    [IO.Directory]::CreateDirectory($tmp) | Out-Null
    try { [IO.Directory]::Move($tmp, $lockDir) }
    finally { if ([IO.Directory]::Exists($tmp)) { [IO.Directory]::Delete($tmp) } }
}
function Read-Lease($name) {
    (Get-Content -LiteralPath (Join-Path $lockDir $name) -Raw).TrimEnd()
}
Push-Location
try {
    Get-Checkout
    if ($Action -eq 'claim') {
        try { New-Lease }
        catch {
            if ((Read-Lease id) -ceq $Id) { throw 'Already claimed, use check' }
            $base = Read-Lease head
            if ($base -cnotmatch '^[0-9a-f]{40,64}$') { throw 'Incomplete lease' }
            $dest = Join-Path (Split-Path $root) "codex-$Id"
            if (Test-Path -LiteralPath $dest) { throw 'Destination exists' }
            Invoke-CheckedGit worktree add -b "codex/$Id" $dest $base
            Set-Location -LiteralPath $dest
            Get-Checkout
            New-Lease
        }
        foreach ($key in 'id','root','branch','status','head') {
            $value = if ($key -eq 'status') { Invoke-CheckedGit status --porcelain=v1 -uall }
                     else { Get-Variable -Name $key -ValueOnly }
            Set-Content -LiteralPath (Join-Path $lockDir $key) -Value "$($value -join [Environment]::NewLine)" -Encoding utf8NoBOM
        }
    } else {
        if ((Read-Lease id) -cne $Id -or (Read-Lease root) -cne $root -or
            (Read-Lease branch) -cne $branch) { throw 'Owner or checkout changed' }
        if ($Action -eq 'check') {
            if ((Read-Lease head) -cne $head) { throw 'HEAD changed' }
        } else {
            if ($FinalHead -cne $head) { throw 'Unexpected final HEAD' }
            foreach ($key in 'head','status','branch','root','id') {
                Remove-Item -LiteralPath (Join-Path $lockDir $key)
            }
            [IO.Directory]::Delete($lockDir)
        }
    }
    "workspace=$root"
    "branch=$branch"
    "head=$head"
} finally { Pop-Location }
