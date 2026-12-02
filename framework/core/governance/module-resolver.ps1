<#
.SYNOPSIS
    解析项目治理配置中的业务模块。

.DESCRIPTION
    模块解析只读取 project.yml 的 project.modules，不扫描业务源码、历史 SQL
    或 Git 记录。该文件是可迁移核心的一部分，模块名称、别名和文档路径必须由
    项目配置提供。
#>

function Get-AgentModuleDefinitions {
    param(
        [Parameter(Mandatory = $true)]
        $Config
    )

    $rawEntries = Get-AgentConfigValue -Object $Config.Project -Path 'project.modules' -DefaultValue @()
    if ($rawEntries -is [System.Collections.IDictionary] -and $rawEntries.Contains('key')) {
        $entries = @($rawEntries)
    }
    else {
        $entries = @($rawEntries)
    }
    $modules = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $entries) {
        $key = [string](Get-AgentConfigValue -Object $entry -Path 'key')
        if ([string]::IsNullOrWhiteSpace($key)) {
            continue
        }

        $aliases = @()
        foreach ($alias in @(Get-AgentConfigValue -Object $entry -Path 'aliases' -DefaultValue @())) {
            if (-not [string]::IsNullOrWhiteSpace([string]$alias)) {
                $aliases += [string]$alias
            }
        }

        $modules.Add([pscustomobject]@{
            Key              = $key
            Name             = [string](Get-AgentConfigValue -Object $entry -Path 'name' -DefaultValue $key)
            Aliases          = @($aliases | Select-Object -Unique)
            Doc              = [string](Get-AgentConfigValue -Object $entry -Path 'doc')
            SqlDir           = [string](Get-AgentConfigValue -Object $entry -Path 'sql_dir')
            Status           = [string](Get-AgentConfigValue -Object $entry -Path 'status' -DefaultValue 'active')
            Lifecycle        = [string](Get-AgentConfigValue -Object $entry -Path 'lifecycle' -DefaultValue 'existing')
            HistoryPolicy    = [string](Get-AgentConfigValue -Object $entry -Path 'history_policy' -DefaultValue 'follow_document')
            FrameworkProfile = [string](Get-AgentConfigValue -Object $entry -Path 'framework_profile')
            SqlBaseline      = Get-AgentConfigValue -Object $entry -Path 'sql_baseline' -DefaultValue ([ordered]@{})
        }) | Out-Null
    }
    return @($modules.ToArray())
}

function ConvertTo-AgentModuleSearchText {
    param([string] $Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }
    return (($Value.Trim()).ToLowerInvariant() -replace '[\s_\-]+', '')
}

function Resolve-AgentModule {
    param(
        [Parameter(Mandatory = $true)]
        $Config,

        [string] $Query
    )

    $modules = @(Get-AgentModuleDefinitions -Config $Config)
    if ([string]::IsNullOrWhiteSpace($Query)) {
        return [pscustomobject]@{
            Status     = 'missing_query'
            Query      = ''
            Module     = $null
            Candidates = @($modules)
        }
    }

    $normalizedQuery = ConvertTo-AgentModuleSearchText -Value $Query
    $exactMatches = @($modules | Where-Object {
        $names = @($_.Key, $_.Name) + @($_.Aliases)
        @($names | ForEach-Object { ConvertTo-AgentModuleSearchText -Value ([string]$_) }) -contains $normalizedQuery
    })
    if ($exactMatches.Count -eq 1) {
        return [pscustomobject]@{
            Status     = 'resolved'
            Query      = $Query
            Module     = $exactMatches[0]
            Candidates = @($exactMatches)
        }
    }
    if ($exactMatches.Count -gt 1) {
        return [pscustomobject]@{
            Status     = 'ambiguous'
            Query      = $Query
            Module     = $null
            Candidates = @($exactMatches)
        }
    }

    $fuzzyMatches = @($modules | Where-Object {
        $names = @($_.Key, $_.Name) + @($_.Aliases)
        @($names | ForEach-Object { ConvertTo-AgentModuleSearchText -Value ([string]$_) }) |
            Where-Object { $_ -like "*$normalizedQuery*" } |
            Select-Object -First 1
    })
    if ($fuzzyMatches.Count -eq 1) {
        return [pscustomobject]@{
            Status     = 'resolved'
            Query      = $Query
            Module     = $fuzzyMatches[0]
            Candidates = @($fuzzyMatches)
        }
    }
    if ($fuzzyMatches.Count -gt 1) {
        return [pscustomobject]@{
            Status     = 'ambiguous'
            Query      = $Query
            Module     = $null
            Candidates = @($fuzzyMatches)
        }
    }

    return [pscustomobject]@{
        Status     = 'unknown'
        Query      = $Query
        Module     = $null
        Candidates = @($modules)
    }
}

function Get-AgentModuleAbsolutePath {
    param(
        [Parameter(Mandatory = $true)]
        $Config,

        [string] $RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        return ''
    }
    if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        return $RelativePath
    }
    return (Join-Path $Config.RepoRoot $RelativePath)
}
