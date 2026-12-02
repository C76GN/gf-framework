# GFSaveSlotStorageAdapter

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/slots/gf_save_slot_storage_adapter.gd`
- 模块：`Save`
- 继承：`GFSaveSlotStore`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`8.0.0`

使用 GFStorageUtility 的槽位文件适配器。 把逻辑槽位索引映射到可配置的数据/元数据文件名，并通过 GFStorageUtility 的通用字典事务 API 完成持久化。该类不定义项目存档字段，也不绑定 UI。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 常量 | [`DEFAULT_DATA_FILE_TEMPLATE`](#member-gfsaveslotstorageadapter-constants-default_data_file_template) | `const DEFAULT_DATA_FILE_TEMPLATE: String = "slot_{index}_data.sav"` |
| 常量 | [`DEFAULT_METADATA_FILE_TEMPLATE`](#member-gfsaveslotstorageadapter-constants-default_metadata_file_template) | `const DEFAULT_METADATA_FILE_TEMPLATE: String = "slot_{index}_meta.sav"` |
| 属性 | [`data_file_template`](#member-gfsaveslotstorageadapter-properties-data_file_template) | `var data_file_template: String = DEFAULT_DATA_FILE_TEMPLATE` |
| 属性 | [`metadata_file_template`](#member-gfsaveslotstorageadapter-properties-metadata_file_template) | `var metadata_file_template: String = DEFAULT_METADATA_FILE_TEMPLATE` |
| 方法 | [`setup`](#member-gfsaveslotstorageadapter-methods-setup) | `func setup(storage: GFStorageUtility, clock: GFClock = null) -> GFSaveSlotStorageAdapter:` |
| 方法 | [`get_storage`](#member-gfsaveslotstorageadapter-methods-get_storage) | `func get_storage() -> GFStorageUtility:` |
| 方法 | [`recover_slot_document`](#member-gfsaveslotstorageadapter-methods-recover_slot_document) | `func recover_slot_document( slot_index: int, target_schema: GFSaveDocumentSchema, migrations: GFSaveMigrationRegistry = null, context: Dictionary = {} ) -> GFSaveDocumentReadResult:` |
| 方法 | [`get_data_file_name`](#member-gfsaveslotstorageadapter-methods-get_data_file_name) | `func get_data_file_name(slot_index: int) -> String:` |
| 方法 | [`get_metadata_file_name`](#member-gfsaveslotstorageadapter-methods-get_metadata_file_name) | `func get_metadata_file_name(slot_index: int) -> String:` |
| 方法 | [`build_slot_file_plan`](#member-gfsaveslotstorageadapter-methods-build_slot_file_plan) | `func build_slot_file_plan(slot_index: int) -> Dictionary:` |
| 方法 | [`_accept_slot`](#member-gfsaveslotstorageadapter-methods-_accept_slot) | `func _accept_slot(slot_index: int, operation: String) -> bool:` |
| 方法 | [`_commit_slot`](#member-gfsaveslotstorageadapter-methods-_commit_slot) | `func _commit_slot( slot_index: int, document: GFSaveDocument, metadata: Dictionary ) -> Error:` |
| 方法 | [`_read_document`](#member-gfsaveslotstorageadapter-methods-_read_document) | `func _read_document(slot_index: int) -> GFSaveStoreRead:` |
| 方法 | [`_read_metadata`](#member-gfsaveslotstorageadapter-methods-_read_metadata) | `func _read_metadata(slot_index: int) -> GFSaveStoreRead:` |
| 方法 | [`_contains_slot`](#member-gfsaveslotstorageadapter-methods-_contains_slot) | `func _contains_slot(slot_index: int) -> bool:` |
| 方法 | [`_remove_slot`](#member-gfsaveslotstorageadapter-methods-_remove_slot) | `func _remove_slot(slot_index: int) -> Error:` |
| 方法 | [`_list_indices`](#member-gfsaveslotstorageadapter-methods-_list_indices) | `func _list_indices() -> Array[int]:` |

## 常量

<a id="member-gfsaveslotstorageadapter-constants-default_data_file_template"></a>

### `DEFAULT_DATA_FILE_TEMPLATE`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
const DEFAULT_DATA_FILE_TEMPLATE: String = "slot_{index}_data.sav"
```

默认槽位数据文件模板。

<a id="member-gfsaveslotstorageadapter-constants-default_metadata_file_template"></a>

### `DEFAULT_METADATA_FILE_TEMPLATE`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
const DEFAULT_METADATA_FILE_TEMPLATE: String = "slot_{index}_meta.sav"
```

默认槽位元数据文件模板。

## 属性

<a id="member-gfsaveslotstorageadapter-properties-data_file_template"></a>

### `data_file_template`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
@export
var data_file_template: String = DEFAULT_DATA_FILE_TEMPLATE
```

数据文件模板，支持 `{index}` 占位符。

<a id="member-gfsaveslotstorageadapter-properties-metadata_file_template"></a>

### `metadata_file_template`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
@export
var metadata_file_template: String = DEFAULT_METADATA_FILE_TEMPLATE
```

元数据文件模板，支持 `{index}` 占位符。

## 方法

<a id="member-gfsaveslotstorageadapter-methods-setup"></a>

### `setup`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func setup(storage: GFStorageUtility, clock: GFClock = null) -> GFSaveSlotStorageAdapter:
```

设置底层存储工具。

参数：

| 名称 | 说明 |
|---|---|
| `storage` | 底层 GFStorageUtility。 |
| `clock` | 可选墙上时钟；为空时保留当前时钟。 |

返回：当前适配器。

<a id="member-gfsaveslotstorageadapter-methods-get_storage"></a>

### `get_storage`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_storage() -> GFStorageUtility:
```

获取底层存储工具。

返回：当前 GFStorageUtility；未配置时返回 null。

<a id="member-gfsaveslotstorageadapter-methods-recover_slot_document"></a>

### `recover_slot_document`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func recover_slot_document( slot_index: int, target_schema: GFSaveDocumentSchema, migrations: GFSaveMigrationRegistry = null, context: Dictionary = {} ) -> GFSaveDocumentReadResult:
```

在摘要缺失或损坏时读取可恢复的正文。沿用 Storage 的事务恢复和目标 schema 校验，只返回文档。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |
| `target_schema` | 必须提供的项目目标 schema。 |
| `migrations` | 可选迁移注册表，迁移仅作用于返回的文档。 |
| `context` | 传给迁移步骤的临时上下文。 |

返回：正文的读取结果。其他存储错误和不受支持的版本保留原诊断。

结构：

- `context`: Dictionary，由调用方定义。

<a id="member-gfsaveslotstorageadapter-methods-get_data_file_name"></a>

### `get_data_file_name`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_data_file_name(slot_index: int) -> String:
```

生成槽位数据文件名。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：数据文件名。

<a id="member-gfsaveslotstorageadapter-methods-get_metadata_file_name"></a>

### `get_metadata_file_name`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_metadata_file_name(slot_index: int) -> String:
```

生成槽位元数据文件名。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：元数据文件名。

<a id="member-gfsaveslotstorageadapter-methods-build_slot_file_plan"></a>

### `build_slot_file_plan`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func build_slot_file_plan(slot_index: int) -> Dictionary:
```

构建并校验一个槽位的文件计划。 该方法不要求先配置 Storage，可供同步桥在访问任一后端前完成 portable logical identity 模板预检。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引；必须大于等于 0。 |

返回：文件计划。

结构：

- `return`: Dictionary，包含 ok、error、data_file_name、metadata_file_name、data_target、metadata_target。

<a id="member-gfsaveslotstorageadapter-methods-_accept_slot"></a>

### `_accept_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _accept_slot(slot_index: int, operation: String) -> bool:
```

检查后端是否就绪并接受当前槽位。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |
| `operation` | 调用入口，用于诊断。 |

返回：是否可访问。

<a id="member-gfsaveslotstorageadapter-methods-_commit_slot"></a>

### `_commit_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _commit_slot( slot_index: int, document: GFSaveDocument, metadata: Dictionary ) -> Error:
```

以一次提交发布正文和摘要，失败时保留上一份完整记录。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |
| `document` | 已验证的版本化正文。 |
| `metadata` | 已验证的摘要。 |

返回：提交结果。

结构：

- `metadata`: 含槽位、模式和更新时间的摘要。

<a id="member-gfsaveslotstorageadapter-methods-_read_document"></a>

### `_read_document`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _read_document(slot_index: int) -> GFSaveStoreRead:
```

读取槽位正文并报告缺失和损坏。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：读取观察。

<a id="member-gfsaveslotstorageadapter-methods-_read_metadata"></a>

### `_read_metadata`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _read_metadata(slot_index: int) -> GFSaveStoreRead:
```

读取槽位摘要并报告缺失和损坏。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：读取观察。

<a id="member-gfsaveslotstorageadapter-methods-_contains_slot"></a>

### `_contains_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _contains_slot(slot_index: int) -> bool:
```

检查正文与摘要是否齐全。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：完整记录存在时为 true。

<a id="member-gfsaveslotstorageadapter-methods-_remove_slot"></a>

### `_remove_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _remove_slot(slot_index: int) -> Error:
```

删除完整记录，报告缺失或残缺的槽位。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：删除结果。

<a id="member-gfsaveslotstorageadapter-methods-_list_indices"></a>

### `_list_indices`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _list_indices() -> Array[int]:
```

枚举正文和摘要均存在的槽位，每个索引只出现一次。

返回：完整槽位的索引。
