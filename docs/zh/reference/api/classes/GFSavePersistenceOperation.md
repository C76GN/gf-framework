# GFSavePersistenceOperation

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/profile/gf_save_persistence_operation.gd`
- 模块：`Save`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

一次 Profile 持久化请求。请求有唯一标识，完成状态在通知观察者前固定，超时观察与物理提交分别处理。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`completed`](#member-gfsavepersistenceoperation-signals-completed) | `signal completed(operation: GFSavePersistenceOperation)` |
| 枚举 | [`Status`](#member-gfsavepersistenceoperation-enums-status) | `enum Status` |
| 常量 | [`OPERATION_SAVE`](#member-gfsavepersistenceoperation-constants-operation_save) | `const OPERATION_SAVE: StringName = &"save"` |
| 常量 | [`OPERATION_LOAD`](#member-gfsavepersistenceoperation-constants-operation_load) | `const OPERATION_LOAD: StringName = &"load"` |
| 常量 | [`OPERATION_RESET`](#member-gfsavepersistenceoperation-constants-operation_reset) | `const OPERATION_RESET: StringName = &"reset"` |
| 方法 | [`_init`](#member-gfsavepersistenceoperation-methods-_init) | `func _init( request_id: int, operation: StringName, admitted: bool = true ) -> void:` |
| 方法 | [`get_request_id`](#member-gfsavepersistenceoperation-methods-get_request_id) | `func get_request_id() -> int:` |
| 方法 | [`get_operation`](#member-gfsavepersistenceoperation-methods-get_operation) | `func get_operation() -> StringName:` |
| 方法 | [`was_admitted`](#member-gfsavepersistenceoperation-methods-was_admitted) | `func was_admitted() -> bool:` |
| 方法 | [`get_status`](#member-gfsavepersistenceoperation-methods-get_status) | `func get_status() -> Status:` |
| 方法 | [`is_completed`](#member-gfsavepersistenceoperation-methods-is_completed) | `func is_completed() -> bool:` |
| 方法 | [`is_successful`](#member-gfsavepersistenceoperation-methods-is_successful) | `func is_successful() -> bool:` |
| 方法 | [`get_error_code`](#member-gfsavepersistenceoperation-methods-get_error_code) | `func get_error_code() -> Error:` |
| 方法 | [`get_read_result`](#member-gfsavepersistenceoperation-methods-get_read_result) | `func get_read_result() -> GFSaveStoreRead:` |
| 方法 | [`get_details`](#member-gfsavepersistenceoperation-methods-get_details) | `func get_details() -> Dictionary:` |
| 方法 | [`finish`](#member-gfsavepersistenceoperation-methods-finish) | `func finish( status: Status, code: Error, observation: GFSaveStoreRead = null, details: Dictionary = {} ) -> bool:` |

## 信号

<a id="member-gfsavepersistenceoperation-signals-completed"></a>

### `completed`

- API：`public`
- 首次版本：`unreleased`

```gdscript
signal completed(operation: GFSavePersistenceOperation)
```

请求首次完成时发出，订阅者可直接读取该操作的最终结果。

参数：

| 名称 | 说明 |
|---|---|
| `operation` | 已完成的请求。 |

## 枚举

<a id="member-gfsavepersistenceoperation-enums-status"></a>

### `Status`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum Status {
	## 后端仍在处理，或这次写入仍可能稍后发布。
	PENDING,
	## 后端已确认本次读取、写入或重置成功。
	SUCCEEDED,
	## 后端已确定本次操作失败。
	FAILED,
	## 写入被拒绝，验证细节可用于定位无效分区。
	INVALID_PAYLOAD,
	## 本次写入已停止发布，但后端无法确认此前是否成功写入。
	OUTCOME_UNKNOWN,
}
```

提交或读取的最终状态。未知写入由调用方在获得新证据前隔离。

## 常量

<a id="member-gfsavepersistenceoperation-constants-operation_save"></a>

### `OPERATION_SAVE`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const OPERATION_SAVE: StringName = &"save"
```

标识写入请求。

<a id="member-gfsavepersistenceoperation-constants-operation_load"></a>

### `OPERATION_LOAD`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const OPERATION_LOAD: StringName = &"load"
```

标识读取请求。

<a id="member-gfsavepersistenceoperation-constants-operation_reset"></a>

### `OPERATION_RESET`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const OPERATION_RESET: StringName = &"reset"
```

标识恢复重置请求。

## 方法

<a id="member-gfsavepersistenceoperation-methods-_init"></a>

### `_init`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func _init( request_id: int, operation: StringName, admitted: bool = true ) -> void:
```

创建待完成的后端操作。

参数：

| 名称 | 说明 |
|---|---|
| `request_id` | 后端分配的正数标识。 |
| `operation` | OPERATION_SAVE、OPERATION_LOAD 或 OPERATION_RESET。 |
| `admitted` | 是否已经接纳底层操作。 |

<a id="member-gfsavepersistenceoperation-methods-get_request_id"></a>

### `get_request_id`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_request_id() -> int:
```

获取请求唯一标识。

返回：请求唯一标识。

<a id="member-gfsavepersistenceoperation-methods-get_operation"></a>

### `get_operation`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_operation() -> StringName:
```

获取请求类型。

返回：请求类型。

<a id="member-gfsavepersistenceoperation-methods-was_admitted"></a>

### `was_admitted`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func was_admitted() -> bool:
```

获取后端接纳状态。

返回：后端接纳状态。

<a id="member-gfsavepersistenceoperation-methods-get_status"></a>

### `get_status`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_status() -> Status:
```

获取当前完成状态。

返回：当前完成状态。

<a id="member-gfsavepersistenceoperation-methods-is_completed"></a>

### `is_completed`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func is_completed() -> bool:
```

获取请求是否已完成。

返回：请求是否已完成。

<a id="member-gfsavepersistenceoperation-methods-is_successful"></a>

### `is_successful`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func is_successful() -> bool:
```

获取提交或读取是否成功。

返回：提交或读取是否成功。

<a id="member-gfsavepersistenceoperation-methods-get_error_code"></a>

### `get_error_code`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_error_code() -> Error:
```

获取请求错误码。

返回：请求错误码。

<a id="member-gfsavepersistenceoperation-methods-get_read_result"></a>

### `get_read_result`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_read_result() -> GFSaveStoreRead:
```

获取读取观察。

返回：读取观察。

<a id="member-gfsavepersistenceoperation-methods-get_details"></a>

### `get_details`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_details() -> Dictionary:
```

取出后端的独立诊断副本。

返回：诊断快照。

结构：

- `return`: 无诊断为空，有效载荷拒绝或重置时包含该操作的诊断字段。

<a id="member-gfsavepersistenceoperation-methods-finish"></a>

### `finish`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func finish( status: Status, code: Error, observation: GFSaveStoreRead = null, details: Dictionary = {} ) -> bool:
```

发布一次最终结果。读取操作的状态应与读取观察一致。 在主线程发布终态。工作线程可通过 finish.call_deferred() 交付结算；直接从工作线程调用返回 false。

参数：

| 名称 | 说明 |
|---|---|
| `status` | 待发布的终态。 |
| `code` | 成功为 OK，失败为具体原因。 |
| `observation` | 读取操作必填。 |
| `details` | 校验或恢复诊断。 |

返回：首次有效发布返回 true。

结构：

- `details`: 项目诊断，写入校验报告可含失败路径。
