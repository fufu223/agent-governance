---
name: project-vo-generator
description: 创建或扩展本仓库中的 FastSun MIS 模型、VO、DTO、实体、Repository、Service、Controller 及其 SQL；凡涉及实体或字段变化，必须同时生成实体表 SQL 和对应 VO 注册/更新 SQL（仅供用户手工执行，不自动执行）。
metadata:
  short-description: 生成符合本仓库规范的模型、VO 和配置记录
---

# 项目 VO/模型生成器

当用户要求在本仓库新增或修改模型、实体、表、字段、DTO、VO、表记录、明细模型、VO 配置，或使用“生成模型/VO 描述、定义、注册记录、更新语句”等表达时使用此 skill。只要请求会改变实体或 VO 元数据，即使用户没有明确写出“SQL”，也必须按本 skill 的强制规则交付对应 SQL。目标是交付与仓库兼容的完整模型变更，而不是只创建一个 Java Bean。

本 skill 依赖 `project-document-governance`、`project-sql-governance` 和 `project-framework-contract`：先解析模块和 SSOT，再核对 SQL 字符集/排序规则基线；生成 Service/Repository 时必须遵守 FastSun 保存链，不能把直接 `Repository.save` 当成默认 CRUD 实现。
在同工作区双仓协同时（即使由前端需求发起），不另设纯前端/纯元数据模式：先通过 `entry.ps1 peer` 定位后端仓，仍按本 skill 完整契约生成或扩展后端 Java 模型、实体表 SQL、VO 注册/更新 SQL，并统一归档到**后端仓**的 `docs/<对应文档模块目录>/sql/<change_id>/Vn/`、`SQL交付清单.md` 与 `业务文档.md`。

## 工作规则

### 实体与 VO 的 SQL 交付是强制项

只要任务涉及以下任一变化，就必须生成 SQL 文件，不能只生成 Java 注解或模型代码：

- 新增实体/新表：生成实体表 `CREATE TABLE` SQL，以及对应的 VO 注册 SQL。
- 修改实体字段、列名、类型、约束或表映射：生成实体表 `ALTER TABLE`/迁移 SQL，以及对应 VO 更新 SQL。
- 新增、删除或修改 DTO 字段、`@FastsunMeta`、`@FastsunColumn` 或 VO 引用：生成 VO 注册/更新 SQL；如果同时改变物理实体，也必须同时生成实体表 SQL。
- 仅修改 Service、Controller 或纯业务逻辑且不改变实体/VO 元数据时，不强制新增 SQL。

“生成 SQL”与“执行 SQL”是两件事：新 SQL 统一写入后端仓 `docs/<对应文档模块目录>/sql/<change_id>/Vn/` 版本包并在交付中说明，绝不自动执行（若从前端仓调用，先通过 `entry.ps1 peer` 定位后端仓，不设立纯前端/纯元数据模式，仍按完整实体/DTO + SQL 契约统一在后端仓交付）。`<change_id>` 目录与 `.sql` 文件名必须使用中文命名，不允许使用英文单词（`Vn`、日期与 `VO`/`SQL` 等专有缩写除外）。SQL 按“一版一记录”留存：每次版本变更单独记录，不覆盖历史版本，也不跨版本追加；同一版本可拆实体和 VO 文件。已有平铺 SQL 和根目录 `sql/` 文件视为历史记录，除非用户明确要求，否则不迁移、不改名。若注册表或业务表结构尚未确认，仍须生成清晰标注“未验证、不可直接执行”的 SQL 模板，并列出缺失的表结构事实，不能因为未确认就省略 SQL 交付。

交付前必须核对：

1. 实体字段、表名、列名、类型、长度/精度、可空性与实体 SQL 一致。
2. `entityName`/`tableName`、字段 `field`/`property`、`editType`/`editOption` 与 VO SQL 一致。
3. 新增实体且 DTO 使用公共审计基类时，实体 SQL 仍需包含实际数据库所需的公共字段；不要在 Java 子类中重复声明公共审计字段。

- 以当前仓库代码为唯一准则。当前仓库采用多模块布局，业务后端源码根为 `backend/single`；修改前，检查目标业务域及 `backend/single/src/main/java/com/fastsun/platform` 下至少一个相近模型。仓库级 `docs/<对应文档模块目录>/` 仍相对仓库根目录组织。
- 判断模型类型、注解、明细关联或“VO”含义时，阅读 [VO 约定](references/vo-conventions.md)。其中是导航资料，实际生成前仍须重新核对引用的源码。
- 只要任务涉及实体或 VO 变化，必须阅读 [VO 注册 SQL 约定](references/vo-record-sql.md)，即使用户没有逐字写出“INSERT”或“VO 注册 SQL”。
- 区分已验证事实、合理假设和需要用户或数据库确认的事项。只有表、主键、关联、字段类型或 API 契约等未知信息会实质改变实现时，才向用户追问。
- 使用 `apply_patch` 修改源码；保留无关的用户修改和现有生成文件风格。
- 不执行生成的 SQL，不执行任何写入或 DDL；未实际验证时，不声称已完成数据库迁移、运行时注册、页面渲染或持久化验证。
- 用户明确授权数据库安全访问时，可以使用项目现有只读连接配置读取 `information_schema`、`tb_view_metadata` 和 `tb_view_column` 的表结构及限定样例；禁止读取无关业务数据，禁止输出或写入密码、令牌和完整连接凭据。
- 数据库读取必须设置连接和查询超时，优先使用只读账号或只读事务；只允许 `SELECT`/`SHOW`/`DESCRIBE`，不得执行 `INSERT`、`UPDATE`、`DELETE`、`DDL`、存储过程或动态 SQL。
- 数据库访问失败、权限不足或表结构不完整时，停止生成可执行注册 SQL，改为输出未验证模板并说明缺失事实；不得用猜测替代表结构。

## 生成前先整理模型契约

编写文件前，将需求整理为以下契约：

1. 模型类型：可持久化 CRUD、主子表/明细 VO、只读 SQL/报表模型，或纯 API 响应 VO。
2. 业务名称、Java 类名、`entityName`、表名、接口路径与主键。
3. 每个字段的数据库列、Java 类型、是否可空、长度/精度/小数位、显示名称、编辑类型、字典或查询来源及校验规则。
4. 关联关系：父表键、子表外键、基数、归属关系，以及子表是否随父表提交和保存。
5. 是否需要工作流、审计、审批、计算字段或自定义服务逻辑。

不要因为用户提到“VO”就默认生成持久化实体。本项目中，`voName` 同时用于 FastSun UI 元数据，而 Java 类通常命名为 `*Dto`；`response/*RespDTO` 则是另一种响应对象模式。需求含义不明确时，采用最接近的现有模式并明确说明假设。

## 选择最小且完整的交付物

- 新增表驱动的 CRUD 模型时，通常创建基类实体、实体、基类 DTO、DTO、Mapper 接口及实现、Repository、Service 接口及实现和 Controller。必须遵循相近模型的实际结构，不引入新的框架层。
- 新增或修改表驱动模型时，除 Java 代码外，必须交付实体表 SQL 和 VO 注册/更新 SQL 两个独立文件；二者不能合并、不能省略任一项。
- 新增子表/明细模型时，先创建子模型；再在父 DTO 中增加列表字段、`editType="details"` 元数据、`relationExpress`、`@LinkField`，并在框架保存链需要时，把 Repository 到列表字段的映射加入 `getDetails()`。
- 新增只读 SQL 模型时，按现有 `metaType="custom"`、`queryType="SQL"`、`querySql` 和适用的 `BaseEntity` Service/Controller 模式实现。SQL 返回别名必须稳定地对应 DTO 字段元数据，并使用项目已支持的命名参数。
- 新增纯 API 响应对象时，采用既有 `response/` 风格。除非需求明确要求持久化或设计器注册，否则不要增加 JPA、CRUD 或 FastSun 表元数据。
- 只有通用 CRUD 无法满足需求时才新增 Service、Listener 或工作流逻辑。不得虚构回调、字典、路由或不存在的 Repository。

## VO 注册 SQL 交付规则

凡涉及实体或 VO 变化，都视为用户需要“实体及对应 VO 表记录”处理：同时交付 Java 模型文件、实体表 SQL 文件和 VO 注册/更新 SQL 文件。正式 SQL 放在对应文档模块目录 `docs/<对应文档模块目录>/` 下，并按“一版一记录”留存；SQL 只供用户审核和手工执行，绝不自动执行。已有根目录 `sql/` 文件不作为后续 SQL 的输出位置。只有纯业务代码且不改变实体/VO 元数据时，才可以不新增 SQL 文件。

文件命名应明确区分用途，例如：

- `*_entity.sql`：业务表 `CREATE TABLE` 或 `ALTER TABLE`/迁移语句。
- `*_vo.sql`：`tb_view_metadata`、`tb_view_column` 等 VO 注册或更新语句。

若同一版本按用途拆分为多个 SQL 文件，仍须将这些文件放在同一文档模块目录下，并共同归属于该版本的一条记录；不得改变现有文件命名规则。

新增表通常需要两个文件；修改已有实体字段通常需要一个实体迁移文件和一个 VO 更新文件。若某一类 SQL 不需要变更，也要在交付说明中明确写出“实体 SQL/VO SQL：不需要”，不能让用户猜测是否遗漏。

- 生成任何实体表或 VO 注册/更新 SQL 之前，**必须先运行 `project-vo-reader` 的 `-Mode schema -Tables tb_view_metadata,tb_view_column,<目标业务表>`**，以实时只读返回的物理列清单、列类型（尤其 `bit(1)`）、排序规则和索引为准，**严禁凭记忆或旧脚本猜测列名**。
- 注册 SQL 与 Java 模型必须来自同一份模型契约。`entityName`、`className`、`packageName`、`serviceName`、`tableName`、`primaryKeys`、`metaType`、`queryType`、别名、字段名、属性名、排序号、编辑类型、关联表达式、`voName` 和 `editOption` JSON 必须和源码一致。
- 表驱动模型仅在用户要求或仓库约定要求时提供业务表 DDL；VO 元数据和字段元数据的 INSERT 必须与业务表 DDL 分开，不能混淆实体表记录和 VO 注册记录。
- **生成 `tb_view_metadata` 的 INSERT 语句时，`VIEW_GROUP` 字段默认填 `1`（数据库约定的"默认"分组）**。仅当用户在本次需求中明确给出其他值或要求保持 `UUID_SHORT()` 等随机风格时，才改用其他值；不要凭历史 SQL 文件使用 `UUID_SHORT()`。
- **`tb_view_column` 每行 INSERT 必须可重复执行**：使用 `INSERT ... SELECT ... WHERE NOT EXISTS (SELECT 1 FROM tb_view_column WHERE COLUMN_METADATA = @meta_id AND ENTITY_PROPERTY = '<name>')` 保护单行；不要用 `VALUES (...),(...),(...)` 多行形式。`tb_view_metadata` 头表按 `WHERE @meta_id IS NULL` 保护。`tb_view_column` 上有 `idx_meta_column` 联合唯一键（`COLUMN_METADATA` + `ENTITY_PROPERTY`），重复执行会直接报 `Duplicate entry ... for key 'idx_meta_column'`。
- 如果新脚本相比历史版本**移除**了某些字段（如从 10 列精简到 8 列），脚本需同时包含 `DELETE FROM tb_view_column WHERE COLUMN_METADATA = @meta_id AND ENTITY_PROPERTY IN ('被移除字段')` 的清理语句，以及对 `COLUMN_INDEX` 的重排 `UPDATE`，避免 UI 顺序错乱。
- 优先输出可审核、可重复阅读的 SQL：明确列名，数据库/部署规范支持时使用事务包装，并提供预检查 `SELECT`。未验证唯一约束和迁移策略且用户未要求幂等迁移时，不添加 `ON DUPLICATE KEY UPDATE`、删除或更新操作。
- 不把密码、令牌、数据库地址、任意可执行代码，或 UI 元数据字段中的任意 SQL 写入生成记录。
- 无法找到真实 VO 注册表结构时，不得虚构可执行的表名和列布局。仍生成 Java 文件，并提供带占位符的 SQL 模板，列出完成可执行 SQL 所缺失的精确表结构事实；必须明确标识为“未验证”，不能表述为可直接运行。

## 按仓库风格生成

- 当前仓库多数模型直接放在 `domain/entity/Xxx.java` 和 `dto/XxxDto.java`，分别继承 `BaseAuditEntity` 与 `BaseAuditDto`；只有相近模型已经存在基类目录时才新增 `base/` 层，不要从其他项目模板复制基类结构。
- 可持久化模型使用项目的 `BaseAuditEntity` 和 `BaseAuditDto`。具体实体通常包含 `@Entity`、`@Table`、`@DBTable`、`@AutoDetectEntity`；具体 DTO 通常包含 `@Schema`、`@Converter`、`@FastsunMeta`。
- 每个暴露给前端的 DTO 字段都要有正确的 `@FastsunColumn` 与 `@Schema`。`field` 对应数据库/查询结果列，`property` 对应 Java 属性，`index` 保持稳定；`editOption` 必须是与 `editType` 匹配的合法 JSON。
- 仅在对照本地示例后使用 `string`、`decimal`、`integer`、`long`、`date`/`datetime`、`enum`、`dict`、`lookup`、`user`、`file`、`calc` 或 `details` 等 `editType`。复用已存在的字典编码和 `voName`/`entityName`，不得虚构 UI URL 或任意可执行配置。
- 日期字段复制本地 `@JsonFormat` 和 `@DateTimeFormat` 模式；金额字段使用 `BigDecimal` 并保留本地精度/小数位和页面小数配置。ID 与编码字段遵循实际数据库和相邻模型，不得一律改成 `Long` 或枚举。
- 除非已验证相近模型需要不同方式，否则复用标准 `FastsunBaseRepository<Entity, Long>`、`BaseMapper<Dto, Entity>`、`AbstractFastsunDtoService` 和 `AbstractDTOCRUDController` 结构。

## VO 注册默认值

生成 tb_view_metadata / tb_view_column 注册 SQL 时，除非用户明确指定其他值，必须使用以下仓库默认值：

### tb_view_metadata 默认值

- VIEW_GROUP = 1；不得用 UUID_SHORT() 或其他动态值替代。
- CREATE_ID = 1。
- CREATE_USER = 'superadmin'。
- UPDATE_ID = 1。
- UPDATE_USER = 'superadmin'。
- CREATE_TIME = NOW(6)。
- UPDATE_TIME = NOW(6)。

SQL 应将这些值直接写入头记录，或通过语义明确的变量赋值后复用；不得因为生成脚本幂等而省略这些列。

### tb_view_column 表结构硬约束与 COLUMN_GROUP 默认值

- **硬约束（严禁混用头表审计列）**：`CREATE_ID`、`CREATE_USER`、`CREATE_TIME`、`UPDATE_ID`、`UPDATE_USER`、`UPDATE_TIME` 仅属于头表 `tb_view_metadata`；明细表 **`tb_view_column` 不含上述 `CREATE_*`/`UPDATE_*` 审计列**。对 `tb_view_column` 执行 `INSERT`/`UPDATE` 时，只能写入 `-Mode schema` 核对确认存在的列（更新时常见仅写目标业务列及 `DATA_VERSION`），严禁写入不存在的审计列。
- **硬约束（`bit(1)` 数值写法）**：`EDIT_VISIBLE`、`QUERY_VISIBLE`、`READ_ONLY`、`EDIT_REQUIRED`、`SEARCH_VISIBLE`、`CAN_UPDATE` 等 `bit(1)` 列必须写数值 `0`/`1`，严禁写 `'0'`/`'1'` 字符串。
- BaseAuditDto / BaseAuditEntity 对应的系统字段（例如 id、创建人、更新人、删除标记、auditStatus）使用 COLUMN_GROUP = 1。
- 其他业务字段的 COLUMN_GROUP 默认留空，使用 NULL；不得把业务字段默认归入 1，也不得擅自使用 0 代替“留空”。
- 明细字段、关联字段仍按业务字段处理，除非其属性明确属于平台系统字段。
- 生成前必须逐条核对字段归类，并在 SQL 或交付说明中列出系统字段与业务字段范围。


## 明细与持久化约束

- 同一关联必须在四处保持一致：父 DTO 列表类型、子 DTO 属性、`relationExpress` 和 `getDetails()` 返回的 Repository 键。
- `@Transient` 子集合不会仅因存在类似 `@OneToMany` 的 UI 元数据而自动加载或持久化。检查子表 Repository 与 Service；读取时显式查询/映射，写入时显式保存、全量替换、差异同步或删除。
- `CascadeType.REMOVE` 不能证明子表新增或更新会级联。未追踪实际 DTO/Service 保存链前，不得承诺完整子表持久化。
- 不得把实体对象混入 DTO 明细列表。明细列表必须使用声明的子 DTO 类型，并遵循框架预期的 Mapper/Repository 流程。
- 新模型涉及状态、类型或周期值时，必须区分已有业务编码及其硬编码消费者，与新的页面/流程配置。修改共享编码前，追踪全部消费者。

## 验证与交付

完成修改后：

1. 用范围收窄的 `rg` 检查 import、包路径、类名、表/列名、泛型参数、元数据 JSON、关联表达式和 Repository Bean 键。
2. 执行 `git diff --check`。
3. 运行最小必要的编译或测试；Java 模型变更通常执行 `mvn -DskipTests compile`。私有依赖或网络失败时，保留精确错误，不得将变更描述为已验证。
4. 新增数据库表时，确认仓库是否有适用的迁移/DDL 约定；不得默认 Hibernate 会自动建表。分别说明代码、实体 DDL 与 VO 注册 SQL 是否已交付。
5. 逐条核对生成的 `INSERT` 是否符合已发现的注册表结构和生成的注解。表结构发现不完整时，保留占位符并说明用户需要补充的内容。
6. 核对 `tb_view_metadata` INSERT 中 `VIEW_GROUP` 字段：未指定时为 `1`；仅在用户明确要求时才使用其他值。
7. 核对 tb_view_metadata 的创建/更新审计默认值：创建人 ID/名称为 1/superadmin，创建和更新时间为 NOW(6)。
8. 核对 tb_view_column.COLUMN_GROUP：系统字段为 1，业务字段为 NULL。
9. 报告交付文件、表/VO 名称、关联映射、SQL 文件、假设、验证结果以及未验证的数据库或 UI 行为。
