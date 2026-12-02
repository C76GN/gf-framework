# GFSaveProfileUtility

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/profile/gf_save_profile_utility.gd`
- 模块：`Save`
- 继承：`GFUtility`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`10.0.0`

多 section 存档的异步协调器。 每个 profile 只串行推进一个当前 IO；超时后无法取消的写入会 detached 保留路径所有权。 连续保存通过 generation 合并为最新后续写入；读取在保存屏障后执行，并在主线程完成迁移、校验和 provider 事务化应用。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`profile_operation_completed`](#member-gfsaveprofileutility-signals-profile_operation_completed) | `signal profile_operation_completed(result: GFSaveProfileResult)` |
| 信号 | [`profile_state_changed`](#member-gfsaveprofileutility-signals-profile_state_changed) | `signal profile_state_changed( profile_id: StringName, previous_state: StringName, current_state: StringName )` |
| 常量 | [`STATE_IDLE`](#member-gfsaveprofileutility-constants-state_idle) | `const STATE_IDLE: StringName = &"idle"` |
| 常量 | [`STATE_PREPARING`](#member-gfsaveprofileutility-constants-state_preparing) | `const STATE_PREPARING: StringName = &"preparing"` |
| 常量 | [`STATE_SAVING`](#member-gfsaveprofileutility-constants-state_saving) | `const STATE_SAVING: StringName = &"saving"` |
| 常量 | [`STATE_LOADING`](#member-gfsaveprofileutility-constants-state_loading) | `const STATE_LOADING: StringName = &"loading"` |
| 常量 | [`STATE_RETRY_WAIT`](#member-gfsaveprofileutility-constants-state_retry_wait) | `const STATE_RETRY_WAIT: StringName = &"retry_wait"` |
| 常量 | [`STATE_APPLYING`](#member-gfsaveprofileutility-constants-state_applying) | `const STATE_APPLYING: StringName = &"applying"` |
| 常量 | [`STATE_DISPOSED`](#member-gfsaveprofileutility-constants-state_disposed) | `const STATE_DISPOSED: StringName = &"disposed"` |
| 属性 | [`save_preparation_work_budget_per_tick`](#member-gfsaveprofileutility-properties-save_preparation_work_budget_per_tick) | `var save_preparation_work_budget_per_tick: int = 64:` |
| 属性 | [`save_preparation_slice_budget`](#member-gfsaveprofileutility-properties-save_preparation_slice_budget) | `var save_preparation_slice_budget: int = 8:` |
| 属性 | [`save_preparation_time_budget_usec`](#member-gfsaveprofileutility-properties-save_preparation_time_budget_usec) | `var save_preparation_time_budget_usec: int = 2000:` |
| 方法 | [`get_sync_snapshot_limits`](#member-gfsaveprofileutility-methods-get_sync_snapshot_limits) | `static func get_sync_snapshot_limits() -> Dictionary:` |
| 方法 | [`measure_sync_snapshot`](#member-gfsaveprofileutility-methods-measure_sync_snapshot) | `static func measure_sync_snapshot(document_data: Dictionary) -> Dictionary:` |
| 方法 | [`ready`](#member-gfsaveprofileutility-methods-ready) | `func ready() -> void:` |
| 方法 | [`get_required_utilities`](#member-gfsaveprofileutility-methods-get_required_utilities) | `func get_required_utilities() -> Array[Script]:` |
| 方法 | [`begin_activation`](#member-gfsaveprofileutility-methods-begin_activation) | `func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:` |
| 方法 | [`begin_quiesce`](#member-gfsaveprofileutility-methods-begin_quiesce) | `func begin_quiesce(scope: GFAsyncScope) -> GFAsyncCompletion:` |
| 方法 | [`tick`](#member-gfsaveprofileutility-methods-tick) | `func tick(_delta: float) -> void:` |
| 方法 | [`dispose`](#member-gfsaveprofileutility-methods-dispose) | `func dispose() -> void:` |
| 方法 | [`setup`](#member-gfsaveprofileutility-methods-setup) | `func setup(storage: GFSaveProfileStore, clock: GFClock = null) -> GFSaveProfileUtility:` |
| 方法 | [`register_profile`](#member-gfsaveprofileutility-methods-register_profile) | `func register_profile(profile: GFSaveProfile, migrations: GFSaveMigrationRegistry = null) -> Dictionary:` |
| 方法 | [`unregister_profile`](#member-gfsaveprofileutility-methods-unregister_profile) | `func unregister_profile(profile_id: StringName) -> bool:` |
| 方法 | [`save_profile`](#member-gfsaveprofileutility-methods-save_profile) | `func save_profile(profile_id: StringName, request: GFSaveProfileRequest = null) -> GFSaveProfileOperation:` |
| 方法 | [`load_profile`](#member-gfsaveprofileutility-methods-load_profile) | `func load_profile( profile_id: StringName, context: Dictionary = {}, metadata: Dictionary = {} ) -> GFSaveProfileOperation:` |
| 方法 | [`flush_profile`](#member-gfsaveprofileutility-methods-flush_profile) | `func flush_profile(profile_id: StringName, metadata: Dictionary = {}) -> GFSaveProfileOperation:` |
| 方法 | [`get_persisted_generation`](#member-gfsaveprofileutility-methods-get_persisted_generation) | `func get_persisted_generation(profile_id: StringName) -> int:` |
| 方法 | [`get_profile_state_snapshot`](#member-gfsaveprofileutility-methods-get_profile_state_snapshot) | `func get_profile_state_snapshot(profile_id: StringName) -> Dictionary:` |

## 信号

<a id="member-gfsaveprofileutility-signals-profile_operation_completed"></a>

### `profile_operation_completed`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
signal profile_operation_completed(result: GFSaveProfileResult)
```

任一 profile 操作进入终态时发出。

参数：

| 名称 | 说明 |
|---|---|
| `result` | 隔离终态结果。 |

<a id="member-gfsaveprofileutility-signals-profile_state_changed"></a>

### `profile_state_changed`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
signal profile_state_changed( profile_id: StringName, previous_state: StringName, current_state: StringName )
```

profile 状态机发生变化时发出。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |
| `previous_state` | 变化前状态。 |
| `current_state` | 变化后状态。 |

## 常量

<a id="member-gfsaveprofileutility-constants-state_idle"></a>

### `STATE_IDLE`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
const STATE_IDLE: StringName = &"idle"
```

Profile 空闲。

<a id="member-gfsaveprofileutility-constants-state_preparing"></a>

### `STATE_PREPARING`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
const STATE_PREPARING: StringName = &"preparing"
```

正在主线程分片准备 section Snapshot。

<a id="member-gfsaveprofileutility-constants-state_saving"></a>

### `STATE_SAVING`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
const STATE_SAVING: StringName = &"saving"
```

正在等待保存 IO。

<a id="member-gfsaveprofileutility-constants-state_loading"></a>

### `STATE_LOADING`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
const STATE_LOADING: StringName = &"loading"
```

正在等待读取 IO。

<a id="member-gfsaveprofileutility-constants-state_retry_wait"></a>

### `STATE_RETRY_WAIT`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
const STATE_RETRY_WAIT: StringName = &"retry_wait"
```

正在等待有界重试截止时间。

<a id="member-gfsaveprofileutility-constants-state_applying"></a>

### `STATE_APPLYING`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
const STATE_APPLYING: StringName = &"applying"
```

正在迁移、校验或事务化应用 section。

<a id="member-gfsaveprofileutility-constants-state_disposed"></a>

### `STATE_DISPOSED`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
const STATE_DISPOSED: StringName = &"disposed"
```

Utility 已释放。

## 属性

<a id="member-gfsaveprofileutility-properties-save_preparation_work_budget_per_tick"></a>

### `save_preparation_work_budget_per_tick`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
var save_preparation_work_budget_per_tick: int = 64:
```

每帧全部 Profile 共享的保存准备 work-unit 预算。 该预算是协作式上界；框架无法抢占单次 Provider 回调，因此 Provider 必须保证 每个 work unit 的成本有界。

<a id="member-gfsaveprofileutility-properties-save_preparation_slice_budget"></a>

### `save_preparation_slice_budget`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
var save_preparation_slice_budget: int = 8:
```

单个 Profile 每次轮转最多获得的准备 work units。

<a id="member-gfsaveprofileutility-properties-save_preparation_time_budget_usec"></a>

### `save_preparation_time_budget_usec`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
var save_preparation_time_budget_usec: int = 2000:
```

每帧保存准备的软时间预算（微秒）；为 0 时只使用确定性 work-unit 预算。 时间预算只能阻止开始下一个协作式 slice，不能抢占正在运行的 Provider 回调。

## 方法

<a id="member-gfsaveprofileutility-methods-get_sync_snapshot_limits"></a>

### `get_sync_snapshot_limits`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
static func get_sync_snapshot_limits() -> Dictionary:
```

获取同步确认文档捕获的固定预算；不等于远端上传预算。

返回：独立的规范编码预算。

结构：

- `return`: Dictionary with max_depth:int,max_items:int,max_output_bytes:int,max_string_length:int.

<a id="member-gfsaveprofileutility-methods-measure_sync_snapshot"></a>

### `measure_sync_snapshot`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
static func measure_sync_snapshot(document_data: Dictionary) -> Dictionary:
```

只读测量完整同步文档封套，不创建确认快照或复制未经验证的数据。

参数：

| 名称 | 说明 |
|---|---|
| `document_data` | 调用期间保持不变的完整文档数据。 |

返回：预算报告；失败 observed 只包含已遍历部分。

结构：

- `document_data`: GFSaveDocument 封套；这里只检查原生值与捕获预算，不代替 schema 验证。
- `return`: Dictionary with ok:bool,error_kind:StringName,path:String,layer:StringName,limits:Dictionary,observed:Dictionary.

<a id="member-gfsaveprofileutility-methods-ready"></a>

### `ready`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func ready() -> void:
```

在架构 ready 阶段采用已注册的 Storage 和 Time 服务。 `setup()` 显式注入的依赖不会被覆盖。

<a id="member-gfsaveprofileutility-methods-get_required_utilities"></a>

### `get_required_utilities`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func get_required_utilities() -> Array[Script]:
```

声明架构模式下必须显式注册的 Storage 依赖。 `setup()` 仍可用于 standalone 测试与非 Architecture 所有权场景；进入 Architecture 生命周期时不会因此绕过 GFSaveProfileStore 的显式注册要求。

返回：仅包含 GFSaveProfileStore 的依赖声明。

<a id="member-gfsaveprofileutility-methods-begin_activation"></a>

### `begin_activation`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:
```

激活 Profile 服务；底层 Storage 未配置时失败，不创建业务 profile。

参数：

| 名称 | 说明 |
|---|---|
| `_scope` | 当前 Profile 服务激活阶段的取消作用域。 |

返回：Storage 可用且实例未 dispose/quiesce 时成功，否则返回失败终态。

<a id="member-gfsaveprofileutility-methods-begin_quiesce"></a>

### `begin_quiesce`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func begin_quiesce(scope: GFAsyncScope) -> GFAsyncCompletion:
```

关闭新 profile 工作准入，并等待已接纳 operation、preparation、retry 与 detached 写入收敛。 静默期间不会注册业务 profile，也不会取消已接纳工作；这些工作继续由 lifecycle tick 和底层 Storage 完成回调推进。

参数：

| 名称 | 说明 |
|---|---|
| `scope` | 当前 Profile 服务静默阶段的取消作用域。 |

返回：所有已接纳工作进入终态后成功的一次性完成源。

<a id="member-gfsaveprofileutility-methods-tick"></a>

### `tick`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func tick(_delta: float) -> void:
```

推进到期重试。

参数：

| 名称 | 说明 |
|---|---|
| `_delta` | 未使用；重试只读取注入时钟的单调时间。 |

<a id="member-gfsaveprofileutility-methods-dispose"></a>

### `dispose`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func dispose() -> void:
```

终止所有未完成操作并释放底层信号连接。

<a id="member-gfsaveprofileutility-methods-setup"></a>

### `setup`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func setup(storage: GFSaveProfileStore, clock: GFClock = null) -> GFSaveProfileUtility:
```

显式注入底层存储和可选时钟。

参数：

| 名称 | 说明 |
|---|---|
| `storage` | 负责规范标识、读写与恢复授权的 Profile 存储后端。 |
| `clock` | 可选单调时钟；为空时保留当前时钟。 |

返回：当前 Utility；准入关闭、参数无效、已释放、处于不安全回调或已有 profile 时返回 null。

<a id="member-gfsaveprofileutility-methods-register_profile"></a>

### `register_profile`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func register_profile(profile: GFSaveProfile, migrations: GFSaveMigrationRegistry = null) -> Dictionary:
```

注册一个 profile 及其可选迁移注册表。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | profile 声明和 section providers。 |
| `migrations` | 该 profile 的迁移注册表。 |

返回：包含 registered、规范存储标识和全部校验问题的结构化报告。

结构：

- `return`: GFValidationReportDictionary-compatible report with registered, profile_id, schema_id, canonical_storage_key, issues, counts, summary, and next_actions.

<a id="member-gfsaveprofileutility-methods-unregister_profile"></a>

### `unregister_profile`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func unregister_profile(profile_id: StringName) -> bool:
```

注销空闲 profile。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |

返回：准入开放、回调安全且 profile 空闲并无任何待处理工作时返回 true。

<a id="member-gfsaveprofileutility-methods-save_profile"></a>

### `save_profile`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func save_profile(profile_id: StringName, request: GFSaveProfileRequest = null) -> GFSaveProfileOperation:
```

请求异步保存 profile。 在途写入期间的新请求只保留最新 generation；每个句柄在覆盖自身 generation 的写入成功或失败后完成。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |
| `request` | 一次性保存请求；null 表示三个元数据字典均为空。 |

返回：保存操作句柄；无效请求返回已失败句柄。

<a id="member-gfsaveprofileutility-methods-load_profile"></a>

### `load_profile`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func load_profile( profile_id: StringName, context: Dictionary = {}, metadata: Dictionary = {} ) -> GFSaveProfileOperation:
```

请求异步读取、迁移、校验并应用 profile。 捕获调用时的写入屏障。受管对账成功后从已采用的持久化状态读取，新的保存会建立下一道屏障。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |
| `context` | 迁移和 provider 应用使用的临时上下文。 |
| `metadata` | 仅写入终态结果的调用方元数据。 |

返回：读取操作句柄；无效请求返回已失败句柄。

结构：

- `context`: Dictionary with caller-defined ephemeral operation data.
- `metadata`: Dictionary with caller-defined result metadata.

<a id="member-gfsaveprofileutility-methods-flush_profile"></a>

### `flush_profile`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func flush_profile(profile_id: StringName, metadata: Dictionary = {}) -> GFSaveProfileOperation:
```

等待调用时的写入屏障。严格对账成功后，屏障回到最近确认写入的代次，原未知保存仍保留其终态。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |
| `metadata` | 仅写入终态结果的调用方元数据。 |

返回：flush 操作句柄；没有待保存 generation 时立即成功。

结构：

- `metadata`: Dictionary with caller-defined result metadata.

<a id="member-gfsaveprofileutility-methods-get_persisted_generation"></a>

### `get_persisted_generation`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func get_persisted_generation(profile_id: StringName) -> int:
```

获取已成功持久化的 generation。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |

返回：未注册或从未保存时返回 0。

<a id="member-gfsaveprofileutility-methods-get_profile_state_snapshot"></a>

### `get_profile_state_snapshot`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func get_profile_state_snapshot(profile_id: StringName) -> Dictionary:
```

获取稳定状态机快照。

参数：

| 名称 | 说明 |
|---|---|
| `profile_id` | profile ID。 |

返回：profile 状态摘要；未注册时为空字典。

结构：

- `return`: Dictionary with profile_id, schema_id, state, generation, persisted_generation, failed_generation, save_queue_size, load_queue_size, flush_queue_size, current_generation, attempt_count, schedule_enqueued, preparation_enqueued, preparation_phase, preparation_provider_index, preparation_section_id, preparation_work_units, preparation_duration_msec, storage_duration_msec, write_outcome_unknown, unknown_write_generations, detached_write_count, and detached_storage_request_ids.
