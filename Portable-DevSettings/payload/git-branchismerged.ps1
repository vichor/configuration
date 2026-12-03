param(
    [Alias("v")]
    [switch]$VerboseOutput,

    [switch]$Help,

    [Parameter(Position = 0)]
    [string]$Source,

    [Parameter(Position = 1)]
    [string]$Target = "main"
)

# ------------------------------------------------------------
# Compatible with Windows PowerShell 5.1 and PowerShell 7+.
# Requires Git 1.8+ (uses only long-standing plumbing commands).
# ------------------------------------------------------------

function Show-Help {
    @"
usage: git bim [-v] [source-branch] [target-branch]
   or: git bim help

Checks whether source-branch has been incorporated into target-branch.

source-branch defaults to the current branch.
target-branch defaults to local main.

Detection methods:
    1. direct Git ancestry (regular merge, fast-forward)
    2. equivalent patches (cherry-pick, rebase)
    3. source net changes present in target, or in any target
       commit since the merge base (squash merge, including
       squashes that were later modified)

options:
    -v    show detection details

exit status:
    0     merged
    1     not merged
    2     usage or execution error

examples:
    git bim                     current branch vs main
    git bim develop             develop vs main
    git bim bugfix develop      bugfix vs develop
    git bim -v bugfix develop   same, with details
"@ | Write-Host
}

function Invoke-Git {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [switch]$Quiet,

        [switch]$NoStderr
    )

    if ($VerboseOutput -and -not $Quiet) {
        Write-Host "> git $($Arguments -join ' ')" -ForegroundColor DarkGray
    }

    # Capture stdout so it never leaks into the pipeline.
    if ($NoStderr) {
        $gitOutput = @(& git @Arguments 2>$null)
    }
    else {
        $gitOutput = @(& git @Arguments)
    }

    $gitExitCode = $LASTEXITCODE

    if ($VerboseOutput -and -not $Quiet) {
        foreach ($line in $gitOutput) {
            Write-Host $line
        }
    }

    # Exactly one object is returned; every caller assigns it.
    return New-Object PSObject -Property @{
        Output   = $gitOutput
        ExitCode = $gitExitCode
    }
}

function Write-Detail {
    param([string]$Message)

    if ($VerboseOutput) {
        Write-Host $Message -ForegroundColor DarkGray
    }
}

function Exit-Error {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $host.UI.WriteErrorLine("git bim: $Message")
    exit 2
}

function Result-Merged {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Reason
    )

    if ($VerboseOutput) {
        Write-Host ""
        Write-Host "Reason: $Reason" -ForegroundColor DarkGray
    }

    Write-Host "$Source is merged in $Target"
    exit 0
}

function Result-NotMerged {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Reason
    )

    if ($VerboseOutput) {
        Write-Host ""
        Write-Host "Reason: $Reason" -ForegroundColor DarkGray
    }

    # A stale local target is the most common cause of a false
    # "not merged" (for example, the PR was merged on the server
    # but local main was never updated).
    $upstreamResult = Invoke-Git -Arguments @(
        "for-each-ref",
        "--format=%(upstream:short)",
        "refs/heads/$Target"
    ) -Quiet -NoStderr

    if ($upstreamResult.ExitCode -eq 0 -and $upstreamResult.Output.Count -gt 0) {
        $upstream = "$($upstreamResult.Output[0])".Trim()

        if ($upstream) {
            $behindResult = Invoke-Git -Arguments @(
                "rev-list",
                "--count",
                "$Target..$upstream"
            ) -Quiet -NoStderr

            if ($behindResult.ExitCode -eq 0 -and $behindResult.Output.Count -gt 0) {
                $behind = "$($behindResult.Output[0])".Trim()

                if ($behind -and $behind -ne "0") {
                    Write-Warning (
                        "$Target is $behind commit(s) behind $upstream. " +
                        "Update $Target, or run: git bim $Source $upstream"
                    )
                }
            }
        }
    }

    Write-Host "$Source is not merged in $Target"
    exit 1
}


# ------------------------------------------------------------
# Help
# ------------------------------------------------------------

if ($Help -or $Source -eq "help") {
    Show-Help
    exit 0
}


# ------------------------------------------------------------
# Verify that we are inside a Git repository.
# ------------------------------------------------------------

$result = Invoke-Git -Arguments @("rev-parse", "--git-dir") -Quiet

if ($result.ExitCode -ne 0) {
    Exit-Error "not inside a Git repository"
}


# ------------------------------------------------------------
# Default source to the current branch.
#
# symbolic-ref --quiet exits with 1 and prints nothing when HEAD
# is detached, so detached HEAD is reported explicitly.
# ------------------------------------------------------------

if (-not $Source) {
    $result = Invoke-Git -Arguments @(
        "symbolic-ref",
        "--quiet",
        "--short",
        "HEAD"
    ) -Quiet

    if ($result.ExitCode -ne 0 -or $result.Output.Count -eq 0) {
        Exit-Error "HEAD is detached; specify a source branch"
    }

    $Source = "$($result.Output[0])".Trim()

    if (-not $Source) {
        Exit-Error "unable to determine the current branch"
    }

    Write-Detail "Current branch: $Source"
}


# ------------------------------------------------------------
# Verify source and target.
# ------------------------------------------------------------

$result = Invoke-Git -Arguments @(
    "rev-parse", "--verify", "--quiet", "$Source^{commit}"
) -Quiet

if ($result.ExitCode -ne 0) {
    Exit-Error "source '$Source' is not a valid branch or commit"
}

$result = Invoke-Git -Arguments @(
    "rev-parse", "--verify", "--quiet", "$Target^{commit}"
) -Quiet

if ($result.ExitCode -ne 0) {
    Exit-Error "target '$Target' is not a valid branch or commit"
}


# ------------------------------------------------------------
# 1. Direct ancestry.
#
# merge-base --is-ancestor: 0 = ancestor, 1 = not, other = error.
# ------------------------------------------------------------

$result = Invoke-Git -Arguments @(
    "merge-base", "--is-ancestor", $Source, $Target
)

if ($result.ExitCode -eq 0) {
    Result-Merged "source is an ancestor of target"
}

if ($result.ExitCode -ne 1) {
    Exit-Error "git failed while checking ancestry"
}


# ------------------------------------------------------------
# 2. Patch equivalence.
#
# git cherry TARGET SOURCE:
#   - = an equivalent patch exists in target
#   + = no equivalent patch found
# ------------------------------------------------------------

$result = Invoke-Git -Arguments @("cherry", $Target, $Source)

if ($result.ExitCode -ne 0) {
    Exit-Error "git failed while checking patch equivalence"
}

$cherry = @($result.Output | Where-Object { $_ -match '^[+-] ' })
$plus   = @($cherry | Where-Object { $_ -match '^\+ ' })

if ($cherry.Count -gt 0 -and $plus.Count -eq 0) {
    Result-Merged "all source-only commits have equivalent patches in target"
}


# ------------------------------------------------------------
# 3. Common ancestor.
# ------------------------------------------------------------

$result = Invoke-Git -Arguments @("merge-base", $Source, $Target)

if ($result.ExitCode -ne 0 -or $result.Output.Count -eq 0) {
    Exit-Error "'$Source' and '$Target' have no common ancestor"
}

$mergeBase = "$($result.Output[0])".Trim()

if (-not $mergeBase) {
    Exit-Error "git returned an empty merge base"
}

Write-Detail "Merge base: $mergeBase"


# ------------------------------------------------------------
# 4. Net-change containment (squash detection).
#
# Build the source branch's net patch (merge base -> source).
# If that patch can be applied in REVERSE to a commit, that
# commit contains every change the source branch made.
#
# The current target tip is checked first, then every target
# commit since the merge base. Checking older commits detects a
# squash merge whose lines were modified by later commits.
#
# A temporary index is used, so the real index and working tree
# are never touched. No exit happens while GIT_INDEX_FILE is
# overridden; cleanup always runs in the finally block.
# ------------------------------------------------------------

$patchPath = (New-TemporaryFile).FullName
$indexPath = (New-TemporaryFile).FullName

# git read-tree must create the index itself; an empty file is
# rejected as a corrupt index.
Remove-Item -LiteralPath $indexPath -Force

$hadIndexVar   = Test-Path Env:\GIT_INDEX_FILE
$savedIndexVar = $env:GIT_INDEX_FILE

$patchIsEmpty  = $false
$matchedCommit = $null
$scanError     = $null

try {
    # Fixed formatting options make the patch independent of the
    # user's diff configuration (external diff tools, textconv,
    # color, noprefix, mnemonic prefixes).
    $result = Invoke-Git -Arguments @(
        "diff",
        "--binary",
        "--no-color",
        "--no-ext-diff",
        "--no-textconv",
        "--src-prefix=a/",
        "--dst-prefix=b/",
        "--output=$patchPath",
        $mergeBase,
        $Source
    )

    if ($result.ExitCode -ne 0) {
        $scanError = "unable to build the source branch patch"
    }
    elseif ((Get-Item -LiteralPath $patchPath).Length -eq 0) {
        $patchIsEmpty = $true
    }
    else {
        $result = Invoke-Git -Arguments @(
            "rev-list", "$mergeBase..$Target"
        ) -Quiet

        if ($result.ExitCode -ne 0) {
            $scanError = "unable to list the history of '$Target'"
        }
        else {
            $env:GIT_INDEX_FILE = $indexPath

            # rev-list lists newest first, so the target tip is
            # checked before older commits.
            foreach ($commitLine in $result.Output) {
                $commit = "$commitLine".Trim()

                if (-not $commit) {
                    continue
                }

                $readTree = Invoke-Git -Arguments @(
                    "read-tree", $commit
                ) -Quiet

                if ($readTree.ExitCode -ne 0) {
                    $scanError = "unable to read the tree of commit $commit"
                    break
                }

                # Expected failures ("patch does not apply") are
                # normal here, so stderr is discarded.
                $apply = Invoke-Git -Arguments @(
                    "apply",
                    "--cached",
                    "--check",
                    "--reverse",
                    "--binary",
                    $patchPath
                ) -Quiet -NoStderr

                if ($apply.ExitCode -eq 0) {
                    $matchedCommit = $commit
                    break
                }
            }
        }
    }
}
finally {
    if ($hadIndexVar) {
        $env:GIT_INDEX_FILE = $savedIndexVar
    }
    else {
        Remove-Item Env:\GIT_INDEX_FILE -ErrorAction SilentlyContinue
    }

    Remove-Item -LiteralPath $patchPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $indexPath -Force -ErrorAction SilentlyContinue
}

if ($scanError) {
    Exit-Error $scanError
}

if ($patchIsEmpty) {
    Result-Merged "source has no net changes relative to the merge base"
}

if ($matchedCommit) {
    if ($VerboseOutput) {
        Write-Host ""
        Write-Host "Target commit containing the source changes:" -ForegroundColor DarkGray

        $shown = Invoke-Git -Arguments @(
            "log", "-1", "--oneline", $matchedCommit
        ) -Quiet

        foreach ($line in $shown.Output) {
            Write-Host $line
        }
    }

    Result-Merged "source net changes are contained in target history (squash merge)"
}


# ------------------------------------------------------------
# Nothing found: show diagnostics in verbose mode.
# ------------------------------------------------------------

if ($VerboseOutput) {
    Write-Host ""
    Write-Host "Source-only commits:" -ForegroundColor DarkGray

    $null = Invoke-Git -Arguments @(
        "log", "--oneline", "$Target..$Source"
    )
}

Result-NotMerged "no ancestry, equivalent patches, or contained source changes found"
