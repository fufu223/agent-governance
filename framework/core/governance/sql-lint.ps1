<#
.SYNOPSIS
    对新生成 SQL 做静态字符集、排序规则、基线头及常见结构陷阱校验。

.DESCRIPTION
    该脚本不连接数据库，也不执行 SQL。它检查新 SQL 是否声明只读核对得到的
    字符集/排序规则基线、是否在同一文件混用不兼容字符集或排序规则、MySQL
    8.0 专属排序规则是否被错误用于低版本目标库，以及常见高危错误：
    1) 对 tb_view_column 写入不存在的 CREATE_*/UPDATE_* 审计列；
    2) 对 VO 注册表 bit(1) 列写入字符串 '0'/'1'；
    3) UPDATE/DELETE 缺少 WHERE 或 WHERE 仅含函数包裹列（易在 SQL_SAFE_UPDATES=1 下报错）。
    历史 SQL 可用 -Historical 跳过严格拦截，但不应作为新脚本模板。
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

function Split-AgentSqlStatements {
    param([string] $Code)

    $statements = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Code)) {
        return $statements
    }
    $builder = New-Object System.Text.StringBuilder
    $inSingle = $false
    $inDouble = $false
    for ($i = 0; $i -lt $Code.Length; $i++) {
        $ch = $Code[$i]
        if ($inSingle) {
            [void]$builder.Append($ch)
            if ($ch -eq '\' -and ($i + 1) -lt $Code.Length) {
                $i++
                [void]$builder.Append($Code[$i])
            }
            elseif ($ch -eq "'" -and ($i + 1) -lt $Code.Length -and $Code[$i + 1] -eq "'") {
                $i++
                [void]$builder.Append($Code[$i])
            }
            elseif ($ch -eq "'") {
                $inSingle = $false
            }
            continue
        }
        if ($inDouble) {
            [void]$builder.Append($ch)
            if ($ch -eq '\' -and ($i + 1) -lt $Code.Length) {
                $i++
                [void]$builder.Append($Code[$i])
            }
            elseif ($ch -eq '"') {
                $inDouble = $false
            }
            continue
        }
        if ($ch -eq "'") {
            $inSingle = $true
            [void]$builder.Append($ch)
            continue
        }
        if ($ch -eq '"') {
            $inDouble = $true
            [void]$builder.Append($ch)
            continue
        }
        if ($ch -eq ';') {
            $stmt = $builder.ToString().Trim()
            if ($stmt.Length -gt 0) {
                $statements.Add($stmt)
            }
            [void]$builder.Clear()
            continue
        }
        [void]$builder.Append($ch)
    }
    $tail = $builder.ToString().Trim()
    if ($tail.Length -gt 0) {
        $statements.Add($tail)
    }
    return $statements
}

function Test-AgentSqlSafetyRules {
    param(
        [string] $Code,
        [System.Collections.Generic.List[string]] $Errors
    )

    $forbiddenViewColumnCols = @(
        'CREATE_ID', 'CREATE_USER', 'CREATE_TIME', 'CREATE_DEPT', 'CREATE_DEPT_ID',
        'UPDATE_ID', 'UPDATE_USER', 'UPDATE_TIME'
    )
    $voBitCols = @(
        'EDIT_VISIBLE', 'QUERY_VISIBLE', 'READ_ONLY', 'EDIT_REQUIRED',
        'SEARCH_VISIBLE', 'CAN_UPDATE', 'SOURCE_OR_NOT', 'REAL_TAG'
    )

    $statements = Split-AgentSqlStatements -Code $Code
    foreach ($stmt in $statements) {
        if ($stmt -match '(?is)^\s*(?:CREATE|ALTER|DROP|SELECT|SET|START|BEGIN|COMMIT|ROLLBACK|SHOW|DESCRIBE|DESC|USE|CALL|DELIMITER)\b') {
            continue
        }

        # 1. INSERT INTO tb_view_column (col1, col2, ...) 禁止写入头表审计列
        $insertVcMatch = [regex]::Match($stmt, '(?is)^\s*INSERT\s+(?:IGNORE\s+)?INTO\s+\x60?tb_view_column\x60?\s*\((?<cols>[^)]+)\)')
        if ($insertVcMatch.Success) {
            $colsText = $insertVcMatch.Groups['cols'].Value
            foreach ($col in $forbiddenViewColumnCols) {
                if ($colsText -match ("(?i)(?:^|[\s,\x60])" + $col + "(?:[\s,\x60]|$)")) {
                    Add-AgentSqlIssue -Errors $Errors -Message "tb_view_column 不存在列 $col（仅头表 tb_view_metadata 有审计列）；请先运行 project-vo-reader -Mode schema -Tables tb_view_column 核对真实列清单。"
                }
            }
        }

        # 2. UPDATE tb_view_column SET ... 禁止写入头表审计列
        $updateVcMatch = [regex]::Match($stmt, '(?is)^\s*UPDATE\s+\x60?tb_view_column\x60?(?:\s+(?:AS\s+)?\x60?[A-Za-z0-9_]+\x60?)?\s+SET\s+(?<setPart>.*?)(?:\bWHERE\b|$)')
        if ($updateVcMatch.Success) {
            $setPart = $updateVcMatch.Groups['setPart'].Value
            foreach ($col in $forbiddenViewColumnCols) {
                if ($setPart -match ("(?i)(?:^|[,\s.])\x60?" + $col + "\x60?\s*=")) {
                    Add-AgentSqlIssue -Errors $Errors -Message "UPDATE tb_view_column 误用了不存在的列 $col（仅头表 tb_view_metadata 有审计列）；请先运行 project-vo-reader -Mode schema -Tables tb_view_column 核对真实列清单。"
                }
            }
        }

        # 3. VO 元数据表 bit(1) 列禁止用字符串 '0'/'1' 赋值
        if ($stmt -match '(?is)\b\x60?(?:tb_view_column|tb_view_metadata)\x60?\b' -and $stmt -match '(?is)^\s*UPDATE\b') {
            $setMatch = [regex]::Match($stmt, '(?is)\bSET\s+(?<setPart>.*?)(?:\bWHERE\b|$)')
            if ($setMatch.Success) {
                $setPart = $setMatch.Groups['setPart'].Value
                foreach ($bitCol in $voBitCols) {
                    if ($setPart -match ("(?i)(?:^|[,\s.])\x60?" + $bitCol + "\x60?\s*=\s*'[01]'")) {
                        Add-AgentSqlIssue -Errors $Errors -Message "VO 元数据 bit(1) 列 $bitCol 不能赋值字符串 '0'/'1'，请改为数值 0 或 1。"
                    }
                }
            }
        }

        # 4. 独立 UPDATE / DELETE 必须带 WHERE，且 WHERE 不能仅由函数包裹列构成（避免 SQL_SAFE_UPDATES=1 拦截）
        if ($stmt -match '(?is)^\s*(?:UPDATE|DELETE)\b') {
            $whereMatch = [regex]::Match($stmt, '(?is)\bWHERE\s+(?<wherePart>.+)$')
            if (-not $whereMatch.Success) {
                Add-AgentSqlIssue -Errors $Errors -Message '发现缺少 WHERE 条件的 UPDATE/DELETE 语句，请补充明确的筛选条件。'
            }
            else {
                $wherePart = $whereMatch.Groups['wherePart'].Value
                $whereClean = [regex]::Replace($wherePart, "'(?:\\.|''|[^'])*'", "''")
                $hasFuncOnCol = $whereClean -match '(?i)\b(?:IFNULL|COALESCE|LOWER|UPPER|TRIM|DATE|LEFT|RIGHT|SUBSTR|SUBSTRING)\s*\('
                $hasBareColCond = $whereClean -match '(?i)(?:^|\b(?:AND|OR)\b|\()\s*(?:\x60?[A-Za-z_][A-Za-z0-9_]*\x60?\.)?\x60?[A-Za-z_][A-Za-z0-9_]*\x60?\s*(?:=|!=|<>|>=|<=|>|<|\bIN\b|\bBETWEEN\b|\bIS\s+(?:NOT\s+)?NULL\b)'
                if ($hasFuncOnCol -and -not $hasBareColCond) {
                    Add-AgentSqlIssue -Errors $Errors -Message 'UPDATE/DELETE 的 WHERE 仅包含函数包裹列条件（如 IFNULL(...)），会导致索引失效并在 SQL_SAFE_UPDATES=1 下报错；请补充主键或索引列的直接条件（如 ID > 0）。'
                }
            }
        }
    }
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

    if (-not $Historical -and $facts.HasExecutableSql) {
        Test-AgentSqlSafetyRules -Code $facts.Code -Errors $errors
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
