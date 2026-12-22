# 贡献指南

## 修改入口

- CLI 行为：`bin/agent-governance.js`。
- 治理校验：`framework/core/`。
- 技能：`framework/skills/<名称>/`，保留 `SKILL.md` 与相关脚本、声明。
- 初始化文件：`templates/project/` 与 `framework/templates/`。
- 用户可见行为变化：同步更新首页及相关文档。

本独立仓库直接维护框架载荷，不从父级业务仓库自动复制，避免打包时受所在目录影响。新增项目约定应通过配置表达；不要把具体客户、数据库、账号或机器路径写成通用默认值。

## 提交前验证

```powershell
node --check bin/agent-governance.js
node --check scripts/build-framework.mjs
npm run prepare
npm run check:links
node bin/agent-governance.js help
node bin/agent-governance.js version
npm pack --dry-run
```

在临时目录创建 Git 仓库，用 `npm pack` 生成的包执行安装验证：

```powershell
git init
npm init -y
npm install --save-dev /path/to/fufu223-agent-governance-framework-1.4.0.tgz
npx agent-governance init
npx agent-governance init
npx agent-governance enable
npx agent-governance framework status
npx agent-governance doctor
npx agent-governance sync
```

确认重复初始化保留已有内容，版本同步一致，hook 配置仅作用于临时仓。自检失败时区分初始化模板缺陷和业务配置缺失，并记录实际命令、退出码及结论。修改 SQL、策略或 hook 行为时，还需验证对应成功与失败场景。

`framework/skills/archify/` 保留上游运行文件、许可证与部分测试材料；其开发脚本可能依赖未随包分发的上游目录。根目录验证不代表上游全部测试已运行。新增第三方组件需核对来源、许可证及运行依赖。

## 版本和分发

保持以下三个版本一致：`package.json`、`framework/core/VERSION`、`framework/framework.yml`。更新变更记录后先打包并验证安装，再通过具有相应权限的账号执行 `npm publish`。

本仓库为团队内部维护项目。不要提交 `.npmrc`、令牌、本地环境配置、安装目录或历史发布压缩包。第三方许可证和声明必须保留。

提交说明描述具体问题、修改后行为和验证结果。缺少环境或外部服务验证时，应明确标注范围。
