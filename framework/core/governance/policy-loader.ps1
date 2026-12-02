<#
.SYNOPSIS
    加载并合并 Agent 治理配置。

.DESCRIPTION
    默认策略来自 .agents/framework.yml 指向的框架 core/policy.defaults.yml，项目差异来自
    project.yml、project.local.yml 和 .agents/governance/overrides/*.yml。为避免引入外部
    模块依赖，这里实现治理配置所需的 YAML 子集：2 空格缩进的 map/list、行注释、字符串/
    布尔/整数/null 标量。不支持锚点、多文档、流式集合等高级语法。

    所有校验器和入口脚本必须通过本文件读取配置，禁止再各自解析 YAML。
#>

<#
.SYNOPSIS
    定位仓库根目录。
.PARAMETER RepoRoot
    显式指定的仓库根目录；为空时按脚本位置向上推导（core/governance -> 仓库根）。
#>
function Get-AgentRepoRoot {
    param([string] $RepoRoot)

    if (-not [string]::IsNullOrWhiteSpace($RepoRoot)) {
        return (Resolve-Path -LiteralPath $RepoRoot).Path
    }

    $gitRoot = (& git rev-parse --show-toplevel 2>$null | Out-String).Trim()
    if (-not [string]::IsNullOrWhiteSpace($gitRoot) -and (Test-Path -LiteralPath $gitRoot -PathType Container)) {
        return (Resolve-Path -LiteralPath $gitRoot).Path
    }

    return (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
}

<#
.SYNOPSIS
    去掉 YAML 行内注释，保留引号内的 # 字符。
#>
function Remove-AgentYamlComment {
    param([string] $Line)

    $quote = ''
    for ($index = 0; $index -lt $Line.Length; $index++) {
        $character = $Line[$index]
        if ($quote) {
            if ($character -eq $quote) {
                $quote = ''
            }
            continue
        }
        if ($character -eq '"' -or $character -eq "'") {
            $quote = $character
            continue
        }
        if ($character -eq '#' -and ($index -eq 0 -or [char]::IsWhiteSpace($Line[$index - 1]))) {
            return $Line.Substring(0, $index)
        }
    }
    return $Line
}

<#
.SYNOPSIS
    把 YAML 标量转换为字符串、布尔、整数或 null。
#>
function ConvertTo-AgentYamlScalar {
    param([string] $Text)

    $value = $Text.Trim()
    if ($value.Length -ge 2) {
        if ($value.StartsWith('"') -and $value.EndsWith('"')) {
            return $value.Substring(1, $value.Length - 2).Replace('\"', '"')
        }
        if ($value.StartsWith("'") -and $value.EndsWith("'")) {
            return $value.Substring(1, $value.Length - 2).Replace("''", "'")
        }
    }
    if ($value -eq 'true') { return $true }
    if ($value -eq 'false') { return $false }
    if ($value -eq 'null' -or $value -eq '~') { return $null }
    if ($value -match '^-?\d+$') { return [int]$value }
    return $value
}

<#
.SYNOPSIS
    解析 map 节点。
#>
function Read-AgentYamlMap {
    param(
        $Tokens,
        [ref] $Index,
        [int] $Indent,
        [string] $Path
    )

    $map = [ordered]@{}
    while ($Index.Value -lt $Tokens.Count) {
        $token = $Tokens[$Index.Value]
        if ($token.Indent -lt $Indent) { break }
        if ($token.Indent -gt $Indent) {
            throw "治理配置 $Path 第 $($token.Line) 行缩进跳跃。"
        }
        if ($token.Text.StartsWith('- ')) { break }

        $colon = $token.Text.IndexOf(':')
        if ($colon -lt 1) {
            throw "治理配置 $Path 第 $($token.Line) 行缺少冒号，无法解析为键值。"
        }
        $key = $token.Text.Substring(0, $colon).Trim()
        if ([string]::IsNullOrWhiteSpace($key)) {
            throw "治理配置 $Path 第 $($token.Line) 行键为空。"
        }
        if ($map.Contains($key)) {
            throw "治理配置 $Path 第 $($token.Line) 行存在重复键 $key。"
        }

        $rest = $token.Text.Substring($colon + 1).Trim()
        $Index.Value++
        if ([string]::IsNullOrEmpty($rest)) {
            if ($Index.Value -lt $Tokens.Count -and $Tokens[$Index.Value].Indent -gt $Indent) {
                $childIndent = $Tokens[$Index.Value].Indent
                if ($childIndent -ne ($Indent + 2)) {
                    throw "治理配置 $Path 第 $($Tokens[$Index.Value].Line) 行缩进必须为 2 空格。"
                }
                $map[$key] = Read-AgentYamlNode -Tokens $Tokens -Index $Index -Indent $childIndent -Path $Path
            }
            else {
                $map[$key] = $null
            }
        }
        else {
            $map[$key] = ConvertTo-AgentYamlScalar -Text $rest
        }
    }
    return $map
}

<#
.SYNOPSIS
    解析 list 节点；列表项可以是标量，也可以是单层 map（如提交类型 icon/name）。
#>
function Read-AgentYamlList {
    param(
        $Tokens,
        [ref] $Index,
        [int] $Indent,
        [string] $Path
    )

    $list = New-Object System.Collections.Generic.List[object]
    while ($Index.Value -lt $Tokens.Count) {
        $token = $Tokens[$Index.Value]
        if ($token.Indent -ne $Indent) { break }
        if (-not $token.Text.StartsWith('- ')) { break }

        $item = $token.Text.Substring(2).Trim()
        if ([string]::IsNullOrEmpty($item)) {
            $Index.Value++
            if ($Index.Value -lt $Tokens.Count -and $Tokens[$Index.Value].Indent -gt $Indent) {
                $childIndent = $Tokens[$Index.Value].Indent
                if ($childIndent -ne ($Indent + 2)) {
                    throw "治理配置 $Path 第 $($Tokens[$Index.Value].Line) 行缩进必须为 2 空格。"
                }
                $list.Add((Read-AgentYamlNode -Tokens $Tokens -Index $Index -Indent $childIndent -Path $Path))
            }
            else {
                $list.Add($null)
            }
            continue
        }

        if ($item -match '^[^:]+:') {
            # 列表项本身是 map 的第一个键，把它虚拟到下一层缩进后交给 map 解析器。
            $Tokens[$Index.Value] = [pscustomobject]@{ Indent = $Indent + 2; Text = $item; Line = $token.Line }
            $list.Add((Read-AgentYamlMap -Tokens $Tokens -Index $Index -Indent ($Indent + 2) -Path $Path))
            continue
        }

        $Index.Value++
        $list.Add((ConvertTo-AgentYamlScalar -Text $item))
    }
    return ,$list.ToArray()
}

<#
.SYNOPSIS
    解析一个 YAML 节点（map 或 list）。
#>
function Read-AgentYamlNode {
    param(
        $Tokens,
        [ref] $Index,
        [int] $Indent,
        [string] $Path
    )

    if ($Index.Value -ge $Tokens.Count) { return $null }
    $token = $Tokens[$Index.Value]
    if ($token.Indent -lt $Indent) { return $null }
    if ($token.Indent -gt $Indent) {
        throw "治理配置 $Path 第 $($token.Line) 行缩进跳跃。"
    }
    if ($token.Text.StartsWith('- ')) {
        return Read-AgentYamlList -Tokens $Tokens -Index $Index -Indent $Indent -Path $Path
    }
    return Read-AgentYamlMap -Tokens $Tokens -Index $Index -Indent $Indent -Path $Path
}

<#
.SYNOPSIS
    读取 YAML 文件为有序字典/数组。
#>
function Read-AgentYamlFile {
    param([Parameter(Mandatory = $true)][string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "治理配置不存在：$Path"
    }

    $tokens = New-Object System.Collections.Generic.List[object]
    $lineNumber = 0
    foreach ($rawLine in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
        $lineNumber++
        $line = Remove-AgentYamlComment -Line $rawLine
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match "`t") {
            throw "治理配置 $Path 第 $lineNumber 行包含制表符，只允许空格缩进。"
        }
        $indent = $line.Length - $line.TrimStart(' ').Length
        if (($indent % 2) -ne 0) {
            throw "治理配置 $Path 第 $lineNumber 行缩进不是 2 的倍数。"
        }
        $tokens.Add([pscustomobject]@{ Indent = $indent; Text = $line.Trim(); Line = $lineNumber })
    }

    if ($tokens.Count -eq 0) { return [ordered]@{} }
    $index = 0
    $result = Read-AgentYamlNode -Tokens $tokens -Index ([ref]$index) -Indent 0 -Path $Path
    if ($index -lt $tokens.Count) {
        $token = $tokens[$index]
        throw "治理配置 $Path 第 $($token.Line) 行缩进与上文不匹配。"
    }
    return $result
}

<#
.SYNOPSIS
    按键路径读取配置值，缺失时返回默认值。
#>
function Get-AgentConfigValue {
    param(
        $Object,
        [string] $Path,
        $DefaultValue = $null
    )

    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($Path)) { return $DefaultValue }
    $current = $Object
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $current) { return $DefaultValue }
        if ($current -is [System.Collections.IDictionary]) {
            if (-not $current.Contains($part)) { return $DefaultValue }
            $current = $current[$part]
        }
        else {
            $property = $current.PSObject.Properties[$part]
            if ($null -eq $property) { return $DefaultValue }
            $current = $property.Value
        }
    }
    return $current
}

<#
.SYNOPSIS
    递归合并配置：map 合并，数组与标量由覆盖值整体替换。
#>
function Merge-AgentConfig {
    param($Base, $Override)

    if ($null -eq $Override) { return $Base }
    if (($Base -is [System.Collections.IDictionary]) -and ($Override -is [System.Collections.IDictionary])) {
        $result = [ordered]@{}
        foreach ($key in $Base.Keys) { $result[$key] = $Base[$key] }
        foreach ($key in $Override.Keys) {
            if ($result.Contains($key) -and
                ($result[$key] -is [System.Collections.IDictionary]) -and
                ($Override[$key] -is [System.Collections.IDictionary])) {
                $result[$key] = Merge-AgentConfig -Base $result[$key] -Override $Override[$key]
            }
            else {
                $result[$key] = $Override[$key]
            }
        }
        return $result
    }
    return $Override
}

<#
.SYNOPSIS
    判断配置对象是否包含指定的点路径。
#>
function Test-AgentConfigPath {
    param(
        $Object,
        [string] $Path
    )

    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($Path)) { return $false }
    $current = $Object
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $current) { return $false }
        if ($current -is [System.Collections.IDictionary]) {
            if (-not $current.Contains($part)) { return $false }
            $current = $current[$part]
        }
        else {
            $property = $current.PSObject.Properties[$part]
            if ($null -eq $property) { return $false }
            $current = $property.Value
        }
    }
    return $true
}

<#
.SYNOPSIS
    展开治理配置中的环境变量并解析路径。
#>
function Resolve-AgentPath {
    param(
        [Parameter(Mandatory = $true)][string] $Path,
        [Parameter(Mandatory = $true)][string] $BasePath
    )

    $expanded = [Environment]::ExpandEnvironmentVariables($Path.Trim())
    if ($expanded -match '^\$env:([A-Za-z_][A-Za-z0-9_]*)$') {
        $environmentValue = [Environment]::GetEnvironmentVariable($Matches[1])
        if ([string]::IsNullOrWhiteSpace($environmentValue)) {
            throw "治理框架路径依赖环境变量 $($Matches[1])，但当前未设置。"
        }
        $expanded = $environmentValue
    }

    if ([System.IO.Path]::IsPathRooted($expanded)) {
        return [System.IO.Path]::GetFullPath($expanded)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $BasePath $expanded))
}

<#
.SYNOPSIS
    读取项目声明的治理框架，并解析核心、技能和锁定文件位置。
#>
function Get-AgentFrameworkInfo {
    param([string] $RepoRoot)

    $root = Get-AgentRepoRoot -RepoRoot $RepoRoot
    $agentsDir = Join-Path $root '.agents'
    $manifestPath = Join-Path $agentsDir 'framework.yml'
    $localManifestPath = Join-Path $agentsDir 'framework.local.yml'
    $legacyCoreDir = Join-Path $agentsDir 'core'

    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $manifest = Read-AgentYamlFile -Path $manifestPath
        $manifestSource = 'framework.yml'
    }
    else {
        $legacyVersionPath = Join-Path $legacyCoreDir 'VERSION'
        $legacyVersion = if (Test-Path -LiteralPath $legacyVersionPath -PathType Leaf) {
            (Get-Content -LiteralPath $legacyVersionPath -Raw -Encoding UTF8).Trim()
        }
        else { '' }
        $manifest = [ordered]@{
            schema = 1
            framework = [ordered]@{
                id = 'embedded-agent-governance'
                version = $legacyVersion
                source = [ordered]@{
                    type = 'embedded'
                    path = '.agents'
                }
                core_path = 'core'
                skills_path = 'skills'
                lock_path = '.agents/framework.lock.yml'
            }
        }
        $manifestSource = 'legacy-embedded'
    }

    if (Test-Path -LiteralPath $localManifestPath -PathType Leaf) {
        $localManifest = Read-AgentYamlFile -Path $localManifestPath
        $manifest = Merge-AgentConfig -Base $manifest -Override $localManifest
        $manifestSource = "$manifestSource + framework.local.yml"
    }

    $framework = Get-AgentConfigValue -Object $manifest -Path 'framework'
    if ($null -eq $framework -or -not ($framework -is [System.Collections.IDictionary])) {
        throw "治理框架清单缺少 framework 节：$manifestPath"
    }

    $source = Get-AgentConfigValue -Object $framework -Path 'source'
    $sourceType = [string](Get-AgentConfigValue -Object $source -Path 'type' -DefaultValue 'path')
    $sourcePath = [string](Get-AgentConfigValue -Object $source -Path 'path' -DefaultValue '.agents')
    $sourceRoot = Resolve-AgentPath -Path $sourcePath -BasePath $root
    $corePath = [string](Get-AgentConfigValue -Object $framework -Path 'core_path' -DefaultValue 'core')
    $skillsPath = [string](Get-AgentConfigValue -Object $framework -Path 'skills_path' -DefaultValue 'skills')
    $templatesPath = [string](Get-AgentConfigValue -Object $framework -Path 'templates_path' -DefaultValue 'templates')
    $lockRelativePath = [string](Get-AgentConfigValue -Object $framework -Path 'lock_path' -DefaultValue '.agents/framework.lock.yml')
    $lockPath = Resolve-AgentPath -Path $lockRelativePath -BasePath $root
    $coreDir = Resolve-AgentPath -Path $corePath -BasePath $sourceRoot
    $skillsDir = Resolve-AgentPath -Path $skillsPath -BasePath $sourceRoot
    $templatesDir = Resolve-AgentPath -Path $templatesPath -BasePath $sourceRoot
    $declaredVersion = [string](Get-AgentConfigValue -Object $framework -Path 'version' -DefaultValue '')
    $frameworkId = [string](Get-AgentConfigValue -Object $framework -Path 'id' -DefaultValue 'agent-governance')
    $actualVersionPath = Join-Path $coreDir 'VERSION'
    $actualVersion = if (Test-Path -LiteralPath $actualVersionPath -PathType Leaf) {
        (Get-Content -LiteralPath $actualVersionPath -Raw -Encoding UTF8).Trim()
    }
    else { '' }

    $lock = $null
    if (Test-Path -LiteralPath $lockPath -PathType Leaf) {
        $lock = Read-AgentYamlFile -Path $lockPath
    }

    return [pscustomobject]@{
        Id                 = $frameworkId
        DeclaredVersion    = $declaredVersion
        ActualVersion      = $actualVersion
        SourceType         = $sourceType
        SourcePath         = $sourcePath
        SourceRoot         = $sourceRoot
        CorePath           = $corePath
        CoreDir            = $coreDir
        SkillsPath         = $skillsPath
        SkillsDir          = $skillsDir
        TemplatesPath      = $templatesPath
        TemplatesDir       = $templatesDir
        ManifestPath       = $manifestPath
        LocalManifestPath  = $localManifestPath
        ManifestSource     = $manifestSource
        LockPath           = $lockPath
        Lock               = $lock
        Manifest           = $manifest
    }
}

<#
.SYNOPSIS
    把项目自定义覆盖文件转换为策略片段。

.DESCRIPTION
    覆盖文件默认直接写治理策略节点；为便于迁移，也兼容显式包裹在
    policy_overrides 或 policy 节点下的写法。
#>
function Get-AgentPolicyFragment {
    param([Parameter(Mandatory = $true)][string] $Path)

    $fragment = Read-AgentYamlFile -Path $Path
    if ($fragment -is [System.Collections.IDictionary]) {
        if ($fragment.Contains('policy_overrides')) {
            return $fragment['policy_overrides']
        }
        if ($fragment.Contains('policy')) {
            return $fragment['policy']
        }
    }
    return $fragment
}

<#
.SYNOPSIS
    拒绝无法作用于当前策略结构的覆盖根节点。
#>
function Assert-AgentPolicyFragment {
    param(
        $Fragment,
        $Defaults,
        [string] $Path
    )

    if ($null -eq $Fragment) { return }
    if (-not ($Fragment -is [System.Collections.IDictionary])) {
        throw "治理覆盖 $Path 必须是 map，不能整体替换策略根节点。"
    }
    foreach ($key in $Fragment.Keys) {
        if (-not $Defaults.Contains($key)) {
            throw "治理覆盖 $Path 包含未知策略根节点 $key；请先把通用规则加入框架 core。"
        }
    }
}

<#
.SYNOPSIS
    校验不可降低的核心安全策略。
#>
function Assert-AgentProtectedPolicy {
    param(
        [Parameter(Mandatory = $true)] $Defaults,
        [Parameter(Mandatory = $true)] $Policy
    )

    $protectedPaths = @(
        'governance.execution.database_write_approval',
        'governance.sql.preflight.forbidden_write_execution',
        'governance.sql.preflight.reject_charset_collation_mismatch'
    )
    foreach ($path in $protectedPaths) {
        if (-not (Test-AgentConfigPath -Object $Defaults -Path $path)) { continue }
        $expected = Get-AgentConfigValue -Object $Defaults -Path $path
        $actual = Get-AgentConfigValue -Object $Policy -Path $path
        $expectedJson = $expected | ConvertTo-Json -Depth 12 -Compress
        $actualJson = $actual | ConvertTo-Json -Depth 12 -Compress
        if ($expectedJson -ne $actualJson) {
            throw "治理覆盖不能修改核心安全策略 $path；期望 $expectedJson，实际 $actualJson。"
        }
    }
}

<#
.SYNOPSIS
    递归列出策略叶子节点，用于输出来源追踪。
#>
function Get-AgentLeafConfigPaths {
    param(
        $Object,
        [string] $Prefix = ''
    )

    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($Prefix)) {
            return @($Prefix)
        }
        $paths = New-Object System.Collections.Generic.List[string]
        foreach ($key in $Object.Keys) {
            $childPrefix = if ([string]::IsNullOrWhiteSpace($Prefix)) { [string]$key } else { "$Prefix.$key" }
            foreach ($path in @(Get-AgentLeafConfigPaths -Object $Object[$key] -Prefix $childPrefix)) {
                $paths.Add($path)
            }
        }
        return @($paths.ToArray())
    }

    if ($Object -is [array]) {
        return @($Prefix)
    }
    return @($Prefix)
}

<#
.SYNOPSIS
    输出最终策略每个叶子节点的来源。
#>
function Get-AgentPolicyTrace {
    param([Parameter(Mandatory = $true)] $Config)

    $result = New-Object System.Collections.Generic.List[object]
    foreach ($path in @(Get-AgentLeafConfigPaths -Object $Config.Policy)) {
        $origin = '未识别'
        $originPath = ''
        foreach ($layer in $Config.PolicyLayers) {
            if (Test-AgentConfigPath -Object $layer.Data -Path $path) {
                $origin = $layer.Name
                $originPath = $layer.Path
            }
        }
        $result.Add([pscustomobject]@{
            Path   = $path
            Source = $origin
            File   = $originPath
        })
    }
    return @($result.ToArray())
}

<#
.SYNOPSIS
    加载默认策略与项目配置，返回合并后的配置对象。
.PARAMETER RepoRoot
    仓库根目录；为空时自动推导，主要供测试显式指定。
#>
function Get-AgentConfig {
    param([string] $RepoRoot)

    $root = Get-AgentRepoRoot -RepoRoot $RepoRoot
    $framework = Get-AgentFrameworkInfo -RepoRoot $root
    $coreDir = $framework.CoreDir
    $defaultsPath = Join-Path $coreDir 'policy.defaults.yml'
    $projectPath = Join-Path $root '.agents/governance/project.yml'

    $defaults = Read-AgentYamlFile -Path $defaultsPath
    $projectBase = Read-AgentYamlFile -Path $projectPath
    $project = $projectBase
    $projectLocalPath = Join-Path $root '.agents/governance/project.local.yml'
    $projectSource = 'project.yml'
    $projectLocal = $null
    if (Test-Path -LiteralPath $projectLocalPath -PathType Leaf) {
        $projectLocal = Read-AgentYamlFile -Path $projectLocalPath
        $project = Merge-AgentConfig -Base $project -Override $projectLocal
        $projectSource = 'project.yml + project.local.yml'
    }

    $policy = $defaults
    $policyLayers = New-Object System.Collections.Generic.List[object]
    $policyLayers.Add([pscustomobject]@{
        Name = '框架默认策略'
        Path = $defaultsPath
        Data = $defaults
    })

    $projectOverrides = Get-AgentConfigValue -Object $projectBase -Path 'policy_overrides'
    if ($null -ne $projectOverrides) {
        Assert-AgentPolicyFragment -Fragment $projectOverrides -Defaults $defaults -Path $projectPath
        $policy = Merge-AgentConfig -Base $policy -Override $projectOverrides
        $policyLayers.Add([pscustomobject]@{
            Name = '项目 project.yml'
            Path = $projectPath
            Data = $projectOverrides
        })
    }

    $overrideDir = Join-Path $root '.agents/governance/overrides'
    $overrideFiles = @()
    if (Test-Path -LiteralPath $overrideDir -PathType Container) {
        $overrideFiles = @(Get-ChildItem -LiteralPath $overrideDir -File |
            Where-Object { $_.Extension -in @('.yml', '.yaml') } |
            Sort-Object Name)
        foreach ($file in $overrideFiles) {
            $fragment = Get-AgentPolicyFragment -Path $file.FullName
            Assert-AgentPolicyFragment -Fragment $fragment -Defaults $defaults -Path $file.FullName
            $policy = Merge-AgentConfig -Base $policy -Override $fragment
            $policyLayers.Add([pscustomobject]@{
                Name = "项目覆盖 $($file.Name)"
                Path = $file.FullName
                Data = $fragment
            })
        }
    }

    if ($null -ne $projectLocal) {
        $localOverrides = Get-AgentConfigValue -Object $projectLocal -Path 'policy_overrides'
        if ($null -ne $localOverrides) {
            Assert-AgentPolicyFragment -Fragment $localOverrides -Defaults $defaults -Path $projectLocalPath
            $policy = Merge-AgentConfig -Base $policy -Override $localOverrides
            $policyLayers.Add([pscustomobject]@{
                Name = '本机 project.local.yml'
                Path = $projectLocalPath
                Data = $localOverrides
            })
        }
    }

    Assert-AgentProtectedPolicy -Defaults $defaults -Policy $policy

    return [pscustomobject]@{
        RepoRoot          = $root
        CoreDir           = $coreDir
        Framework         = $framework
        DefaultsPath      = $defaultsPath
        ProjectPath       = $projectPath
        ProjectLocalPath  = $projectLocalPath
        ProjectSource     = $projectSource
        OverrideDir       = $overrideDir
        OverrideFiles     = @($overrideFiles.FullName)
        PolicyLayers      = @($policyLayers.ToArray())
        Project           = $project
        Defaults          = $defaults
        Policy            = $policy
    }
}

<#
.SYNOPSIS
    按级别输出治理状态行；交互终端下失败项展示为红色。
#>
function Write-AgentStatus {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Pass', 'Fail', 'Warn', 'Info')]
        [string] $Level,

        [Parameter(Mandatory = $true)]
        [string] $Message
    )

    if (-not [Console]::IsOutputRedirected) {
        switch ($Level) {
            'Pass' { Write-Host $Message -ForegroundColor Green; return }
            'Fail' { Write-Host $Message -ForegroundColor Red; return }
            'Warn' { Write-Host $Message -ForegroundColor Yellow; return }
            default { Write-Host $Message; return }
        }
    }
    Write-Output $Message
}

<#
.SYNOPSIS
    校验文档与 SQL 等生成产物的目录/文件名是否使用中文命名且不含英文单词。
#>
function Test-AgentChineseArtifactName {
    param(
        [Parameter(Mandatory = $true)]
        [string] $RelativePath,

        $FilesPolicy
    )

    $normalized = ($RelativePath -replace '\\', '/').Trim().TrimStart('./')
    $enabled = [bool](Get-AgentConfigValue -Object $FilesPolicy -Path 'require_chinese_artifact_names' -DefaultValue $true)
    if (-not $enabled) {
        return [pscustomobject]@{ Passed = $true; Reason = '' }
    }

    $prefixes = @(Get-AgentConfigValue -Object $FilesPolicy -Path 'chinese_name_prefixes' -DefaultValue @('docs/'))
    $matchedPrefix = $false
    foreach ($prefix in $prefixes) {
        $normPrefix = ([string]$prefix -replace '\\', '/').Trim()
        if (-not [string]::IsNullOrWhiteSpace($normPrefix) -and
            $normalized.StartsWith($normPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $matchedPrefix = $true
            break
        }
    }
    if (-not $matchedPrefix) {
        return [pscustomobject]@{ Passed = $true; Reason = '' }
    }

    $fileName = [System.IO.Path]::GetFileName($normalized)
    if ($fileName -eq '.gitkeep') {
        return [pscustomobject]@{ Passed = $true; Reason = '' }
    }

    $exemptPrefixes = @(Get-AgentConfigValue -Object $FilesPolicy -Path 'chinese_name_exempt_prefixes' -DefaultValue @())
    foreach ($exempt in $exemptPrefixes) {
        $normExempt = ([string]$exempt -replace '\\', '/').Trim().TrimStart('./')
        if (-not [string]::IsNullOrWhiteSpace($normExempt) -and
            $normalized.StartsWith($normExempt, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [pscustomobject]@{ Passed = $true; Reason = '' }
        }
    }

    $allowedTokens = @()
    foreach ($token in @(Get-AgentConfigValue -Object $FilesPolicy -Path 'allowed_ascii_tokens' -DefaultValue @('SQL', 'VO', 'QC', 'DTO', 'ID', 'HTML', 'JSON'))) {
        if (-not [string]::IsNullOrWhiteSpace([string]$token)) {
            $allowedTokens += [regex]::Escape([string]$token)
        }
    }

    $segments = @($normalized.Split('/') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $structuralDirs = @('docs', 'sql', 'changes', 'architecture')
    $toCheck = New-Object System.Collections.Generic.List[string]

    for ($i = 0; $i -lt $segments.Count; $i++) {
        $segment = $segments[$i]
        $isLast = ($i -eq ($segments.Count - 1))
        if (-not $isLast) {
            if ($structuralDirs -contains $segment.ToLowerInvariant()) { continue }
            if ($segment -match '^[Vv]\d+$') { continue }
            $toCheck.Add($segment)
        }
        else {
            $stem = $segment
            if ($stem -match '(?i)^(.+)\.workflow\.json$') {
                $stem = $Matches[1]
            }
            else {
                $stem = [System.IO.Path]::GetFileNameWithoutExtension($stem)
            }
            if (-not [string]::IsNullOrWhiteSpace($stem)) {
                $toCheck.Add($stem)
            }
        }
    }

    foreach ($item in $toCheck) {
        $stripped = $item -replace '^\d{8}[_-]?', ''
        if ($allowedTokens.Count -gt 0) {
            $tokenRegex = '(?<![A-Za-z])(?:' + ($allowedTokens -join '|') + ')(?![A-Za-z])'
            $stripped = [regex]::Replace($stripped, $tokenRegex, '')
        }
        # 允许常见版本标记如 V1/V2
        $stripped = [regex]::Replace($stripped, '(?<![A-Za-z])[Vv]\d+(?![A-Za-z])', '')

        if ($item -notmatch '[\u3400-\u4DBF\u4E00-\u9FFF]') {
            return [pscustomobject]@{
                Passed = $false
                Reason = "命名必须包含中文且不允许使用英文（违规片段：$item）：$normalized"
            }
        }
        if ($stripped -match '[A-Za-z]') {
            return [pscustomobject]@{
                Passed = $false
                Reason = "名称中不允许出现英文单词（违规片段：$item）：$normalized"
            }
        }
    }

    return [pscustomobject]@{ Passed = $true; Reason = '' }
}
