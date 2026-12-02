<#
.SYNOPSIS
    Agent 治理统一入口。

.DESCRIPTION
    doctor          自检核心文件、项目配置、hook、脚本编码与可迁移性；
    policy          输出合并后的生效策略（JSON）；
    init            首次创建 hook、提交模板和项目自定义目录，不覆盖已有文件；
    enable          幂等初始化并配置 Git hook 路径与提交模板；
    validate-files  供 .githooks/pre-commit 薄壳调用；
    validate-commit 供 .githooks/commit-msg 薄壳调用；
    get             按点路径读取项目配置，供技能与脚本使用；
    module          解析业务模块上下文，不扫描源码；
    sql-check       静态核对新 SQL 的字符集、排序规则和只读基线。
    framework       查看、导入或刷新治理框架声明与版本锁定。

    所有命令通过 policy-loader 读取框架 core、项目配置、覆盖文件和本机配置，
    禁止在脚本内写死项目事实。
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string] $Command = 'doctor',

    [string] $MessageFile,
    [string] $RepoRoot,
    [string] $Path,
    [string] $Module,
    [string] $SqlPath,
    [string] $Action = 'status',
    [string] $FrameworkPath,

    [switch] $Check,
    [switch] $List,
    [switch] $AsJson,
    [switch] $Historical,
    [switch] $Trace,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'policy-loader.ps1')
. (Join-Path $PSScriptRoot 'module-resolver.ps1')

$script:doctorFailures = 0

<#
.SYNOPSIS
    输出一条自检结果，失败时累加计数。
#>
function Test-DoctorCheck {
    param(
        [bool] $Passed,
        [string] $Name,
        [string] $Detail = ''
    )

    if ($Passed) {
        Write-AgentStatus -Level 'Pass' -Message "[通过] $Name"
        return
    }
    Write-AgentStatus -Level 'Fail' -Message "[失败] $Name：$Detail"
    $script:doctorFailures++
}

function Write-AgentFrameworkLock {
    param([Parameter(Mandatory = $true)] $Framework)

    $lockDirectory = Split-Path -Parent $Framework.LockPath
    if (-not (Test-Path -LiteralPath $lockDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $lockDirectory -Force | Out-Null
    }
    $content = @(
        '# 治理框架版本锁定文件；不记录本机绝对路径。'
        'schema: 1'
        'framework:'
        "  id: `"$($Framework.Id)`""
        "  version: `"$($Framework.DeclaredVersion)`""
        "  core_version: `"$($Framework.ActualVersion)`""
    ) -join [Environment]::NewLine
    [System.IO.File]::WriteAllText($Framework.LockPath, $content, (New-Object System.Text.UTF8Encoding($false)))
}

<#
.SYNOPSIS
    仅在目标不存在时从框架模板创建项目接线文件。
#>
function Initialize-AgentArtifact {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [string] $TargetRelativePath,
        [Parameter(Mandatory = $true)] [string] $TemplateRelativePath
    )

    $targetPath = Join-Path $Config.RepoRoot $TargetRelativePath
    if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
        return [pscustomobject]@{
            Target = $TargetRelativePath
            Template = $TemplateRelativePath
            Status = 'existing'
        }
    }

    $templatePath = Join-Path $Config.Framework.TemplatesDir $TemplateRelativePath
    if (-not (Test-Path -LiteralPath $templatePath -PathType Leaf)) {
        return [pscustomobject]@{
            Target = $TargetRelativePath
            Template = $TemplateRelativePath
            Status = 'missing-template'
            TemplatePath = $templatePath
        }
    }

    $targetDirectory = Split-Path -Parent $targetPath
    if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
    }
    [System.IO.File]::Copy($templatePath, $targetPath, $false)
    return [pscustomobject]@{
        Target = $TargetRelativePath
        Template = $TemplateRelativePath
        Status = 'created'
    }
}

<#
.SYNOPSIS
    首次初始化项目接线目录和 Git 相关文件。

.DESCRIPTION
    初始化只补齐缺失项。目标文件已经存在时，无论内容是否被项目修改，都不会覆盖、
    修复或重新生成；模板缺失只影响缺失目标文件，不影响已有文件的使用。
#>
function Initialize-AgentProjectArtifacts {
    param([Parameter(Mandatory = $true)] $Config)

    foreach ($directory in @(
        (Join-Path $Config.RepoRoot '.agents/governance/overrides'),
        (Join-Path $Config.RepoRoot '.agents/custom/skills'),
        (Join-Path $Config.RepoRoot '.agents/custom/checks')
    )) {
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
        }
    }

    $artifacts = @(
        [pscustomobject]@{ Target = '.githooks/pre-commit'; Template = 'githooks/pre-commit' },
        [pscustomobject]@{ Target = '.githooks/commit-msg'; Template = 'githooks/commit-msg' },
        [pscustomobject]@{ Target = '.gitmessage-cn'; Template = 'gitmessage-cn' }
    )
    $results = New-Object System.Collections.Generic.List[object]
    foreach ($artifact in $artifacts) {
        $result = Initialize-AgentArtifact -Config $Config `
            -TargetRelativePath $artifact.Target `
            -TemplateRelativePath $artifact.Template
        $results.Add($result)
    }

    return [pscustomobject]@{
        Results = @($results.ToArray())
        Failed = @($results | Where-Object { $_.Status -eq 'missing-template' }).Count -gt 0
    }
}

<#
.SYNOPSIS
    输出一次初始化的文件处理结果。
#>
function Write-AgentInitializationSummary {
    param([Parameter(Mandatory = $true)] $Initialization)

    foreach ($result in @($Initialization.Results)) {
        switch ($result.Status) {
            'created' {
                Write-Output "首次初始化已创建：$($result.Target)"
            }
            'existing' {
                Write-Output "已存在并保留：$($result.Target)"
            }
            'missing-template' {
                Write-Output "初始化失败：缺少框架模板 $($result.TemplatePath)，无法创建 $($result.Target)。"
            }
        }
    }
}

<#
.SYNOPSIS
    比较项目接线文件与框架模板是否完全一致。
#>
function Compare-AgentFiles {
    param(
        [Parameter(Mandatory = $true)][string] $LeftPath,
        [Parameter(Mandatory = $true)][string] $RightPath
    )

    if (-not (Test-Path -LiteralPath $LeftPath -PathType Leaf) -or
        -not (Test-Path -LiteralPath $RightPath -PathType Leaf)) {
        return $false
    }
    $leftText = [System.IO.File]::ReadAllText($LeftPath, [System.Text.Encoding]::UTF8)
    $rightText = [System.IO.File]::ReadAllText($RightPath, [System.Text.Encoding]::UTF8)
    $normalizedLeft = $leftText.Replace("`r`n", "`n").Replace("`r", "`n")
    $normalizedRight = $rightText.Replace("`r`n", "`n").Replace("`r", "`n")
    return $normalizedLeft -eq $normalizedRight
}

<#
.SYNOPSIS
    输出 hook、提交模板的初始化状态，不自动修复项目文件。
#>
function Invoke-AgentArtifactDoctor {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)][bool] $GitConfigurationPresent
    )

    $artifacts = @(
        [pscustomobject]@{ Target = '.githooks/pre-commit'; Template = 'githooks/pre-commit' },
        [pscustomobject]@{ Target = '.githooks/commit-msg'; Template = 'githooks/commit-msg' },
        [pscustomobject]@{ Target = '.gitmessage-cn'; Template = 'gitmessage-cn' }
    )
    $existingCount = 0
    foreach ($artifact in $artifacts) {
        $targetPath = Join-Path $Config.RepoRoot $artifact.Target
        $templatePath = Join-Path $Config.Framework.TemplatesDir $artifact.Template
        $exists = Test-Path -LiteralPath $targetPath -PathType Leaf
        if (-not $exists) {
            if ($GitConfigurationPresent) {
                Test-DoctorCheck -Passed $false `
                    -Name "初始化文件 $($artifact.Target)" `
                    -Detail 'Git 已启用但文件缺失，请执行 entry.ps1 init 或 enable。'
            }
            else {
                Write-Output "[提示] 初始化文件 $($artifact.Target) 尚未创建；首次使用请执行 entry.ps1 init 或 enable。"
            }
            continue
        }

        $existingCount++
        if (-not (Test-Path -LiteralPath $templatePath -PathType Leaf)) {
            Write-Output "[提示] 初始化文件 $($artifact.Target) 已存在；框架未提供模板，跳过内容比较。"
            continue
        }
        if (Compare-AgentFiles -LeftPath $targetPath -RightPath $templatePath) {
            Test-DoctorCheck -Passed $true -Name "初始化文件 $($artifact.Target)" -Detail '已创建且与框架模板一致。'
        }
        else {
            Write-Output "[提示] 初始化文件 $($artifact.Target) 已自定义，保留现状，不自动覆盖。"
        }
    }

    $state = if ($existingCount -eq 0) { 'missing' } elseif ($existingCount -eq $artifacts.Count) { 'initialized' } else { 'partial' }
    Write-Output "初始化文件状态：$state"
}

function Invoke-AgentFramework {
    param(
        [string] $RepoRoot,
        [string] $Action,
        [string] $FrameworkPath,
        [switch] $Force
    )

    $root = Get-AgentRepoRoot -RepoRoot $RepoRoot
    $normalizedAction = if ([string]::IsNullOrWhiteSpace($Action)) { 'status' } else { $Action.ToLowerInvariant() }
    switch ($normalizedAction) {
        'status' {
            $config = Get-AgentConfig -RepoRoot $root
            $framework = $config.Framework
            Write-Output "framework.id: $($framework.Id)"
            Write-Output "framework.declared_version: $($framework.DeclaredVersion)"
            Write-Output "framework.actual_version: $($framework.ActualVersion)"
            Write-Output "framework.source_type: $($framework.SourceType)"
            Write-Output "framework.source_path: $($framework.SourcePath)"
            Write-Output "framework.source_root: $($framework.SourceRoot)"
            Write-Output "framework.core_dir: $($framework.CoreDir)"
            Write-Output "framework.skills_dir: $($framework.SkillsDir)"
            Write-Output "framework.templates_dir: $($framework.TemplatesDir)"
            Write-Output "framework.manifest: $($framework.ManifestSource)"
            Write-Output "framework.lock: $($framework.LockPath)"
            exit 0
        }
        'import' {
            if ([string]::IsNullOrWhiteSpace($FrameworkPath)) {
                Write-Output '治理框架导入失败：缺少 -FrameworkPath。'
                exit 1
            }
            $sourceInputPath = if ([System.IO.Path]::IsPathRooted($FrameworkPath)) {
                $FrameworkPath
            }
            else {
                Join-Path $root $FrameworkPath
            }
            $sourceRoot = (Resolve-Path -LiteralPath $sourceInputPath -ErrorAction Stop).Path
            $sourceCore = Join-Path $sourceRoot 'core'
            $sourceVersionPath = Join-Path $sourceCore 'VERSION'
            if (-not (Test-Path -LiteralPath (Join-Path $sourceCore 'governance/agent.ps1')) -or
                -not (Test-Path -LiteralPath (Join-Path $sourceCore 'policy.defaults.yml')) -or
                -not (Test-Path -LiteralPath $sourceVersionPath)) {
                Write-Output "治理框架导入失败：$sourceRoot 不是有效框架目录，应包含 core/VERSION、core/policy.defaults.yml 和 core/governance/agent.ps1。"
                exit 1
            }
            $manifestPath = Join-Path $root '.agents/framework.yml'
            if ((Test-Path -LiteralPath $manifestPath -PathType Leaf) -and -not $Force) {
                Write-Output "治理框架导入失败：已存在 $manifestPath；如需替换请追加 -Force。"
                exit 1
            }
            $sourceManifestPath = Join-Path $sourceRoot 'framework.yml'
            $sourceId = 'agent-governance'
            if (Test-Path -LiteralPath $sourceManifestPath -PathType Leaf) {
                $sourceManifest = Read-AgentYamlFile -Path $sourceManifestPath
                $sourceId = [string](Get-AgentConfigValue -Object $sourceManifest -Path 'framework.id' -DefaultValue $sourceId)
            }
            $version = (Get-Content -LiteralPath $sourceVersionPath -Raw -Encoding UTF8).Trim()
            $pathIsRooted = [System.IO.Path]::IsPathRooted($FrameworkPath)
            $storedPath = if ($pathIsRooted) { '$env:AGENT_GOVERNANCE_HOME' } else { $FrameworkPath.Replace('\', '/') }
            $manifestContent = @(
                '# 治理框架声明。相对路径以仓库根目录为基准；绝对路径建议只写入 framework.local.yml。'
                'schema: 1'
                'framework:'
                "  id: `"$sourceId`""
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
                $localManifestPath = Join-Path $root '.agents/framework.local.yml'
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
            $framework = Get-AgentFrameworkInfo -RepoRoot $root
            Write-AgentFrameworkLock -Framework $framework
            Write-Output "已导入治理框架：$sourceRoot"
            Write-Output "版本：$version"
            Write-Output '导入只写入框架声明和锁定文件，不复制核心代码，也不执行数据库操作。'
            exit 0
        }
        'sync' {
            $config = Get-AgentConfig -RepoRoot $root
            $framework = $config.Framework
            if (-not (Test-Path -LiteralPath $framework.SourceRoot -PathType Container)) {
                Write-Output "治理框架同步失败：源目录不存在：$($framework.SourceRoot)"
                exit 1
            }
            if ([string]::IsNullOrWhiteSpace($framework.DeclaredVersion) -or
                $framework.DeclaredVersion -ne $framework.ActualVersion) {
                Write-Output "治理框架同步失败：声明版本 $($framework.DeclaredVersion) 与核心版本 $($framework.ActualVersion) 不一致。"
                exit 1
            }
            Write-AgentFrameworkLock -Framework $framework
            Write-Output "治理框架锁定文件已刷新：$($framework.LockPath)"
            Write-Output 'sync 只刷新版本锁定，不复制或修改框架源目录。'
            exit 0
        }
        default {
            Write-Output "未知框架动作：$Action。可用动作：status、import、sync。"
            exit 2
        }
    }
}

<#
.SYNOPSIS
    执行启用流程：幂等初始化接线文件并配置 hook 路径与提交模板。
#>
function Invoke-AgentEnable {
    param([string] $RepoRoot)

    $config = Get-AgentConfig -RepoRoot $RepoRoot
    $root = $config.RepoRoot
    $required = @(
        '.agents/governance/project.yml',
        '.agents/governance/entry.ps1',
        '.agents/framework.yml',
        '.agents/framework.lock.yml',
        '.agents/governance/overrides'
    )

    $missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
    foreach ($relative in @('policy.defaults.yml', 'governance/agent.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $config.CoreDir $relative))) {
            $missing += "framework core/$relative"
        }
    }
    if ($missing.Count -gt 0) {
        Write-Output '治理启用失败：缺少必需文件，请先补齐后再执行。'
        foreach ($relative in $missing) {
            Write-Output "  - $relative"
        }
        exit 1
    }

    $initialization = Initialize-AgentProjectArtifacts -Config $config
    Write-AgentInitializationSummary -Initialization $initialization
    if ($initialization.Failed) {
        Write-Output '治理启用失败：框架模板不完整，未修改 Git 配置。'
        exit 1
    }

    git -C $root config core.hooksPath .githooks
    git -C $root config commit.template .gitmessage-cn
    Write-Output "已启用 Agent 治理：$root"
    Write-Output '已配置 core.hooksPath=.githooks 和 commit.template=.gitmessage-cn。'
    Write-Output '提交时依次执行 pre-commit（文件范围）与 commit-msg（提交信息）校验。'
    exit 0
}

<#
.SYNOPSIS
    执行一次项目接线初始化，不修改 Git 配置。
#>
function Invoke-AgentInit {
    param([string] $RepoRoot)

    $config = Get-AgentConfig -RepoRoot $RepoRoot
    $initialization = Initialize-AgentProjectArtifacts -Config $config
    Write-AgentInitializationSummary -Initialization $initialization
    if ($initialization.Failed) {
        Write-Output '治理初始化失败：请补齐框架 templates/ 下的缺失模板后重试。'
        exit 1
    }
    Write-Output '治理初始化完成：已有文件未覆盖，项目自定义目录已准备。'
    exit 0
}

<#
.SYNOPSIS
    执行治理自检。
#>
function Invoke-AgentDoctor {
    param([string] $RepoRoot)

    $config = $null
    try {
        $config = Get-AgentConfig -RepoRoot $RepoRoot
    }
    catch {
        Write-AgentStatus -Level 'Fail' -Message "[失败] 配置解析：$($_.Exception.Message)"
        exit 1
    }

    $root = $config.RepoRoot
    $coreDir = $config.CoreDir
    $framework = $config.Framework

    Test-DoctorCheck -Passed (Test-Path -LiteralPath $framework.ManifestPath -PathType Leaf) `
        -Name '治理框架清单' -Detail "文件不存在：$($framework.ManifestPath)。"
    Test-DoctorCheck -Passed (Test-Path -LiteralPath $framework.SourceRoot -PathType Container) `
        -Name '治理框架源目录' -Detail "目录不存在：$($framework.SourceRoot)。"
    Test-DoctorCheck -Passed (-not [string]::IsNullOrWhiteSpace($framework.DeclaredVersion)) `
        -Name '治理框架声明版本' -Detail 'framework.version 不能为空。'
    Test-DoctorCheck -Passed ($framework.DeclaredVersion -eq $framework.ActualVersion) `
        -Name '治理框架版本' -Detail "清单声明 $($framework.DeclaredVersion)，核心 VERSION 为 $($framework.ActualVersion)。"
    Test-DoctorCheck -Passed ($null -ne $framework.Lock) `
        -Name '治理框架锁定文件' -Detail "文件不存在或无法解析：$($framework.LockPath)。"
    if ($null -ne $framework.Lock) {
        $lockId = [string](Get-AgentConfigValue -Object $framework.Lock -Path 'framework.id')
        $lockVersion = [string](Get-AgentConfigValue -Object $framework.Lock -Path 'framework.version')
        $lockCoreVersion = [string](Get-AgentConfigValue -Object $framework.Lock -Path 'framework.core_version')
        Test-DoctorCheck -Passed ($lockId -eq $framework.Id) `
            -Name '治理框架锁定标识' -Detail "锁定文件声明 $lockId，当前为 $($framework.Id)。"
        Test-DoctorCheck -Passed ($lockVersion -eq $framework.DeclaredVersion -and $lockCoreVersion -eq $framework.ActualVersion) `
            -Name '治理框架锁定版本' -Detail "锁定文件版本 $lockVersion/$lockCoreVersion，与当前版本不一致。"
    }
    $overrideDirExists = Test-Path -LiteralPath $config.OverrideDir -PathType Container
    Test-DoctorCheck -Passed $overrideDirExists -Name '项目覆盖目录' -Detail "目录不存在：$($config.OverrideDir)。"

    $requiredCoreFiles = @(
        'VERSION',
        'policy.defaults.yml',
        'governance/agent.ps1',
        'governance/policy-loader.ps1',
        'governance/validate-staged-files.ps1',
        'governance/validate-commit-message.ps1',
        'governance/module-resolver.ps1',
        'governance/module-context.ps1',
        'governance/sql-lint.ps1'
    )
    foreach ($relative in $requiredCoreFiles) {
        Test-DoctorCheck -Passed (Test-Path -LiteralPath (Join-Path $coreDir $relative)) `
            -Name "核心文件 $relative" -Detail '文件缺失，请重新同步治理核心。'
    }

    Test-DoctorCheck -Passed (Test-Path -LiteralPath (Join-Path $root '.agents/governance/entry.ps1')) `
        -Name '项目治理入口' -Detail '文件缺失：.agents/governance/entry.ps1。'

    $schema = Get-AgentConfigValue -Object $config.Project -Path 'schema'
    Test-DoctorCheck -Passed ($schema -eq 1) -Name '配置 schema' -Detail "期望 1，实际为 $schema。"

    $declaredVersion = [string](Get-AgentConfigValue -Object $config.Project -Path 'core.version' -DefaultValue $framework.DeclaredVersion)
    $actualVersion = if (Test-Path -LiteralPath (Join-Path $coreDir 'VERSION')) {
        (Get-Content -LiteralPath (Join-Path $coreDir 'VERSION') -Raw).Trim()
    } else { '' }
    Test-DoctorCheck -Passed ($declaredVersion -eq $actualVersion) `
        -Name '核心版本' -Detail "project.yml 声明 $declaredVersion，core/VERSION 为 $actualVersion。"

    $projectKey = [string](Get-AgentConfigValue -Object $config.Project -Path 'project.key')
    Test-DoctorCheck -Passed (-not [string]::IsNullOrWhiteSpace($projectKey)) `
        -Name '项目标识' -Detail 'project.key 不能为空。'

    $requiredPaths = @(Get-AgentConfigValue -Object $config.Project -Path 'project.required_paths' -DefaultValue @())
    if ($requiredPaths.Count -eq 0) {
        # 兼容旧配置：未声明 required_paths 时退回后端专用字段。
        $requiredPaths = @(
            @{ name = '后端模块'; path = (Get-AgentConfigValue -Object $config.Project -Path 'project.backend_module') },
            @{ name = '后端源码'; path = (Get-AgentConfigValue -Object $config.Project -Path 'project.backend_source') },
            @{ name = '后端配置'; path = (Get-AgentConfigValue -Object $config.Project -Path 'project.backend_resources') },
            @{ name = '文档根目录'; path = (Get-AgentConfigValue -Object $config.Project -Path 'paths.docs_root') }
        )
    }
    foreach ($entry in $requiredPaths) {
        $name = [string](Get-AgentConfigValue -Object $entry -Path 'name')
        $relative = [string](Get-AgentConfigValue -Object $entry -Path 'path')
        $exists = (-not [string]::IsNullOrWhiteSpace($relative)) -and
            (Test-Path -LiteralPath (Join-Path $root $relative))
        Test-DoctorCheck -Passed $exists -Name $name -Detail "路径不存在：$relative。"
    }

    $types = @(Get-AgentConfigValue -Object $config.Policy -Path 'governance.commit.types' -DefaultValue @())
    Test-DoctorCheck -Passed ($types.Count -gt 0) -Name '提交类型' -Detail 'governance.commit.types 为空。'

    $framework = Get-AgentConfigValue -Object $config.Project -Path 'framework'
    $frameworkProfile = [string](Get-AgentConfigValue -Object $framework -Path 'profile')
    $isGenericProfile = $frameworkProfile.Trim().ToLowerInvariant() -eq 'generic'

    $modules = @(Get-AgentModuleDefinitions -Config $config)
    if ($modules.Count -eq 0 -and $isGenericProfile) {
        Write-Output '[提示] 业务模块索引：project.modules 暂为空；新增首个业务模块时请在 .agents/governance/project.yml 登记。'
    }
    else {
        Test-DoctorCheck -Passed ($modules.Count -gt 0) -Name '业务模块索引' `
            -Detail 'project.modules 为空；无法稳定解析模块、文档和历史兼容策略。'
    }
    $requireDocsTracked = [bool](Get-AgentConfigValue -Object $config.Policy -Path 'governance.workspace.require_docs_tracked' -DefaultValue $true)
    $hasGitRepo = Test-Path -LiteralPath (Join-Path $root '.git')
    foreach ($module in $modules) {
        $docPath = Get-AgentModuleAbsolutePath -Config $config -RelativePath $module.Doc
        $sqlPath = Get-AgentModuleAbsolutePath -Config $config -RelativePath $module.SqlDir
        $docRequired = $module.Status -notin @('planned', 'bootstrap')
        if ($docRequired) {
            $docExists = Test-Path -LiteralPath $docPath
            Test-DoctorCheck -Passed $docExists `
                -Name "模块文档 $($module.Key)" -Detail "文档不存在：$($module.Doc)。"
            if ($docExists -and $requireDocsTracked -and $hasGitRepo -and -not [string]::IsNullOrWhiteSpace($module.Doc)) {
                $prevErrAction = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                & git -C $root check-ignore -q -- $module.Doc 2>$null
                $isIgnored = ($LASTEXITCODE -eq 0)
                $ErrorActionPreference = $prevErrAction
                Test-DoctorCheck -Passed (-not $isIgnored) `
                    -Name "模块文档跟踪 $($module.Key)" -Detail "$($module.Doc) 被 .gitignore 忽略，将导致对端无法拉取业务文档。"
            }
        }
        Test-DoctorCheck -Passed (Test-Path -LiteralPath $sqlPath) `
            -Name "模块 SQL 目录 $($module.Key)" -Detail "目录不存在：$($module.SqlDir)。"
    }

    $frameworkPolicyEnabled = [bool](Get-AgentConfigValue -Object $config.Policy -Path 'governance.framework.contract_required_before_code_change' -DefaultValue $false)
    if ($frameworkPolicyEnabled) {
        Test-DoctorCheck -Passed (-not [string]::IsNullOrWhiteSpace($frameworkProfile)) `
            -Name '框架契约 profile' -Detail 'project.framework.profile 未配置。'
        if ($isGenericProfile) {
            Write-Output '[提示] 框架契约：当前为 generic 模式，已跳过 base_service / crud_controller / audit_helper 强校验。'
        }
        else {
            foreach ($frameworkKey in @('base_service', 'crud_controller', 'audit_helper')) {
                $frameworkValue = [string](Get-AgentConfigValue -Object $framework -Path $frameworkKey)
                Test-DoctorCheck -Passed (-not [string]::IsNullOrWhiteSpace($frameworkValue)) `
                    -Name "框架契约 $frameworkKey" -Detail "project.framework.$frameworkKey 未配置。"
            }
        }
    }

    $allowedPrefixes = @(Get-AgentConfigValue -Object $config.Policy -Path 'governance.files.artifact_allowed_prefixes' -DefaultValue @())
    $allowedPaths = @(Get-AgentConfigValue -Object $config.Policy -Path 'governance.files.artifact_allowed_paths' -DefaultValue @())
    Test-DoctorCheck -Passed (($allowedPrefixes.Count + $allowedPaths.Count) -gt 0) `
        -Name '文件范围白名单' -Detail 'artifact_allowed_prefixes 与 artifact_allowed_paths 不能同时为空。'

    $hooksPath = (& git -C $root config --local --get core.hooksPath 2>$null | Out-String).Trim()
    $commitTemplate = (& git -C $root config --local --get commit.template 2>$null | Out-String).Trim()
    $gitConfigurationPresent = (-not [string]::IsNullOrWhiteSpace($hooksPath)) -or
        (-not [string]::IsNullOrWhiteSpace($commitTemplate))
    if (-not $gitConfigurationPresent) {
        Write-Output '[提示] Git hook 尚未启用；初始化文件只在首次 init/enable 时创建。'
    }
    else {
        Test-DoctorCheck -Passed ($hooksPath -eq '.githooks') `
            -Name 'hook 路径' -Detail "当前为 '$hooksPath'，请执行 .agents/governance/entry.ps1 enable。"
        Test-DoctorCheck -Passed ($commitTemplate -eq '.gitmessage-cn') `
            -Name '提交模板' -Detail "当前为 '$commitTemplate'，请执行 .agents/governance/entry.ps1 enable。"
    }
    Invoke-AgentArtifactDoctor -Config $config -GitConfigurationPresent $gitConfigurationPresent
    if ((Test-Path -LiteralPath (Join-Path $root 'node_modules')) -and (Test-Path -LiteralPath (Join-Path $root '.git'))) {
        & git -C $root check-ignore -q node_modules 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Output '[提示] Git 忽略规则：node_modules 尚未被 .gitignore 忽略，建议添加 node_modules/、.agents/governance/project.local.yml、.agents/framework.local.yml。'
        }
    }

    # 跨仓 peer 检查：当 peer.required 或 governance.workspace.require_peer_accessible 为 true 时作为硬性失败项（红色）。
    $peer = Get-AgentConfigValue -Object $config.Project -Path 'peer'
    $requirePeerAccessible = [bool](Get-AgentConfigValue -Object $config.Policy -Path 'governance.workspace.require_peer_accessible' -DefaultValue $false)
    if ($null -ne $peer -and [bool](Get-AgentConfigValue -Object $peer -Path 'enabled' -DefaultValue $false)) {
        $peerRole = [string](Get-AgentConfigValue -Object $peer -Path 'role')
        $peerRepo = [string](Get-AgentConfigValue -Object $peer -Path 'repo')
        $peerPath = if ([string]::IsNullOrWhiteSpace($peerRepo)) { '' } elseif ([System.IO.Path]::IsPathRooted($peerRepo)) { $peerRepo } else { Join-Path $root $peerRepo }
        $peerExists = (-not [string]::IsNullOrWhiteSpace($peerPath)) -and (Test-Path -LiteralPath $peerPath)
        $peerRequired = ([bool](Get-AgentConfigValue -Object $peer -Path 'required' -DefaultValue $false)) -or $requirePeerAccessible
        $peerIssues = New-Object System.Collections.Generic.List[string]
        $peerAccessible = $false

        if ([string]::IsNullOrWhiteSpace($peerRepo)) {
            $peerIssues.Add('peer.repo 未配置')
        }
        elseif (-not $peerExists) {
            $peerIssues.Add("未找到对端仓库：$peerRepo")
        }
        else {
            try {
                Get-ChildItem -LiteralPath $peerPath -Force -ErrorAction Stop | Select-Object -First 1 | Out-Null
                $peerAccessible = $true
            }
            catch {
                $peerIssues.Add("对端目录无权访问（请确认前后端已置于同一工作区）：$peerRepo")
            }
        }

        $peerBranch = [string](Get-AgentConfigValue -Object $peer -Path 'branch')
        $peerCurrent = ''
        if ($peerExists -and $peerAccessible) {
            $prevErrAction = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $gitBranchOut = (& git -C $peerPath rev-parse --abbrev-ref HEAD 2>&1 | Out-String).Trim()
            $gitBranchCode = $LASTEXITCODE
            $ErrorActionPreference = $prevErrAction
            if ($gitBranchCode -ne 0) {
                $peerIssues.Add("对端仓库不可访问（请确认前后端已置于同一工作区）：$gitBranchOut")
            }
            else {
                $peerCurrent = $gitBranchOut
                if (-not [string]::IsNullOrWhiteSpace($peerBranch) -and $peerCurrent -ne $peerBranch) {
                    $peerIssues.Add("对端分支不匹配：期望 $peerBranch，实际 $peerCurrent")
                }
            }
        }

        $contract = Get-AgentConfigValue -Object $peer -Path 'contract'
        if ($peerExists -and $peerAccessible -and $null -ne $contract -and $contract -is [System.Collections.IDictionary]) {
            foreach ($key in $contract.Keys) {
                $relative = [string]$contract[$key]
                if ([string]::IsNullOrWhiteSpace($relative)) { continue }
                $absolute = if ([System.IO.Path]::IsPathRooted($relative)) { $relative } else { Join-Path $peerPath $relative }
                if (-not (Test-Path -LiteralPath $absolute)) {
                    $peerIssues.Add("契约文件不存在：$relative")
                }
            }
        }

        if ($peerIssues.Count -eq 0) {
            Test-DoctorCheck -Passed $true -Name "同工作区 / 跨仓 peer（$peerRole）" -Detail "$peerRepo"
        }
        elseif ($peerRequired) {
            Test-DoctorCheck -Passed $false -Name "同工作区 / 跨仓 peer（$peerRole）" -Detail ($peerIssues -join '；')
        }
        else {
            Write-AgentStatus -Level 'Warn' -Message '[警告] 跨仓 peer 地址需要更新：'
            foreach ($issue in $peerIssues) {
                Write-AgentStatus -Level 'Warn' -Message "  - $issue"
            }
            Write-AgentStatus -Level 'Warn' -Message '  请更新 .agents/governance/project.local.yml（推荐，不提交）或 .agents/governance/project.yml 的 peer 配置。'
        }
    }
    elseif ($requirePeerAccessible) {
        Test-DoctorCheck -Passed $false -Name '同工作区 / 跨仓 peer' -Detail '已启用 require_peer_accessible 但 peer 未启用或未配置。'
    }

    $ps1Files = @(Get-ChildItem -LiteralPath (Join-Path $coreDir 'governance') -Filter '*.ps1' -File -ErrorAction SilentlyContinue)
    foreach ($file in $ps1Files) {
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        $hasBom = ($bytes.Length -ge 3) -and ($bytes[0] -eq 0xEF) -and ($bytes[1] -eq 0xBB) -and ($bytes[2] -eq 0xBF)
        Test-DoctorCheck -Passed $hasBom -Name "脚本编码 $($file.Name)" `
            -Detail '缺少 UTF-8 BOM，Windows PowerShell 5.1 可能读坏中文。'
    }

    # 核心文件不得出现项目事实，否则无法迁移到其他仓库。
    # 项目应在 project.portability_tokens 中显式列出这些事实，后端/前端各自维护。
    $portableTokens = @(Get-AgentConfigValue -Object $config.Project -Path 'project.portability_tokens' -DefaultValue @())
    if ($portableTokens.Count -eq 0) {
        $portableTokens = @(
            (Get-AgentConfigValue -Object $config.Project -Path 'project.key'),
            (Get-AgentConfigValue -Object $config.Project -Path 'project.backend_module'),
            (Get-AgentConfigValue -Object $config.Project -Path 'project.backend_source'),
            (Get-AgentConfigValue -Object $config.Project -Path 'project.frontend_repo'),
            (Get-AgentConfigValue -Object $config.Project -Path 'platform.entity_base_package')
        )
    }
    $portableTokens = @($portableTokens |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_.Length -ge 4 } |
        Select-Object -Unique)

    $coreFiles = @(Get-ChildItem -LiteralPath $coreDir -Recurse -File -Include '*.ps1', '*.yml', '*.md' -ErrorAction SilentlyContinue)
    foreach ($token in $portableTokens) {
        $hits = @(Select-String -Path $coreFiles.FullName -SimpleMatch -Pattern $token -ErrorAction SilentlyContinue)
        Test-DoctorCheck -Passed ($hits.Count -eq 0) -Name "核心可迁移性（$token）" `
            -Detail "核心目录出现项目事实，首个位置：$($hits[0].Path):$($hits[0].LineNumber)。"
    }

    if ($script:doctorFailures -gt 0) {
        Write-AgentStatus -Level 'Fail' -Message "自检完成：$($script:doctorFailures) 项失败。"
        exit 1
    }
    Write-AgentStatus -Level 'Pass' -Message '自检完成：全部通过。'
    exit 0
}

switch ($Command.ToLowerInvariant()) {
    'init' {
        Invoke-AgentInit -RepoRoot $RepoRoot
    }
    'enable' {
        Invoke-AgentEnable -RepoRoot $RepoRoot
    }
    'doctor' {
        Invoke-AgentDoctor -RepoRoot $RepoRoot
    }
    'policy' {
        $config = Get-AgentConfig -RepoRoot $RepoRoot
        if ($Trace) {
            Get-AgentPolicyTrace -Config $config | ConvertTo-Json -Depth 8
        }
        else {
            $config.Policy | ConvertTo-Json -Depth 12
        }
        exit 0
    }
    'framework' {
        Invoke-AgentFramework -RepoRoot $RepoRoot -Action $Action -FrameworkPath $FrameworkPath -Force:$Force
    }
    'get' {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            Write-Output '用法：agent.ps1 get -Path project.key'
            exit 2
        }
        $config = Get-AgentConfig -RepoRoot $RepoRoot
        $value = Get-AgentConfigValue -Object $config.Project -Path $Path
        if ($null -eq $value) {
            Write-Output "未找到配置项：$Path"
            exit 1
        }
        if (($value -is [System.Collections.IDictionary]) -or ($value -is [array])) {
            $value | ConvertTo-Json -Depth 8
        }
        else {
            Write-Output $value
        }
        exit 0
    }
    'validate-files' {
        if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
            & (Join-Path $PSScriptRoot 'validate-staged-files.ps1')
        }
        else {
            & (Join-Path $PSScriptRoot 'validate-staged-files.ps1') -RepoRoot $RepoRoot
        }
        exit $LASTEXITCODE
    }
    'validate-commit' {
        if ([string]::IsNullOrWhiteSpace($MessageFile)) {
            Write-Output '提交校验失败：缺少 -MessageFile。'
            exit 1
        }
        if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
            & (Join-Path $PSScriptRoot 'validate-commit-message.ps1') -MessageFile $MessageFile
        }
        else {
            & (Join-Path $PSScriptRoot 'validate-commit-message.ps1') -MessageFile $MessageFile -RepoRoot $RepoRoot
        }
        exit $LASTEXITCODE
    }
    'peer' {
        $config = Get-AgentConfig -RepoRoot $RepoRoot
        $peer = Get-AgentConfigValue -Object $config.Project -Path 'peer'
        if ($null -eq $peer -or -not [bool](Get-AgentConfigValue -Object $peer -Path 'enabled' -DefaultValue $false)) {
            Write-Output '未配置跨仓 peer（project.yml: peer）。'
            exit 0
        }

        $role = [string](Get-AgentConfigValue -Object $peer -Path 'role')
        $peerRepo = [string](Get-AgentConfigValue -Object $peer -Path 'repo')
        $peerPath = ''
        if (-not [string]::IsNullOrWhiteSpace($peerRepo)) {
            $peerPath = if ([System.IO.Path]::IsPathRooted($peerRepo)) { $peerRepo } else { Join-Path $config.RepoRoot $peerRepo }
        }
        $exists = (-not [string]::IsNullOrWhiteSpace($peerPath)) -and (Test-Path -LiteralPath $peerPath)
        $peerBranch = [string](Get-AgentConfigValue -Object $peer -Path 'branch')
        $currentBranch = ''
        if ($exists) {
            $currentBranch = (& git -C $peerPath rev-parse --abbrev-ref HEAD 2>$null | Out-String).Trim()
        }

        Write-Output "peer.source: $($config.ProjectSource)"
        Write-Output "peer.role: $role"
        Write-Output "peer.repo: $peerRepo"
        Write-Output "peer.exists: $exists"
        if (-not [string]::IsNullOrWhiteSpace($peerBranch)) {
            Write-Output "peer.branch: $peerBranch"
            Write-Output "peer.current_branch: $currentBranch"
            Write-Output "peer.branch_matches: $($currentBranch -eq $peerBranch)"
        }

        $issues = New-Object System.Collections.Generic.List[string]
        if ([string]::IsNullOrWhiteSpace($peerRepo)) {
            $issues.Add('peer.repo 未配置')
        }
        elseif (-not $exists) {
            $issues.Add("未找到对端仓库：$peerRepo")
        }
        if ($exists -and -not [string]::IsNullOrWhiteSpace($peerBranch) -and $currentBranch -ne $peerBranch) {
            $issues.Add("对端分支不匹配：期望 $peerBranch，实际 $currentBranch")
        }

        $contract = Get-AgentConfigValue -Object $peer -Path 'contract'
        if ($exists -and $null -ne $contract -and $contract -is [System.Collections.IDictionary]) {
            foreach ($key in $contract.Keys) {
                $relative = [string]$contract[$key]
                if ([string]::IsNullOrWhiteSpace($relative)) { continue }
                $absolute = if ([System.IO.Path]::IsPathRooted($relative)) { $relative } else { Join-Path $peerPath $relative }
                $contractExists = Test-Path -LiteralPath $absolute
                Write-Output "peer.contract.${key}: $relative (exists: $contractExists)"
                if (-not $contractExists) {
                    $issues.Add("契约文件不存在：$relative")
                }
            }
        }

        if ($issues.Count -gt 0) {
            Write-Output ''
            Write-Output '需要更新 peer 地址：'
            foreach ($issue in $issues) {
                Write-Output "  - $issue"
            }
            Write-Output '请修改 .agents/governance/project.local.yml（推荐，不提交）或 .agents/governance/project.yml 的 peer 配置。'
        }
        else {
            Write-Output ''
            Write-Output 'peer 地址正常。'
        }

        $required = [bool](Get-AgentConfigValue -Object $peer -Path 'required' -DefaultValue $false)
        if ($Check -and $required -and $issues.Count -gt 0) {
            Write-Output 'peer 校验失败：必需的对端仓库、分支或契约文件不可用。'
            exit 1
        }
        exit 0
    }
    'module' {
        & (Join-Path $PSScriptRoot 'module-context.ps1') `
            -Module $Module `
            -List:$List `
            -Check:$Check `
            -AsJson:$AsJson `
            -RepoRoot $RepoRoot
        exit $LASTEXITCODE
    }
    'sql-check' {
        if ([string]::IsNullOrWhiteSpace($SqlPath)) {
            Write-Output 'SQL 校验失败：缺少 -SqlPath。'
            exit 1
        }
        & (Join-Path $PSScriptRoot 'sql-lint.ps1') `
            -Path $SqlPath `
            -Module $Module `
            -Historical:$Historical `
            -RepoRoot $RepoRoot
        exit $LASTEXITCODE
    }
    default {
        Write-Output "未知命令：$Command。可用命令：init、doctor、policy、framework、enable、validate-files、validate-commit、get、peer、module、sql-check。"
        exit 2
    }
}
