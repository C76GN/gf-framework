# GFSaveStoreRead

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/document/gf_save_store_read.gd`
- 模块：`Save`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

存档后端对一次读取的观察。正文和错误分类在返回后固定，调用方可独立修改取出的正文副本。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`Status`](#member-gfsavestoreread-enums-status) | `enum Status` |
| 方法 | [`_init`](#member-gfsavestoreread-methods-_init) | `func _init( status: Status = Status.FAILED, data: Dictionary = {}, code: Error = FAILED, message: String = "", recovery_required: bool = false ) -> void:` |
| 方法 | [`get_status`](#member-gfsavestoreread-methods-get_status) | `func get_status() -> Status:` |
| 方法 | [`requires_recovery`](#member-gfsavestoreread-methods-requires_recovery) | `func requires_recovery() -> bool:` |
| 方法 | [`get_payload`](#member-gfsavestoreread-methods-get_payload) | `func get_payload() -> Dictionary:` |
| 方法 | [`get_error_code`](#member-gfsavestoreread-methods-get_error_code) | `func get_error_code() -> Error:` |
| 方法 | [`get_error`](#member-gfsavestoreread-methods-get_error) | `func get_error() -> String:` |
| 方法 | [`to_dict`](#member-gfsavestoreread-methods-to_dict) | `func to_dict(include_payload: bool = true) -> Dictionary:` |

## 枚举

<a id="member-gfsavestoreread-enums-status"></a>

### `Status`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum Status {
	## 完整性检查通过，get_payload() 返回独立的正文。
	LOADED,
	## 指定目标没有持久化记录。
	MISSING,
	## 记录残缺、结构损坏或未通过完整性检查。
	CORRUPT,
	## 记录由更新版本写入，当前后端无法读取。
	FUTURE_VERSION,
	## 已有记录的存储格式迁移失败。
	MIGRATION_FAILED,
	## 后端因其他错误无法完成读取。
	FAILED,
}
```

按存档用例可采取的动作区分后端读取结果。

## 方法

<a id="member-gfsavestoreread-methods-_init"></a>

### `_init`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func _init( status: Status = Status.FAILED, data: Dictionary = {}, code: Error = FAILED, message: String = "", recovery_required: bool = false ) -> void:
```

捕获一次读取，成功时复制正文，失败时只保留诊断。

参数：

| 名称 | 说明 |
|---|---|
| `status` | 读取或恢复分类。 |
| `data` | 已通过完整性检查的存档正文。 |
| `code` | 失败原因。 |
| `message` | 供调用方显示的诊断。 |
| `recovery_required` | 损坏观察是否需要后端签发一次性恢复凭据。 |

结构：

- `data`: 项目存档或槽位摘要字段。

<a id="member-gfsavestoreread-methods-get_status"></a>

### `get_status`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_status() -> Status:
```

返回本次观察对应的存档状态。

返回：读取状态。

<a id="member-gfsavestoreread-methods-requires_recovery"></a>

### `requires_recovery`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func requires_recovery() -> bool:
```

判断覆盖损坏数据前是否需要验证并重置原存储记录。

返回：后端需要签发一次性重置凭据时为 true。

<a id="member-gfsavestoreread-methods-get_payload"></a>

### `get_payload`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_payload() -> Dictionary:
```

取出独立的正文快照。

返回：成功时返回正文。

结构：

- `return`: 项目存档或槽位摘要字段。

<a id="member-gfsavestoreread-methods-get_error_code"></a>

### `get_error_code`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_error_code() -> Error:
```

获取本次读取的错误码。

返回：成功时为 OK。

<a id="member-gfsavestoreread-methods-get_error"></a>

### `get_error`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_error() -> String:
```

获取本次失败的诊断信息。

返回：可读错误信息。

<a id="member-gfsavestoreread-methods-to_dict"></a>

### `to_dict`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func to_dict(include_payload: bool = true) -> Dictionary:
```

生成可记录的读取报告。

参数：

| 名称 | 说明 |
|---|---|
| `include_payload` | 是否复制正文。 |

返回：读取报告。

结构：

- `return`: 含 ok、status、error_code、error 以及可选 payload。
