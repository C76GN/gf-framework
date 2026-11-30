# GFDataBatchRowQuery

[API Reference](../index.md) / [Data Batch](../extensions-data-batch.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/data_batch/runtime/gf_data_batch_row_query.gd`
- 模块：`Data Batch`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

在项目提供的有序候选和整数列上执行同步成员筛选、关系分组和按组限额选择。 每个实例标记一个由生产者串行管理的来源。布局、范围或资格有变时调用 invalidate。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 常量 | [`MAX_ROWS`](#member-gfdatabatchrowquery-constants-max_rows) | `const MAX_ROWS: int = 1_048_576` |
| 常量 | [`MAX_GROUPS`](#member-gfdatabatchrowquery-constants-max_groups) | `const MAX_GROUPS: int = 65_536` |
| 常量 | [`MAX_RELATIONS`](#member-gfdatabatchrowquery-constants-max_relations) | `const MAX_RELATIONS: int = 8` |
| 常量 | [`DEFAULT_WORK_BYTES`](#member-gfdatabatchrowquery-constants-default_work_bytes) | `const DEFAULT_WORK_BYTES: int = 32 * 1024 * 1024` |
| 方法 | [`create`](#member-gfdatabatchrowquery-methods-create) | `static func create(use_native: bool = true, max_work_bytes: int = DEFAULT_WORK_BYTES) -> GFDataBatchRowQuery:` |
| 方法 | [`uses_native`](#member-gfdatabatchrowquery-methods-uses_native) | `func uses_native() -> bool:` |
| 方法 | [`invalidate`](#member-gfdatabatchrowquery-methods-invalidate) | `func invalidate() -> void:` |
| 方法 | [`is_current`](#member-gfdatabatchrowquery-methods-is_current) | `func is_current(selection: GFDataBatchRowSelection) -> bool:` |
| 方法 | [`validate_current`](#member-gfdatabatchrowquery-methods-validate_current) | `func validate_current(selection: GFDataBatchRowSelection) -> Error:` |
| 方法 | [`select_members`](#member-gfdatabatchrowquery-methods-select_members) | `func select_members( candidates: PackedInt32Array, flags: PackedInt64Array, required: int, excluded: int = 0 ) -> GFDataBatchRowSelection:` |
| 方法 | [`group_first`](#member-gfdatabatchrowquery-methods-group_first) | `func group_first( candidates: PackedInt32Array, key_columns: Array[PackedInt32Array], key_ranks: PackedInt32Array, group_count: int, guards: Array[PackedInt32Array] = [], excluded_values: PackedInt32Array = PackedInt32Array() ) -> GFDataBatchRowSelection:` |
| 方法 | [`select_ranked`](#member-gfdatabatchrowquery-methods-select_ranked) | `func select_ranked( groups: PackedInt32Array, budgets: PackedInt32Array, priorities: PackedInt64Array, tie_ids: PackedInt64Array ) -> GFDataBatchRowSelection:` |

## 常量

<a id="member-gfdatabatchrowquery-constants-max_rows"></a>

### `MAX_ROWS`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const MAX_ROWS: int = 1_048_576
```

每个物理列、候选目录及关系键目录各自的最大行数。

<a id="member-gfdatabatchrowquery-constants-max_groups"></a>

### `MAX_GROUPS`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const MAX_GROUPS: int = 65_536
```

稠密组号的数量上限。

<a id="member-gfdatabatchrowquery-constants-max_relations"></a>

### `MAX_RELATIONS`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const MAX_RELATIONS: int = 8
```

一次最早分组可读取的最多关系列数。

<a id="member-gfdatabatchrowquery-constants-default_work_bytes"></a>

### `DEFAULT_WORK_BYTES`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const DEFAULT_WORK_BYTES: int = 32 * 1024 * 1024
```

每次查询的默认临时及输出数值载荷预算。调用方的输入、历史结果与分配器开销单独计量。

## 方法

<a id="member-gfdatabatchrowquery-methods-create"></a>

### `create`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func create(use_native: bool = true, max_work_bytes: int = DEFAULT_WORK_BYTES) -> GFDataBatchRowQuery:
```

创建属于一个生产者的查询执行器。直接 new() 使用同样的默认预算并固定使用脚本。

参数：

| 名称 | 说明 |
|---|---|
| `use_native` | 允许在创建时连接主线程中已装入的 GF Native 协议。 |
| `max_work_bytes` | 非负数值载荷预算，单位为字节。 |

返回：成功返回执行器，负预算返回 null。

<a id="member-gfdatabatchrowquery-methods-uses_native"></a>

### `uses_native`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func uses_native() -> bool:
```

查询当前调用线程是否可使用此实例已连接的原生服务。

返回：主线程已连接受支持的服务时为 true。

<a id="member-gfdatabatchrowquery-methods-invalidate"></a>

### `invalidate`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func invalidate() -> void:
```

推进来源修订。生产者改变行布局、权限、资格或影响查询输入的值后，在下一次读取前调用。

<a id="member-gfdatabatchrowquery-methods-is_current"></a>

### `is_current`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func is_current(selection: GFDataBatchRowSelection) -> bool:
```

验证成功结果属于此实例的当前修订。

参数：

| 名称 | 说明 |
|---|---|
| `selection` | 待使用的行选择。 |

返回：结果属于同一来源及当前修订时为 true。

<a id="member-gfdatabatchrowquery-methods-validate_current"></a>

### `validate_current`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func validate_current(selection: GFDataBatchRowSelection) -> Error:
```

在按行读取当前来源前检查选择，保留原始失败原因并区分来源或修订过期。

参数：

| 名称 | 说明 |
|---|---|
| `selection` | 待消费的选择。 |

返回：当前有效时为 OK。空对象返回 ERR_INVALID_PARAMETER，失败选择返回其 error，其他来源或旧修订返回 ERR_DOES_NOT_EXIST。

<a id="member-gfdatabatchrowquery-methods-select_members"></a>

### `select_members`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func select_members( candidates: PackedInt32Array, flags: PackedInt64Array, required: int, excluded: int = 0 ) -> GFDataBatchRowSelection:
```

保留同时具备所有必备位且没有任何排除位的行。按候选顺序输出，包含符号位在内的全部 64 位均参与判断。

参数：

| 名称 | 说明 |
|---|---|
| `candidates` | 已获准、互异的有效物理行，可按任意稳定顺序排列。 |
| `flags` | 按物理行排列的 64 位成员标记列。 |
| `required` | 全部必备位。 |
| `excluded` | 任一命中即排除的位。 |

返回：独立的行选择。输入只读。

<a id="member-gfdatabatchrowquery-methods-group_first"></a>

### `group_first`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func group_first( candidates: PackedInt32Array, key_columns: Array[PackedInt32Array], key_ranks: PackedInt32Array, group_count: int, guards: Array[PackedInt32Array] = [], excluded_values: PackedInt32Array = PackedInt32Array() ) -> GFDataBatchRowSelection:
```

将每行归入它的有效关系键所命中的最早组。组按编号升序，组内按候选顺序，未命中行略过。

参数：

| 名称 | 说明 |
|---|---|
| `candidates` | 互异的有效物理行。 |
| `key_columns` | 一至 MAX_RELATIONS 个等长整数关系列。有效键索引 key_ranks，-1 表示无关系。 |
| `key_ranks` | 按键编号排列的组序。group_count 是未命中标记。 |
| `group_count` | 组数，范围为零至 MAX_GROUPS。 |
| `guards` | 可选的逐关系整型条件列。外层为空表示全部启用，单列为空表示该关系无条件。 |
| `excluded_values` | 提供 guards 时每个关系给一个整数。条件列在该行等于此值时跳过对应关系及其键。 |

返回：独立的分组行与半开区间偏移。

<a id="member-gfdatabatchrowquery-methods-select_ranked"></a>

### `select_ranked`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func select_ranked( groups: PackedInt32Array, budgets: PackedInt32Array, priorities: PackedInt64Array, tie_ids: PackedInt64Array ) -> GFDataBatchRowSelection:
```

每组选择配额内的行。先比较有符号整数优先级，再比较完整有符号 64 位平局身份，最后比较源行号，三者都以较小者优先。结果按源行顺序输出。

参数：

| 名称 | 说明 |
|---|---|
| `groups` | 每个可见源行的稠密组号，对应 budgets 的索引。 |
| `budgets` | 逐组非负配额。零配额产生空组。 |
| `priorities` | 与 groups 等长的优先级列。 |
| `tie_ids` | 与 groups 等长的完整业务身份列，允许负数及重复值。 |

返回：入选行在本次紧凑输入中的下标。如果输入来自原批次的部分行，采集原批次前须通过调用方保留的行映射转回物理行。
