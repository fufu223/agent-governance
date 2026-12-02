<#
.SYNOPSIS
    校验本次提交的文件范围是否符合 governance.files 策略。

.DESCRIPTION
    由 .githooks/pre-commit 经项目薄壳调用。规则来自
    .agents/core/policy.defaults.yml 与 .agents/governance/project.yml 合并后的
    governance.files 段：被 .gitignore 忽略的新增路径不得强制加入提交；文档、SQL
    和脚本等非源码文件只能放在治理、文档或脚本目录；文件名匹配 *Test.java 的路径
    一律禁止提交。已经在 HEAD 中跟踪的历史文件按配置允许继续修改。
#>
[CmdletBinding()]
param(
    [string] $RepoRoot
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'policy-loader.ps1')

$config = Get-AgentConfig -RepoRoot $RepoRoot
$RepoRoot = $config.RepoRoot
Set-Location -LiteralPath $RepoRoot

$filesPolicy = Get-AgentConfigValue -Object $config.Policy -Path 'governance.files'
if ($null -eq $filesPolicy) {
    Write-AgentStatus -Level 'Fail' -Message '提交校验失败：治理配置缺少 governance.files。'
    exit 1
}

$allowedPrefixes = @()
foreach ($prefix in @(Get-AgentConfigValue -Object $filesPolicy -Path 'artifact_allowed_prefixes' -DefaultValue @())) {
    if (-not [string]::IsNullOrWhiteSpace($prefix)) {
        $allowedPrefixes += ([string]$prefix).Replace('\', '/').Trim()
    }
}

$allowedPaths = @()
foreach ($allowedPath in @(Get-AgentConfigValue -Object $filesPolicy -Path 'artifact_allowed_paths' -DefaultValue @())) {
    if (-not [string]::IsNullOrWhiteSpace($allowedPath)) {
        $allowedPaths += ([string]$allowedPath).Replace('\', '/').Trim()
    }
}

$artifactExtensions = @()
foreach ($extension in @(Get-AgentConfigValue -Object $filesPolicy -Path 'artifact_extensions' -DefaultValue @())) {
    $artifactExtensions += ([string]$extension).ToLowerInvariant()
}

$forbiddenFilenamePatterns = @()
foreach ($pattern in @(Get-AgentConfigValue -Object $filesPolicy -Path 'forbidden_filename_patterns' -DefaultValue @())) {
    $forbiddenFilenamePatterns += [string]$pattern
}

$respectGitignore = [bool](Get-AgentConfigValue -Object $filesPolicy -Path 'respect_gitignore' -DefaultValue $true)
$exemptTracked = [bool](Get-AgentConfigValue -Object $filesPolicy -Path 'artifact_exempt_tracked' -DefaultValue $true)

if ($allowedPrefixes.Count -eq 0 -and $allowedPaths.Count -eq 0) {
    Write-AgentStatus -Level 'Fail' -Message "提交校验失败：未从治理配置读取到 artifact_allowed_prefixes 或 artifact_allowed_paths：$($config.ProjectPath)"
    exit 1
}

$staged = @(git -c core.quotepath=false diff --cached --name-only --diff-filter=ACMR 2>$null)
if ($LASTEXITCODE -ne 0) {
    Write-AgentStatus -Level 'Fail' -Message '提交校验失败：无法读取暂存区路径。'
    exit 1
}
if ($staged.Count -eq 0) {
    Write-Output '本次暂存无新增或修改的路径，跳过文件范围校验。'
    exit 0
}

$hasHead = $true
git rev-parse --verify --quiet HEAD > $null 2>&1
if ($LASTEXITCODE -ne 0) {
    $hasHead = $false
}

$trackedInHead = @{}
if ($hasHead) {
    foreach ($tracked in @(git -c core.quotepath=false ls-tree -r --name-only HEAD 2>$null)) {
        if (-not [string]::IsNullOrWhiteSpace($tracked)) {
            $trackedInHead[($tracked -replace '\\', '/').Trim()] = $true
        }
    }
}

function Find-ForbiddenPattern {
    param(
        [Parameter(Mandatory = $true)][string] $FileName,
        [string[]] $Patterns
    )
    foreach ($pattern in @($Patterns)) {
        if (-not [string]::IsNullOrWhiteSpace($pattern) -and $FileName -clike $pattern) {
            return $pattern
        }
    }
    return $null
}

function Test-AllowedArtifactPath {
    param([Parameter(Mandatory = $true)][string] $Path)
    if ($allowedPaths -contains $Path) {
        return $true
    }
    foreach ($prefix in @($allowedPrefixes)) {
        if ($Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

$violations = New-Object System.Collections.Generic.List[string]
$checked = 0
foreach ($path in $staged) {
    if ([string]::IsNullOrWhiteSpace($path)) {
        continue
    }
    $normalized = ($path -replace '\\', '/').Trim()
    $fileName = [System.IO.Path]::GetFileName($normalized)

    $matchedPattern = Find-ForbiddenPattern -FileName $fileName -Patterns $forbiddenFilenamePatterns
    if ($matchedPattern) {
        $violations.Add("禁止文件名：$normalized —— 文件名匹配 $matchedPattern，不允许提交。")
        continue
    }

    if ($exemptTracked -and $trackedInHead.ContainsKey($normalized)) {
        continue
    }
    $checked++

    if ($respectGitignore) {
        git check-ignore --no-index -q -- $normalized 2>$null
        if ($LASTEXITCODE -eq 0) {
            $violations.Add("被忽略路径：$normalized —— 该路径命中 .gitignore，禁止用强制暂存加入提交。")
            continue
        }
    }

    $chineseCheck = Test-AgentChineseArtifactName -RelativePath $normalized -FilesPolicy $filesPolicy
    if (-not $chineseCheck.Passed) {
        $violations.Add($chineseCheck.Reason)
        continue
    }

    if (Test-AllowedArtifactPath -Path $normalized) {
        continue
    }

    $extension = [System.IO.Path]::GetExtension($normalized).ToLowerInvariant()
    if ($extension -and ($artifactExtensions -contains $extension)) {
        $violations.Add("非源码文件：$normalized —— $extension 文件只能放在策略允许的目录中。")
    }
}

if ($violations.Count -gt 0) {
    Write-AgentStatus -Level 'Fail' -Message '提交校验失败：本次提交包含不允许的文件。'
    foreach ($violation in $violations) {
        Write-AgentStatus -Level 'Fail' -Message "  - $violation"
    }
    Write-AgentStatus -Level 'Warn' -Message '规则见 .agents/governance/project.yml 的 policy_overrides 与 .agents/core/policy.defaults.yml。'
    exit 1
}

Write-AgentStatus -Level 'Pass' -Message "文件范围校验通过（本次新增或修改 $checked 个路径）。"
exit 0
