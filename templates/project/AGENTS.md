# Agent 工程化治理约定

本仓库使用 Agent Governance 治理框架包提供通用 Agent 治理。项目事实、模块索引、数据库方言、前后端路径和框架适配写在 `.agents/governance/project.yml`；本机绝对路径写在被忽略的 `project.local.yml` 或 `framework.local.yml`。

## 会话启动

- 交付用户指定的已有文件时，直接读取文件和适用的交付约束。已有 SQL 提单核对目标、授权和清单顺序，执行项目静态校验与平台预检。遇到字段含义、业务效果或事务边界问题时，按下条定位业务依据。
- 查询或变更业务语义时，先按用户原话执行 `pwsh -NoProfile -File .agents/governance/entry.ps1 module -Module <业务描述> -Check`。
- 唯一匹配模块时先读 `必读硬约束.md`（若存在），超过 500 行的 `业务文档.md` 禁止整份读取，改为按标题行号只读命中章节；不为猜模块而全库扫描。
- 用户明确说是新模块时，登记 `project.modules`，创建最小业务文档基准，并将 `lifecycle` 设为 `greenfield`、`history_policy` 设为 `isolated`。
- 每次业务逻辑、字段、状态或接口改动后，就地更新对应 `业务文档.md`。

## SQL 与文档

- 新 SQL 放在对应模块的 `sql/<change_id>/Vn/`，并更新 `SQL交付清单.md`；历史根目录 SQL 不迁移。
- 新生成的文档、SQL 版本包目录与 SQL 文件名必须使用中文命名，不允许使用英文单词（`V1`、日期与 `SQL`/`VO`/`QC`/`DTO`/`ID` 专有缩写除外）。
- 生成 SQL 前取得只读结构基线，声明字符集、排序规则和目标表；不得混用不匹配的字符集/排序规则。
- SQL 只供人工审核和手工执行，Agent 不自动写库。

## 框架与持久化

- 修改实体、Service、Controller 或明细保存前，先读取 `project.yml:framework` 和一个相近实现。
- 默认 CRUD 使用项目框架入口；直接调用 Repository 时必须显式确认审计字段、事务边界和子表持久化路径。
- `@Transient` 集合需要显式查询、映射和保存；`CascadeType.REMOVE` 不等于新增/更新级联。

## 文件与提交

- 公共治理由 npm 包提供；项目覆盖放在 `.agents/governance/overrides/`，自定义技能和只读检查放在 `.agents/custom/skills/`、`.agents/custom/checks/`。
- 前后端双仓同一工作区协同开发时，前端仓无需复制后端技能；涉及 VO、菜单、SQL 或业务文档时通过 `peer` 定位后端仓，在后端仓统一生成并读取 `docs/` 与 `.agents/skills/`。
- `entry.ps1 init` 只创建缺失的 hook 和提交模板，已有文件永不覆盖；`enable` 在此基础上配置当前仓库 Git。
- 交付时区分已验证、未验证和阻塞，不把未执行的构建、测试或数据库操作描述为已完成。
