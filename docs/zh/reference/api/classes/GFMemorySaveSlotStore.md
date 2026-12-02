# GFMemorySaveSlotStore

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/slots/gf_memory_save_slot_store.gd`
- 模块：`Save`
- 继承：`GFSaveSlotStore`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

在内存中按槽位发布完整记录，适用于无磁盘会话与后端契约测试。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`_commit_slot`](#member-gfmemorysaveslotstore-methods-_commit_slot) | `func _commit_slot( slot_index: int, document: GFSaveDocument, metadata: Dictionary ) -> Error:` |
| 方法 | [`_read_document`](#member-gfmemorysaveslotstore-methods-_read_document) | `func _read_document(slot_index: int) -> GFSaveStoreRead:` |
| 方法 | [`_read_metadata`](#member-gfmemorysaveslotstore-methods-_read_metadata) | `func _read_metadata(slot_index: int) -> GFSaveStoreRead:` |
| 方法 | [`_contains_slot`](#member-gfmemorysaveslotstore-methods-_contains_slot) | `func _contains_slot(slot_index: int) -> bool:` |
| 方法 | [`_remove_slot`](#member-gfmemorysaveslotstore-methods-_remove_slot) | `func _remove_slot(slot_index: int) -> Error:` |
| 方法 | [`_list_indices`](#member-gfmemorysaveslotstore-methods-_list_indices) | `func _list_indices() -> Array[int]:` |

## 方法

<a id="member-gfmemorysaveslotstore-methods-_commit_slot"></a>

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

<a id="member-gfmemorysaveslotstore-methods-_read_document"></a>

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

<a id="member-gfmemorysaveslotstore-methods-_read_metadata"></a>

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

<a id="member-gfmemorysaveslotstore-methods-_contains_slot"></a>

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

<a id="member-gfmemorysaveslotstore-methods-_remove_slot"></a>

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

<a id="member-gfmemorysaveslotstore-methods-_list_indices"></a>

### `_list_indices`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _list_indices() -> Array[int]:
```

枚举正文和摘要均存在的槽位，每个索引只出现一次。

返回：完整槽位的索引。
