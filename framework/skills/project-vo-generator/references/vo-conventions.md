# FastSun MIS VO/模型约定

本参考记录创建此 skill 时已核对的仓库模式，用于导航，不能替代对当前源码的检查。始终从最相近的现有模型开始；源码发生变化时，以最新源码重新决定实现方式。

当前仓库的业务 Java 模块根为 `backend/single`；以下源码路径均相对仓库根目录书写。生成的 SQL 和业务文档仍放在仓库根目录的 `docs/<对应文档模块目录>/` 下，并遵守当前 `.gitignore` 与治理策略。

## 术语和模型类型

仓库中“VO”存在几种相关含义：

- 可持久化模型通常是 JPA 实体加 FastSun DTO。DTO 元数据驱动表格、表单和查询控件，许多文件通过 `voName` 把 UI 模型称为 `vo`。
- 明细 VO 是嵌套在父 DTO 中的 DTO 列表，通常包含 `editType="details"`、`relationExpress` 和 `@LinkField`。
- 只读查询模型通过 `@FastsunMeta` 配置自定义 SQL，Service/Controller 经常绑定 `BaseEntity`。
- 纯响应对象可放在 `backend/single/src/main/java/com/fastsun/platform/response`，不会自动参与 FastSun CRUD 元数据。

不要为同一需求同时生成四种模型。根据需求中的持久化和 API 行为选择对应类型。

## 标准持久化 CRUD 结构

创建普通表驱动模型时，组合阅读当前仓库的完整参考模型 `Topic`：

- `backend/single/src/main/java/com/fastsun/platform/domain/entity/Topic.java`
- `backend/single/src/main/java/com/fastsun/platform/dto/TopicDto.java`
- `backend/single/src/main/java/com/fastsun/platform/mapper/TopicMapper.java`
- `backend/single/src/main/java/com/fastsun/platform/mapper/TopicMapperImpl.java`
- `backend/single/src/main/java/com/fastsun/platform/repository/TopicRepository.java`
- `backend/single/src/main/java/com/fastsun/platform/service/ITopicService.java`
- `backend/single/src/main/java/com/fastsun/platform/service/impl/TopicServiceImpl.java`
- `backend/single/src/main/java/com/fastsun/platform/controller/TopicController.java`

通常结构如下：

```text
domain/entity/Xxx.java                @Entity、@Table、@DBTable、@AutoDetectEntity，继承 BaseAuditEntity
dto/XxxDto.java                       @Schema、@Converter、@FastsunMeta、@FastsunColumn，继承 BaseAuditDto
mapper/XxxMapper.java                 继承 BaseMapper<XxxDto, Xxx>
mapper/XxxMapperImpl.java             使用本地生成风格的 Spring Mapper
repository/XxxRepository.java         继承 FastsunBaseRepository<Xxx, Long>
service/IXxxService.java              继承 IFastsunDtoService<Xxx, XxxDto>
service/impl/XxxServiceImpl.java      继承 AbstractFastsunDtoService<Xxx, XxxDto>
controller/XxxController.java         继承 AbstractDTOCRUDController<IXxxService, Xxx, XxxDto>
```

具体生成文件可能包含看似冗余的 import 或访问器。新增字段或相邻模型时，保持本地文件格式。

## 实体和 DTO 元数据

具体持久化实体通常如下，其中名称替换为真实值：

```java
@Entity
@Table(name = "tb_xxx")
@DBTable(name = "业务名称")
@AutoDetectEntity
public class Xxx extends BaseXxx {
}
```

基类实体字段使用 JPA 列映射及中文表注释，例如：

```java
@Column(name = "AMOUNT", precision = 25, scale = 2, nullable = true)
@Comment(name = "金额")
private BigDecimal amount;
```

项目 DTO 通常在基类和具体类上都带有 `@FastsunMeta`，两处元数据应保持一致：

```java
@FastsunMeta(
    entityName = "xxx",
    alias = "业务名称",
    metaType = "default",
    className = "Xxx",
    packageName = "com.fastsun.platform.domain.entity",
    serviceName = "ex",
    tableName = "tb_xxx",
    primaryKeys = "id",
    queryType = "JPA"
)
```

每个 DTO 字段都需要 `@FastsunColumn`，其中 `field` 是数据库/查询结果列，`property` 是 Java 属性。其余选项要从具有相同 UI 行为的本地字段复制并调整：

```java
@FastsunColumn(
    field = "AMOUNT",
    label = "金额",
    property = "amount",
    queryVisible = true,
    editVisible = true,
    readOnly = false,
    editType = "decimal",
    editOption = "{...valid JSON...}",
    index = 1,
    required = false
)
@Schema(name = "amount", title = "金额")
private BigDecimal amount;
```

可参考的本地配置类型：

- `enum`：小规模固定选项，使用内联 `values`。
- `dict`：使用已验证的字典编码，例如 `EX_STAT_TYPE`、`PUBLISH_PLAT` 或 `materialType`。
- `lookup`/`user`：从相近本地查询控件复制 `voName`、`queryKey`、`selectShowField` 和 `map`。
- `date`/`datetime`：使用本地时间格式，同时配置 `@JsonFormat` 与 `@DateTimeFormat`。
- `details`：使用子 `voName`、关联元数据和已声明的 DTO 列表。

不得仅从业务描述推测显示名称、字典编码、`voName` 或字段拼写。先搜索现有值并确认对应的真实实体名称。

## 明细 VO 模式

主要参考文件：

- `backend/single/src/main/java/com/fastsun/platform/dto/IntegralRuleDto.java`
- `backend/single/src/main/java/com/fastsun/platform/dto/IntegralRuleDetailsDto.java`
- `backend/single/src/main/java/com/fastsun/platform/domain/entity/IntegralRule.java`
- `backend/single/src/main/java/com/fastsun/platform/domain/entity/IntegralRuleDetails.java`
- `backend/single/src/main/java/com/fastsun/platform/repository/IntegralRuleDetailsRepository.java`

父 DTO 的关键契约如下：

```java
@FastsunColumn(
    field = "RULE_DETAILS",
    property = "ruleDetails",
    editType = "details",
    editOption = "{\"voName\":\"integralRuleDetails\", ...}",
    relationExpress = "id=integralId"
)
@LinkField(className = "IntegralRuleDetailsDto", relationField = "integralId")
private List<IntegralRuleDetailsDto> ruleDetails;
```

实际项目的元数据更完整，关联键也可能不同；不要机械复制上述简化示例，应以当前相近模型为准。父 DTO 的 `getDetails()` 会将 Repository Bean 名称映射到 DTO 列表，例如：

```java
@Override
public Map<String, List<? extends BaseDto>> getDetails() {
    Map<String, List<? extends BaseDto>> map = new HashMap<>();
    map.put("integralRuleDetailsRepository", ruleDetails);
    return map;
}
```

映射键必须是框架使用的真实 Spring Repository Bean 名称，列表类型必须是子 DTO 类型。当前示例中 `IntegralRuleDto.getDetails()` 将 `ruleDetails` 映射到 `integralRuleDetailsRepository`；新增明细时必须以实际 Repository Bean 名称为准，不能仅按实体类名猜测。

实体集合为 `@Transient` 时，仅有 DTO 的 `getDetails()` 不能证明该列表能从数据库加载。需阅读对应 Service 和 Repository。工作流要将子表复制到新的父键时，显式加载和映射；按本地服务要求清空源 ID，设置目标外键，并在同一事务中保存。

## 自定义 SQL 与响应 VO 模式

只读报表或聚合模型必须先在当前源码中确认 `metaType="custom"`、`queryType="SQL"`、`querySql` 和 `BaseEntity` 的实际组合；当前仓库未预置可直接套用的聚合模型示例，不能引用其他项目的模型路径。

纯 API 响应对象可参考 `backend/single/src/main/java/com/fastsun/platform/response/PlanTopicTreeRespDTO.java` 或 `TopicUserWithUserRespDTO.java`。它们是普通响应类型，适用于由 Service 组装且不需 FastSun CRUD/表模型支持的对象；不要凭惯例新建其他响应层。

## 项目特定注意事项

- 当前应用的 `@FastsunMeta.serviceName`、菜单 `APP_ID`/`TENANT_CODE` 默认使用 `ex`；最终值以 `backend/single/src/main/resources/bootstrap*.yml` 和相邻模型为准。
- 当前生成模型多数直接放在 `domain/entity/`、`dto/`、`mapper/`、`repository/`、`service/` 和 `controller/` 下，没有统一的 `base/` 子目录；不要为了套用其他项目模板擅自新增基类层。
- 纯响应对象使用现有 `response/` 风格；只有明确需要持久化或 FastSun CRUD 元数据时，才增加实体、Repository、Service、Controller 和 VO 注册。
- 仓库中生成风格文件与本地定制修改并存。只改需求涉及的模型及最小集成点，不要重新生成无关 DTO 元数据。
