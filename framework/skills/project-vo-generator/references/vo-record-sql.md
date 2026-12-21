# VO 注册记录 SQL

仅当用户除 Java 模型文件外，还要求生成 VO 注册记录、模型初始化数据或 SQL `INSERT` 语句时阅读此参考。

## 必须区分的交付物

以下是三种不同的交付物：

1. 实体代码：JPA 实体/基类实体，以及标准 DTO、Mapper、Repository、Service、Controller 文件。
2. 实体表结构 SQL：业务表的 `CREATE TABLE` 或 `ALTER TABLE`；只有需求和仓库部署约定要求时才交付。
3. VO 注册 SQL：FastSun 视图/模型注册中心读取的记录，使平台能识别模型、字段及其 UI 行为。

`@FastsunMeta` 和 `@FastsunColumn` 是源码中的 VO 元数据，不等于已确认物理注册表名或 SQL 表结构。未验证目标注册表结构前，不得将注解属性直接转换成可执行 `INSERT`。

## 表结构发现顺序

按以下顺序进行范围收窄的搜索：

- 仓库的 `sql/`、`docs/`、迁移文件、部署脚本和配置；
- 包含注册表名与列名的本地生成 SQL 或示例；
- 工作区内可用的框架/依赖文档或源码；
- 用户提供的表结构，或用户明确授权的只读数据库检查。

## 数据库安全访问

当用户明确授权直接读取数据库时，允许使用项目已配置的数据源进行有限的只读核验，以确认真实的 VO 头表和列表结构。访问边界如下：

- 只查询 `information_schema.TABLES`、`information_schema.COLUMNS`、`information_schema.TABLE_CONSTRAINTS`/`KEY_COLUMN_USAGE`，以及确认的 `tb_view_metadata`、`tb_view_column`；样例查询必须带 `LIMIT` 和明确的 VO 编码过滤。
- 连接必须设置较短的 `connectTimeout`/`socketTimeout`，优先使用只读账号或只读事务；不读取无关业务表，不查询密码、令牌或个人敏感数据。
- 只允许 `SELECT`、`SHOW`、`DESCRIBE`；禁止执行 `INSERT`、`UPDATE`、`DELETE`、`CREATE`、`ALTER`、`DROP`、存储过程和动态 SQL。生成的 SQL 仍只写入文件供用户手动审核执行。
- 终端输出不得回显完整连接 URL、用户名、密码或令牌；报告中只描述环境、表名、字段和约束等必要结果。
- 连接失败或结果不完整时，恢复为“未验证模板”流程，不得根据经验虚构元数据字段。

生成任何可执行 VO 注册/更新 SQL 前，**必须先运行 `project-vo-reader` 的 `-Mode schema -Tables tb_view_metadata,tb_view_column`**（或核对目标库权威 DDL），逐列确认真实的物理列名、类型、可空性与排序规则，不得凭记忆猜测或把头表列套用到明细表。

## 表结构确认后的 SQL 内容

### 注册默认值（必须遵守）

普通 VO 注册 SQL 默认使用以下值，只有用户明确要求时才能改变：

#### tb_view_metadata

- VIEW_GROUP = 1；
- CREATE_ID = 1、CREATE_USER = 'superadmin'；
- UPDATE_ID = 1、UPDATE_USER = 'superadmin'；
- CREATE_TIME = NOW(6)、UPDATE_TIME = NOW(6)。

#### tb_view_column 硬约束与 COLUMN_GROUP

- **禁止写入头表审计列**：`tb_view_column` 不含 `CREATE_ID`、`CREATE_USER`、`CREATE_TIME`、`UPDATE_ID`、`UPDATE_USER`、`UPDATE_TIME` 列，禁止在 `INSERT`/`UPDATE tb_view_column` 中出现上述列名；
- **`bit(1)` 列写数值 `0`/`1`**：禁止对 `bit(1)` 列写 `'0'`/`'1'` 字符串；
- 系统字段的 `COLUMN_GROUP` 使用 `1`；
- 业务字段的 `COLUMN_GROUP` 使用 `NULL`（留空），不要使用 `0` 作为业务字段默认分组；
- 生成 SQL 时必须明确区分系统字段和业务字段，不能根据字段是否隐藏、是否只读或 `COLUMN_INDEX` 推断系统字段。


普通持久化 VO 应生成：

- 使用已验证自然键（通常是真实的 `entity_name`/`vo_name` 组合）检查现有记录的预检查查询；
- 一条带明确列名的模型/元数据头记录；
- 注册中心使用独立字段表时，为每个 DTO 属性生成一条字段记录；
- 注册结构独立描述明细字段或关联时，生成明细字段记录或关联记录；
- 只有字典表及其必填字段已确认时才生成字典/查询种子记录；
- 数据库和部署规范支持时，使用事务包装。

自定义 SQL VO 应包含已验证的模型类型、查询类型、SQL 文本、命名参数和结果别名。SQL 是数据，需正确转义；不得未经审核把不可信的用户输入转换成可执行查询。

每条注册记录必须与源码模型一致：

```text
注册 VO 名称          = @FastsunMeta.entityName / 被引用的 voName
显示别名              = @FastsunMeta.alias
Java 类/包            = @FastsunMeta.className / packageName
业务表                = @FastsunMeta.tableName
主键                  = @FastsunMeta.primaryKeys
模型/查询类型         = @FastsunMeta.metaType / queryType
字段名                = @FastsunColumn.field
Java 属性             = @FastsunColumn.property
字段排序              = @FastsunColumn.index
UI 行为               = editType + 已验证的 editOption JSON
子表关联              = relationExpress + @LinkField + 子 voName
```

使用发现到的真实列名和可空规则。数据库自动生成主键时，只有表结构证明该行为才省略 ID；ID 由应用约定赋值时，使用已有 SQL 种子文件的相同确定性策略。

## 注册表结构缺失时

用户仍需要有价值的交付物，因此提供不可执行模板，但必须明确标识状态：

```sql
-- 未验证模板：检查部署库中的真实 VO 注册表及字段后再补全。
-- 本文件未执行。
INSERT INTO <已确认的_vo_元数据表> (<已确认的列>)
VALUES (<从_@FastsunMeta_推导的值>);
```

列出缺失事实，例如元数据表名、字段表名、审计必填列、ID 生成方式、自然键，以及 `editOption` 是整体 JSON 还是拆分字段。不得用猜测填充这些缺口并输出为可执行 SQL。

## 安全与交付

生成的 SQL 必须可人工审核和执行。不得运行 SQL，不得写入凭据；除非用户执行后确认平台已成功读取，否则不得声称 VO 已注册。分别说明 Java 编译、SQL 语法、数据库执行和 UI 可见性是否已经验证。
