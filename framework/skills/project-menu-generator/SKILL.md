---
name: project-menu-generator
description: 为本仓库 FastSun 侧栏生成 TB_SYSTEM_MENU 菜单创建 SQL（含框架默认权限点）。用户说创建菜单、挂菜单、菜单 SQL、通用模板页、按钮权限、新 VO 要进侧栏时使用。只写 SQL 文件供手工执行，绝不执行、不连库写入、不改前端。
metadata:
  short-description: 生成 FastSun 菜单与默认权限点 SQL
---

# 项目菜单生成器

当用户要给 VO 建侧栏菜单、补按钮权限点或写菜单初始化 SQL 时使用。只交付 `TB_SYSTEM_MENU` 的创建 SQL。不执行 SQL，不写 Java，不改前端路由，默认不写 `TB_ROLE_MENU`。

本 skill 依赖 `project-document-governance` 和 `project-sql-governance`：先解析模块和 SSOT，菜单 SQL 使用版本包、只读结构基线和 `AGENT-SQL-BASELINE` 头部，不凭经验混用字符集或排序规则。
在同工作区双仓协同时（如从前端仓发起），先通过 `entry.ps1 peer` 定位后端仓，从后端仓读取 `APP_ID`/`TENANT_CODE`（`backend/single/src/main/resources/bootstrap*.yml`）与模块索引，并将菜单 SQL 及 `SQL交付清单.md` 更新统一写入**后端仓**。

生成前读 [菜单约定](references/menu-conventions.md)。

## 必做

1. 用户没说「挂到某某菜单下」时，菜单为顶级：`PARENT_ID = 0`。不要为此再问用户。
2. 默认通用模板：`RENDER_TYPE='0'`，`VIEW_PATH=''`。
3. `MENU_NAME` = VO 名称（中文别名）；`MENU_CODE` = VO 编码；`UI_LINK` = `views/<VO编码>`。
4. 每条 `MENU_TYPE=0` 的菜单必须带框架默认 4 个权限点（`btnNew` / `btnView` / `btnEdit` / `btnDelete`），`BUTTON_ENABLE=0`。
5. 新 SQL 统一放到后端仓 `docs/<对应文档模块目录>/sql/<change_id>/Vn/`（若从前端仓调用，先通过 `entry.ps1 peer` 定位后端仓），一版一记录；`<change_id>` 目录与 `.sql` 文件名必须使用中文命名，不允许使用英文单词（`Vn`、日期与 `SQL`/`VO` 缩写除外）；旧的平铺文件不迁移。只供手工执行。
6. 用 `INSERT ... SELECT ... WHERE NOT EXISTS` 按 `(APP_ID, MENU_CODE)` 跳过已有未删除菜单；权限点按 `(APP_ID, MENU_CODE, PARENT_ID)` 跳过。
7. 不写创建人、创建时间。表上没有这些列。

## 禁止

- 执行 SQL，或把连接串/密码写进文件和回复。
- 用户未要求时写 `TB_ROLE_MENU`、本地 vue、低代码 `pageId`、iframe。
- 把菜单 SQL 和 VO 注册 SQL 混在一个文件。
- 为明细 VO（父 DTO 里 `editType=details` 的子表）单独建侧栏菜单，除非用户明确要求。

## 默认值（用户未指定时）

| 项 | 值 |
|---|---|
| PARENT_ID | `0`（顶级） |
| MENU_TYPE | `0` |
| RENDER_TYPE | `'0'` |
| VIEW_PATH | `''` |
| IS_ADMIN | `1` |
| IS_PLATFORM | `1` |
| IS_SHOW | `1` |
| APP_MENU | `0` |
| BUTTON_ENABLE | `0` |
| OPEN_LOG | `0` |
| PAGE_ID | `NULL` |
| MENU_SORT | `0` |
| PROCESS_KEY | `''`；仅当业务明确需要工作流且用户或现有配置给出 key 时才填 |
| APP_ID / TENANT_CODE | `ex`（来自 `backend/single/src/main/resources/bootstrap*.yml` 的 `fastsun.platform.master.tenant`） |
| IS_DELETED | `0` |
| DATA_VERSION | `1` |
| AUDIT_STATUS | `'pending'` |
| ID | `UUID_SHORT()` |
| MENU_ICON / ACTION_CODE / EXTERNAL_LINK / REQUEST_METHOD | `''` |

`VIEW_OPTION` 只配 VO 和四个组件基础属性：

```json
{"voName":"<VO编码>","actionBar":{"visible":true,"props":{}},"queryBar":{"visible":true,"props":{}},"dataGrid":{"visible":true,"props":{}},"formView":{"visible":true,"props":{"children":{}}}}
```

写入 SQL 时把 JSON 里的单引号写成 `''`。

## 权限点

父菜单插入后取 `@menu_id`，再插 4 行。`%s` = 该菜单 `MENU_CODE`。子行：`MENU_TYPE=1`，`IS_SHOW=1`，`IS_ADMIN=0`，`IS_PLATFORM=0`，`RENDER_TYPE` 可空，`VIEW_OPTION` 空。

| 编码 | 名称 | MENU_URI |
|---|---|---|
| btnNew | 新增 | `/%s/save,/%s/saveAttach` |
| btnView | 查看 | `/%s/edit/**` |
| btnEdit | 修改 | `/%s/save,/%s/edit/**` |
| btnDelete | 删除 | `/%s/delete` |

## 用户指定了父级时

用名称或编码查库得到 `ID` 再写 `PARENT_ID`。查不到就把 `@parent_id` 留作变量并在文件头注明，不要猜数字。

## SQL 骨架

```sql
-- 仅供审核和手工执行，Agent 不执行。
SET NAMES utf8mb4;
SET @app_id = 'ex';
SET @tenant_code = 'ex';
SET @parent_id = 0;
SET @vo_code = '<VO编码>';
SET @vo_name = '<VO名称>';

START TRANSACTION;

INSERT INTO TB_SYSTEM_MENU (
    ID, MENU_CODE, MENU_NAME, PARENT_ID, MENU_SORT, MENU_ICON,
    IS_ADMIN, PROCESS_KEY, EXTERNAL_LINK, UI_LINK, VIEW_OPTION, VIEW_PATH,
    MENU_TYPE, RENDER_TYPE, BUTTON_ENABLE, MENU_URI, REQUEST_METHOD, VIEW_CLASS,
    ACTION_CODE, APP_MENU, IS_PLATFORM, IS_SHOW, PAGE_ID, OPEN_LOG,
    APP_ID, IS_DELETED, TENANT_CODE, DATA_VERSION, AUDIT_STATUS
)
SELECT
    UUID_SHORT(), @vo_code, @vo_name, @parent_id, 0, '',
    1, '', '', CONCAT('views/', @vo_code),
    CONCAT('{"voName":"', @vo_code, '","actionBar":{"visible":true,"props":{}},"queryBar":{"visible":true,"props":{}},"dataGrid":{"visible":true,"props":{}},"formView":{"visible":true,"props":{"children":{}}}}'),
    '', 0, '0', 0, '', '', NULL,
    '', 0, 1, 1, NULL, 0,
    @app_id, 0, @tenant_code, 1, 'pending'
WHERE NOT EXISTS (
    SELECT 1 FROM TB_SYSTEM_MENU
    WHERE APP_ID = @app_id AND MENU_CODE = @vo_code AND IFNULL(IS_DELETED, 0) = 0
);

SET @menu_id = (
    SELECT ID FROM TB_SYSTEM_MENU
    WHERE APP_ID = @app_id AND MENU_CODE = @vo_code AND IFNULL(IS_DELETED, 0) = 0
    LIMIT 1
);

-- 对 btnNew/btnView/btnEdit/btnDelete 各写一条同样结构的 INSERT，PARENT_ID=@menu_id，MENU_TYPE=1。

COMMIT;
```

## 交付说明

- 已交付：SQL 路径、菜单编码、是否顶级、是否含 4 个权限点。
- 未验证：未执行 SQL；未授权角色则侧栏仍可能看不到。
- 流程 key：未分析出工作流需求则保持空，不要编 template code。
