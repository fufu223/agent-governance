<#
.SYNOPSIS
    输出业务模块上下文，避免 Agent 因模块名称不明确而直接停止。
#>
[CmdletBinding()]
param(
    [string] $Module,
    [switch] $List,
    [switch] $Check,
    [switch] $AsJson,
    [string] $RepoRoot
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'policy-loader.ps1')
. (Join-Path $PSScriptRoot 'module-resolver.ps1')

$config = Get-AgentConfig -RepoRoot $RepoRoot
$resolution = Resolve-AgentModule -Config $config -Query $Module

function ConvertTo-ModuleOutput {
    param($Resolution)

    $module = $Resolution.Module
    if ($null -eq $module) {
        return [pscustomobject]@{
            status     = $Resolution.Status
            query      = $Resolution.Query
            candidates = @($Resolution.Candidates | ForEach-Object {
                [pscustomobject]@{
                    key        = $_.Key
                    name       = $_.Name
                    aliases    = @($_.Aliases)
                    doc        = $_.Doc
                    doc_exists = (-not [string]::IsNullOrWhiteSpace($_.Doc)) -and
                        (Test-Path -LiteralPath (Get-AgentModuleAbsolutePath -Config $config -RelativePath $_.Doc))
                }
            })
        }
    }

    $docPath = Get-AgentModuleAbsolutePath -Config $config -RelativePath $module.Doc
    $sqlPath = Get-AgentModuleAbsolutePath -Config $config -RelativePath $module.SqlDir
    return [pscustomobject]@{
        status             = $Resolution.Status
        query              = $Resolution.Query
        key                = $module.Key
        name               = $module.Name
        aliases            = @($module.Aliases)
        doc                = $module.Doc
        doc_exists         = (Test-Path -LiteralPath $docPath)
        sql_dir            = $module.SqlDir
        sql_dir_exists     = (Test-Path -LiteralPath $sqlPath)
        status_in_registry = $module.Status
        lifecycle          = $module.Lifecycle
        history_policy     = $module.HistoryPolicy
        framework_profile  = $module.FrameworkProfile
        sql_baseline       = $module.SqlBaseline
    }
}

if ($List -or [string]::IsNullOrWhiteSpace($Module)) {
    $items = @($resolution.Candidates | ForEach-Object {
        $docPath = Get-AgentModuleAbsolutePath -Config $config -RelativePath $_.Doc
        [pscustomobject]@{
            key            = $_.Key
            name           = $_.Name
            aliases        = @($_.Aliases)
            doc            = $_.Doc
            doc_exists     = (Test-Path -LiteralPath $docPath)
            lifecycle      = $_.Lifecycle
            history_policy = $_.HistoryPolicy
        }
    })
    if ($AsJson) {
        $items | ConvertTo-Json -Depth 8
    }
    else {
        if ($items.Count -eq 0) {
            Write-Output '未配置业务模块。请在 project.yml 的 project.modules 中登记 key、name、aliases 和业务文档路径。'
        }
        foreach ($item in $items) {
            Write-Output "module: $($item.key) | $($item.name) | doc=$($item.doc) | lifecycle=$($item.lifecycle) | history=$($item.history_policy)"
        }
    }
    if ($Check -and $items.Count -eq 0) {
        exit 1
    }
    exit 0
}

$output = ConvertTo-ModuleOutput -Resolution $resolution
if ($AsJson) {
    $output | ConvertTo-Json -Depth 8
}
else {
    Write-Output "module.status: $($output.status)"
    Write-Output "module.query: $($output.query)"
    if ($output.key) {
        Write-Output "module.key: $($output.key)"
        Write-Output "module.name: $($output.name)"
        Write-Output "module.doc: $($output.doc)"
        Write-Output "module.doc_exists: $($output.doc_exists)"
        Write-Output "module.sql_dir: $($output.sql_dir)"
        Write-Output "module.lifecycle: $($output.lifecycle)"
        Write-Output "module.history_policy: $($output.history_policy)"
        Write-Output "module.framework_profile: $($output.framework_profile)"
    }
    if ($null -ne $output.candidates -and @($output.candidates).Count -gt 0) {
        Write-Output 'module.candidates:'
        foreach ($candidate in @($output.candidates)) {
            Write-Output "  - $($candidate.key): $($candidate.name)"
        }
    }
}

if ($Check -and ($resolution.Status -ne 'resolved' -or -not $output.doc_exists)) {
    exit 1
}
exit 0
