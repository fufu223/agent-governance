---
name: archery-workflow
description: 将已准备好的 SQL 文件在 Archery 上预检、创建审核工单，或按原文查回工单。适用于用户要求 Archery 提单，或项目已明确约定生成 SQL 后向指定目标自动提单时。
---

# Archery 工单

从当前交付任务取得 SQL 文件、目标资源组、实例和数据库。项目使用 SQL 版本包时，按 `SQL交付清单.md` 的实际顺序选取本次可执行文件，完成项目要求的 `sql-check`。只生成 SQL 的任务按项目原有约定交付。创建工单需要本次用户指令，或项目负责人明确启用的自动提单约定，且授权覆盖本次目标。生产目标要有明确授权。

## 项目和个人配置

项目负责人可在 `.agents/governance/project.yml` 的 `project.archery.targets.test` 配置本项目日常提单默认使用的测试目标。示例中的名称须替换为 Archery 的真实名称。

```yaml
project:
  archery:
    targets:
      test:
        auto_submit: false
        group: 资源组名称
        instance: 测试实例名称
        database: 目标库名
        backup: true
```

用户只说“提交这个 SQL”时，按以下顺序确定目标：

1. 优先使用用户为本次任务明确指定的目标，包括本次对话中对同一项目、同一任务已确认的目标。用户只指定环境或实例时，可用该项目与之相符的唯一配置补齐资源组、实例、库名及备份选项。
2. 用户省略目标时，用项目治理入口 `entry.ps1 get -Path project.archery.targets.test` 读取默认测试目标。默认配置完整、与本次文件和指令一致时直接预检、提单。生产提单须有明确的生产目标及授权。
3. 缺少配置、同一环境有多个候选或信息冲突时，一次询问尚未明确的目标信息。SQL 表名、账号可见的实例和其他项目的历史工单不能确定本次归属。

`auto_submit` 只控制生成 SQL 后是否主动提单。值为 `false` 时，用户明确说“提交”仍可按上述规则提单。只生成 SQL 时按项目约定交付。

站点地址 `ARCHERY_URL` 和个人用户名 `ARCHERY_USERNAME` 来自用户环境。交互终端会隐藏输入密码，无交互运行时由本机凭据工具向进程注入 `ARCHERY_PASSWORD`。不要把密码写进项目、命令行、聊天或日志。旧内网 HTTP 部署需要使用者在自己的环境中设置 `ARCHERY_ALLOW_HTTP=1`，这会允许明文传输凭据和 SQL。脚本支持 Archery 表单登录，遇到二次认证请使用站点的交互流程。

## 调用

从本 Skill 目录运行以下脚本，或使用脚本的绝对路径。需要 Python 3.8+ 标准库。每次传入一个已核实的 UTF-8 `.sql` 文件。下例的备份选择需与实际目标配置一致。

```powershell
python scripts/workflow.py check --sql <文件> --group <资源组> --instance <实例> --database <库名>
python scripts/workflow.py submit --sql <文件> --group <资源组> --instance <实例> --database <库名> --environment <环境> --application-name <应用名> --title <业务变更说明> --backup yes
python scripts/workflow.py find --sql <文件> --group <资源组> --instance <实例> --database <库名> --environment <环境> --application-name <应用名> --title <业务变更说明>
```

- `check` 仅预检。`submit` 在同一会话中核实可见目标并预检同一份 SQL，预检通过后创建工单。错误须处理；已有警告时展示具体信息，接受该警告后可传 `--accept-warnings`。可按上线要求传 `--demand-url` 及一对 `--start`、`--end` 参数。
- `submit` 标题统一为 `【archery-workflow-skill】【环境】应用名 业务变更说明`，必须传入 `--environment` 与 `--application-name`。环境取本次已确认的目标环境（如测试、预生产、生产），不得根据库名、实例名猜测；应用名读取目标项目对应配置中 `spring.application.name` 的实际值，需解析环境覆盖或占位符，不得以仓库名替代。信息不明确时先补齐，不能用占位值提交。
- 例如已确认环境为“测试”、应用名为 `my-app`、业务变更为“订单模块补充状态字典”时，传 `--environment 测试 --application-name my-app --title "订单模块补充状态字典"`，实际标题为 `【archery-workflow-skill】【测试】my-app 订单模块补充状态字典`；预生产同理替换为已确认的环境与应用名。已传与参数一致的完整标题时不重复添加，环境或应用名冲突时停止。标识只说明提交来源，不代表已审核或执行通过，SQL 原文保持不变。
- `find --title` 搭配与提交时相同的 `--environment`、`--application-name`，按完整标题匹配；也可不传这两个参数，直接传完整标题精确查回。查历史工单时，不传这两个参数、传旧业务标题，可兼容无标识和仅有来源标识的旧标题。候选输出包含实际标题。`find --workflow-id` 无需环境、应用名或标题，仍按工单号核对。
- `submit` 取得工单号后直接打开该号的详情，核对资源组、实例、数据库和 SQL 原文，一次返回链接与平台当前状态。详情暂时不可读或内容有差异时保留工单号，仅以 `find --workflow-id <工单号>` 配合原 `--sql`、`--group`、`--instance`、`--database` 复核。
- 批量提交按清单顺序逐文件提单，保留已取得的工单号。创建结果缺少工单号时，才用 `find --title` 按目标和原文查找，核对发起人、时间与状态后再决定是否重提。审核和执行由平台流程安排。

Skill 仅实现工单预检、创建和查回。各账号允许申请哪些资源组、实例，以及谁能审批和执行，统一在 Archery 配置。项目默认值和本地脚本可由有工作区权限的人修改，不承担访问控制职责。
