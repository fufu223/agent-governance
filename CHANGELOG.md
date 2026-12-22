# 变更记录

## 1.4.0 (2026-12-22)

- `archery-workflow` 工单标题统一携带技能来源 `【archery-workflow-skill】`、已确认的环境和应用名；`submit` 与按标题 `find` 新增 `--environment`、`--application-name` 参数，查回兼容旧标题和来源标识标题。
- 首页架构图、执行流程图与文档导航改为显式 GitHub 地址，并补充展示公共框架层与项目层边界的治理架构图；新增文档图片、链接及标题锚点检查，打包前自动校验。

## 1.3.0 (2026-12-21)

- `project-vo-reader` 新增 `-Mode schema -Tables <表清单>` 只读物理表结构查询能力（返回 `information_schema.TABLES`/`COLUMNS`/`STATISTICS` 及缺失表提示），并改用源码 SHA256 校验重编 `.class` 缓存，彻底避免生成 SQL 时凭经验猜测列名。
- `project-vo-generator` 与 `project-sql-governance` 补齐强约束：生成实体/VO SQL 前必须先跑 `-Mode schema` 核对真实列清单，并明确警示 `tb_view_column` 不含头表 `CREATE_*/UPDATE_*` 审计列。
- `sql-lint.ps1`（`sql-check`）新增三项静态硬拦截：拦截 `tb_view_column` 写入不存在的审计列、拦截 VO `bit(1)` 列赋字符串 `'0'`/`'1'`、拦截 `UPDATE`/`DELETE` 缺少 `WHERE` 或 `WHERE` 仅含列函数条件（规避 `SQL_SAFE_UPDATES=1` 报错）。

## 1.2.2：独立仓库整理

基于既有 `1.2.2` 治理载荷整理，包版本保持不变；此记录不表示重新发布了同版本 Packages。

- 将治理 CLI、核心、9 个技能、初始化模板与配图整理为独立项目。
- 按功能、架构、快速开始、命令与文档导航重写项目首页。
- 增加安装维护、贡献和第三方组件说明。
- 打包前直接校验本仓库载荷和版本，不再读取父目录 `.agents/`。
- 将构建校验脚本纳入 npm 发布文件，修复已打包版本缺少该脚本的问题。
- 排除本地配置、安装目录与历史发布压缩包。

既有版本的完整变更历史未在本次迁移中重建。
