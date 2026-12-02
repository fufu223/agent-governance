# 字典 SQL 模式

以下模式来自仓库现有手工脚本。它们是审核模板，不是可以脱离目标库结构直接执行的固定 DDL。生成前必须替换业务占位符，并确认所有必填列、`DICT_TYPE`、归属字段和主键策略。

## 通用文件头

每份新脚本都应说明：

```sql
-- 仅供审核和手工执行，Agent 不执行本文件。
-- 目标：<字典类型/项/映射>
-- 已确认：<表名、业务编码、来源依据>
-- 未验证：<目标库结构、约束、应用租户或其他事实>
```

先写限定的预检查，再写事务中的 INSERT/UPDATE，最后写限定的执行后校验。SQL 文件放在 `docs/<业务模块>/`，不得与实体或 VO 注册 SQL 合并。

## 新建独立类型

适用于目标库已有 `tb_dict_type` 头表、类型编码未注册且用户已确认 `DICT_TYPE` 规则的场景：

```sql
SELECT ID, DICT_CODE, DICT_NAME, ENABLE, IS_DELETED
FROM tb_dict_type
WHERE DICT_CODE = '<type_code>';

START TRANSACTION;

INSERT INTO tb_dict_type (
    ID, DICT_CODE, DICT_NAME, ENABLE, DICT_TYPE,
    APP_ID, IS_DELETED, TENANT_CODE, DATA_VERSION,
    LC_APP_ID, AUDIT_STATUS, TYPE_INDEX, QUOTE
)
SELECT
    sequence_data.next_id,
    '<type_code>', '<type_name>', b'1', <confirmed_dict_type>,
    template.APP_ID, 0, template.TENANT_CODE, 1,
    template.LC_APP_ID, 'pending',
    sequence_data.next_index, b'0'
FROM (
    SELECT
        COALESCE(MAX(ID), 0) + 1 AS next_id,
        COALESCE(MAX(TYPE_INDEX), 0) + 1 AS next_index
    FROM tb_dict_type
    WHERE IFNULL(IS_DELETED, 0) = 0
) sequence_data
CROSS JOIN (
    SELECT APP_ID, TENANT_CODE, LC_APP_ID
    FROM tb_dict_type
    WHERE IFNULL(IS_DELETED, 0) = 0
    ORDER BY ID
    LIMIT 1
) template
WHERE NOT EXISTS (
    SELECT 1 FROM tb_dict_type
    WHERE DICT_CODE = '<type_code>'
      AND IFNULL(IS_DELETED, 0) = 0
);

COMMIT;
```

上面的 `DICT_TYPE` 占位符不能用经验值替换。若历史目标脚本确认该列可省略，才按已确认结构删去该列；否则先输出未验证模板。

字典项随后使用 `tb_dict_data` 的单行幂等 INSERT。新类型的 `DICT_TYPEID` 是未确认项，按目标服务选择锚点、空值或类型 ID，不能直接复制另一种模式。

## 已有类型补项

先确认类型有有效记录，再按每个项生成受保护的 INSERT：

```sql
SELECT ID, DICT_CODE, DICT_NAME, DICT_TYPEID, APP_ID,
       TENANT_CODE, LC_APP_ID, AUDIT_STATUS, DATA_INDEX
FROM tb_dict_data
WHERE DICT_TYPE_CODE = '<type_code>'
  AND IFNULL(IS_DELETED, 0) = 0
ORDER BY DATA_INDEX, ID;

INSERT INTO tb_dict_data (
    ID, DICT_CODE, ENABLE, DICT_NAME, DICT_TYPE_CODE, DICT_TYPEID,
    APP_ID, IS_DELETED, TENANT_CODE, DATA_VERSION,
    LC_APP_ID, AUDIT_STATUS, DATA_INDEX, QUOTE
)
SELECT
    sequence_data.next_id,
    '<item_code>', b'1', '<item_name>', '<type_code>', template.DICT_TYPEID,
    template.APP_ID, 0, template.TENANT_CODE, template.DATA_VERSION,
    template.LC_APP_ID, template.AUDIT_STATUS,
    COALESCE(template.max_index, 0) + 1, b'0'
FROM (
    SELECT COALESCE(MAX(ID), 0) + 1 AS next_id
    FROM tb_dict_data
) sequence_data
CROSS JOIN (
    SELECT DICT_TYPEID, APP_ID, TENANT_CODE, DATA_VERSION,
           LC_APP_ID, AUDIT_STATUS,
           (SELECT COALESCE(MAX(DATA_INDEX), 0)
            FROM tb_dict_data
            WHERE DICT_TYPE_CODE = '<type_code>'
              AND IFNULL(IS_DELETED, 0) = 0) AS max_index
    FROM tb_dict_data
    WHERE DICT_TYPE_CODE = '<type_code>'
      AND IFNULL(IS_DELETED, 0) = 0
    ORDER BY ID
    LIMIT 1
) template
WHERE NOT EXISTS (
    SELECT 1 FROM tb_dict_data
    WHERE DICT_TYPE_CODE = '<type_code>'
      AND DICT_CODE = '<item_code>'
      AND IFNULL(IS_DELETED, 0) = 0
);
```

实际生成时，多个新增项的 `ID` 和 `DATA_INDEX` 计算必须避免同一脚本内部互相重复；可采用已核对的内联 `seq` 表加行号方式，或为每项使用明确的递增表达式。并发执行下 `MAX(ID)+1` 不是数据库序列，交付说明需保留这一风险。

## 类型锚点兼容模式

只在目标字典已有相同历史模式或用户明确指定时使用：

1. 插入锚点：`DICT_CODE = <type_code>`、`DICT_TYPE_CODE = <type_code>`、`DICT_TYPEID = NULL`；
2. 取锚点 ID；
3. 普通项的 `DICT_TYPEID` 指向锚点 ID；
4. 每个锚点和普通项都用 `WHERE NOT EXISTS` 幂等保护。

锚点模式不等于独立 `tb_dict_type` 模式。若 `tb_dict_type` 已有活动同编码，不能再无声插入锚点来“兼容”。

## 跨字典映射

映射脚本必须在注释和校验中写清楚两端：

```sql
-- <mapping_type>.DICT_CODE = <source_type>.DICT_CODE
-- <mapping_type>.DICT_NAME = <target_type>.DICT_CODE

SELECT m.DICT_CODE AS source_code,
       m.DICT_NAME AS target_code,
       source_item.DICT_NAME AS source_name,
       target_item.DICT_NAME AS target_name
FROM tb_dict_data m
LEFT JOIN tb_dict_data source_item
  ON source_item.DICT_TYPE_CODE = '<source_type>'
 AND source_item.DICT_CODE = m.DICT_CODE
 AND IFNULL(source_item.IS_DELETED, 0) = 0
LEFT JOIN tb_dict_data target_item
  ON target_item.DICT_TYPE_CODE = '<target_type>'
 AND target_item.DICT_CODE = m.DICT_NAME
 AND IFNULL(target_item.IS_DELETED, 0) = 0
WHERE m.DICT_TYPE_CODE = '<mapping_type>'
  AND IFNULL(m.IS_DELETED, 0) = 0;
```

默认只补缺失映射，不自动改已有映射。若要修复历史上写入中文名的记录，先提供限定 `UPDATE` 和更新前后校验，并确认目标项唯一匹配；不要用模糊名称匹配批量覆盖。

## 事务、校验和交付

- `START TRANSACTION` / `COMMIT` 只出现在供人工执行的脚本中；Agent 不执行脚本。
- 预检查至少覆盖表存在性、目标类型、活动重复项、软删除冲突和映射目标存在性。
- 执行后校验限定 `DICT_TYPE_CODE` 和编码，检查 `ENABLE`、`IS_DELETED`、顺序、`DICT_TYPEID` 和归属字段。
- 字典 SQL、实体 SQL、VO SQL、菜单 SQL 分文件留存；文件名带业务和版本日期。
- 交付时明确 SQL 未执行、缓存/UI 未验证，以及任何“未验证模板”不能直接运行的原因。
