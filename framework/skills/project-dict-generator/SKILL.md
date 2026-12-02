---
name: project-dict-generator
description: 为本仓库 FastSun MIS 生成字典类型、字典项和跨字典映射的 SQL；用户提到新增字典、补字典值、修改字典、字典初始化、dict 字段准备或字典 SQL 时使用。只生成供人工审核和手工执行的 SQL，不执行 SQL，不改 Java、DTO、VO 注册或菜单。
metadata:
  short-description: 生成 FastSun 字典类型、字典项和映射 SQL
---

# 项目字典 SQL 生成器

当用户要求新增字典类型、给已有字典补值、修正字典项、建立两个字典之间的映射，或为 VO 的 `editType="dict"` 准备字典数据时使用。本 skill 只负责 `TB_DICT_TYPE` / `TB_DICT_DATA` 的 SQL；不创建字典 Java 模型，不修改 DTO 注解，不写 VO 注册表，不写菜单或角色授权。

本 skill 依赖 `project-document-governance` 和 `project-sql-governance`：先解析模块和 SSOT，再按 SQL 版本包生成，并通过 `agent.ps1 sql-check` 核对字符集、排序规则和基线声明。

字典 SQL 与 VO SQL 是两种独立交付物。若同一需求还改变了实体、DTO、`@FastsunMeta`、`@FastsunColumn` 或 `tb_view_*`，同时使用 `project-vo-generator`，但将字典 SQL、实体 SQL 和 VO SQL 拆成不同文件。`@FastsunColumn.editOption` 中的 `dict` 只证明源码引用了一个编码，不证明该字典类型或字典项已经存在。

## 工作边界

- 只生成字典类型、字典项、字典项补充/修正和跨字典映射 SQL。
- 新 SQL 统一写入后端仓 `docs/<对应文档模块目录>/sql/<change_id>/Vn/`（若从前端仓调用，先通过 `entry.ps1 peer` 定位后端仓），按“一版一记录”新建文件；`<change_id>` 目录与 `.sql` 文件名必须使用中文命名，不允许使用英文单词（`Vn`、日期与 `SQL`/`VO` 缩写除外）；历史平铺文件不迁移。
- 根目录 `sql/` 是历史归档位置。除非用户明确要求维护旧目录，否则新 SQL 不放在那里。
- SQL 仅供审核和手工执行。不得连接数据库写入，不得执行 `INSERT`、`UPDATE`、`DELETE`、DDL 或事务脚本。
- 不读取或输出 bootstrap 中的密码、令牌、完整连接串或其他凭据。没有用户明确授权时，不直接查库。
- 不把字典分组、前端展示分组或业务状态枚举臆造为新的数据库字段。

## 先分类

根据需求选择一个最小场景，不要把不相关的实体、VO 或菜单变更混进来：

1. **新增独立字典类型**：在 `tb_dict_type` 建类型，再在 `tb_dict_data` 建字典项。
2. **已有类型补项**：只在 `tb_dict_data` 增加缺失项；先确认类型存在。
3. **数据锚点兼容模式**：某些历史字典没有独立类型记录，而是在 `tb_dict_data` 中使用 `DICT_CODE = DICT_TYPE_CODE` 的锚点行；锚点模式必须由目标字典的现有记录或用户明确指定证明。
4. **跨字典映射**：映射字典用一个字典的编码作为 `DICT_CODE`，用另一个字典的编码存入 `DICT_NAME`；这不是普通的显示字典，必须明确两端编码和映射方向。
5. **修正已有项**：只有用户明确要求改名、改排序、启停或映射时才生成 `UPDATE`；已有编码与用户新语义冲突时先停下确认，不覆盖历史数据。

## 生成前核对

### 读取范围

先读当前需求对应的最相近 SQL 和源码，范围收窄到：

- `sql/`、`docs/` 中的字典脚本，尤其 `*_dict.sql`、`*_dict_extension.sql` 和映射脚本；
- DTO 中真实的 `@FastsunColumn(editType = "dict", editOption = "...dict..." )`；需要改 VO 字段时，再让 `project-vo-reader` 查询对应字段和复制模型；
- 运行时对 `DictUtil`、`getDictFromCache`、`findByTypeCode` 的调用，确认代码存的是编码还是中文名；
- 依赖提供的字典表结构或用户给出的数据库元数据。仓库本地没有字典实体、Repository、Service、Controller，不要另造同名实现。

### 业务契约

生成文件前整理并展示以下契约：

- 字典类型编码 `DICT_CODE` 与中文名称 `DICT_NAME`；新类型还要确认 `DICT_TYPE`；
- 每个字典项的编码、名称、顺序和是否启用；编码与名称不能只凭中文业务描述猜测；
- 是独立类型表、已有类型补项、数据锚点，还是跨字典映射；
- 映射两端的字典编码、连接字段、是否允许缺失目标项；
- 目标文档模块目录、脚本版本和是否需要只补缺失项；
- 与 VO 的关系：使用的 `dict` 编码、字段属性、是否存在源模型和复制视图。

### 必须确认的未知项

下列信息会改变 SQL 语义，用户未声明且不能从现有记录安全推出时，必须提问并给出建议默认，不得静默猜测：

- **字典编码、名称和每个项的编码/名称**：建议默认只来自用户给出的清单、已有源码/数据库记录或明确的业务映射；没有来源就等待确认。
- **新类型模式**：默认新建时采用独立 `tb_dict_type` + `tb_dict_data`；已有字典保留其已验证模式；混合或无法判定时等待确认。
- **`DICT_TYPE`**：`tb_dict_type` 实际存在此列，但历史脚本经常省略；先确认目标库的可空性/默认值或用户指定值，不能编造 `'dict'` 等值。
- **`DICT_TYPEID`**：已有同类型项优先复制模板；锚点模式由锚点 ID 引用；明确按 `DICT_TYPE_CODE` 关联的类型才留空。不能把三种口径混用。
- **应用、租户和低代码归属**：优先从同类型有效记录复制 `APP_ID`、`TENANT_CODE`、`LC_APP_ID`、`AUDIT_STATUS`；当前应用配置默认为 `ex`，但没有可复制模板时仍须等待确认，不把 `ex` 当成所有环境的通用默认。
- **已有冲突和软删除记录**：活动同编码但名称不同、类型已软删除、或类型唯一键可能冲突时，先列出预检查结果和处理选项，不自动删除或覆盖。
- **映射关系**：缺少任一端编码、方向或缺失目标项处理方式时，必须确认；不要把中文显示名当作编码。

### 确认清单格式

在生成 SQL 前，先用表格向用户展示所有未声明但会进入 SQL 的字段或策略；每行至少包含“字段/策略、建议默认、来源、影响、状态”。例如：

| 字段/策略 | 建议默认 | 来源 | 影响 | 状态 |
|---|---|---|---|---|
| `ENABLE` | `b'1'` | 仓库新项惯例 | 新项可被字典查询 | 可直接采用，并在交付标注 |
| `DATA_INDEX` | 当前最大有效值 + 1 | 同类型有效记录 | 下拉排序 | 可直接采用，并在交付标注 |
| `DICT_TYPE` | 不填，等待目标结构确认 | 历史脚本不一致 | 可能触发非空约束 | 必须用户/只读元数据确认 |
| `DICT_CODE` | `<用户提供或源码引用的编码>` | 业务契约 | 决定 VO 是否能取到字典 | 必须确认 |

用户未回复时，不把建议默认当成用户授权：业务编码、名称、映射和结构未知会暂停可执行 SQL，只能提供“未验证、不可直接执行”模板；明确安全的技术默认可以写入草稿，但仍在交付中标记为建议默认。

## 未声明字段的默认值

默认值必须区分“可安全推导的技术字段”和“改变业务含义的业务字段”。交付时列出每个默认值及其来源，使用“已确认 / 由模板复制 / 建议默认 / 待确认”标记。

### 可安全使用或优先推导的默认

- 有效项：`ENABLE = b'1'`；逻辑删除：`IS_DELETED = 0`；未被引用：`QUOTE = b'0'`。
- 新类型排序：当前有效类型最大 `TYPE_INDEX + 1`；无有效类型时从 `1` 开始。
- 新字典项排序：用户明确顺序优先；未给顺序时保持输入顺序；已有类型补项默认接在当前有效最大 `DATA_INDEX` 后；全新类型从 `1` 开始。
- 主键：沿用仓库人工脚本的 `COALESCE(MAX(ID), 0) + 1` / 批量递增方式；不写 `AUTO_INCREMENT`，除非目标表结构明确证明如此。
- 新建记录的 `DATA_VERSION` 建议为 `1`、`AUDIT_STATUS` 建议为 `'pending'`；若有同类型有效模板，优先复制模板中的值，包括版本和审核状态。
- `APP_ID`、`TENANT_CODE`、`LC_APP_ID`、审计归属优先从同类型有效记录复制；新类型无同类型模板时，从有效字典类型模板复制，仍无模板则列为待确认。
- SQL 默认加预检查、`START TRANSACTION` / `COMMIT` 和执行后校验；事务不能掩盖结构未验证事实。

### 不得擅自默认的字段

`DICT_CODE`、`DICT_NAME`、字典项编码、字典项名称、`DICT_TYPE`、映射方向、映射目标、是否覆盖/改名、应用租户覆盖，以及任何业务默认编码都不是通用默认。可以提出候选值，但在写可执行 SQL 前必须得到用户确认或有明确源码/已授权只读元数据依据。

## SQL 规则

### 表和字段

仓库当前使用的实际表名是 `tb_dict_type` / `tb_dict_data`（MySQL 大小写表现可能不同），不是 `tb_dict_item`。已核对的常见字段见 [字典约定](references/dict-conventions.md)。

生成 INSERT 时始终显式列名，并根据目标结构决定是否写 `DICT_TYPE`。当前项目未提交字典表 DDL，必须在授权只读核验或用户提供结构后确认 `tb_dict_type` / `tb_dict_data` 的实际列；如果表结构、必填列、主键策略、唯一约束或 `DICT_TYPE` 规则没有权威依据，输出“未验证、不可直接执行”的模板，精确列出缺失事实。

### 幂等与冲突

- `tb_dict_type.DICT_CODE` 有物理唯一约束；活动判断通常为 `IFNULL(IS_DELETED, 0) = 0`。软删除旧类型仍可能阻止同编码插入，必须预检查。
- `tb_dict_data` 没有已确认的 `(DICT_TYPE_CODE, DICT_CODE)` 物理唯一键，按 `DICT_TYPE_CODE + DICT_CODE + 活动标记` 写 `WHERE NOT EXISTS`，每个逻辑项独立保护。
- 不用无保护的多行 `VALUES` 作为唯一幂等手段；批量内联值表可以使用，但外层每项仍需防重复。
- 已存在活动项若名称、归属或排序与需求冲突，先输出冲突，不用 `ON DUPLICATE KEY UPDATE` 静默覆盖。
- 更新脚本必须带明确的 `WHERE`，并在执行前后提供限定编码的 `SELECT`；不要生成全表修正。

### 字典引用验证

如果需求来自 VO 字段，先确认源码中 `editOption` 的 `dict` 值与 SQL 的 `DICT_TYPE_CODE` 完全一致，注意大小写、驼峰和下划线。若用户要求改 `dict` 编码或字段配置，交给 `project-vo-generator` 同步 VO SQL；本 skill 只补字典数据。

## 交付检查

生成前后都执行范围收窄的文本检查和 `git diff --check`。交付说明必须分开写：

- 已交付：SQL 文件路径、字典类型/项/映射、采用的模式和默认值来源；
- 未验证：SQL 未执行、数据库写入未执行、页面/缓存未验证、仅由历史脚本推导的字段；
- 阻塞：缺失的表结构、`DICT_TYPE` 规则、应用租户模板、业务编码或映射确认；
- 与 VO 的协作：是否需要另由 `project-vo-generator` 生成实体/VO SQL，且文件未合并。

不得把 SQL 生成描述成字典已经注册、缓存已经刷新或页面已经可用。

## 参考资料

- 表、字段、依赖服务和字典引用事实：[references/dict-conventions.md](references/dict-conventions.md)
- 新类型、补项、锚点和映射的 SQL 模式：[references/dict-sql-patterns.md](references/dict-sql-patterns.md)
- 相关协作约束：[project-vo-generator/SKILL.md](../project-vo-generator/SKILL.md)、[project-vo-reader/SKILL.md](../project-vo-reader/SKILL.md)
