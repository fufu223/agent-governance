param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("family", "columns", "fields", "schema")]
    [string]$Mode,

    [string]$ViewCode,

    [string]$AppId,

    [string[]]$Properties = @(),

    [string[]]$Tables = @(),

    [switch]$IncludeCopies,

    [switch]$IncludeEditOption,

    [string]$BootstrapPath
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = if ($scriptDir -match '[\\/]node_modules[\\/]') {
    (Get-Location).Path
} else {
    (Resolve-Path (Join-Path $scriptDir "..\..\..\..")).Path
}

function Get-IndentWidth {
    param([string]$Indent)

    return (($Indent -replace "`t", "  ").Length)
}

function Get-YamlScalarValue {
    param([string]$Value)

    if ($null -eq $Value) {
        return ""
    }

    $text = $Value.Trim()
    if ($text.Length -eq 0) {
        return ""
    }

    $inSingleQuote = $false
    $inDoubleQuote = $false
    $escaped = $false
    for ($index = 0; $index -lt $text.Length; $index++) {
        $character = $text[$index]
        if ($inDoubleQuote -and $escaped) {
            $escaped = $false
            continue
        }
        if ($inDoubleQuote -and $character -eq '\') {
            $escaped = $true
            continue
        }
        if (-not $inDoubleQuote -and $character -eq "'") {
            $inSingleQuote = -not $inSingleQuote
            continue
        }
        if (-not $inSingleQuote -and $character -eq '"') {
            $inDoubleQuote = -not $inDoubleQuote
            continue
        }
        if (-not $inSingleQuote -and -not $inDoubleQuote -and $character -eq '#' -and
            ($index -eq 0 -or [char]::IsWhiteSpace($text[$index - 1]))) {
            $text = $text.Substring(0, $index).Trim()
            break
        }
    }

    if ($text.Length -ge 2 -and $text[0] -eq "'" -and $text[$text.Length - 1] -eq "'") {
        return $text.Substring(1, $text.Length - 2).Replace("''", "'")
    }
    if ($text.Length -ge 2 -and $text[0] -eq '"' -and $text[$text.Length - 1] -eq '"') {
        return $text.Substring(1, $text.Length - 2)
    }
    if ($text -match '^(?i:null|~)$') {
        return ""
    }
    return $text
}

function Get-YamlProperties {
    param([Parameter(Mandatory = $true)][string]$Path)

    $properties = @{}
    $stack = New-Object System.Collections.Generic.List[object]
    foreach ($rawLine in Get-Content -LiteralPath $Path -ErrorAction Stop) {
        $line = [string]$rawLine
        if ($line -match '^\s*(#|$|---\s*$|\.\.\.\s*$)') {
            continue
        }

        $listMatch = [regex]::Match($line, '^(?<indent>\s*)-\s*(?<value>.*)$')
        if ($listMatch.Success) {
            $indent = Get-IndentWidth -Indent $listMatch.Groups['indent'].Value
            while ($stack.Count -gt 0 -and $indent -le [int]$stack[$stack.Count - 1].Indent) {
                $stack.RemoveAt($stack.Count - 1)
            }
            if ($stack.Count -gt 0) {
                $listPath = [string]$stack[$stack.Count - 1].Path
                $listValue = Get-YamlScalarValue -Value $listMatch.Groups['value'].Value
                if ($properties.ContainsKey($listPath) -and $properties[$listPath]) {
                    $properties[$listPath] = "$($properties[$listPath]),$listValue"
                }
                else {
                    $properties[$listPath] = $listValue
                }
            }
            continue
        }

        $keyMatch = [regex]::Match($line, '^(?<indent>\s*)(?<key>[A-Za-z0-9_.-]+)\s*:\s*(?<value>.*)$')
        if (-not $keyMatch.Success) {
            continue
        }

        $indent = Get-IndentWidth -Indent $keyMatch.Groups['indent'].Value
        while ($stack.Count -gt 0 -and $indent -le [int]$stack[$stack.Count - 1].Indent) {
            $stack.RemoveAt($stack.Count - 1)
        }

        $key = $keyMatch.Groups['key'].Value
        $parentPath = if ($stack.Count -gt 0) { [string]$stack[$stack.Count - 1].Path } else { "" }
        $propertyPath = if ($parentPath) { "$parentPath.$key" } else { $key }
        $value = Get-YamlScalarValue -Value $keyMatch.Groups['value'].Value
        if ([string]::IsNullOrWhiteSpace($keyMatch.Groups['value'].Value)) {
            $stack.Add([pscustomobject]@{ Indent = $indent; Path = $propertyPath }) | Out-Null
        }
        else {
            $properties[$propertyPath] = $value
        }
    }
    return $properties
}

function Merge-Properties {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Target,
        [Parameter(Mandatory = $true)][hashtable]$Source
    )

    foreach ($key in $Source.Keys) {
        $Target[$key] = $Source[$key]
    }
}

function Get-PropertyValue {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Properties,
        [Parameter(Mandatory = $true)][string]$Path
    )

    if ($Properties.ContainsKey($Path)) {
        return [string]$Properties[$Path]
    }
    return $null
}

function Find-BootstrapFile {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)][string]$BaseName
    )

    foreach ($extension in @(".yml", ".yaml")) {
        $candidate = Join-Path $Directory "$BaseName$extension"
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    return $null
}

function Get-ResourceDirectories {
    # 本仓库可能是单模块，也可能把后端放在 backend/single 等多模块目录下。
    # 只检查仓库根、一级模块和二级模块，避免为了找配置文件扫描整个业务源码树。
    $directories = @()
    $moduleDirectories = @()

    $rootResourceDirectory = Join-Path $repoRoot "src\main\resources"
    if (Test-Path -LiteralPath $rootResourceDirectory -PathType Container) {
        $directories += (Resolve-Path -LiteralPath $rootResourceDirectory).Path
    }

    $firstLevelDirectories = @(Get-ChildItem -LiteralPath $repoRoot -Force -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin @(".git", ".agents", "node_modules", "target") })
    $moduleDirectories += $firstLevelDirectories
    foreach ($firstLevel in $firstLevelDirectories) {
        $moduleDirectories += @(Get-ChildItem -LiteralPath $firstLevel.FullName -Force -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notin @(".git", ".agents", "node_modules", "target") })
    }

    foreach ($moduleDirectory in $moduleDirectories) {
        $resourceDirectory = Join-Path $moduleDirectory.FullName "src\main\resources"
        if (Test-Path -LiteralPath $resourceDirectory -PathType Container) {
            $directories += (Resolve-Path -LiteralPath $resourceDirectory).Path
        }
    }

    return @($directories | Select-Object -Unique)
}

function ConvertTo-ProfileList {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    $text = $Value.Trim()
    if ($text.StartsWith("[") -and $text.EndsWith("]")) {
        $text = $text.Substring(1, $text.Length - 2)
    }

    $profiles = @()
    foreach ($part in ($text -split '[,\s]+')) {
        $profile = $part.Trim().Trim("'").Trim('"')
        if ($profile) {
            if ($profile -notmatch '^[A-Za-z0-9_.-]+$') {
                throw "spring.profiles.active contains an unsupported profile name"
            }
            $profiles += $profile
        }
    }
    return @($profiles)
}

function Get-ProjectConfiguration {
    param([string]$ExplicitPath)

    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        $candidate = $ExplicitPath
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            $repoCandidate = Join-Path $repoRoot $ExplicitPath
            if (Test-Path -LiteralPath $repoCandidate -PathType Leaf) {
                $candidate = $repoCandidate
            }
        }
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            throw "bootstrap file not found: $ExplicitPath"
        }
        $path = (Resolve-Path -LiteralPath $candidate).Path
        $properties = Get-YamlProperties -Path $path
        return [pscustomobject]@{
            Properties = $properties
            SourcePaths = @($path)
            MissingProfileFiles = @()
        }
    }

    $resourceDirectories = @(Get-ResourceDirectories)
    if ($resourceDirectories.Count -eq 0) {
        throw "no src/main/resources directory found under repository root; pass -BootstrapPath explicitly"
    }
    if ($resourceDirectories.Count -gt 1) {
        throw "multiple src/main/resources directories found ($($resourceDirectories -join ', ')); pass -BootstrapPath explicitly"
    }
    $resourceDirectory = $resourceDirectories[0]

    $basePath = Find-BootstrapFile -Directory $resourceDirectory -BaseName "bootstrap"
    $localPath = Find-BootstrapFile -Directory $resourceDirectory -BaseName "bootstrap-local"
    if (-not $basePath -and -not $localPath) {
        throw "no bootstrap.yml or bootstrap-local.yml found under $resourceDirectory"
    }

    $profileProperties = @{}
    if ($basePath) {
        Merge-Properties -Target $profileProperties -Source (Get-YamlProperties -Path $basePath)
    }
    if ($localPath) {
        Merge-Properties -Target $profileProperties -Source (Get-YamlProperties -Path $localPath)
    }
    $activeProfiles = ConvertTo-ProfileList -Value (Get-PropertyValue -Properties $profileProperties -Path "spring.profiles.active")

    $profilePaths = @()
    $missingProfileFiles = @()
    foreach ($profile in $activeProfiles) {
        $profilePath = Find-BootstrapFile -Directory $resourceDirectory -BaseName "bootstrap-$profile"
        if ($profilePath) {
            $profilePaths += $profilePath
        }
        else {
            $missingProfileFiles += "bootstrap-$profile.yml|yaml"
        }
    }

    $sourcePaths = @()
    if ($basePath) {
        $sourcePaths += $basePath
    }
    $sourcePaths += $profilePaths
    if ($localPath) {
        $sourcePaths += $localPath
    }

    $properties = @{}
    foreach ($path in $sourcePaths) {
        Merge-Properties -Target $properties -Source (Get-YamlProperties -Path $path)
    }
    return [pscustomobject]@{
        Properties = $properties
        SourcePaths = @($sourcePaths)
        MissingProfileFiles = @($missingProfileFiles)
    }
}

function Get-DatasourceFromConfiguration {
    param([Parameter(Mandatory = $true)]$Configuration)

    $url = Get-PropertyValue -Properties $Configuration.Properties -Path "spring.datasource.url"
    $username = Get-PropertyValue -Properties $Configuration.Properties -Path "spring.datasource.username"
    $password = Get-PropertyValue -Properties $Configuration.Properties -Path "spring.datasource.password"
    $missing = @()
    if ([string]::IsNullOrWhiteSpace($url)) {
        $missing += "spring.datasource.url"
    }
    if ([string]::IsNullOrWhiteSpace($username)) {
        $missing += "spring.datasource.username"
    }
    if ($missing.Count -gt 0) {
        $checked = ($Configuration.SourcePaths -join ", ")
        throw "missing $($missing -join ' and ') in configuration files: $checked"
    }
    if ($url -match '\$\{[^}]+\}' -or $username -match '\$\{[^}]+\}' -or $password -match '\$\{[^}]+\}') {
        throw "datasource contains an unresolved placeholder; resolve it in configuration or pass a usable bootstrap file"
    }
    if ($url -notmatch 'connectTimeout=') {
        $url += if ($url -match '\?') { "&connectTimeout=8000&socketTimeout=15000" } else { "?connectTimeout=8000&socketTimeout=15000" }
    }
    return @{
        Url = $url
        Username = $username
        Password = $password
    }
}

function Get-ApplicationId {
    param(
        [Parameter(Mandatory = $true)]$Configuration,
        [string]$ExplicitAppId
    )

    if (-not [string]::IsNullOrWhiteSpace($ExplicitAppId)) {
        $applicationId = $ExplicitAppId.Trim()
    }
    else {
        # FastSun 的 VO APP_ID 在本项目中由 master.tenant 约定承载，优先于服务进程名。
        $applicationId = Get-PropertyValue -Properties $Configuration.Properties -Path "fastsun.platform.master.tenant"
        if ([string]::IsNullOrWhiteSpace($applicationId)) {
            $applicationId = Get-PropertyValue -Properties $Configuration.Properties -Path "spring.application.name"
        }
    }
    if ([string]::IsNullOrWhiteSpace($applicationId) -or $applicationId -match '\$\{[^}]+\}') {
        throw "VO application ID was not found; confirm fastsun.platform.master.tenant or spring.application.name, or pass -AppId <confirmed-app-id>"
    }
    return $applicationId.Trim()
}

function Get-MysqlConnectorJar {
    $m2 = Join-Path $env:USERPROFILE ".m2\repository\com\mysql\mysql-connector-j"
    if (-not (Test-Path -LiteralPath $m2)) {
        throw "mysql connector jar not found"
    }
    $jar = Get-ChildItem -LiteralPath $m2 -Recurse -Filter "mysql-connector-j-*.jar" |
        Where-Object { $_.Name -notmatch "sources|javadoc" } |
        Sort-Object FullName -Descending |
        Select-Object -First 1
    if (-not $jar) {
        throw "mysql connector jar not found"
    }
    return $jar.FullName
}

try {
    $isSchemaMode = $Mode -eq "schema"
    $tableList = @($Tables | ForEach-Object { $_ -split "," } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($isSchemaMode) {
        if ($tableList.Count -eq 0) {
            throw "-Mode schema requires -Tables (for example: -Tables tb_view_column,tb_question)"
        }
    }
    elseif ([string]::IsNullOrWhiteSpace($ViewCode)) {
        throw "-Mode $Mode requires -ViewCode"
    }

    $configuration = Get-ProjectConfiguration -ExplicitPath $BootstrapPath
    $resolvedAppId = if ($isSchemaMode) { "" } else { Get-ApplicationId -Configuration $configuration -ExplicitAppId $AppId }
    $ds = Get-DatasourceFromConfiguration -Configuration $configuration
    $jar = Get-MysqlConnectorJar
    $javaFile = Join-Path $scriptDir "QueryVo.java"
    $classDir = Join-Path $env:TEMP "project-vo-reader"
    New-Item -ItemType Directory -Force -Path $classDir | Out-Null
    $classFile = Join-Path $classDir "QueryVo.class"
    $hashFile = Join-Path $classDir "QueryVo.java.sha256"
    $currentHash = (Get-FileHash -LiteralPath $javaFile -Algorithm SHA256).Hash
    $cachedHash = if (Test-Path -LiteralPath $hashFile) { (Get-Content -LiteralPath $hashFile -Raw).Trim() } else { "" }
    $needCompile = -not (Test-Path -LiteralPath $classFile) -or ($currentHash -ne $cachedHash)
    if ($needCompile) {
        & javac -encoding UTF-8 -cp $jar -d $classDir $javaFile
        if ($LASTEXITCODE -ne 0) {
            throw "javac failed"
        }
        Set-Content -LiteralPath $hashFile -Value $currentHash -Encoding ASCII
    }

    $env:VO_READER_URL = $ds.Url
    $env:VO_READER_USER = $ds.Username
    $env:VO_READER_PASSWORD = $ds.Password
    $javaArgs = @(
        "-Dfile.encoding=UTF-8",
        "-cp", "$jar;$classDir",
        "QueryVo",
        "--mode", $Mode
    )
    if ($isSchemaMode) {
        $javaArgs += @("--tables", ($tableList -join ","))
    }
    else {
        $javaArgs += @("--view-code", $ViewCode, "--app-id", $resolvedAppId)
        if ($IncludeCopies) {
            $javaArgs += "--include-copies"
        }
        if ($IncludeEditOption) {
            $javaArgs += "--include-edit-option"
        }
        $propertyText = ($Properties | Where-Object { $_ }) -join ","
        if ($propertyText) {
            $javaArgs += @("--properties", $propertyText)
        }
    }
    & java @javaArgs
    $code = $LASTEXITCODE
} catch {
    Write-Error $_.Exception.Message
    $code = 2
} finally {
    Remove-Item Env:VO_READER_URL -ErrorAction SilentlyContinue
    Remove-Item Env:VO_READER_USER -ErrorAction SilentlyContinue
    Remove-Item Env:VO_READER_PASSWORD -ErrorAction SilentlyContinue
}
exit $code
