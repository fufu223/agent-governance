<#
.SYNOPSIS
    校验提交信息是否符合 governance.commit 策略。

.DESCRIPTION
    由 .githooks/commit-msg 经项目薄壳调用。规则来自
    .agents/core/policy.defaults.yml 与 .agents/governance/project.yml 合并后的
    governance.commit 段：长度、图标、类型、scope 和中文描述。
    合并提交由 Git 自动生成，不要求套用普通功能提交格式。
#>
param(
    [Parameter(Mandatory = $true)]
    [string] $MessageFile,

    [string] $RepoRoot
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'policy-loader.ps1')

$config = Get-AgentConfig -RepoRoot $RepoRoot
Set-Location -LiteralPath $config.RepoRoot

$commitPolicy = Get-AgentConfigValue -Object $config.Policy -Path 'governance.commit'
if ($null -eq $commitPolicy) {
    Write-AgentStatus -Level 'Fail' -Message '提交校验失败：治理配置缺少 governance.commit。'
    exit 1
}

$allowedTypes = [ordered]@{}
foreach ($typeEntry in @(Get-AgentConfigValue -Object $commitPolicy -Path 'types' -DefaultValue @())) {
    $icon = [string](Get-AgentConfigValue -Object $typeEntry -Path 'icon')
    $typeName = [string](Get-AgentConfigValue -Object $typeEntry -Path 'name')
    if (-not [string]::IsNullOrWhiteSpace($icon) -and -not [string]::IsNullOrWhiteSpace($typeName)) {
        $allowedTypes[$icon] = $typeName
    }
}

if ($allowedTypes.Count -eq 0) {
    Write-AgentStatus -Level 'Fail' -Message "提交校验失败：未从治理配置读取到提交图标和类型：$($config.ProjectPath)"
    exit 1
}

$message = (Get-Content -LiteralPath $MessageFile -Raw -Encoding UTF8).Split("`n") |
    ForEach-Object { $_.Trim() } |
    Where-Object { $_ -and -not $_.StartsWith('#') } |
    Select-Object -First 1

if ([string]::IsNullOrWhiteSpace($message)) {
    Write-AgentStatus -Level 'Fail' -Message '提交校验失败：提交信息不能为空。'
    exit 1
}

# 合并提交由 Git 自动生成，重点是保留合并结果，不要求套用普通功能提交格式。
# 普通提交仍继续执行长度、图标、类型、范围和中文描述校验。
$mergeHeadPath = (git rev-parse --git-path MERGE_HEAD).Trim()
if (Test-Path -LiteralPath $mergeHeadPath) {
    Write-Output '合并提交，跳过普通提交信息格式校验。'
    exit 0
}

$minLength = [int](Get-AgentConfigValue -Object $commitPolicy -Path 'min_length' -DefaultValue 3)
$maxLength = [int](Get-AgentConfigValue -Object $commitPolicy -Path 'max_length' -DefaultValue 50)
if ($message.Length -lt $minLength -or $message.Length -gt $maxLength) {
    Write-AgentStatus -Level 'Fail' -Message "提交校验失败：提交信息长度必须为 $minLength-$maxLength 个字符，当前为 $($message.Length) 个字符。"
    exit 1
}

$scopePattern = [string](Get-AgentConfigValue -Object $commitPolicy -Path 'scope_pattern' -DefaultValue '[a-z0-9][a-z0-9-]*')
if ([string]::IsNullOrWhiteSpace($scopePattern)) {
    $scopePattern = '[a-z0-9][a-z0-9-]*'
}

$matched = $false
foreach ($icon in $allowedTypes.Keys) {
    $typeName = [string]$allowedTypes[$icon]
    $pattern = "^$([regex]::Escape($icon))$([regex]::Escape($typeName))\($scopePattern\):\s+(.+)$"
    $match = [regex]::Match($message, $pattern)
    if ($match.Success) {
        $summary = $match.Groups[1].Value.Trim()
        if ($summary -notmatch '[\u3400-\u4DBF\u4E00-\u9FFF]') {
            Write-AgentStatus -Level 'Fail' -Message '提交校验失败：功能描述必须包含中文。'
            exit 1
        }
        $matched = $true
        break
    }
}

if (-not $matched) {
    Write-AgentStatus -Level 'Fail' -Message '提交校验失败：格式必须为“图标 类型：最小功能点”，图标和类型必须来自治理策略。'
    exit 1
}

Write-AgentStatus -Level 'Pass' -Message '提交信息校验通过。'
exit 0
