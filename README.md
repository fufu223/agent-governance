# Agent Governance Framework

![Node.js](https://img.shields.io/badge/Node.js-%3E%3D18-339933)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE)
![版本](https://img.shields.io/badge/version-1.4.0-FB7299)
![分发](https://img.shields.io/badge/registry-GitHub%20Packages-181717)

面向团队业务项目的 Agent 工程治理框架。通过一套 npm 包，将项目规则、技能、SQL 检查与 Git 提交检查接入已有仓库，让 AI 从读取业务资料到生成变更、整理交付，都有可追溯的依据和可执行的校验。

项目提供初始化 CLI 和治理载荷。AI 助手读取项目的 `AGENTS.md` 与技能入口，PowerShell 脚本执行检查；涉及 Archery 的工单操作，需要另行配置账号、环境与授权。

![治理框架执行流程](https://raw.githubusercontent.com/fufu223/agent-governance/main/assets/%E6%B2%BB%E7%90%86%E6%A1%86%E6%9E%B6%E6%89%A7%E8%A1%8C%E6%B5%81%E7%A8%8B.png)

## 功能特性

### 项目接入与版本管理

- `init` 创建项目入口、治理配置、版本锁定和 Git hook 模板，保留已有文件。
- `enable` 初始化并配置当前仓库的 `core.hooksPath` 与中文提交模板。
- `doctor` 检查框架版本、模块索引、文档跟踪、核心完整性及适用的对端仓库配置。
- `sync` 在升级依赖后刷新项目版本声明与框架锁定。

### 规则与交付检查

- 分层配置合并：框架默认规则、项目配置和本地配置共同形成生效策略，可查询来源。
- 模块索引：按任务描述定位业务模块和文档入口。
- SQL 静态检查：核对基线头、字符集、排序规则与命名等项目约定。
- Git 提交检查：通过 hook 校验变更范围、提交信息及项目策略。

### 业务技能与团队协作

- 内置 9 个技能，覆盖字段查询与生成、字典、菜单、SQL、文档治理、框架契约、Archery 工单和图示。
- 项目自定义技能放在 `.agents/custom/skills/`，与框架载荷分别维护。
- 支持前后端分仓，通过 `peer` 配置定位对端仓库和契约资料。

技能描述助手的处理方法；本地脚本和外部平台分别负责实际检查及审批。运行环境不会因为安装此包自动获得数据库或工单平台权限。

## 架构

![治理框架架构：公共框架层、项目层与执行层的职责边界](https://raw.githubusercontent.com/fufu223/agent-governance/main/assets/governance-architecture.png)

| 组件 | 职责 | 维护位置 |
| --- | --- | --- |
| CLI | 初始化、启用、自检与版本同步 | `bin/` |
| 治理核心 | 配置合并、模块解析、SQL 与 Git 检查 | `framework/core/` |
| 技能载荷 | 各类任务的方法、脚本和参考资料 | `framework/skills/` |
| 初始化模板 | 项目入口、配置和提交模板 | `templates/`、`framework/templates/` |
| 业务项目 | 自有模块索引、业务文档和本地配置 | 消费项目的 `.agents/` 与 `docs/` |

本仓库直接维护 `framework/`，克隆和打包无需依赖其他业务仓库。运行时配置及完整目录说明见[架构设计说明](https://github.com/fufu223/agent-governance/blob/main/docs/%E6%9E%B6%E6%9E%84%E8%AE%BE%E8%AE%A1%E8%AF%B4%E6%98%8E.md)。

## 环境要求

| 依赖 | 要求 | 说明 |
| --- | --- | --- |
| Node.js | ≥ 18 | 运行 CLI |
| npm | ≥ 8 | 安装、打包与分发 |
| PowerShell | 5.1 或 7+ | Windows 可用 Windows PowerShell；Linux/macOS 需安装 `pwsh` |
| Git | ≥ 2.20 | 支持 `core.hooksPath` |
| GitHub Packages 凭据 | 安装已发布包时需要 | Classic PAT 需 `read:packages` 及对应包访问权限 |

跨平台使用仍需验证项目自身脚本、业务技能及外部依赖；当前仓库验证优先覆盖 Windows 环境。

## 快速开始

### 从源码安装（无需预先发布 npm 包）

先克隆并打包本项目：

```powershell
git clone https://github.com/fufu223/agent-governance.git
cd agent-governance
npm pack --pack-destination ..
```

在需要接入的业务仓库根目录安装生成的包：

```powershell
npm install --save-dev /path/to/fufu223-agent-governance-framework-1.4.0.tgz
npx agent-governance init
npx agent-governance enable
npx agent-governance doctor
```

将示例路径替换为实际压缩包路径。`enable` 会设置当前仓库 Git 配置；先检查仓库已有 hook，避免切换路径后遗漏其他检查。`doctor` 可能提示待补充的模块、文档或分仓配置，按项目实际情况配置后重跑。

### 从 GitHub Packages 安装

适用于对应版本已经发布、且当前账号具备包访问权限的场景。源码仓库创建与 Packages 发布是两个独立操作。

```powershell
npm config set @fufu223:registry https://npm.pkg.github.com
npm config set //npm.pkg.github.com/:_authToken <PAT>
npm whoami --registry=https://npm.pkg.github.com
npm install --save-dev @fufu223/agent-governance-framework
npx agent-governance init
npx agent-governance enable
npx agent-governance doctor
```

凭据配置在用户级 npm 配置中，不应写入项目或提交。完整接入流程见[安装与维护指南](https://github.com/fufu223/agent-governance/blob/main/docs/%E5%AE%89%E8%A3%85%E4%B8%8E%E7%BB%B4%E6%8A%A4.md)。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `npx agent-governance init` | 创建缺失的项目治理文件 |
| `npx agent-governance enable` | 初始化并配置当前仓库 hook 与提交模板 |
| `npx agent-governance doctor` | 运行项目自检 |
| `npx agent-governance framework status` | 查看框架来源、声明版本和实际版本 |
| `npx agent-governance sync` | 同步版本声明与锁定文件 |
| `npx agent-governance framework sync` | 刷新框架锁定文件 |
| `npx agent-governance version` | 查看 CLI 版本 |
| `npx agent-governance help` | 查看用法 |

CLI 支持 `--target <目录>` 指定目标项目。治理入口子命令和初始化选项见[命令参考](https://github.com/fufu223/agent-governance/blob/main/docs/%E6%9E%B6%E6%9E%84%E8%AE%BE%E8%AE%A1%E8%AF%B4%E6%98%8E.md#1-%E5%91%BD%E4%BB%A4%E5%8F%82%E8%80%83)。

## 使用示例

在完成接入、且 AI 助手已读取项目入口的业务仓库中，可以这样开始：

> 帮我查一下“检查单”页面有哪些字段，列出中文名、必填项和资料出处。

> 给“检查单”增加可留空的“复查日期”，先核对现有实现，再准备代码、数据库变更和验证步骤。

> 检查这次变更是否符合项目规则，整理验证结果、待办和交付文件。

具体技能入口、前置条件和交付示例见[使用说明](https://github.com/fufu223/agent-governance/blob/main/docs/%E4%BD%BF%E7%94%A8%E8%AF%B4%E6%98%8E.md)。

## 文档导航

| 文档 | 适合谁 | 内容 |
| --- | --- | --- |
| [使用说明](https://github.com/fufu223/agent-governance/blob/main/docs/%E4%BD%BF%E7%94%A8%E8%AF%B4%E6%98%8E.md) | 日常使用者 | 中文任务示例、9 个技能、交付判断与使用边界 |
| [安装与维护](https://github.com/fufu223/agent-governance/blob/main/docs/%E5%AE%89%E8%A3%85%E4%B8%8E%E7%BB%B4%E6%8A%A4.md) | 项目接入维护者 | 源码安装、Packages 安装、升级、卸载与排查 |
| [架构设计说明](https://github.com/fufu223/agent-governance/blob/main/docs/%E6%9E%B6%E6%9E%84%E8%AE%BE%E8%AE%A1%E8%AF%B4%E6%98%8E.md) | 框架维护者 | 命令、配置、目录、检查机制与扩展 |
| [已知限制](https://github.com/fufu223/agent-governance/blob/main/docs/%E5%B7%B2%E7%9F%A5%E9%99%90%E5%88%B6.md) | 使用者与维护者 | 技能额外依赖、VO 路径迁移及验证边界 |
| [贡献指南](CONTRIBUTING.md) | 贡献者 | 修改范围、验证与提交要求 |
| [变更记录](CHANGELOG.md) | 版本维护者 | 独立仓库整理内容 |

## 开发与验证

```powershell
npm run prepare
node bin/agent-governance.js help
node bin/agent-governance.js version
npm pack --dry-run
```

`prepare` 和 `prepack` 校验框架载荷、技能入口和版本一致性；不生成业务项目文件。提交前还需在临时 Git 仓库验证安装、初始化、自检和重复初始化，具体步骤见[贡献指南](CONTRIBUTING.md)。

## 分发与许可

当前项目按团队内部私有仓库维护，主项目标记为 `UNLICENSED`，未授予通用开源许可。随包第三方组件保留各自的许可证和声明，详见[第三方说明](THIRD_PARTY_NOTICES.md)。

文档组织参考 [AI Orchestrator](https://github.com/fufu223/ai-orchestrator) 的项目首页结构；功能、命令和安装方式以本项目实际实现为准。
