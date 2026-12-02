# Agent 治理核心（可迁移）

本目录是与具体项目无关的治理实现。项目通过 `.agents/framework.yml` 声明框架来源，
可以使用仓库内嵌核心，也可以指向共享框架目录；项目只保留项目事实、模块索引和少量覆盖。

## 文件地图

| 文件 | 职责 |
|---|---|
| `VERSION` | 核心版本；与 `framework.yml` 和锁定文件对应 |
| `policy.defaults.yml` | 通用默认策略：注释、SQL/文档约定、提交、执行、文件后缀 |
| `governance/agent.ps1` | 唯一入口：`init` / `doctor` / `policy` / `framework` / `enable` / `validate-files` / `validate-commit` / `get` |
| `governance/policy-loader.ps1` | 唯一的 YAML 子集解析与深合并实现 |
| `governance/validate-staged-files.ps1` | 提交文件范围校验（pre-commit 使用） |
| `governance/validate-commit-message.ps1` | 提交信息校验（commit-msg 使用） |
| `governance/module-resolver.ps1` | 根据项目模块索引解析 key、别名、文档和历史策略 |
| `governance/module-context.ps1` | 输出模块上下文；未知或多义时只给候选，不扫描源码 |
| `governance/sql-lint.ps1` | 静态检查新 SQL 的字符集、排序规则和只读基线声明 |
| `templates/githooks/`、`templates/gitmessage-cn` | 首次初始化模板；只用于创建缺失文件，不属于核心必需文件 |

## 配置合并

```text
框架 policy.defaults.yml
  --深合并--> project.yml:policy_overrides
  --按文件名深合并--> .agents/governance/overrides/*.yml
  --深合并--> project.local.yml:policy_overrides
  = 生效策略
```

- map 递归合并；list 与标量由项目值整体替换。
- `.agents/governance/overrides/` 是项目自定义规则目录，文件按名称排序，建议使用 `10-`、`20-`、`90-` 前缀。
- 数据库写入审批、禁止写库执行和字符集/排序规则不匹配拦截属于核心安全策略，覆盖文件不能降低这些约束。
- 项目事实（路径、APP_ID、实体包名）只写在 `project.yml`，不进入本目录。
- 机器相关差异（如 `peer.repo` / `peer.branch`）写入 `.agents/governance/project.local.yml`；该文件不提交，深度覆盖 `project.yml`。
- `framework.local.yml` 只放本机框架路径覆盖；`framework.lock.yml` 只记录跨机器可复用的版本，不记录绝对路径。
- `doctor` 会检查框架源、版本锁定、覆盖目录和核心可迁移性。

## 常用命令

```powershell
# 自检：核心文件、配置、初始化状态、UTF-8 BOM、可迁移性
pwsh -NoProfile -File .agents/core/governance/agent.ps1 doctor

# 查看合并后的生效策略
pwsh -NoProfile -File .agents/core/governance/agent.ps1 policy

# 查看每条策略最终来自哪一层
pwsh -NoProfile -File .agents/core/governance/agent.ps1 policy -Trace

# 查看框架解析结果
pwsh -NoProfile -File .agents/core/governance/agent.ps1 framework -Action status

# 导入外部共享框架；只写声明和锁定文件，不复制核心代码
pwsh -NoProfile -File .agents/core/governance/agent.ps1 framework `
  -Action import -FrameworkPath ..\agent-governance-framework -Force

# 刷新版本锁定并检查源目录
pwsh -NoProfile -File .agents/core/governance/agent.ps1 framework -Action sync

# 首次创建缺失的 hook、提交模板和自定义目录；已有文件不覆盖
pwsh -NoProfile -File .agents/core/governance/agent.ps1 init

# 配置当前仓库 Git；内部会再次执行幂等初始化
pwsh -NoProfile -File .agents/core/governance/agent.ps1 enable

# 供技能读取项目配置
pwsh -NoProfile -File .agents/core/governance/agent.ps1 get -Path project.key

# 查看对端仓库、分支与契约文件（project.yml: peer，可选）
pwsh -NoProfile -File .agents/core/governance/agent.ps1 peer

# 列出已登记模块，或按别名解析模块上下文
pwsh -NoProfile -File .agents/core/governance/agent.ps1 module -List
pwsh -NoProfile -File .agents/core/governance/agent.ps1 module -Module 刷题 -Check

# 校验新 SQL（只读静态检查，不连接数据库、不执行 SQL）
pwsh -NoProfile -File .agents/core/governance/agent.ps1 sql-check `
  -Module 刷题 -SqlPath docs/刷题业务模块/sql/<change_id>/V1
```

## 迁移到共享框架

1. 共享框架仓库固定提供 `framework.yml`、`core/`、`templates/` 和通用 `skills/`；
2. 项目提交 `.agents/framework.yml` 和 `.agents/framework.lock.yml`，通过 `source.path` 或环境变量指向框架；
3. 个人机器的绝对路径写入被忽略的 `.agents/framework.local.yml`，不污染项目配置；
4. 版本变化后运行 `framework sync`，由 `doctor` 检查声明版本、核心版本和锁定版本一致；
5. 项目首次接入时由 `init` 创建缺失的项目接线文件；后续 `enable` 和 `doctor` 不覆盖已存在的
   `.githooks/*`、`.gitmessage-cn`，只报告缺失或自定义状态；
6. 项目只在 `project.yml:project.modules` 登记模块，不把模块名、业务别名、表名或
   FastSun 包名写入本目录。

项目侧只保留 `.agents/governance/entry.ps1` 这个启动薄壳；它先读取框架清单，再把 hook
和人工命令转交给共享框架核心。没有 `framework.yml` 的旧项目仍可回退到 `.agents/core`。

### 从 MIS 旧治理迁移

| MIS 旧文件/规则 | 新位置 | 处理方式 |
|---|---|---|
| `.agents/governance/policy.yml` | `core/policy.defaults.yml` + `project.yml` | 通用执行规则、SQL 安全边界进 core；路径、模块、框架和数据库基线留在项目配置 |
| `sql-preflight.md` / `check-schema.*` | `core` 的 SQL 规则与项目 SQL skill | 静态字符集/排序规则校验进 core；需要真实数据库连接的只读结构查询保留项目适配器 |
| `project-document-governance` | 框架 `skills/project-document-governance` | 作为公共技能提供，但业务目录和文档事实不得写入 core |
| FastSun Service/Repository 经验 | 框架 `skills/project-framework-contract` + `project.yml:framework` | 框架机制是项目适配层，不写进通用 core |

迁移时只同步框架 `core/` 和通用技能；不要把 `D:/project/backend/mis2`、表名、包名、
数据库地址或个人 peer 分支复制进 core。源仓库已有未提交业务改动时，先只迁移治理文件并单独运行
`agent.ps1 doctor`，不要顺手重写历史 SQL。

## 约束

- 所有 `.ps1` 必须保存为 UTF-8 BOM，兼容 Windows PowerShell 5.1。
- 不引入外部 YAML 模块；解析器只支持治理配置用到的语法子集。
- 公共技能位于框架 `skills/`；项目专属技能和检查脚本分别位于 `.agents/custom/skills/`、
  `.agents/custom/checks/`，不修改或复制框架技能。
- 新 SQL 必须先取得只读结构基线，并在文件头写 `AGENT-SQL-BASELINE`；历史 SQL 不迁移，
  通过版本包和交付清单降低人工检阅成本。
