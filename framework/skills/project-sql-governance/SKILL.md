---
name: project-sql-governance
description: 生成或审查本项目 SQL 时使用；负责模块归属、只读结构基线、字符集/排序规则、幂等性、版本包和人工上线清单，不执行数据库写入。
metadata:
  short-description: 生成可审阅的 SQL 版本包
---

# SQL 生成治理

所有 SQL 生成器（实体、VO、字典、菜单、数据修复）都必须遵守本 skill；专项 skill 只补充表和业务语义，不能跳过这里的前置核对。
同工作区双仓协同时（如从前端仓发起），先通过 `entry.ps1 peer` 定位后端仓，模块解析、只读结构基线核对、SQL 版本包输出与 `sql-check` 均以**后端仓**为目标。

## 生成前

1. 用 `agent.ps1 module` 解析模块，读取该模块 `业务文档.md` 和一个最相近 SQL/源码实现。
2. **只读核对目标表/元数据（强制，禁止猜列名）**：优先直接运行项目内置只读工具：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode schema -Tables 目标表1,目标表2
   ```
   一次获取表排序规则、全部真实列名、类型（含 `bit(1)`）、可空、默认值、列排序规则与索引；不具备该脚本时再手工查询 `information_schema.TABLES`、`information_schema.COLUMNS`、`SHOW CREATE TABLE`、`SHOW INDEX`。禁止 `SELECT *`、禁止任何写入、禁止凭经验猜测表中是否存在某列。
3. 明确本次 SQL 的 `change_id`、版本号、owner 表/模块、执行顺序和历史数据结论。
4. 记录字符集和排序规则基线。不要凭经验把 `utf8mb4_0900_ai_ci`、`utf8mb4_general_ci` 或 `utf8mb4_unicode_ci` 当成全库默认。

常用只读核对模板（按实际表名收窄，不输出账号、密码和完整连接串）：

```sql
SELECT TABLE_NAME, TABLE_COLLATION
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME IN ('目标表1', '目标表2');

SELECT TABLE_NAME, COLUMN_NAME, CHARACTER_SET_NAME, COLLATION_NAME,
       COLUMN_TYPE, IS_NULLABLE, COLUMN_DEFAULT
FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME IN ('目标表1', '目标表2')
ORDER BY TABLE_NAME, ORDINAL_POSITION;
```

新表/新列优先继承实际目标表或同一元数据表的字符集与排序规则；只有查询结果证明目标库支持时才使用 `*_0900_*`。表级排序规则与列级排序规则不一致时，以本次 SQL 实际比较/写入的列为准，并把差异写入例外说明。

## 文件头与静态校验

新 SQL 文件必须在头部声明：

```sql
-- AGENT-SQL-BASELINE: charset=utf8mb4; collation=utf8mb4_general_ci; source=readonly-information_schema
```

脚本中所有字面量字符集/排序规则应与基线一致；如果必须保留已有目标表的旧排序规则，先写只读预检查，再增加：

```sql
-- AGENT-SQL-COLLATION-EXCEPTION: 保留目标表 tb_example 的现有排序规则，证据来自 information_schema.TABLES/COLUMNS
```

生成后运行：

```powershell
pwsh -NoProfile -File .agents/governance/entry.ps1 sql-check -Module <模块> -SqlPath <SQL文件或版本包目录>
```

该命令只做静态检查，不连接数据库、不执行 SQL，现已覆盖：中文命名、基线头、字符集/排序规则混用、`tb_view_column` 禁用审计列、`bit(1)` 字符串赋值，以及 `UPDATE`/`DELETE` 缺少 `WHERE` 或 `WHERE` 仅对列套函数（易在 `SQL_SAFE_UPDATES=1` 下报错）等拦截。包含文字比较的脚本不要只写 `SET NAMES utf8mb4;`，应显式声明会话排序规则；`utf8mb4` 与 `utf8_*` 排序规则不得混用，MySQL 5.7 不得使用 `*_0900_*`。`UPDATE`/`DELETE` 的 `WHERE` 条件应包含可直接命中主键或索引的裸列条件（如 `ID > 0 AND ...`），避免仅写 `WHERE IFNULL(col, 0) = 0`。

## 版本包

新文件放在后端仓 `docs/<模块>/sql/<change_id>/Vn/`（若当前在前端仓，先通过 `entry.ps1 peer` 定位后端仓并统一写入后端目录），同一版本可拆为中文命名的实体、视图、字典、菜单、数据文件。
**中文命名（强制）**：`<change_id>` 目录与 `.sql` 文件名必须使用中文命名，不允许使用英文单词（版本号 `Vn`、日期 `YYYYMMDD` 与 `SQL`/`VO`/`QC`/`DTO`/`ID` 专有缩写除外）；由 `sql-check` 与 `pre-commit` 自动拦截。
`SQL交付清单.md` 只保留当前可执行版本、顺序、前置备份、执行后核对和未验证项。历史平铺 SQL 不迁移。

## 交付边界

- SQL 生成后交人工审核执行。用户要求 Archery 提单，或项目对目标明确启用自动提单时，按同级 `archery-workflow/SKILL.md` 提交本次已校验的 SQL，并交付工单链接。已提单不能作为已迁移、已注册或已刷新缓存的依据。
- `INSERT`、`UPDATE`、`DELETE`、DDL、存储过程和数据修复脚本都不得由 Agent 自动执行。
- 结构不完整或只读核对失败时，输出“未验证、不可直接执行”模板，并在文件头和回复中双标注缺失事实。
