# FastSun 菜单约定

生成前仍须按当前库核对已有 `MENU_CODE`；父级未指定时不要查库也能写顶级菜单。

## 表

- 表：`TB_SYSTEM_MENU`
- VO：`menu`，服务：`ucenter`
- 实体：`com.fastsun.platform.core.user.domain.entity.Menu`，继承 `BaseEntity`（**不是** `BaseAuditEntity`）
- **没有** `CREATE_ID` / `CREATE_USER` / `CREATE_TIME` / `UPDATE_*`
- 公共列：`ID`、`APP_ID`、`TENANT_CODE`、`IS_DELETED`、`DATA_VERSION`、`AUDIT_STATUS`
- 角色授权表：`TB_ROLE_MENU`（本 skill 默认不写）

登录后前端走 `GET /ucenter/frame/findMenu`。侧栏与路由只消费这次列表。

## 列

| Java | 列 | 说明 |
|---|---|---|
| menuCode | MENU_CODE | 等于 VO 编码 |
| menuName | MENU_NAME | 等于 VO 名称（中文别名） |
| parentId | PARENT_ID | 未指定父级时为 `0` |
| sort | MENU_SORT | 默认 `0` |
| icon | MENU_ICON | 默认 `''` |
| isAdmin | IS_ADMIN | 默认 `1` |
| isPlatform | IS_PLATFORM | 默认 `1` |
| procKey | PROCESS_KEY | 业务需要工作流才填，否则 `''` |
| externalink | EXTERNAL_LINK | 默认 `''` |
| link | UI_LINK | `views/<VO编码>` |
| viewOption | VIEW_OPTION | 见基础模板 |
| routePath | VIEW_PATH | 通用模板默认 `''` |
| type | MENU_TYPE | `0` 菜单，`1` 权限点 |
| renderType | RENDER_TYPE | `'0'` 通用模板 |
| buttonEnable | BUTTON_ENABLE | 离线 SQL 用 `0`（权限点已手写） |
| uri | MENU_URI | 菜单留空；权限点见下 |
| method | REQUEST_METHOD | 默认 `''` |
| viewClass | VIEW_CLASS | 默认 `NULL` |
| actionCode | ACTION_CODE | 菜单留空 |
| appMenu | APP_MENU | 默认 `0` |
| show | IS_SHOW | 默认 `1` |
| pageId | PAGE_ID | 默认 `NULL` |
| openLog | OPEN_LOG | 默认 `0` |

## 模板类型

| RENDER_TYPE | 含义 |
|---|---|
| `0` | 通用模板（默认） |
| `1` | iframe 跳转 |
| `2` | iframe 内嵌 |
| `3` | 低代码（需 `pageId`） |
| `4` | 本地文件（`VIEW_PATH` 为 `src/views/` 之后的路径） |
| `5` | 下拉树（文档有，本仓库 admin 生成器未单独处理） |

本仓库 `app/admin/src/router/generator-router.ts` 按 `routePath` 分流；框架升级 SQL 的通用页 `VIEW_PATH` 为空。默认与框架升级 SQL 一致：`RENDER_TYPE='0'` 且 `VIEW_PATH=''`。

通用页内部（`views/common/index.vue`）在 `VIEW_PATH` 为空时回退 `DataGridView`。

侧栏：`show && type===0 && !appMenu`，点击 `/${link}`。路由 `name=menuCode`，生成式组件读 `meta.item.viewOption.voName`。

## 默认权限点

与 `MenuServiceImpl` 内置 `funcs` 一致。`%s` 替换为 VO 编码（即 `MENU_CODE`）。子行 `MENU_TYPE=1`，`PARENT_ID` 为菜单 ID，`IS_ADMIN=0`，`APP_MENU=0`。

| MENU_CODE | MENU_NAME | MENU_URI |
|---|---|---|
| btnNew | 新增 | `/%s/save,/%s/saveAttach` |
| btnView | 查看 | `/%s/edit/**` |
| btnEdit | 修改 | `/%s/save,/%s/edit/**` |
| btnDelete | 删除 | `/%s/delete` |

框架在 `type=0` 且 `buttonEnable=true` 时会再插一遍。离线 SQL 已手写这 4 条时必须 `BUTTON_ENABLE=0`。

## VIEW_OPTION 基础模板

```json
{
  "voName": "<VO编码>",
  "actionBar": { "visible": true, "props": {} },
  "queryBar": { "visible": true, "props": {} },
  "dataGrid": { "visible": true, "props": {} },
  "formView": { "visible": true, "props": { "children": {} } }
}
```

不要加自定义按钮、树表、分页等扩展，除非用户要求。
