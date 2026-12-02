---
name: project-framework-contract
description: 修改 FastSun MIS Service、Controller、实体持久化或明细保存时使用；先核对框架入口、审计字段、事务和 Transient 子表机制，避免直接 Repository.save 破坏平台行为。
metadata:
  short-description: 约束 FastSun 框架保存链和审计机制
---

# FastSun 框架契约

在生成或修改 Java 持久化代码前，先读取后端仓 `.agents/governance/project.yml` 的 `framework`（若从同工作区前端仓发起，先通过 `entry.ps1 peer` 定位后端仓），再阅读一个相近 Service/Controller 的真实实现并把后端代码改在后端仓。没有证据时不要凭 Spring Data/JPA 常识替换框架入口。

## 默认保存路径

- 通用 CRUD 默认继承 `AbstractFastsunDtoService`，通过框架的 `super.insert` / `super.update` 处理 DTO、实体转换和平台审计字段。
- `AbstractDTOCRUDController` 的新增/修改分发可能落到 `insert` / `update`，不能看到一个同名 `save` 就假设会被调用；先追踪真实调用链。
- 直接调用 `Repository.save` / `saveAll` 只适用于明确的领域写入。必须确认并显式执行项目配置的审计填充（当前项目为 `UserUtil.fillAudit`），并确认事务边界。

## 明细和事务

- `@Transient` 集合不会自动加载或持久化；读取要显式查询/映射，写入要显式保存、全量替换、差异同步或删除。
- `relationExpress`、父 DTO 列表类型、子 DTO 类型、`getDetails()` Repository 键和 Service 保存逻辑必须四处一致。
- `CascadeType.REMOVE` 不能证明新增/更新会级联；不要把删除级联当成完整持久化证据。
- 跨父子表写入、状态转换、并发唯一键和批量答案写入必须确认 `@Transactional` 范围以及失败回滚行为。

## 交付检查

报告采用的框架入口、审计字段来源、子表保存路径、事务边界和验证结果。编译通过只证明代码可编译，不证明审计字段和子表已经实际入库；没有运行时/数据库证据时必须标注未验证。
