<#
.SYNOPSIS
    对新生成 SQL 做静态字符集、排序规则和基线头校验。

.DESCRIPTION
    该脚本不连接数据库，也不执行 SQL。它只检查新 SQL 是否声明只读核对得到的
    字符集/排序规则基线、是否在同一文件混用不兼容字符集或排序规则，以及 MySQL
    8.0 专属排序规则是否被错误用于低版本目标库。历史 SQL 可用 -Historical 跳过
    基线头强制，但不应作为新脚本模板。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Path,

    [string] $Module,
    [switch] $Historical,
    [string] $RepoRoot
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'policy-loader.ps1')
. (Join-Path $PSScriptRoot 'module-resolver.ps1')

$config = Get-AgentConfig -RepoRoot $RepoRoot
$root = $config.RepoRoot
$filesPolicy = Get-AgentConfigValue -Object $config.Policy -Path 'governance.files'
$targetPath = if ([System.IO.Path]::IsPathRooted($Path)) { $Path } else { Join-Path $root $Path }
if (-not (Test-Path -LiteralPath $targetPath)) {
    Write-AgentStatus -Level 'Fail' -Message "SQL 校验失败：路径不存在：$Path"
    exit 1
}

$files = if (Test-Path -LiteralPath $targetPath -PathType Container) {
    @(Get-ChildItem -LiteralPath $targetPath -Recurse -Filter '*.sql' -File)
}
else {
    @((Get-Item -LiteralPath $targetPath))
}
if ($files.Count -eq 0) {
    Write-AgentStatus -Level 'Fail' -Message "SQL 校验失败：未找到 SQL 文件：$Path"
    exit 1
}

$resolution = Resolve-AgentModule -Config $config -Query $Module
$moduleDefinition = $resolution.Module
if (-not [string]::IsNullOrWhiteSpace($Module) -and $resolution.Status -ne 'resolved') {
    Write-AgentStatus -Level 'Fail' -Message "SQL 校验失败：模块无法唯一解析：$Module（状态：$($resolution.Status)）。"
    exit 1
}

function Get-AgentSqlHeaderMap {
    param([string] $Content)

    $match = [regex]::Match($Content, '(?im)^\s*--\s*AGENT-SQL-BASELINE:\s*(?<values>.+?)\s*$')
    $map = [ordered]@{}
    if (-not $match.Success) {
        return $map
    }
    foreach ($pair in $match.Groups['values'].Value.Split(';')) {
        $separator = $pair.IndexOf('=')
        if ($separator -lt 1) { continue }
        $key = $pair.Substring(0, $separator).Trim().ToLowerInvariant()
        $value = $pair.Substring($separator + 1).Trim()
        if ($key) { $map[$key] = $value }
    }
    return $map
}

function Get-AgentSqlFacts {
    param([string] $Content)

    $code = [regex]::Replace($Content, '(?s)/\*.*?\*/', ' ')
    $code = [regex]::Replace($code, '(?m)--.*$', ' ')
    $sessionMatches = [regex]::Matches($code, '(?im)\bSET\s+NAMES\s+(?<charset>[A-Za-z0-9_]+)(?:\s+COLLATE\s+(?<collation>[A-Za-z0-9_]+))?')
    $charsetMatches = [regex]::Matches($code, '(?im)\b(?:SET\s+NAMES|DEFAULT\s+(?:CHARACTER\s+SET|CHARSET)|CHARACTER\s+SET)\s*=?\s*(?<charset>[A-Za-z0-9_]+)')
    $collationMatches = [regex]::Matches($code, '(?im)\bCOLLATE\s*=?\s*(?<collation>[A-Za-z0-9_]+)')
    return [pscustomobject]@{
        Code             = $code
        HasExecutableSql = $code -match '(?im)\b(?:CREATE|ALTER|INSERT|UPDATE|DELETE|DROP|REPLACE|TRUNCATE)\b'
        SessionCharsets  = @($sessionMatches | ForEach-Object { $_.Groups['charset'].Value.ToLowerInvariant() } | Select-Object -Unique)
        Charsets         = @($charsetMatches | ForEach-Object { $_.Groups['charset'].Value.ToLowerInvariant() } | Select-Object -Unique)
        SessionCollations = @($sessionMatches | Where-Object { $_.Groups['collation'].Success } | ForEach-Object { $_.Groups['collation'].Value.ToLowerInvariant() } | Select-Object -Unique)
        Collations       = @($collationMatches | ForEach-Object { $_.Groups['collation'].Value.ToLowerInvariant() } | Select-Object -Unique)
    }
}

function Add-AgentSqlIssue {
    param(
        [System.Collections.Generic.List[string]] $Errors,
        [string] $Message
    )
    $Errors.Add($Message)
}

$hasAnyFailure = $false
$normalizedRoot = $root.TrimEnd('\', '/')
foreach ($file in $files) {
    $errors = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    $content = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    $header = Get-AgentSqlHeaderMap -Content $content
    $facts = Get-AgentSqlFacts -Content $content

    if (-not $Historical) {
        $relPath = $file.FullName
        if ($relPath.StartsWith($normalizedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $relPath = $relPath.Substring($normalizedRoot.Length).TrimStart('\', '/')
        }
        $nameCheck = Test-AgentChineseArtifactName -RelativePath $relPath -FilesPolicy $filesPolicy
        if (-not $nameCheck.Passed) {
            Add-AgentSqlIssue -Errors $errors -Message $nameCheck.Reason
        }
    }

    if (-not $Historical -and $facts.HasExecutableSql) {
        if ($header.Count -eq 0) {
            Add-AgentSqlIssue -Errors $errors -Message '缺少 -- AGENT-SQL-BASELINE: charset=...; collation=...; source=... 只读基线声明。'
        }
        else {
            foreach ($requiredKey in @('charset', 'collation', 'source')) {
                if ([string]::IsNullOrWhiteSpace([string]$header[$requiredKey])) {
                    Add-AgentSqlIssue -Errors $errors -Message "基线头缺少 $requiredKey。"
                }
            }
            if ([string]$header['source'] -notmatch '(?i)readonly|information_schema|show|describe') {
                Add-AgentSqlIssue -Errors $errors -Message '基线 source 必须说明来自只读核对（readonly/information_schema/SHOW/DESCRIBE），不能写成经验猜测。'
            }
        }
    }

    $expectedCharset = [string]$header['charset']
    if ([string]::IsNullOrWhiteSpace($expectedCharset) -and $null -ne $moduleDefinition) {
        $expectedCharset = [string](Get-AgentConfigValue -Object $moduleDefinition.SqlBaseline -Path 'charset')
    }
    if (-not [string]::IsNullOrWhiteSpace($expectedCharset) -and $expectedCharset -ne 'dynamic') {
        $expectedCharset = $expectedCharset.ToLowerInvariant()
        foreach ($charset in $facts.Charsets) {
            if ($charset -ne $expectedCharset) {
                Add-AgentSqlIssue -Errors $errors -Message "字符集不一致：基线为 $expectedCharset，脚本出现 $charset。"
            }
        }
    }
    if ($facts.Charsets.Count -gt 1) {
        Add-AgentSqlIssue -Errors $errors -Message "同一 SQL 混用多个字符集：$($facts.Charsets -join ', ')。"
    }

    $exceptionMatch = [regex]::Match($content, '(?im)^\s*--\s*AGENT-SQL-COLLATION-EXCEPTION:\s*(?<reason>.+?)\s*$')
    $hasCollationException = $exceptionMatch.Success -and -not [string]::IsNullOrWhiteSpace($exceptionMatch.Groups['reason'].Value)
    $expectedCollation = [string]$header['collation']
    if (-not [string]::IsNullOrWhiteSpace($expectedCollation) -and $expectedCollation -ne 'dynamic') {
        $expectedCollation = $expectedCollation.ToLowerInvariant()
        foreach ($collation in $facts.Collations) {
            if ($collation -ne $expectedCollation -and -not $hasCollationException) {
                Add-AgentSqlIssue -Errors $errors -Message "排序规则不一致：基线为 $expectedCollation，脚本出现 $collation；如确需保留旧表排序规则，请补充例外原因并先做只读核对。"
            }
        }
    }
    if ($facts.Collations.Count -gt 1 -and -not $hasCollationException) {
        Add-AgentSqlIssue -Errors $errors -Message "同一 SQL 混用多个排序规则：$($facts.Collations -join ', ')。"
    }
    if ($facts.SessionCollations.Count -eq 0 -and $facts.Collations.Count -gt 0 -and $facts.HasExecutableSql -and -not $Historical) {
        Add-AgentSqlIssue -Errors $errors -Message '脚本包含排序规则却没有 SET NAMES ... COLLATE ...，会让字面量比较依赖连接默认值。'
    }
    if ($facts.SessionCollations.Count -gt 0 -and $facts.Collations.Count -gt 0 -and
        (@($facts.SessionCollations | Where-Object { $facts.Collations -notcontains $_ }).Count -gt 0) -and
        -not $hasCollationException) {
        Add-AgentSqlIssue -Errors $errors -Message "会话排序规则与 SQL 字面量排序规则不一致：session=$($facts.SessionCollations -join ', ')，literal=$($facts.Collations -join ', ')。"
    }

    foreach ($collation in $facts.Collations) {
        $collationCharset = ($collation -split '_')[0]
        if ($facts.Charsets.Count -gt 0 -and $facts.Charsets -notcontains $collationCharset) {
            Add-AgentSqlIssue -Errors $errors -Message "字符集与排序规则不匹配：$collation 需要 $collationCharset，脚本字符集为 $($facts.Charsets -join ', ')。"
        }
        if ($collation -match '_0900_' -and $null -ne $moduleDefinition) {
            $mysqlMajor = [string](Get-AgentConfigValue -Object $moduleDefinition.SqlBaseline -Path 'mysql_major')
            if ($mysqlMajor -and [int]$mysqlMajor -lt 8) {
                Add-AgentSqlIssue -Errors $errors -Message "排序规则 $collation 需要 MySQL 8.0，模块基线声明为 MySQL $mysqlMajor。"
            }
        }
    }

    if ($Historical -and $header.Count -eq 0 -and $facts.HasExecutableSql) {
        $warnings.Add('历史 SQL 未声明基线头；未阻断，但不得复制为新脚本模板。')
    }
    if ($hasCollationException) {
        $warnings.Add("存在排序规则例外：$($exceptionMatch.Groups['reason'].Value.Trim())")
    }

    if ($errors.Count -gt 0 -and $Historical) {
        Write-AgentStatus -Level 'Warn' -Message "[历史提示] $($file.FullName)"
        foreach ($errorMessage in $errors) { Write-AgentStatus -Level 'Warn' -Message "  - $errorMessage" }
    }
    elseif ($errors.Count -gt 0) {
        $hasAnyFailure = $true
        Write-AgentStatus -Level 'Fail' -Message "[失败] $($file.FullName)"
        foreach ($errorMessage in $errors) { Write-AgentStatus -Level 'Fail' -Message "  - $errorMessage" }
    }
    else {
        Write-AgentStatus -Level 'Pass' -Message "[通过] $($file.FullName)"
    }
    foreach ($warning in $warnings) { Write-AgentStatus -Level 'Warn' -Message "  [警告] $warning" }
}

if (-not $Historical -and $hasAnyFailure) {
    exit 1
}
exit 0
