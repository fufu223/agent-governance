<#
.SYNOPSIS
    项目侧 Agent 治理入口（唯一薄壳）。

.DESCRIPTION
    统一承载 Git hook 与人工启用命令，实际规则与实现位于
    .agents/core/governance/agent.ps1。放在 .agents/governance/ 是因为它属于
    项目接线（hook 路径、提交信息文件参数），而不是可共享的核心实现。

    用法：
      entry.ps1 init
      entry.ps1 enable
      entry.ps1 pre-commit
      entry.ps1 commit-msg <提交信息文件>
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateSet('init', 'enable', 'pre-commit', 'commit-msg', 'doctor', 'policy', 'framework', 'get', 'peer', 'module', 'sql-check')]
    [string] $Command,

    [Parameter(Position = 1)]
    [string] $MessageFile,

    [string] $Action = 'status',
    [string] $FrameworkPath,
    [string] $Path,
    [string] $Module,
    [string] $SqlPath,
    [switch] $Check,
    [switch] $List,
    [switch] $AsJson,
    [switch] $Historical,
    [switch] $Trace,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'

function Get-AgentEntryRepoRoot {
    $gitRoot = (& git rev-parse --show-toplevel 2>$null | Out-String).Trim()
    if (-not [string]::IsNullOrWhiteSpace($gitRoot) -and (Test-Path -LiteralPath $gitRoot -PathType Container)) {
        return (Resolve-Path -LiteralPath $gitRoot).Path
    }
    return (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}

function Get-AgentEntryManifestValue {
    param(
        [string[]] $Lines,
        [int] $Indent,
        [string] $Key,
        [string] $DefaultValue
    )

    foreach ($line in $Lines) {
        if ($line -match "^(?<spaces> *)$([regex]::Escape($Key))\s*:\s*(?<value>.+?)\s*$" -and $Matches.spaces.Length -eq $Indent) {
            $value = $Matches.value.Trim()
            if ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) {
                return $value.Substring(1, $value.Length - 2)
            }
            if ($value.Length -ge 2 -and $value.StartsWith("'") -and $value.EndsWith("'")) {
                return $value.Substring(1, $value.Length - 2)
            }
            return $value
        }
    }
    return $DefaultValue
}

function Invoke-AgentEntryFrameworkBootstrap {
    param(
        [string] $Root,
        [string] $Action,
        [string] $FrameworkPath,
        [switch] $Force
    )

    if ($Action.ToLowerInvariant() -ne 'import') {
        $manifestPath = Join-Path $Root '.agents\framework.yml'
        Write-Output "framework.manifest: $manifestPath"
        Write-Output "framework.core_available: $false"
        Write-Output '首次接入请执行 entry.ps1 framework -Action import -FrameworkPath <共享框架目录>。'
        exit 0
    }
    if ([string]::IsNullOrWhiteSpace($FrameworkPath)) {
        Write-Output '治理框架导入失败：缺少 -FrameworkPath。'
        exit 1
    }

    $sourceInputPath = if ([System.IO.Path]::IsPathRooted($FrameworkPath)) {
        $FrameworkPath
    }
    else {
        Join-Path $Root $FrameworkPath
    }
    $sourceRoot = (Resolve-Path -LiteralPath $sourceInputPath -ErrorAction Stop).Path
    $sourceCore = Join-Path $sourceRoot 'core'
    $sourceVersionPath = Join-Path $sourceCore 'VERSION'
    foreach ($required in @('governance/agent.ps1', 'policy.defaults.yml', 'VERSION')) {
        if (-not (Test-Path -LiteralPath (Join-Path $sourceCore $required) -PathType Leaf)) {
            Write-Output "治理框架导入失败：缺少 $required。"
            exit 1
        }
    }

    $manifestPath = Join-Path $Root '.agents\framework.yml'
    if ((Test-Path -LiteralPath $manifestPath -PathType Leaf) -and -not $Force) {
        Write-Output "治理框架导入失败：已存在 $manifestPath；如需替换请追加 -Force。"
        exit 1
    }
    $version = (Get-Content -LiteralPath $sourceVersionPath -Raw -Encoding UTF8).Trim()
    $pathIsRooted = [System.IO.Path]::IsPathRooted($FrameworkPath)
    $storedPath = if ($pathIsRooted) { '$env:AGENT_GOVERNANCE_HOME' } else { $FrameworkPath.Replace('\', '/') }
    $manifestContent = @(
        '# 治理框架声明。相对路径以仓库根目录为基准；绝对路径建议只写入 framework.local.yml。'
        'schema: 1'
        'framework:'
        '  id: "agent-governance"'
        "  version: `"$version`""
        '  source:'
        '    type: path'
        "    path: `"$storedPath`""
        '  core_path: core'
        '  skills_path: skills'
        '  templates_path: templates'
        '  lock_path: .agents/framework.lock.yml'
    ) -join [Environment]::NewLine
    [System.IO.File]::WriteAllText($manifestPath, $manifestContent, (New-Object System.Text.UTF8Encoding($false)))
    if ($pathIsRooted) {
        $localManifestPath = Join-Path $Root '.agents\framework.local.yml'
        $localContent = @(
            '# 本机治理框架路径，不提交。'
            'framework:'
            '  source:'
            '    type: path'
            "    path: `"$($FrameworkPath.Replace('\', '/'))`""
        ) -join [Environment]::NewLine
        [System.IO.File]::WriteAllText($localManifestPath, $localContent, (New-Object System.Text.UTF8Encoding($false)))
        Write-Output "本机绝对路径已写入（不提交）：$localManifestPath"
    }
    $lockPath = Join-Path $Root '.agents\framework.lock.yml'
    $lockContent = @(
        '# 治理框架版本锁定文件；不记录本机绝对路径。'
        'schema: 1'
        'framework:'
        '  id: "agent-governance"'
        "  version: `"$version`""
        "  core_version: `"$version`""
    ) -join [Environment]::NewLine
    [System.IO.File]::WriteAllText($lockPath, $lockContent, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "已写入治理框架声明：$manifestPath"
    Write-Output "版本：$version"
    Write-Output '请再次运行 entry.ps1 framework -Action status 或核心 doctor。'
    exit 0
}

$repoRoot = Get-AgentEntryRepoRoot
$manifestPath = Join-Path $repoRoot '.agents\framework.yml'
$localManifestPath = Join-Path $repoRoot '.agents\framework.local.yml'
$sourcePath = '.agents'
$corePath = 'core'
if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
    $manifestLines = Get-Content -LiteralPath $manifestPath -Encoding UTF8
    $sourcePath = Get-AgentEntryManifestValue -Lines $manifestLines -Indent 4 -Key 'path' -DefaultValue $sourcePath
    $corePath = Get-AgentEntryManifestValue -Lines $manifestLines -Indent 2 -Key 'core_path' -DefaultValue $corePath
}
if (Test-Path -LiteralPath $localManifestPath -PathType Leaf) {
    $localManifestLines = Get-Content -LiteralPath $localManifestPath -Encoding UTF8
    $localSourcePath = Get-AgentEntryManifestValue -Lines $localManifestLines -Indent 4 -Key 'path' -DefaultValue ''
    $localCorePath = Get-AgentEntryManifestValue -Lines $localManifestLines -Indent 2 -Key 'core_path' -DefaultValue ''
    if (-not [string]::IsNullOrWhiteSpace($localSourcePath)) { $sourcePath = $localSourcePath }
    if (-not [string]::IsNullOrWhiteSpace($localCorePath)) { $corePath = $localCorePath }
}

$sourcePath = [Environment]::ExpandEnvironmentVariables($sourcePath)
if ($sourcePath -match '^\$env:([A-Za-z_][A-Za-z0-9_]*)$') {
    $sourcePath = [Environment]::GetEnvironmentVariable($Matches[1])
}
if ([string]::IsNullOrWhiteSpace($sourcePath)) {
    Write-Output "治理入口失败：框架 source.path 为空：$manifestPath"
    exit 1
}
$frameworkRoot = if ([System.IO.Path]::IsPathRooted($sourcePath)) {
    [System.IO.Path]::GetFullPath($sourcePath)
}
else {
    [System.IO.Path]::GetFullPath((Join-Path $repoRoot $sourcePath))
}
$coreEntry = Join-Path (Join-Path $frameworkRoot $corePath) 'governance\agent.ps1'
if (-not (Test-Path -LiteralPath $coreEntry)) {
    if ($Command -eq 'framework') {
        Invoke-AgentEntryFrameworkBootstrap -Root $repoRoot -Action $Action -FrameworkPath $FrameworkPath -Force:$Force
    }
    Write-Output "治理入口失败：框架核心缺失：$coreEntry"
    Write-Output "请检查 $manifestPath，或执行 agent.ps1 framework -Action status 查看解析结果。"
    exit 1
}

switch ($Command) {
    'init' {
        & $coreEntry init -RepoRoot $repoRoot
    }
    'enable' {
        & $coreEntry enable -RepoRoot $repoRoot
    }
    'pre-commit' {
        & $coreEntry validate-files -RepoRoot $repoRoot
    }
    'commit-msg' {
        if ([string]::IsNullOrWhiteSpace($MessageFile)) {
            Write-Output '提交校验失败：缺少提交信息文件参数。'
            exit 1
        }
        & $coreEntry validate-commit -MessageFile $MessageFile -RepoRoot $repoRoot
    }
    'framework' {
        & $coreEntry framework -Action $Action -FrameworkPath $FrameworkPath -RepoRoot $repoRoot -Force:$Force
    }
    default {
        $agentParameters = @{
            Command  = $Command
            RepoRoot = $repoRoot
        }
        if (-not [string]::IsNullOrWhiteSpace($Path)) { $agentParameters.Path = $Path }
        if (-not [string]::IsNullOrWhiteSpace($Module)) { $agentParameters.Module = $Module }
        if (-not [string]::IsNullOrWhiteSpace($SqlPath)) { $agentParameters.SqlPath = $SqlPath }
        if ($Check) { $agentParameters.Check = $true }
        if ($List) { $agentParameters.List = $true }
        if ($AsJson) { $agentParameters.AsJson = $true }
        if ($Historical) { $agentParameters.Historical = $true }
        if ($Trace) { $agentParameters.Trace = $true }
        & $coreEntry @agentParameters
    }
}

exit $LASTEXITCODE
