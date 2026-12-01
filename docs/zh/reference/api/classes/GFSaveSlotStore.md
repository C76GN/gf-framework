# GFSaveSlotStore

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/slots/gf_save_slot_store.gd`
- 模块：`Save`
- 继承：`Resource`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`unreleased`

版本化槽位的读写用例。统一校验文档、迁移分区并生成摘要，后端按槽位提交完整记录。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`set_clock`](#member-gfsaveslotstore-methods-set_clock) | `func set_clock(clock: GFClock) -> bool:` |
| 方法 | [`get_clock`](#member-gfsaveslotstore-methods-get_clock) | `func get_clock() -> GFClock:` |
| 方法 | [`save_slot`](#member-gfsaveslotstore-methods-save_slot) | `func save_slot( slot_index: int, document: GFSaveDocument, metadata: Dictionary = {} ) -> Error:` |
| 方法 | [`load_slot`](#member-gfsaveslotstore-methods-load_slot) | `func load_slot( slot_index: int, target_schema: GFSaveDocumentSchema = null, migrations: GFSaveMigrationRegistry = null, context: Dictionary = {} ) -> GFSaveDocumentReadResult:` |
| 方法 | [`load_slot_metadata`](#member-gfsaveslotstore-methods-load_slot_metadata) | `func load_slot_metadata(slot_index: int) -> Dictionary:` |
| 方法 | [`has_slot`](#member-gfsaveslotstore-methods-has_slot) | `func has_slot(slot_index: int) -> bool:` |
| 方法 | [`delete_slot`](#member-gfsaveslotstore-methods-delete_slot) | `func delete_slot(slot_index: int) -> Error:` |
| 方法 | [`list_slots`](#member-gfsaveslotstore-methods-list_slots) | `func list_slots() -> Array[Dictionary]:` |
| 方法 | [`_decode_slot_document`](#member-gfsaveslotstore-methods-_decode_slot_document) | `func _decode_slot_document( read_result: GFSaveStoreRead, target_schema: GFSaveDocumentSchema, migrations: GFSaveMigrationRegistry, context: Dictionary ) -> GFSaveDocumentReadResult:` |
| 方法 | [`_accept_slot`](#member-gfsaveslotstore-methods-_accept_slot) | `func _accept_slot(_slot_index: int, _operation: String) -> bool:` |
| 方法 | [`_commit_slot`](#member-gfsaveslotstore-methods-_commit_slot) | `func _commit_slot( _slot_index: int, _document: GFSaveDocument, _metadata: Dictionary ) -> Error:` |
| 方法 | [`_read_document`](#member-gfsaveslotstore-methods-_read_document) | `func _read_document(_slot_index: int) -> GFSaveStoreRead:` |
| 方法 | [`_read_metadata`](#member-gfsaveslotstore-methods-_read_metadata) | `func _read_metadata(_slot_index: int) -> GFSaveStoreRead:` |
| 方法 | [`_contains_slot`](#member-gfsaveslotstore-methods-_contains_slot) | `func _contains_slot(_slot_index: int) -> bool:` |
| 方法 | [`_remove_slot`](#member-gfsaveslotstore-methods-_remove_slot) | `func _remove_slot(_slot_index: int) -> Error:` |
| 方法 | [`_list_indices`](#member-gfsaveslotstore-methods-_list_indices) | `func _list_indices() -> Array[int]:` |

## 方法

<a id="member-gfsaveslotstore-methods-set_clock"></a>

### `set_clock`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func set_clock(clock: GFClock) -> bool:
```

设置缺省元数据时间戳使用的墙上时钟。

参数：

| 名称 | 说明 |
|---|---|
| `clock` | 新时钟。 |

返回：时钟合法并完成设置时返回 true。

<a id="member-gfsaveslotstore-methods-get_clock"></a>

### `get_clock`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_clock() -> GFClock:
```

获取缺省元数据时间戳使用的时钟。

返回：当前时钟。

<a id="member-gfsaveslotstore-methods-save_slot"></a>

### `save_slot`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func save_slot( slot_index: int, document: GFSaveDocument, metadata: Dictionary = {} ) -> Error:
```

保存版本化槽位文档和元数据。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引；必须大于等于 0。 |
| `document` | 项目聚合后的版本化存档文档。 |
| `metadata` | 槽位摘要元数据。 |

返回：Godot 的 `Error` 结果码。

结构：

- `metadata`: Dictionary，通常来自 GFSaveSlotMetadata.to_dict()。

<a id="member-gfsaveslotstore-methods-load_slot"></a>

### `load_slot`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func load_slot( slot_index: int, target_schema: GFSaveDocumentSchema = null, migrations: GFSaveMigrationRegistry = null, context: Dictionary = {} ) -> GFSaveDocumentReadResult:
```

读取、迁移并校验槽位文档。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |
| `target_schema` | 可选目标 schema；提供后要求最终版本完全匹配。 |
| `migrations` | 可选迁移注册表；旧版本文档需要迁移时必须提供。 |
| `context` | 项目定义的迁移上下文。 |

返回：强类型读取结果。

结构：

- `context`: Dictionary with caller-defined ephemeral migration data.

<a id="member-gfsaveslotstore-methods-load_slot_metadata"></a>

### `load_slot_metadata`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func load_slot_metadata(slot_index: int) -> Dictionary:
```

读取槽位元数据。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：槽位元数据；读取失败时为空字典。

结构：

- `return`: Dictionary，通常兼容 GFSaveSlotMetadata.to_dict()。

<a id="member-gfsaveslotstore-methods-has_slot"></a>

### `has_slot`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func has_slot(slot_index: int) -> bool:
```

检查槽位是否同时具备正文和摘要。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：同时存在数据和元数据时返回 true。

<a id="member-gfsaveslotstore-methods-delete_slot"></a>

### `delete_slot`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func delete_slot(slot_index: int) -> Error:
```

删除槽位正文和摘要。

参数：

| 名称 | 说明 |
|---|---|
| `slot_index` | 槽位索引。 |

返回：删除完整记录时返回 OK，缺失记录时返回 ERR_FILE_NOT_FOUND。

<a id="member-gfsaveslotstore-methods-list_slots"></a>

### `list_slots`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func list_slots() -> Array[Dictionary]:
```

枚举现有槽位摘要。

返回：槽位摘要数组。

结构：

- `return`: Array[Dictionary]，每项包含 slot_index、slot_id、metadata，以及来自 metadata.updated_at_unix 的领域更新时间 modified_time: int；它不是文件系统 mtime。

<a id="member-gfsaveslotstore-methods-_decode_slot_document"></a>

### `_decode_slot_document`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _decode_slot_document( read_result: GFSaveStoreRead, target_schema: GFSaveDocumentSchema, migrations: GFSaveMigrationRegistry, context: Dictionary ) -> GFSaveDocumentReadResult:
```

按普通读档的检查顺序解析正文，执行可选迁移并绑定同一次读取的来源。

参数：

| 名称 | 说明 |
|---|---|
| `read_result` | 后端对本次读取的观察。 |
| `target_schema` | 可选目标 schema。 |
| `migrations` | 可选迁移注册表。 |
| `context` | 传给迁移步骤的临时上下文。 |

返回：包含文档或具体失败原因的读取结果。

结构：

- `context`: Dictionary，由调用方定义。

<a id="member-gfsaveslotstore-methods-_accept_slot"></a>

### `_accept_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _accept_slot(_slot_index: int, _operation: String) -> bool:
```

检查后端是否就绪并接受当前槽位。

参数：

| 名称 | 说明 |
|---|---|
| `_slot_index` | 槽位索引。 |
| `_operation` | 调用入口，用于诊断。 |

返回：是否可访问。

<a id="member-gfsaveslotstore-methods-_commit_slot"></a>

### `_commit_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _commit_slot( _slot_index: int, _document: GFSaveDocument, _metadata: Dictionary ) -> Error:
```

以一次提交发布正文和摘要，失败时保留上一份完整记录。

参数：

| 名称 | 说明 |
|---|---|
| `_slot_index` | 槽位索引。 |
| `_document` | 已验证的版本化正文。 |
| `_metadata` | 已验证的摘要。 |

返回：提交结果。

结构：

- `_metadata`: 含槽位、模式和更新时间的摘要。

<a id="member-gfsaveslotstore-methods-_read_document"></a>

### `_read_document`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _read_document(_slot_index: int) -> GFSaveStoreRead:
```

读取槽位正文并报告缺失和损坏。

参数：

| 名称 | 说明 |
|---|---|
| `_slot_index` | 槽位索引。 |

返回：读取观察。

<a id="member-gfsaveslotstore-methods-_read_metadata"></a>

### `_read_metadata`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _read_metadata(_slot_index: int) -> GFSaveStoreRead:
```

读取槽位摘要并报告缺失和损坏。

参数：

| 名称 | 说明 |
|---|---|
| `_slot_index` | 槽位索引。 |

返回：读取观察。

<a id="member-gfsaveslotstore-methods-_contains_slot"></a>

### `_contains_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _contains_slot(_slot_index: int) -> bool:
```

检查正文与摘要是否齐全。

参数：

| 名称 | 说明 |
|---|---|
| `_slot_index` | 槽位索引。 |

返回：完整记录存在时为 true。

<a id="member-gfsaveslotstore-methods-_remove_slot"></a>

### `_remove_slot`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _remove_slot(_slot_index: int) -> Error:
```

删除完整记录，报告缺失或残缺的槽位。

参数：

| 名称 | 说明 |
|---|---|
| `_slot_index` | 槽位索引。 |

返回：删除结果。

<a id="member-gfsaveslotstore-methods-_list_indices"></a>

### `_list_indices`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _list_indices() -> Array[int]:
```

枚举正文和摘要均存在的槽位，每个索引只出现一次。

返回：完整槽位的索引。
