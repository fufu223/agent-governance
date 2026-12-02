# FastSun MIS 字典约定

本文件记录当前仓库使用的 FastSun 字典约定和源码引用，供 `project-dict-generator` 导航。当前项目的 `ex` 数据库结构仍需通过授权只读元数据或用户提供的结构确认；不能把源项目历史 SQL 当成完整 DDL。

## 实际表和依赖

本仓库没有字典实体、Mapper、Repository、Service 或 Controller 的本地实现。相关类由 Maven 依赖 `fastsun-dictionay-domain` 提供，包名保留框架历史拼写 `dictionay`。不要在业务包中另造 `DictType` 或 `DictData`。

当前使用的表为：

- `tb_dict_type`：字典类型头记录；
- `tb_dict_data`：字典项记录，也可能承载历史“类型锚点”。

MySQL 环境中表名大小写显示可能不同；`tb_dict_item` 不是本仓库已验证的实际表名。

## `tb_dict_type`

框架和历史脚本中常见的列（目标库仍需逐项确认）：

| 列 | 语义 | 注意 |
|---|---|---|
| `ID` | 主键 | `bigint`；框架使用序列生成器，历史手工脚本常用 `MAX(ID)+1` |
| `DICT_CODE` | 字典类型编码 | `varchar(255)`；存在单列唯一索引 |
| `ENABLE` | 是否启用 | `bit(1)`，SQL 常写 `b'1'` / `b'0'` |
| `DICT_NAME` | 字典类型名称 | `varchar(255)` |
| `DICT_TYPE` | 持久化/类型属性 | 历史 INSERT 常省略，必须确认可空性、默认值或业务值 |
| `APP_ID` | 应用归属 | 通常从有效类型模板复制 |
| `IS_DELETED` | 逻辑删除 | `0` 为有效；查询常用 `IFNULL(IS_DELETED, 0) = 0` |
| `TENANT_CODE` | 租户归属 | 不可凭数据库名或当前分支名称猜测 |
| `DATA_VERSION` | 数据版本 | 结构默认常见为 `0`，新建脚本也有显式 `1` 的历史口径 |
| `LC_APP_ID` | 低代码应用归属 | 有的历史脚本未列出，目标库必填时不能省略 |
| `AUDIT_STATUS` | 审核状态 | 新建脚本常见 `'pending'`，优先复制同环境模板 |
| `TYPE_INDEX` | 类型排序 | 通常取有效最大值加一 |
| `QUOTE` | 是否被引用 | `bit(1)`；新记录通常为 `b'0'` |

历史脚本没有覆盖所有列，尤其是 `DICT_TYPE` 和部分归属列。只有目标结构证明确实可省略时，才能省略 INSERT 列。

## `tb_dict_data`

框架和历史脚本中常见的列（目标库仍需逐项确认）：

| 列 | 语义 | 注意 |
|---|---|---|
| `ID` | 主键 | `bigint` |
| `DICT_CODE` | 字典项编码 | `varchar(30)`，业务代码通常按此值保存 |
| `ENABLE` | 是否启用 | `bit(1)` |
| `DICT_NAME` | 字典项显示名 | `varchar(200)`；映射字典可能存目标字典编码而非中文名 |
| `DICT_TYPE_CODE` | 所属字典类型编码 | `varchar(30)`，依赖实体标为非空 |
| `DICT_TYPEID` | 所属类型 ID | 快照为 `int`，依赖 Java 属性为 `Long`；以目标库为准 |
| `APP_ID` | 应用归属 | 优先复制模板 |
| `IS_DELETED` | 逻辑删除 | `0` 为有效 |
| `TENANT_CODE` | 租户归属 | 优先复制模板 |
| `DATA_VERSION` | 数据版本 | 同类型模板优先 |
| `LC_APP_ID` | 低代码应用归属 | 不能无依据硬编码 |
| `AUDIT_STATUS` | 审核状态 | 同类型模板优先 |
| `DATA_INDEX` | 字典项排序 | 按用户顺序或有效最大值加一 |
| `QUOTE` | 是否被引用 | 新项通常为 `b'0'` |

当前仓库没有可提交的字典表 DDL 或本地实体快照；脚本必须自行使用 `WHERE NOT EXISTS` 做业务幂等，并在生成前确认目标库的复合唯一约束。框架删除前会检查 `QUOTE` 的行为也必须以目标环境为准。

## 三种 `DICT_TYPEID` 口径

生成前必须选定一种，不能因为 SQL 看起来相似而混用：

1. **模板复制**：已有类型补项时从同类型有效首行复制 `DICT_TYPEID`、`APP_ID`、`TENANT_CODE`、`LC_APP_ID`、`AUDIT_STATUS`。
2. **类型锚点**：先在 `tb_dict_data` 建 `DICT_CODE = DICT_TYPE_CODE` 的锚点，锚点 `DICT_TYPEID` 为 `NULL`；普通项的 `DICT_TYPEID` 指向锚点 ID。`kpApplyBasis` 使用过这种历史模式。
3. **按类型编码关联**：某些字典明确不赋 `DICT_TYPEID`，页面和服务只按 `DICT_TYPE_CODE` 关联，例如交付阶段类历史脚本。

已有目标类型的有效记录是选择口径的首要证据。没有证据时，独立新类型建议使用独立类型表并等待 `DICT_TYPEID` 规则确认；不要将锚点模式作为通用默认。

## 源码引用

- 当前仓库没有本地 `DictUtil`/字典 Service 实现；运行时字典能力来自 FastSun 依赖，若需确认读取方式先查依赖 API 或目标库元数据。
- DTO 的 `@FastsunColumn(editType = "dict")` 中 `editOption` 的 `dict` 值必须与 `DICT_TYPE_CODE` 一致。
- 已核对的字典字段引用包括：`ContributeStatisticDto`/`IntegralStatisticDto` 的 `EX_STAT_TYPE`、`LedgerDto`/`ManuscriptDto` 的 `PUBLISH_PLAT`、`ManuscriptDto` 的 `NEW_CATEGORYY_COLUMN`、`MetarailDto` 的 `materialType`。
- 当前源码未发现可直接确认的跨字典映射模型；不要把其他项目的映射编码或页面分组规则迁入本仓库。

## 典型现有引用

- `ContributeStatisticDto`、`IntegralStatisticDto`：`EX_STAT_TYPE`；
- `LedgerDto`、`ManuscriptDto`：`PUBLISH_PLAT`；
- `ManuscriptDto`：`NEW_CATEGORYY_COLUMN`；
- `MetarailDto`：`materialType`。

这些引用只说明源码依赖对应编码，不说明目标库一定已有类型或项。生成种子 SQL 前仍需确认字典状态。
