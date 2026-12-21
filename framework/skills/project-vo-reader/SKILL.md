---
name: project-vo-reader
description: 查询本仓库 FastSun VO 注册信息、复制模型、字段清单以及物理表结构（information_schema）时使用。通过只读脚本查 tb_view_metadata/tb_view_column 与物理表列/索引基线，避免通读 Base*Dto、拉取完整 EDIT_OPETION 或凭经验猜表列名。不生成、不执行任何写入 SQL。
metadata:
  short-description: 只读查询 VO 源模型、复制视图、字段与物理表结构
---

# 项目 VO 只读查询

当用户要看某个 VO 有哪些复制模型、字段是否已注册、列标签/编辑类型/显隐，或要先列出再生成 VO SQL 时使用此 skill。目标是用短表回答问题，而不是把 DTO 源码和完整 `EDIT_OPETION` 读进上下文。

写实体、改 Java、生成或更新 VO 注册 SQL 时，改用 `project-vo-generator`。本 skill 只读库，不写库，不代替 SQL 交付。

## 必做

1. 先跑 [scripts/query-vo.ps1](scripts/query-vo.ps1)，不要现场写 JDBC、不要为了查询字段通读 `backend/single/src/main/java/com/fastsun/platform/dto/*Dto.java`。
2. 复制模型以库为准：`tb_view_metadata.REAL_TAG` / `REAL_CODE`。Java 里的 `realTag` 经常是 `0`，不能当复制关系。
3. 默认只取短列：`VIEW_CODE`、`ENTITY_PROPERTY`、`COLUMN_LABEL`、`COLUMN_FIELD`、`EDIT_TYPE`、显隐/只读/必填、`COLUMN_INDEX`。
4. 只有改查找、字典、显隐条件或 `editOption` 时，才对**指定字段**加 `-IncludeEditOption`。
5. 用户要更新某个 VO 时，必须先跑 `-Mode family`，把源模型和全部复制视图列入更新范围后再动手。
6. 凡是要对 VO 元数据表（`tb_view_metadata`/`tb_view_column`）或任意业务表生成 `INSERT`/`UPDATE`/`ALTER` SQL，**必须先跑 `-Mode schema -Tables <表清单>`** 核对真实物理列名、类型、排序规则与索引，严禁凭记忆或旧脚本猜测列名（例如 `tb_view_column` 不含 `CREATE_*/UPDATE_*` 审计列）。

## 禁止

- 为了「看看字段」去 `Get-Content` 整个 DTO。
- `SELECT *` 或默认带回 `EDIT_OPETION`。
- 把数据源 URL、账号、密码写进回复或 SQL 文件。
- 对 `tb_view_metadata` / `tb_view_column` 做 INSERT/UPDATE/DELETE。

## 命令

在仓库根目录执行（同工作区下从前端仓发起时，先通过 `entry.ps1 peer` 获取后端仓路径，直接调用 `<后端仓>/.agents/skills/project-vo-reader/scripts/query-vo.ps1` 并默认在后端仓解析配置；若显式传 `-BootstrapPath` 也只指向后端仓路径，禁止将数据库配置复制到前端仓）。当前仓库采用多模块布局，业务后端模块为 `backend/single`。脚本会先检查根目录，再检查一层和二层模块目录中的 `src/main/resources`；因此会自动发现 `backend/single/src/main/resources`。如果发现多个资源目录，必须显式传入 `-BootstrapPath`，避免读取错误模块。配置默认按 `bootstrap.yml`、其中 `spring.profiles.active` 指定的 `bootstrap-<profile>.yml`，再由 `bootstrap-local.yml` 覆盖；若显式传入 `-BootstrapPath`，则只读取该文件。配置文件按属性合并，优先级为 profile 文件高于基础文件，local 文件高于前两者。脚本从合并后的 `spring.datasource` 读取连接，失败时短报错误，不输出连接串、账号或密码。

未显式传入 `-AppId` 时，脚本按以下顺序确定 VO 查询的 `APP_ID`：先读取合并配置中的 `fastsun.platform.master.tenant`，再回退到 `spring.application.name`。这两个字段都是项目配置来源，不使用目录名、artifactId、Nacos group 或其他字段猜测。应用标识缺失、为空或仍是 `${...}` 占位符时，脚本会停止并提示确认。若数据库 VO 的 `APP_ID` 与上述配置不同，先由用户确认，再显式传入 `-AppId <confirmed-app-id>`。

源模型及其复制：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode family -ViewCode myContract
```

如果目标库确认使用的 `APP_ID` 与项目配置不同，显式覆盖应用标识；例如本仓库的配置优先解析为 `ex` 时可写：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode family -ViewCode myContract -AppId ex
```

显式指定单个配置文件时：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode family -ViewCode myContract -BootstrapPath backend/single/src/main/resources/bootstrap-v205.yml -AppId ex
```

某 VO 的字段清单（不含 editOption）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode columns -ViewCode myContract
```

源模型加全部复制视图的字段：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode columns -ViewCode myContract -IncludeCopies
```

指定字段；需要完整配置时再加 `-IncludeEditOption`：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode fields -ViewCode myContract -Properties contractSignatory,fpRequireClass,thirdPartyId
```

查询物理表真实结构（表排序规则、完整列清单、类型、可空、默认值、列排序规则及索引；无需 `-ViewCode` / `-AppId`）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/project-vo-reader/scripts/query-vo.ps1 -Mode schema -Tables tb_view_metadata,tb_view_column,tb_question
```

## 读完脚本输出后

- 回答复制关系：用 `family` 的 `kind=source|copy`。
- 回答字段是否存在：用 `columns`/`fields` 的 `ENTITY_PROPERTY`。
- 编写任何 DDL/DML/VO SQL 前：以 `schema` 输出的真实物理列名、类型（尤其 `bit(1)`）、排序规则和索引为唯一依据；输出 `# missing_tables=...` 时立即停止并反馈，不得猜测。
- 仍缺信息时，只读对应 Java 字段或单个 `@FastsunColumn`，不要整文件加载。
- 连库失败时停止猜测注册表内容，改用未验证模板，并说明缺的是库里的 VO 记录，不是源码。
