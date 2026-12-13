## GFStorageUtility: 基于 `user://` 的轻量存档系统。
##
## 支持槽位存档、元数据分离读取、`Resource` 存取，
## 以及可配置 codec、完整性校验、版本迁移和简单混淆，适合通用本地持久化场景。
## 所有公开文件与目录入口只接受当前 Storage root 内的规范相对路径；运行时不提供
## 任意绝对路径能力，需要访问外部路径的可信编辑器工具应直接使用其自有 FileAccess 边界。
## 这是 GF API 的词法路径与所有权边界，不是抵御同进程 FileAccess、宿主链接或挂载点的文件系统沙箱。
## 该混淆不提供安全加密能力，请勿用于保护敏感数据。
## `Resource` 存取只面向项目生成或项目已确认来源与格式的本地文件；它不是未确认来源资源的沙盒化导入器。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFStorageUtility
extends GFUtility


# --- 信号 ---

## 解码数据失败或发现完整性校验失败后发出。
## [br]
## @api public
## [br]
## @param file_name: 文件名。
## [br]
## @param error: 错误描述。
signal data_integrity_failed(file_name: String, error: String)

## 数据版本迁移后发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param file_name: 文件名。
## [br]
## @param from_version: 原版本。
## [br]
## @param to_version: 目标版本。
signal data_migrated(
	file_name: String,
	from_version: int,
	to_version: int
)

## 异步保存完成后发出。
## [br]
## @api public
## [br]
## @param file_name: 文件名。
## [br]
## @param error: Godot 的 Error 结果码。
signal save_completed(file_name: String, error: Error)

## 异步读取完成后发出。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param file_name: 文件名。
## [br]
## @param result: 强类型读取结果。
signal load_completed(file_name: String, result: GFStorageReadResult)


# --- 枚举 ---

## 异步 Storage 请求的执行模式。
## [br]
## @api public
## [br]
## @since 11.0.0
enum AsyncExecutionMode {
	## 自动选择；无线程能力的构建使用 cooperative，否则使用线程。
	AUTOMATIC = 0,
	## 强制使用线程；无线程能力时 activation 确定性失败。
	THREADED = 1,
	## 由 lifecycle tick 在主线程逐项推进，不创建 Thread。
	COOPERATIVE = 2,
}


## 表示异步任务在内部队列和执行器中的状态。
## [br]
## @api private
## [br]
enum _AsyncTaskState {
	## 等待执行器选择。
	QUEUED,
	## 已被执行器接受。
	ACCEPTED,
	## 工作回调正在运行。
	RUNNING,
	## 工作已结束，正在处理终态。
	SETTLING,
}


# --- 常量 ---

## 记录当前操作遇到的底层文件或目录错误。
## [br]
## @api private
const _IO_TRACE = preload("res://addons/gf/standard/utilities/storage/gf_storage_io_trace.gd")

## 预加载存储逻辑文件族帮助器脚本。
## [br]
## @api private
## [br]
const _GF_STORAGE_FAMILY_STORE_SCRIPT = preload("res://addons/gf/standard/utilities/storage/gf_storage_family_store.gd")

## 单文件事务准备记录使用的 schema 标识。
## [br]
## @api private
## [br]
const _TRANSACTION_PREPARE_SCHEMA: String = "gf.storage.transaction-prepare"

## 多文件事务提交记录使用的 schema 标识。
## [br]
## @api private
## [br]
const _TRANSACTION_COMMIT_SCHEMA: String = "gf.storage.transaction-commit"

## 事务标记记录当前支持的 schema 版本。
## [br]
## @api private
## [br]
const _TRANSACTION_MARKER_SCHEMA_VERSION: int = 2

## 单个事务允许包含的文件成员上限。
## [br]
## @api private
## [br]
const _MAX_TRANSACTION_FILES: int = 64

## 异步存档载荷验证允许遍历的最大嵌套深度。
## [br]
## @api private
## [br]
const _PAYLOAD_VALIDATION_MAX_DEPTH: int = 128

## 异步存档载荷验证允许访问的最大值数量。
## [br]
## @api private
## [br]
const _PAYLOAD_VALIDATION_MAX_VALUES: int = 1_000_000

## 异步存档载荷验证允许计量的最大字节数。
## [br]
## @api private
## [br]
const _PAYLOAD_VALIDATION_MAX_BYTES: int = 64 * 1024 * 1024

## 保留的异步迟到结算记录容量上限。
## [br]
## @api private
## [br]
const _ASYNC_LATE_SETTLEMENT_CAPACITY: int = 64

## 删除事务中备份文件成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_BACKUP: StringName = &"backup"

## 删除事务中准备记录暂存成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_TRANSACTION_PREPARE_PENDING: StringName = &"transaction_prepare_pending"

## 删除事务中准备记录成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_TRANSACTION_PREPARE: StringName = &"transaction_prepare"

## 删除事务中提交记录暂存成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_TRANSACTION_COMMIT_PENDING: StringName = &"transaction_commit_pending"

## 删除事务中提交记录成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_TRANSACTION_COMMIT: StringName = &"transaction_commit"

## 删除事务中候选文件成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_CANDIDATE: StringName = &"candidate"

## 删除事务中资源阶段文件成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_RESOURCE_STAGE: StringName = &"resource_stage"

## 删除事务中最终文件成员的标识。
## [br]
## @api private
## [br]
const _DELETE_MEMBER_FINAL: StringName = &"final"

## 重置事务中逻辑目录成员的标识。
## [br]
## @api private
## [br]
const _RESET_MEMBER_CATALOG: StringName = &"catalog"

## 重置事务中文件族容器成员的标识。
## [br]
## @api private
## [br]
const _RESET_MEMBER_FAMILY_CONTAINER: StringName = &"family_container"

## 重置事务中意图记录成员的标识。
## [br]
## @api private
## [br]
const _RESET_MEMBER_INTENT: StringName = &"reset_intent"

## 文件族重置意图记录使用的 schema 标识。
## [br]
## @api private
## [br]
const _RESET_INTENT_SCHEMA: String = "gf.storage.family-reset-intent"

## 文件族重置意图记录当前支持的 schema 版本。
## [br]
## @api private
## [br]
const _RESET_INTENT_SCHEMA_VERSION: int = 1

## 构造重置暂存目录名时使用的分隔后缀。
## [br]
## @api private
## [br]
const _RESET_STAGING_SEPARATOR: String = ".reset-"

## 重置意图文件名使用的后缀。
## [br]
## @api private
## [br]
const _RESET_INTENT_SUFFIX: String = ".intent.json"

## 重置意图记录允许读取的最大字节数。
## [br]
## @api private
## [br]
const _RESET_MAX_INTENT_BYTES: int = 16 * 1024

## 重置目录树遍历允许的最大深度。
## [br]
## @api private
## [br]
const _RESET_MAX_TREE_DEPTH: int = 16

## 单棵重置目录树允许遍历的最大条目数。
## [br]
## @api private
## [br]
const _RESET_MAX_TREE_ENTRIES: int = 1024

## 重置反向扫描允许访问的最大目录条目数。
## [br]
## @api private
## [br]
const _RESET_MAX_REVERSE_SCAN_ENTRIES: int = 16 * 1024

## 单个重置恢复分片允许检查的最大条目数。
## [br]
## @api private
## [br]
const _RESET_MAX_SHARD_ENTRIES: int = 256

## 允许检查的待恢复重置意图数量上限。
## [br]
## @api private
## [br]
const _RESET_MAX_PENDING_INTENTS: int = 1024

## 递归枚举文件时默认允许进入的最大目录深度。
## [br]
## @api public
const DEFAULT_MAX_LIST_DEPTH: int = 32

## 单次文件枚举默认最多返回的文件数量。
## [br]
## @api public
const DEFAULT_MAX_LISTED_FILES: int = 10000


# --- 公共变量 ---

## 用于简单 XOR + Base64 混淆的密钥；为 `0` 时直接保存明文 JSON。该字段不是安全加密密钥。
## [br]
## @api public
var encrypt_key: int = 42

## Storage root 的 portable logical 目录名；为空时使用 `user://`。
## 首次 activation、显式 `init()` 或合法 I/O 尝试后冻结；非法配置失败关闭。
## [br]
## @api public
## [br]
## @since 3.17.0
var save_dir_name: String = "saves":
	set(value):
		var _root_changed: bool = value != save_dir_name
		if _storage_root_frozen and _root_changed:
			push_error("[GFStorageUtility][storage_utility.root_frozen] save_dir_name is frozen after Storage initialization; create a new utility for another root.")
			return
		save_dir_name = value
		if _family_store != null:
			var _storage_root_path: String = GFStorageFamilyStore.make_storage_root_path_for_framework(value)
			if not _storage_root_path.is_empty():
				var _configured: bool = _family_store.configure_for_framework(_storage_root_path)
				if _root_changed:
					_storage_reconciled = false

## 存档 codec。为 null 时会自动创建默认 GFStorageCodec。
## [br]
## @api public
var codec: GFStorageCodec = GFStorageCodec.new()

## 数据 payload 文件读取前允许的最大物理字节数，默认 64 MiB；保存时最终编码文件同样受限，混淆后的 Base64 字节也计入。
## 只能设置正数，无效赋值保留原值。异步请求在入队时捕获该值；不限制 ResourceLoader 或内部 ownership/事务记录。
## [br]
## @api public
## [br]
## @since 12.0.0
var max_read_bytes: int = 64 * 1024 * 1024:
	set(value):
		if value <= 0:
			push_error("[GFStorageUtility][storage_utility.read_limit_invalid] max_read_bytes must be positive.")
			return
		max_read_bytes = value

## 数据序列化格式。
## [br]
## @api public
var file_format: GFStorageCodec.Format = GFStorageCodec.Format.JSON

## 是否压缩存档载荷。
## [br]
## @api public
var use_compression: bool = false

## JSON 读取时是否把接近整数的 float 归一为 int。Binary 格式不受影响。
## [br]
## @api public
var normalize_json_numbers: bool = false

## 是否写入并校验 SHA-256 完整性校验。
## [br]
## @api public
var use_integrity_checksum: bool = false

## 完整性校验失败时是否拒绝读取。
## [br]
## @api public
var strict_integrity: bool = true

## 启用完整性校验时，是否要求文档包含 `__gf_storage_document.integrity.digest`。
## [br]
## @api public
## [br]
## @since 1.24.0
var require_integrity_checksum: bool = true

## 是否写入时间戳、编码格式和压缩方式等诊断元数据。
## 数据版本始终写入独立文档 metadata，不受该选项影响。
## [br]
## @api public
## [br]
## @since 9.0.0
var include_storage_metadata: bool = false

## 是否允许通过 `load_resource()` 调用 Godot `ResourceLoader`。默认关闭，避免未确认来源文件进入资源加载链路。
## [br]
## @api public
## [br]
## @since 6.0.0
var allow_resource_loads: bool = false

## `load_resource()` 允许读取的文件扩展名。不包含点号；空列表表示不允许任何 Resource 读取。
## [br]
## @api public
## [br]
## @since 6.0.0
var allowed_resource_load_extensions: PackedStringArray = PackedStringArray(["tres", "res"])

## `load_resource()` 允许的类型提示。空列表表示不允许任何 Resource 读取；启用时 `type_hint` 必须精确匹配其中之一。
## [br]
## @api public
## [br]
## @since 6.0.0
var allowed_resource_load_type_hints: PackedStringArray = PackedStringArray()

## `load_resource()` 是否要求调用方传入非空 `type_hint`。
## [br]
## @api public
## [br]
## @since 6.0.0
var require_resource_load_type_hint: bool = true

## 异步 Storage 请求的执行模式。首个合法异步请求入队后冻结。
## [br]
## @api public
## [br]
## @since 11.0.0
var async_execution_mode: AsyncExecutionMode = AsyncExecutionMode.AUTOMATIC:
	set(value):
		if value == async_execution_mode:
			return
		if not AsyncExecutionMode.values().has(value):
			push_error("[GFStorageUtility][storage_utility.execution_mode_invalid] async_execution_mode is not a valid enumeration value.")
			return
		if _async_execution_mode_frozen:
			push_error("[GFStorageUtility][storage_utility.execution_mode_frozen] async_execution_mode is frozen after the first asynchronous request.")
			return
		async_execution_mode = value

## 线程模式同时运行的异步存取线程数量，小于 1 时会被钳制为 1。
## cooperative 模式固定每个 lifecycle tick 最多执行一个任务。
## [br]
## @api public
## [br]
## @since 3.17.0
var max_async_thread_count: int = 4:
	set(value):
		max_async_thread_count = maxi(value, 1)

## 当前存档数据版本。小于 1 会被钳制为 1。
## [br]
## @api public
var save_version: int = 1:
	set(value):
		save_version = maxi(value, 1)

## 为 true 时，读取旧版本存档必须存在完整迁移链，不能仅更新数据版本。
## [br]
## @api public
## [br]
## @since 9.0.0
var strict_schema_migrations: bool = false

## 读取旧版本数据时需要补齐的新字段默认值。
## [br]
## @api public
## [br]
## @schema default_values_for_new_keys: Dictionary，包含迁移旧存档时合并进去的新字段默认值。
var default_values_for_new_keys: Dictionary = {}

## 最近一次同步或异步读取结果；尚未读取或 dispose 后为 null。
## [br]
## @api public
## [br]
## @since 9.0.0
var last_load_result: GFStorageReadResult


# --- 私有变量 ---

## 当前已接受或正在结算的异步任务记录。
## [br]
## @api private
## [br]
var _async_tasks: Array[Dictionary] = []

## 等待调度启动的异步任务队列。
## [br]
## @api private
## [br]
var _async_queue: Array[Dictionary] = []

## 按逻辑文件键登记的异步任务所有权锁。
## [br]
## @api private
## [br]
var _async_file_locks: Dictionary = {}

## 正在完成物理结算的异步记录索引。
## [br]
## @api private
## [br]
var _async_settling_records: Dictionary = {}

## 按请求编号登记的异步调用方观察者。
## [br]
## @api private
## [br]
var _async_observers: Dictionary = {}

## 容量受限的迟到异步结算记录。
## [br]
## @api private
## [br]
var _async_late_settlements: Array[Dictionary] = []

## 异步请求与结果时间戳使用的时钟。
## [br]
## @api private
## [br]
var _clock: GFClock = GFClock.new()

## 下一个异步请求编号。
## [br]
## @api private
## [br]
var _next_async_request_id: int = 1

## 下一个异步请求消费者编号。
## [br]
## @api private
## [br]
var _next_async_consumer_id: int = 1

## 下一个异步任务记录编号。
## [br]
## @api private
## [br]
var _next_async_record_id: int = 1

## 下一个异步事务编号。
## [br]
## @api private
## [br]
var _next_async_transaction_id: int = 1

## 下一个文件族重置授权编号。
## [br]
## @api private
## [br]
var _next_family_reset_authorization_id: int = 1

## 异步调度循环当前是否正在运行。
## [br]
## @api private
## [br]
var _async_scheduler_running: bool = false

## 是否已请求异步调度循环再次运行。
## [br]
## @api private
## [br]
var _async_scheduler_requested: bool = false

## 仅启动可运行任务的调度过程当前是否正在运行。
## [br]
## @api private
## [br]
var _async_start_only_running: bool = false

## 是否已请求仅启动任务的调度过程再次运行。
## [br]
## @api private
## [br]
var _async_start_only_requested: bool = false

## 当前异步完成回调的重入深度。
## [br]
## @api private
## [br]
var _async_completion_depth: int = 0

## 当前异步任务执行过程的重入深度。
## [br]
## @api private
## [br]
var _async_execution_depth: int = 0

## 是否因执行或完成回调重入而延后 dispose。
## [br]
## @api private
## [br]
var _async_deferred_dispose_requested: bool = false

## 异步执行模式是否已在首次请求时冻结。
## [br]
## @api private
## [br]
var _async_execution_mode_frozen: bool = false

## 首次异步请求确定的有效执行模式。
## [br]
## @api private
## [br]
var _effective_async_execution_mode: AsyncExecutionMode = AsyncExecutionMode.AUTOMATIC

## 当前是否正在等待并释放异步任务。
## [br]
## @api private
## [br]
var _is_disposing: bool = false

## 同步及异步存储 I/O 是否接受新请求。
## [br]
## @api private
## [br]
var _io_admission_open: bool = true

## 内部同步读取对下一次 load_data 的一次性投影请求；入口先消费，等待与回调中的普通重入不会继承。
## [br]
## @api private
var _json_projection_requested: bool = false

## 自定义 migrate_data 调用父实现时，将实际默认字段绑定到当前读取；嵌套读取单独持有自己的结果。
## [br]
## @api private
var _migration_projection: GFStorageReadResult

## 当前待完成的静默等待结果；非 null 时表示已请求 quiesce。
## [br]
## @api private
## [br]
var _quiesce_completion: GFAsyncCompletion = null

## 按版本迁移键登记的迁移回调。
## [br]
## @api private
## [br]
var _migration_steps: Dictionary = {}

## 验证和转换存储路径的策略对象。
## [br]
## @api private
## [br]
var _path_policy: _StoragePathPolicy

## 执行受路径策略约束的文件操作帮助器。
## [br]
## @api private
## [br]
var _file_ops: _StorageFileOps

## 管理逻辑文件族与存储目录的帮助器。
## [br]
## @api private
## [br]
var _family_store: GFStorageFamilyStore

## 管理多文件事务及其恢复的帮助器。
## [br]
## @api private
## [br]
var _transaction_manager: _StorageTransactionManager

## 用于标识由此工具创建的读取结果的来源令牌。
## [br]
## @api private
## [br]
var _read_result_origin_token: String = ""

## 存储根路径是否已冻结。
## [br]
## @api private
## [br]
var _storage_root_frozen: bool = false

## 当前存储目录是否已完成事务恢复与协调。
## [br]
## @api private
## [br]
var _storage_reconciled: bool = false

## 下一次版本读取使用的内部保护状态。
## [br]
## @api private
## [br]
var _next_revision_read_guard: int = -1


# --- Godot 生命周期方法 ---

## 生成读取结果来源令牌并初始化存储帮助器。
## [br]
## @api private
## [br]
func _init() -> void:
	_read_result_origin_token = GFUuid.generate_v4()
	_ensure_storage_helpers()


# --- GF 生命周期方法 ---

## 初始化存储目录和内部帮助器。
## [br]
## @api public
func init() -> void:
	if not _io_admission_open:
		return
	ignore_pause = true
	var layout_error: Error = _ensure_storage_ready()
	if layout_error != OK:
		push_error("[GFStorageUtility][storage_utility.layout_initialization_failed] Cannot initialize the private Storage layout, error code: %s." % layout_error)


## 等待并清理异步存取任务。
## [br]
## @api public
func dispose() -> void:
	if _is_disposing:
		return
	_io_admission_open = false
	if _async_completion_depth > 0 or _async_execution_depth > 0:
		_async_deferred_dispose_requested = true
		return
	_async_deferred_dispose_requested = false
	_is_disposing = true
	_wait_for_async_tasks()
	_async_tasks.clear()
	_async_queue.clear()
	_async_file_locks.clear()
	_async_settling_records.clear()
	_async_observers.clear()
	_async_scheduler_requested = false
	_async_start_only_requested = false
	_migration_steps.clear()
	_storage_reconciled = false
	last_load_result = null
	_release_storage_helpers()
	_is_disposing = false
	_async_deferred_dispose_requested = false
	_try_complete_quiesce()


## 驱动异步存档任务完成检查；cooperative 模式还会在主线程执行至多一个完整 I/O。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param _delta: 本帧时间增量（秒），默认实现不直接使用。
func tick(_delta: float = 0.0) -> void:
	_poll_async_tasks()
	_try_complete_quiesce()


## 激活 Storage 的同步与异步 I/O 准入。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param _scope: 当前 Storage 激活阶段的取消作用域。
## [br]
## 强制线程模式缺少 `threads` 能力时，失败 metadata.error_code 为 ERR_CANT_CREATE。
## [br]
## @return 成功打开 I/O 准入；否则返回失败终态。
func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:
	var completion: GFAsyncCompletion = GFAsyncCompletion.new()
	if _is_disposing or _async_deferred_dispose_requested:
		var _failed: bool = completion.fail("Storage utility is disposing.")
		return completion
	if _quiesce_completion != null:
		var _failed_quiesced: bool = completion.fail("Storage utility cannot reactivate after quiesce.")
		return completion
	if (_get_effective_async_execution_mode() == AsyncExecutionMode.THREADED and not has_async_thread_capability_for_framework()):
		_io_admission_open = false
		var _failed_capability: bool = completion.fail(
			"Storage threaded execution is unavailable on this runtime.",
			{ "error_code": ERR_CANT_CREATE }
		)
		return completion
	_quiesce_completion = null
	_io_admission_open = true
	ignore_pause = true
	_storage_reconciled = false
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		_io_admission_open = false
		var _failed_readiness: bool = completion.fail(
			"Storage private layout could not be activated.",
			{ "error_code": readiness_error }
		)
		return completion
	var _succeeded: bool = completion.succeed()
	return completion


## 关闭新 I/O 准入，并等待此前接纳的队列、执行任务和文件锁全部收敛。
##
## 已接纳任务继续由 lifecycle tick 推进；强制 dispose 仍会使用同步 join fallback。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param scope: 当前 Storage 静默阶段的取消作用域。
## [br]
## @return 队列、任务和锁全部终态后成功的一次性完成源。
func begin_quiesce(scope: GFAsyncScope) -> GFAsyncCompletion:
	_io_admission_open = false
	if _quiesce_completion != null:
		return _quiesce_completion
	_quiesce_completion = GFAsyncCompletion.new()
	if scope != null:
		var _bound: bool = _quiesce_completion.bind_cancel_token(scope)
	_try_complete_quiesce()
	return _quiesce_completion


# --- 公共方法（Resource 存取） ---

## 保存一个 `Resource` 文件。
## [br]
## @api public
## [br]
## @param file_name: 目标文件名。
## [br]
## @param resource: 要保存的资源实例。
## [br]
## @return Godot 的 `Error` 结果码。
func save_resource(file_name: String, resource: Resource) -> Error:
	if not _io_admission_open:
		return ERR_UNAVAILABLE
	if not _validate_public_resource_file_name(file_name, "save_resource"):
		return ERR_INVALID_PARAMETER
	if resource == null:
		push_error("[GFStorageUtility][storage_utility.resource_null] Cannot save_resource: resource is null.")
		return ERR_INVALID_PARAMETER

	init()
	if not _wait_for_async_tasks_for_file(file_name):
		return ERR_BUSY
	if not _is_sync_io_admission_current():
		return ERR_UNAVAILABLE
	var prepare_error: Error = _prepare_family_for_write(file_name)
	if prepare_error != OK:
		return prepare_error
	var marker_error: Error = _write_transaction_markers(
		[file_name],
		false
	)
	if marker_error != OK:
		return marker_error

	var descriptor: Dictionary = _make_family_descriptor(file_name)
	var temp_path: String = GFVariantData.get_option_string(descriptor, "candidate_path")
	var resource_temp_path: String = GFVariantData.get_option_string(descriptor, "resource_stage_path")
	var remove_stage_error: Error = _remove_absolute_file(resource_temp_path)
	if remove_stage_error != OK:
		var cleanup_error: Error = _cleanup_transaction_files([file_name])
		return remove_stage_error if cleanup_error == OK else cleanup_error
	var dir_error: Error = _ensure_parent_directory(temp_path)
	if dir_error != OK:
		var cleanup_error: Error = _cleanup_transaction_files([file_name])
		return dir_error if cleanup_error == OK else cleanup_error
	var save_error: Error = ResourceSaver.save(resource, resource_temp_path)
	if save_error != OK:
		_remove_file_if_exists(resource_temp_path)
		var cleanup_error: Error = _cleanup_transaction_files([file_name])
		return save_error if cleanup_error == OK else cleanup_error
	var copy_error: Error = _copy_file_bytes(resource_temp_path, temp_path)
	_remove_file_if_exists(resource_temp_path)
	if copy_error != OK:
		var cleanup_error: Error = _cleanup_transaction_files([file_name])
		return copy_error if cleanup_error == OK else cleanup_error
	return _commit_transaction(
		[file_name],
		true
	)


## 读取一个 `Resource` 文件。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param type_hint: 可选类型提示。
## [br]
## @return 读取到的资源实例；不存在时返回 `null`。
## [br]
## 该方法会调用 Godot `ResourceLoader`，默认关闭。调用方必须先启用 `allow_resource_loads`，并通过类型提示 allowlist、扩展名 allowlist 与存储路径策略收窄加载边界。
func load_resource(file_name: String, type_hint: String = "") -> Resource:
	if not _io_admission_open:
		return null
	if not _validate_public_resource_file_name(file_name, "load_resource"):
		return null
	if not allow_resource_loads:
		push_error("[GFStorageUtility][storage_utility.resource_load_disabled] load_resource was rejected by the default safety policy; explicitly enable allow_resource_loads first.")
		return null

	init()
	if not _wait_for_async_tasks_for_file(file_name):
		return null
	if not _is_sync_io_admission_current():
		return null
	var prepare_error: Error = _prepare_family_for_read(file_name)
	if prepare_error != OK:
		return null

	var path: String = GFVariantData.get_option_string(
		_make_family_descriptor(file_name),
		"payload_path"
	)
	if not FileAccess.file_exists(path):
		return null
	if not _is_resource_load_extension_allowed(path):
		push_error("[GFStorageUtility][storage_utility.resource_extension_disallowed] load_resource rejected a file with a disallowed extension: %s." % path)
		return null

	var normalized_type_hint: String = type_hint.strip_edges()
	if require_resource_load_type_hint and normalized_type_hint.is_empty():
		push_error("[GFStorageUtility][storage_utility.resource_type_hint_missing] load_resource requires an explicit type_hint.")
		return null
	if not _is_resource_load_type_hint_allowed(normalized_type_hint):
		push_error("[GFStorageUtility][storage_utility.resource_type_hint_disallowed] load_resource rejected a disallowed type_hint: %s." % normalized_type_hint)
		return null

	var loaded_resource: Resource = ResourceLoader.load(
		path,
		normalized_type_hint,
		ResourceLoader.CACHE_MODE_IGNORE
	)
	if loaded_resource == null:
		return null
	if not _is_loaded_resource_compatible(loaded_resource, normalized_type_hint):
		push_error("[GFStorageUtility][storage_utility.resource_type_mismatch] The load_resource result type does not match type_hint: %s." % normalized_type_hint)
		return null
	return loaded_resource


## 在同一 family ownership 内读取 Resource，并配对实际读取来源的 committed revision。
##
## 仅支持显式 schema 2，沿用 Resource 加载 opt-in、扩展名和类型 allowlist。
## token 仅描述顶层存储文件，不覆盖 Resource 外部依赖或返回后属性变化。
## 同 family 回调写入会被拒绝或排队；生命周期变化、排队写入或 token 漂移使本次读取失败。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param file_name: canonical Resource logical path。
## [br]
## @param type_hint: 允许的 Godot Resource 类型提示。
## [br]
## @return 成功 Resource/token 配对，或不带载荷的失败结果。
func load_resource_with_revision(file_name: String, type_hint: String = "") -> GFStorageResourceReadResult:
	if not _is_sync_io_admission_current():
		return GFStorageResourceReadResult.failure(ERR_UNAVAILABLE)
	if (
		not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(file_name)
		or file_name.get_extension().is_empty()
		or not GFStorageFamilyStore.is_valid_extension_filter_for_framework(file_name.get_extension())
		or not allow_resource_loads
	):
		return GFStorageResourceReadResult.failure(ERR_INVALID_PARAMETER)
	var normalized_hint: String = type_hint.strip_edges()
	if (
		(
			require_resource_load_type_hint
			and normalized_hint.is_empty()
		)
		or not _is_resource_load_type_hint_allowed(normalized_hint)
	):
		return GFStorageResourceReadResult.failure(ERR_INVALID_PARAMETER)
	var revision: GFStorageRevisionResult = query_committed_revision(file_name)
	if not revision.is_successful():
		return GFStorageResourceReadResult.failure(revision.get_error_code())
	var context: Dictionary = _make_revision_context(file_name)
	var path: String = GFVariantData.get_option_string(context, "payload_path")
	if not _is_resource_load_extension_allowed(path):
		return GFStorageResourceReadResult.failure(ERR_INVALID_PARAMETER)
	var entry_store: GFStorageFamilyStore = _family_store
	var entry_manager: _StorageTransactionManager = _transaction_manager
	var file_key: String = _get_async_file_key(file_name)
	var guard: int = _next_revision_read_guard
	_next_revision_read_guard -= 1
	_async_file_locks[file_key] = guard
	var loaded: Resource = ResourceLoader.load(
		path,
		normalized_hint,
		ResourceLoader.CACHE_MODE_IGNORE
	)
	var admission_current: bool = (
		_is_sync_io_admission_current()
		and entry_store == _family_store
		and entry_manager == _transaction_manager
		and GFVariantData.get_option_int(_async_file_locks, file_key) == guard
	)
	if entry_store == _family_store and GFVariantData.get_option_int(_async_file_locks, file_key) == guard:
		_erase_dictionary_key(_async_file_locks, file_key)
	var pending: bool = _has_pending_async_task_for_file(file_name) if admission_current else false
	_try_complete_quiesce()
	if not admission_current:
		return GFStorageResourceReadResult.failure(ERR_UNAVAILABLE)
	if pending:
		return GFStorageResourceReadResult.failure(ERR_BUSY)
	if loaded == null or not _is_loaded_resource_compatible(loaded, normalized_hint):
		return GFStorageResourceReadResult.failure(ERR_CANT_ACQUIRE_RESOURCE)
	var actual: GFStorageRevisionResult = GFStorageRevisionStore.read_for_framework(context)
	if not actual.is_successful() or actual.get_revision() != revision.get_revision():
		return GFStorageResourceReadResult.failure(ERR_FILE_CORRUPT)
	return GFStorageResourceReadResult.success(loaded, revision)


# --- 公共方法（文件管理） ---

## 显式创建支持 committed revision 的 schema 2 存储。
##
## 必须在首次 init、读写或查询之前调用；已有 layout 或其他非空证据返回 ERR_ALREADY_EXISTS。
## 创建中断后可先重试此入口，续建严格空前缀或一致完整的 schema 2 layout pending；损坏证据失败关闭。
## 空目录不能证明 schema 2 意图，创建未成功前不要先调用普通初始化或 I/O。
## 旧存储需离线迁移；普通初始化仍创建 schema 1，不会暗中升级。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 创建与布局校验结果。
func create_revision_storage() -> Error:
	if not _is_sync_io_admission_current():
		return ERR_UNAVAILABLE
	if _has_async_executor_work():
		return ERR_BUSY
	_ensure_storage_helpers()
	var storage_root_path: String = _get_save_base_path()
	var ancestry_error: Error = _validate_reset_mutation_ancestry(storage_root_path, {})
	if ancestry_error != OK:
		return ancestry_error
	if not _family_store.configure_for_framework(storage_root_path):
		return ERR_INVALID_PARAMETER
	var creation_error: Error = _family_store.create_revision_layout_for_framework()
	if creation_error == OK:
		_storage_root_frozen = true
		_storage_reconciled = true
	return creation_error


## 查询一个逻辑文件当前已提交的 opaque revision，不读取 payload 内容。
##
## 先排空本 Utility 的目标任务并恢复目标事务。只允许等值比较；schema 1 为 UNSUPPORTED。
## token 不检测框架之外的写入，不提供跨 provider 排序，也不表示校验和或业务 schema 版本。
## 摘要缓存应使用实际读取结果的 token，不能把此查询后另一次读取的摘要绑定到本次 token。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param file_name: canonical portable logical file path。
## [br]
## @return 明确的 available、missing、unsupported 或失败结果。
func query_committed_revision(file_name: String) -> GFStorageRevisionResult:
	if not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(file_name):
		return GFStorageRevisionStore.failure_for_framework(ERR_INVALID_PARAMETER)
	if not _is_sync_io_admission_current():
		return GFStorageRevisionStore.failure_for_framework(ERR_UNAVAILABLE)
	_ensure_storage_helpers()
	var entry_family_store: GFStorageFamilyStore = _family_store
	var entry_transaction_manager: _StorageTransactionManager = _transaction_manager
	if not _wait_for_async_tasks_for_file(file_name):
		return GFStorageRevisionStore.failure_for_framework(ERR_BUSY)
	if (
		not _is_sync_io_admission_current()
		or entry_family_store != _family_store
		or entry_transaction_manager != _transaction_manager
	):
		return GFStorageRevisionStore.failure_for_framework(ERR_UNAVAILABLE)
	var layout_error: Error = _ensure_storage_layout_ready()
	if layout_error != OK:
		return GFStorageRevisionStore.failure_for_framework(layout_error)
	if _family_store.get_revision_incarnation_for_framework().is_empty():
		return GFStorageRevisionResult.failure(GFStorageRevisionResult.Status.UNSUPPORTED, ERR_UNAVAILABLE)
	var prepare_error: Error = _prepare_family_for_read_after_readiness(file_name)
	if prepare_error != OK:
		return GFStorageRevisionStore.failure_for_framework(prepare_error)
	return GFStorageRevisionStore.read_for_framework(_make_revision_context(file_name))


## 枚举指定存储目录下的文件。
## [br]
## @api public
## [br]
## @since 2.3.0
## [br]
## @param directory_name: 相对存储目录；为空时枚举根存储目录。
## [br]
## @param extension_filter: 可选 canonical lowercase 扩展名过滤，不包含点号。
## [br]
## @param recursive: 是否递归枚举子目录。
## [br]
## @param options: 可选参数，支持 `max_scan_depth` 与 `max_file_count`。
## [br]
## @schema options: Dictionary，包含 max_scan_depth: int 和 max_file_count: int。
## [br]
## @return 从已校验 catalog 投影的 committed portable logical file identity 数组。
func list_files(
	directory_name: String = "",
	extension_filter: String = "",
	recursive: bool = false,
	options: Dictionary = {}
) -> PackedStringArray:
	return _query_catalog(
		directory_name,
		extension_filter,
		recursive,
		options,
		true
	).get_files()


## 查询 logical catalog，区分成功空集合、查询失败与结果数量截断。
##
## 同步等待本 Utility 的异步任务并恢复全 root 事务；不是扫描工作量预算或跨 writer 快照。
## 完整性相对于 directory、extension、recursive 与 max_scan_depth 定义的逻辑范围；
## 只有 max_file_count 实际省略该范围内的条目时，成功结果才不完整。
## 查询不读取 payload 内容、不提供 revision，项目仍须通过 load_data 等入口验证实际数据。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param directory_name: 空或 portable logical directory；空表示从 root 查询。
## [br]
## @param extension_filter: 空或不带点号的 canonical lowercase 扩展名。
## [br]
## @param recursive: 是否包含逻辑子目录；false 时子目录不属于本次范围。
## [br]
## @param options: 只接受非负 int 的 max_scan_depth 和 max_file_count；未知键或类型错误被拒绝。
## [br]
## @schema options: Dictionary，仅允许 max_scan_depth: int = DEFAULT_MAX_LIST_DEPTH 和 max_file_count: int = DEFAULT_MAX_LISTED_FILES；0 表示不限，前者限制逻辑范围深度，后者限制返回数量，两者都不限制全 catalog 扫描成本。
## [br]
## @return 不可变结果；失败文件集合为空且不完整，调用方应保留对应 selector 解释完整性。
func query_catalog(
	directory_name: String = "",
	extension_filter: String = "",
	recursive: bool = false,
	options: Dictionary = {}
) -> GFStorageCatalogResult:
	return _query_catalog(
		directory_name,
		extension_filter,
		recursive,
		options,
		false
	)


## 判断一个 logical file 是否存在 committed payload。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: portable logical file identity。
## [br]
## @return catalog、owner 与 payload 均有效时返回 true。
func has_file(file_name: String) -> bool:
	if not _io_admission_open:
		return false
	if not _validate_public_file_name(file_name, "has_file"):
		return false
	init()
	if not _wait_for_async_tasks_for_file(file_name):
		return false
	if not _is_sync_io_admission_current():
		return false
	if _prepare_family_for_read(file_name) != OK:
		return false
	return _family_store.has_file_for_framework(_make_family_descriptor(file_name))


## 删除一个精确 logical family 的全部可变成员。
##
## 该方法不会扫描或收养 Storage root 下的旧版可见文件；immutable catalog/owner claim 会保留。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param file_name: portable logical file identity。
## [br]
## @return Godot 的 `Error` 结果码；family 未 claim 或没有可变成员时返回 `ERR_FILE_NOT_FOUND`。
func delete_file(file_name: String) -> Error:
	if not _io_admission_open:
		return ERR_UNAVAILABLE
	if not _validate_public_file_name(file_name, "delete_file"):
		return ERR_INVALID_PARAMETER
	var canonical_file_name: String = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		return ERR_INVALID_PARAMETER
	var target_family: Dictionary = _freeze_async_target_family(canonical_file_name)
	if target_family.is_empty():
		return ERR_INVALID_PARAMETER

	if not _wait_for_async_tasks_for_file(canonical_file_name):
		return ERR_BUSY
	if not _is_sync_io_admission_current():
		return ERR_UNAVAILABLE
	var worker_result: Dictionary = _delete_file_thread(
		GFVariantData.get_option_string(target_family, "storage_root_path"),
		canonical_file_name
	)
	return _make_delete_result_from_worker(worker_result).get_error_code()


## 通过当前 Storage executor 删除一个精确 logical family，并返回请求专属句柄。
##
## 请求只删除冻结 family 的八个可变物理成员；catalog 与 owner identity 保留。
## 删除不会隐式恢复事务，也不会扫描或收养 sibling family。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: portable logical file identity。
## [br]
## @param options: 可选 caller owner、取消 token 与单调 deadline；null 表示无 caller 生命周期约束。
## [br]
## @return 已配置的 typed 请求句柄；路径或生命周期校验失败时立即进入失败终态。
func delete_file_request_async(file_name: String, options: GFStorageAsyncRequestOptions = null) -> GFStorageAsyncOperation:
	var operation: GFStorageAsyncOperation = _make_async_operation(GFStorageAsyncOperation.OPERATION_DELETE, options)
	if operation.is_completed():
		return operation
	var _error: Error = _enqueue_async_delete(
		file_name,
		operation,
		"delete_file_request_async"
	)
	return operation


## 为一次显式的破坏性 family reset 创建绑定授权。
##
## 只有当前 GFStorageUtility 对同一 logical identity 返回的 CORRUPT 读取结果才可
## 创建授权。授权冻结 Utility、Storage root、canonical logical identity 与当前 family 观察，
## 且只能消费一次；签发前或后发生的较新同 family 写入/修复会使旧观察失效。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: portable logical file identity。
## [br]
## @param observed_result: 调用方已经检查并决定破坏性恢复的 CORRUPT 读取结果。
## [br]
## @return 可用的一次性授权；输入或读取分类不匹配时返回 stale 授权。
func create_family_reset_authorization(file_name: String, observed_result: GFStorageReadResult) -> GFStorageFamilyResetAuthorization:
	var authorization: GFStorageFamilyResetAuthorization = GFStorageFamilyResetAuthorization.new()
	if (
		not _io_admission_open
		or observed_result == null
		or observed_result.ok
		or observed_result.error_code == OK
		or observed_result.failure_kind != GFStorageReadResult.FailureKind.CORRUPT
		or not _validate_public_file_name(file_name, "create_family_reset_authorization")
	):
		return authorization
	var canonical_file_name: String = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		return authorization
	var target_family: Dictionary = _make_async_target_family(canonical_file_name)
	if (
		target_family.is_empty()
		or not (
			observed_result.matches_origin_for_framework(
				get_instance_id(),
				canonical_file_name,
				GFVariantData.get_option_string(target_family, "file_key"),
				_read_result_origin_token
			)
		)
	):
		return authorization
	var observation_token: String = observed_result.get_origin_observation_token_for_framework(
		get_instance_id(),
		canonical_file_name,
		GFVariantData.get_option_string(target_family, "file_key"),
		_read_result_origin_token
	)
	if observation_token.is_empty():
		return authorization
	target_family = _freeze_async_target_family(canonical_file_name)
	if (target_family.is_empty() or observation_token != _make_family_observation_token(canonical_file_name)):
		return authorization
	var authorization_id: int = _next_family_reset_authorization_id
	_next_family_reset_authorization_id += 1
	if _next_family_reset_authorization_id <= 0:
		_next_family_reset_authorization_id = 1
	var _configured: bool = authorization.configure_for_framework(
		authorization_id,
		get_instance_id(),
		canonical_file_name,
		GFVariantData.get_option_string(target_family, "file_key"),
		observation_token,
		GFStorageFamilyResetAuthorization.REASON_CORRUPT
	)
	return authorization


## 同步 retire 并重新 claim 一个显式授权的 logical family。
##
## 该入口与同 family 的异步 save/load/delete/reset 串行。missing target 与 future layout
## 都在零写入前失败；同执行栈仍有该 family 工作时以 ERR_BUSY / UNAVAILABLE 拒绝。
## 结果不暴露任何 private path 或 retirement staging 名称。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: 必须与 authorization 绑定完全一致的 portable logical identity。
## [br]
## @param authorization: 由 create_family_reset_authorization() 创建的一次性授权。
## [br]
## @return reset/recreate 的不可变 typed 终态。
func reset_file_family(file_name: String, authorization: GFStorageFamilyResetAuthorization) -> GFStorageFamilyResetResult:
	if not _io_admission_open:
		return _make_reset_result(
			ERR_UNAVAILABLE,
			GFStorageFamilyResetResult.FailureKind.UNAVAILABLE,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
	if not _validate_public_file_name(file_name, "reset_file_family"):
		return _make_reset_invalid_result()
	var canonical_file_name: String = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		return _make_reset_invalid_result()
	var target_family: Dictionary = _freeze_async_target_family(canonical_file_name)
	if target_family.is_empty():
		return _make_reset_invalid_result()
	if not _wait_for_async_tasks_for_file(canonical_file_name):
		return _make_reset_result(
			ERR_BUSY,
			GFStorageFamilyResetResult.FailureKind.UNAVAILABLE,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
	if not _is_sync_io_admission_current():
		return _make_reset_result(
			ERR_UNAVAILABLE,
			GFStorageFamilyResetResult.FailureKind.UNAVAILABLE,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
	if not _claim_family_reset_authorization(
		authorization,
		canonical_file_name,
		target_family
	):
		return _make_reset_unauthorized_result()
	return _make_reset_result_from_worker(
		_reset_file_family_thread(
			GFVariantData.get_option_string(target_family, "storage_root_path"),
			canonical_file_name,
			authorization.get_observation_token_for_framework()
		)
	)


## 通过当前 Storage executor 异步 retire 并重新 claim 一个显式授权的 logical family。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: 必须与 authorization 绑定完全一致的 portable logical identity。
## [br]
## @param authorization: 由 create_family_reset_authorization() 创建的一次性授权。
## [br]
## @param options: 可选 caller owner、取消 token 与单调 deadline。
## [br]
## @return 请求专属句柄；终态通过 GFStorageAsyncResult.get_reset_result() 读取。
func reset_file_family_request_async(
	file_name: String,
	authorization: GFStorageFamilyResetAuthorization,
	options: GFStorageAsyncRequestOptions = null
) -> GFStorageAsyncOperation:
	var operation: GFStorageAsyncOperation = _make_async_operation(GFStorageAsyncOperation.OPERATION_RESET, options)
	if operation.is_completed():
		return operation
	var _error: Error = _enqueue_async_reset(
		file_name,
		authorization,
		operation,
		"reset_file_family_request_async"
	)
	return operation


# --- 公共方法（纯数据存取） ---

## 保存字典并返回本次操作实际失败的物理成员和路径长度。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param file_name: 逻辑文件名。
## [br]
## @param data: 业务字典。
## [br]
## @schema data: 与 save_data 相同。
## [br]
## @return: 保存结果。
## [br]
## @schema return: error_code 和 io_diagnostic。诊断含底层错误、操作、成员类别及物理根和实际路径的 UTF-16 长度。
func save_data_result(file_name: String, data: Dictionary) -> Dictionary:
	_IO_TRACE.begin(GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name))
	var code: Error = save_data(file_name, data)
	var result: Dictionary = { "error_code": code, "io_diagnostic": _IO_TRACE.current(code) }
	_IO_TRACE.end()
	return result


## 保存纯字典数据。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param data: 要保存的字典。
## [br]
## @schema data: Dictionary，要序列化并保存的数据载荷。
## [br]
## @return Godot 的 `Error` 结果码；完整明文或最终存档字节超过当前预算时返回 ERR_OUT_OF_MEMORY，且不开始本次新保存事务。
func save_data(file_name: String, data: Dictionary) -> Error:
	if not _io_admission_open:
		return ERR_UNAVAILABLE
	if not _validate_public_file_name(file_name, "save_data"):
		return ERR_INVALID_PARAMETER

	init()
	var entry_store: GFStorageFamilyStore = _family_store
	var entry_manager: _StorageTransactionManager = _transaction_manager
	if not _wait_for_async_tasks_for_file(file_name):
		return ERR_BUSY
	if (
		not _is_sync_io_admission_current()
		or entry_store != _family_store
		or entry_manager != _transaction_manager
	):
		return ERR_UNAVAILABLE
	var prepared_write: Dictionary = _prepare_encoded_write(
		_get_codec(),
		data,
		_get_codec_options()
	)
	if (
		not _is_sync_io_admission_current()
		or entry_store != _family_store
		or entry_manager != _transaction_manager
	):
		return ERR_UNAVAILABLE
	var encoding_error: Error = GFVariantData.get_option_int(
		prepared_write,
		"error",
		ERR_INVALID_DATA
	) as Error
	if encoding_error != OK:
		return encoding_error
	var bytes_value: Variant = prepared_write.get("bytes")
	if not bytes_value is PackedByteArray:
		return ERR_INVALID_DATA
	var bytes: PackedByteArray = bytes_value
	# 公开 codec 编码回调可重入并为同一文件取得新的异步 ownership；不再等待或触发回调。
	if _has_pending_async_task_for_file(file_name):
		return ERR_BUSY
	var prepare_error: Error = _prepare_family_for_write(file_name)
	if (
		not _is_sync_io_admission_current()
		or entry_store != _family_store
		or entry_manager != _transaction_manager
	):
		return ERR_UNAVAILABLE
	if prepare_error != OK:
		return prepare_error
	var marker_error: Error = _write_transaction_markers(
		[file_name],
		false
	)
	if marker_error != OK:
		return marker_error

	var temp_file_name: String = _get_temp_filename(file_name)
	var write_error: Error = _write_prepared_bytes(temp_file_name, bytes)
	if write_error != OK:
		var cleanup_error: Error = _cleanup_transaction_files([file_name])
		return write_error if cleanup_error == OK else cleanup_error

	var commit_error: Error = _commit_transaction(
		[file_name],
		true
	)
	return commit_error


## 以同一个事务保存多个纯字典文件。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param files: 文件名到字典载荷的映射。
## [br]
## @return Godot 的 `Error` 结果码；全部成员预备字节通过预算后才开始本次组事务，任一成员超预算返回 ERR_OUT_OF_MEMORY。
## [br]
## @schema files: Dictionary，键必须是未经改写的 String portable logical identity，值为要序列化并保存的 Dictionary 载荷。
func save_data_group(files: Dictionary) -> Error:
	if not _io_admission_open:
		return ERR_UNAVAILABLE
	if files.is_empty():
		push_error("[GFStorageUtility][storage_utility.group_files_empty] Cannot save_data_group: files is empty.")
		return ERR_INVALID_PARAMETER
	if files.size() > _MAX_TRANSACTION_FILES:
		push_error("[GFStorageUtility][storage_utility.group_member_limit] Cannot save_data_group: member count exceeds the limit %d." % _MAX_TRANSACTION_FILES)
		return ERR_INVALID_PARAMETER

	var file_names: Array[String] = []
	var payloads_by_file: Dictionary = {}
	for raw_file_name: Variant in files.keys():
		if not raw_file_name is String:
			push_error("[GFStorageUtility][storage_utility.group_filename_type_invalid] Cannot save_data_group: filename keys must be String values.")
			return ERR_INVALID_PARAMETER
		var raw_file_name_text: String = raw_file_name
		if not _validate_public_file_name(raw_file_name_text, "save_data_group"):
			return ERR_INVALID_PARAMETER
		var file_name: String = _canonicalize_storage_file_name(raw_file_name_text, "file_name")
		if file_name.is_empty():
			return ERR_INVALID_PARAMETER
		if file_names.has(file_name):
			push_error("[GFStorageUtility][storage_utility.group_target_duplicate] Cannot save_data_group: filenames resolve to the same storage target %s." % file_name)
			return ERR_INVALID_PARAMETER
		var payload_value: Variant = files[raw_file_name]
		if not (payload_value is Dictionary):
			push_error("[GFStorageUtility][storage_utility.group_payload_type_invalid] Cannot save_data_group: the payload for %s must be a Dictionary." % file_name)
			return ERR_INVALID_DATA
		file_names.append(file_name)
		payloads_by_file[file_name] = GFVariantData.as_dictionary(payload_value)

	init()
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		return readiness_error
	var entry_store: GFStorageFamilyStore = _family_store
	var entry_manager: _StorageTransactionManager = _transaction_manager
	for file_name: String in file_names:
		if not _wait_for_async_tasks_for_file(file_name):
			return ERR_BUSY
		if (
			not _is_sync_io_admission_current()
			or entry_store != _family_store
			or entry_manager != _transaction_manager
		):
			return ERR_UNAVAILABLE
	var codec_options: Dictionary = _get_codec_options()
	var active_codec: GFStorageCodec = _get_codec()
	var prepared_bytes: Array[PackedByteArray] = []
	for file_name: String in file_names:
		var prepared_write: Dictionary = _prepare_encoded_write(
			active_codec,
			GFVariantData.get_option_dictionary(payloads_by_file, file_name),
			codec_options
		)
		if (
			not _is_sync_io_admission_current()
			or entry_store != _family_store
			or entry_manager != _transaction_manager
		):
			return ERR_UNAVAILABLE
		var encoding_error: Error = GFVariantData.get_option_int(
			prepared_write,
			"error",
			ERR_INVALID_DATA
		) as Error
		if encoding_error != OK:
			return encoding_error
		var bytes_value: Variant = prepared_write.get("bytes")
		if not bytes_value is PackedByteArray:
			return ERR_INVALID_DATA
		var bytes: PackedByteArray = bytes_value
		prepared_bytes.append(bytes)
	# 任一编码回调都可能为组内目标取得新 ownership；全部复核后才恢复或领取文件族。
	for file_name: String in file_names:
		if _has_pending_async_task_for_file(file_name):
			return ERR_BUSY
	for file_name: String in file_names:
		var reset_recovery_error: Error = _resume_pending_reset_for_file(
			_get_save_base_path(),
			file_name
		)
		if (
			not _is_sync_io_admission_current()
			or entry_store != _family_store
			or entry_manager != _transaction_manager
		):
			return ERR_UNAVAILABLE
		if reset_recovery_error != OK:
			return reset_recovery_error
	for file_name: String in file_names:
		var claim_error: Error = _family_store.claim_family_for_framework(_make_family_descriptor(file_name))
		if (
			not _is_sync_io_admission_current()
			or entry_store != _family_store
			or entry_manager != _transaction_manager
		):
			return ERR_UNAVAILABLE
		if claim_error != OK:
			return claim_error
	var recovery_error: Error = _recover_transaction_files(file_names)
	if (
		not _is_sync_io_admission_current()
		or entry_store != _family_store
		or entry_manager != _transaction_manager
	):
		return ERR_UNAVAILABLE
	if recovery_error != OK:
		return recovery_error
	var marker_error: Error = _write_transaction_markers(file_names, false)
	if marker_error != OK:
		var cleanup_error: Error = _cleanup_transaction_files(file_names)
		return marker_error if cleanup_error == OK else cleanup_error

	for file_index: int in range(file_names.size()):
		var file_name: String = file_names[file_index]
		var temp_file_name: String = _get_temp_filename(file_name)
		var write_error: Error = _write_prepared_bytes(
			temp_file_name,
			prepared_bytes[file_index]
		)
		if write_error != OK:
			var cleanup_error: Error = _cleanup_transaction_files(file_names)
			return write_error if cleanup_error == OK else cleanup_error

	return _commit_transaction(file_names, true)


## 严格读取纯字典数据。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @return 强类型读取结果；调用方必须先检查 ok，再读取 payload。
func load_data(file_name: String) -> GFStorageReadResult:
	_IO_TRACE.begin(GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name))
	var result: GFStorageReadResult = _load_data(file_name)
	_IO_TRACE.end()
	return result


## 校验一个已经 canonical 的 portable logical 数据文件名。
##
## 返回值与异步队列的同文件锁使用相同路径规则，可用于建立稳定所有权键。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param file_name: 待校验文件名。
## [br]
## @return 输入本身满足 portable-ascii-v1 时原样返回；不会改写别名，非法时返回空字符串。
func canonicalize_data_file_name(file_name: String) -> String:
	if not _validate_public_file_name(file_name, "canonicalize_data_file_name"):
		return ""
	return _canonicalize_storage_file_name(file_name)


## 通过当前 Storage executor 异步保存纯字典数据。完成后从主线程发出 save_completed。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param data: 要保存的字典。
## [br]
## @schema data: Dictionary，要序列化并保存的数据载荷。
## [br]
## @return 请求接纳结果码；成功入队时返回 OK。
func save_data_async(file_name: String, data: Dictionary) -> Error:
	return _enqueue_async_save(
		file_name,
		data,
		null,
		"save_data_async"
	)


## 通过当前 Storage executor 异步保存纯字典数据，并返回请求专属句柄。
##
## 句柄终态不会与共享 Storage 上同文件的其他请求混淆。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param data: 要保存的字典。
## [br]
## @schema data: Dictionary，要序列化并保存的数据载荷。
## [br]
## @param options: 可选 caller owner、取消 token 与单调 deadline；null 表示无 caller 生命周期约束。
## [br]
## @return 已配置的请求句柄；输入无效或启动失败时句柄立即进入失败终态。
func save_data_request_async(
	file_name: String,
	data: Dictionary,
	options: GFStorageAsyncRequestOptions = null
) -> GFStorageAsyncOperation:
	var operation: GFStorageAsyncOperation = _make_async_operation(GFStorageAsyncOperation.OPERATION_SAVE, options)
	if operation.is_completed():
		return operation
	var _error: Error = _enqueue_async_save(
		file_name,
		data,
		operation,
		"save_data_request_async"
	)
	return operation


## 通过当前 Storage executor 保存由单所有者 transfer 移交的纯 Variant payload。
##
## 路径校验在 claim 前完成；非法路径不会消费 transfer。首次合法请求会冻结当前
## Storage 实例、规范文件名与 codec options。同一 transfer 可在旧 attempt 尚未
## 完成时提交给相同绑定，用于 timeout retry；所有 attempt 只读同一逻辑快照。
## 调用方完成整个重试 generation 后必须显式调用 transfer.release()。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param transfer: 已通过 take_ownership() 接收 payload 的 opaque transfer。
## [br]
## @param options: 可选 caller owner、取消 token 与单调 deadline；null 表示无 caller 生命周期约束。
## [br]
## @return 已配置请求句柄；输入无效或启动失败时句柄立即进入失败终态。
func save_payload_request_async(
	file_name: String,
	transfer: GFStoragePayloadTransfer,
	options: GFStorageAsyncRequestOptions = null
) -> GFStorageAsyncOperation:
	var operation: GFStorageAsyncOperation = _make_async_operation(GFStorageAsyncOperation.OPERATION_SAVE, options)
	if operation.is_completed():
		return operation
	var _error: Error = _enqueue_async_payload_save(
		file_name,
		transfer,
		operation,
		"save_payload_request_async"
	)
	return operation


## 通过当前 Storage executor 异步读取纯字典数据。完成后从主线程发出 load_completed。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @return 请求接纳结果码；成功入队时返回 OK。
func load_data_async(file_name: String) -> Error:
	return _enqueue_async_load(
		file_name,
		null,
		"load_data_async"
	)


## 通过当前 Storage executor 异步读取纯字典数据，并返回请求专属句柄。
##
## 读取终态通过句柄携带 `GFStorageReadResult`，调用方无需监听全局文件名信号。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param options: 可选 caller owner、取消 token 与单调 deadline；null 表示无 caller 生命周期约束。
## [br]
## @return 已配置的请求句柄；输入无效或启动失败时句柄立即进入失败终态。
func load_data_request_async(file_name: String, options: GFStorageAsyncRequestOptions = null) -> GFStorageAsyncOperation:
	var operation: GFStorageAsyncOperation = _make_async_operation(GFStorageAsyncOperation.OPERATION_LOAD, options)
	if operation.is_completed():
		return operation
	var _error: Error = _enqueue_async_load(
		file_name,
		operation,
		"load_data_request_async"
	)
	return operation


## 异步读取纯数据，并通过专用句柄领取一次完整结果。
##
## 迁移完成后保留一次隔离复制，通知与领取不再复制载荷。此入口不更新
## last_load_result，也不发出 load_completed；使用句柄 completed 与 get_result。
## Object、Resource、循环或超出纯数据校验预算的图会明确拒绝独占交付。
## owner、token 和 deadline 仅约束等待阶段；成功结果由句柄持有至领取或释放。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param file_name: 目标 portable logical 文件名。
## [br]
## @param options: 可选等待阶段生命周期约束；null 表示无约束。
## [br]
## @return 已绑定的独占句柄；即时失败可通过 get_result 查询。非主线程返回无效句柄。
func load_data_owned_request_async(file_name: String, options: GFStorageAsyncRequestOptions = null) -> GFStorageOwnedRead:
	var ticket: GFStorageOwnedRead = GFStorageOwnedRead.new()
	if not Thread.is_main_thread():
		return ticket
	var request_state: GFStorageAsyncRequestState = GFStorageAsyncRequestState.new()
	var request_id: int = _next_async_request_id
	_next_async_request_id = maxi(
		_next_async_request_id + 1,
		1
	)
	var consumer_id: int = _next_async_consumer_id
	_next_async_consumer_id = maxi(
		_next_async_consumer_id + 1,
		1
	)
	if not request_state.configure_for_framework(
		request_id,
		&"load",
		""
	):
		return ticket
	var options_invalid: bool = options != null and not options.is_valid()
	if not (
		request_state.configure_consumer_for_framework(
			consumer_id,
			null if options_invalid else options,
			_clock,
			Callable(self, &"request_async_state_cancel_for_framework")
		)
	):
		return ticket
	if not ticket.configure_for_framework(request_state):
		return ticket
	_async_observers[request_id] = {
		"consumer_id": consumer_id,
		"request_state": request_state,
		"owned_ticket": weakref(ticket),
		"record_id": 0,
	}
	if options_invalid:
		_complete_owned_read(
			request_state,
			_make_load_failure(
				"Storage async request options are invalid.",
				ERR_INVALID_PARAMETER,
				GFStorageReadResult.FailureKind.INVALID_REQUEST
			)
		)
		return ticket
	var _error: Error = _enqueue_async_load(
		file_name,
		null,
		"load_data_owned_request_async",
		request_state
	)
	return ticket


## 获取最近的 late physical settlement 脱敏诊断。
##
## 诊断按物理终态到达顺序保留最近 64 条；不包含读载荷、写 payload、绝对路径或
## family 私有身份。返回值为深复制，调用方修改不会影响 Utility 内部 ring。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 最旧到最新排列的有界 late settlement 诊断副本。
## [br]
## @schema return: Array of exact Dictionary entries with consumer_id, request_id, operation, file_name, caller_status, caller_end_kind, caller_reason, caller_completed_msec, worker_accepted, physical_cancel_requested, settlement_kind, physical_ok, physical_error_code, physical_completed_msec, late_duration_msec, read_failure_kind, write_failure_kind, delete_failure_kind, delete_existing_member_count, delete_removed_member_count, delete_remaining_member_count, delete_failed_member, reset_failure_kind, reset_source_kind, reset_failed_phase, reset_retired_member_count, reset_recreated_member_count, reset_remaining_evidence_count, and reset_failed_member fields.
func get_late_settlement_diagnostics() -> Array[Dictionary]:
	return _async_late_settlements.duplicate(true)


## 等待已经入队和正在执行的异步 save/load/delete/reset 任务全部完成。
## 需要在同一路径上混合同步与异步操作时，可先调用该方法收敛顺序。
## Storage executor 的同步执行栈内会拒绝重入等待，避免等待当前调用栈自身完成。
## [br]
## @api public
## [br]
## @since 3.17.0
func wait_for_async_tasks() -> void:
	if _async_execution_depth > 0:
		push_error("[GFStorageUtility][storage_utility.async_wait_reentrant] wait_for_async_tasks cannot reenter the synchronous Storage executor stack.")
		return
	while not _async_tasks.is_empty() or not _async_queue.is_empty():
		var scheduler_was_running: bool = _async_scheduler_running
		_request_async_scheduler_run()
		if (
			scheduler_was_running
			and not _is_disposing
			and not _async_deferred_dispose_requested
		):
			_harvest_finished_async_tasks()
			_poll_async_operation_lifecycles()
			if not _is_disposing and not _async_deferred_dispose_requested:
				_start_queued_async_tasks()
		if _async_tasks.is_empty():
			break

		var task: Dictionary = GFVariantData.as_dictionary(_async_tasks.front())
		if task.is_empty():
			break
		_join_async_task(task)
	_try_complete_quiesce()


## 使用已注册步骤迁移存档数据。
## [br]
## @api public
## [br]
## @since 1.19.0
## [br]
## @param data: 已读取的数据副本。
## [br]
## @param _from_version: 原版本。
## [br]
## @param _to_version: 目标版本。
## [br]
## @schema data: Dictionary，在存档 schema 版本之间迁移的数据载荷。
## [br]
## @return 迁移后的数据。
## [br]
## @schema return: Dictionary，应用已注册迁移和默认值后的数据载荷。
func migrate_data(
	data: Dictionary,
	_from_version: int,
	_to_version: int
) -> Dictionary:
	var projection: GFStorageReadResult = _migration_projection
	var execution: Dictionary = _execute_registered_migrations(
		data,
		_from_version,
		_to_version
	)
	if not GFVariantData.get_option_bool(
		execution,
		"ok",
		false
	):
		push_error(
			"[GFStorageUtility][storage_utility.migration_failed] migrate_data failed: %s."
			% (
				GFVariantData.get_option_string(
					execution,
					"error",
					"Migration failed."
				)
			)
		)
		return data.duplicate(true)
	var migrated: Dictionary = GFVariantData.get_option_dictionary(execution, "payload")
	if not default_values_for_new_keys.is_empty():
		migrated = _merge_default_values(
			migrated,
			default_values_for_new_keys,
			{},
			projection
		)
	return migrated


## 注册一个版本迁移步骤。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param from_version: 来源版本。
## [br]
## @param to_version: 目标版本，必须大于来源版本。
## [br]
## @param callback: 迁移回调，签名为 `func(data: Dictionary, from_version: int, to_version: int) -> Dictionary`。
## [br]
## @return 注册成功时返回 true。
func register_migration(
	from_version: int,
	to_version: int,
	callback: Callable
) -> bool:
	if (
		from_version < 1
		or to_version <= from_version
		or not callback.is_valid()
	):
		push_error("[GFStorageUtility][storage_utility.migration_registration_invalid] Cannot register_migration: version range or callback is invalid.")
		return false

	_migration_steps[_make_migration_key(from_version, to_version)] = {
		"from_version": from_version,
		"to_version": to_version,
		"callback": callback,
	}
	return true


## 注销一个版本迁移步骤。
## [br]
## @api public
## [br]
## @param from_version: 来源版本。
## [br]
## @param to_version: 目标版本。
func unregister_migration(from_version: int, to_version: int) -> void:
	_erase_dictionary_key(
		_migration_steps,
		_make_migration_key(from_version, to_version)
	)


## 清空所有注册的版本迁移步骤。
## [br]
## @api public
func clear_migrations() -> void:
	_migration_steps.clear()


## 获取已注册迁移步骤。
## [br]
## @api public
## [br]
## @return 迁移步骤摘要数组。
## [br]
## @schema return: Array，包含 from_version: int 和 to_version: int 的 Dictionary 条目。
func get_registered_migrations() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in _migration_steps.values():
		result.append(
			{
				"from_version": GFVariantData.get_option_int(
					entry,
					"from_version",
					0
				),
				"to_version": GFVariantData.get_option_int(
					entry,
					"to_version",
					0
				),
			}
		)
	result.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			var left_from_version: int = GFVariantData.get_option_int(
				left,
				"from_version",
				0
			)
			var right_from_version: int = GFVariantData.get_option_int(
				right,
				"from_version",
				0
			)
			if left_from_version == right_from_version:
				return (
					GFVariantData.get_option_int(
						left,
						"to_version",
						0
					)
					< GFVariantData.get_option_int(
						right,
						"to_version",
						0
					)
				)
			return left_from_version < right_from_version
	)
	return result


# --- 框架内部方法 ---

## 同一次同步读取额外保留只读 JSON 输入投影；不扩展文件格式、公开 Dictionary 结果或异步 worker 协议。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param file_name: 目标逻辑文件名。
## [br]
## @return: 沿用 load_data 的结果及实际重写；投影只在 JSON 成功读取且未迁移时可用。
func load_data_with_json_projection_for_framework(file_name: String) -> GFStorageReadResult:
	var previous_request: bool = _json_projection_requested
	_json_projection_requested = true
	var result: GFStorageReadResult = load_data(file_name)
	_json_projection_requested = previous_request
	return result


## 离线 revision 迁移器的准备入口；调用方必须独占整个存储 root。
## [br]
## @api framework_internal
## [br]
## @return 排空本实例并完整恢复 root 后返回 OK；重入、失效或未收敛时失败。
func prepare_revision_upgrade_for_framework() -> Error:
	if not _is_sync_io_admission_current():
		return ERR_UNAVAILABLE
	_ensure_storage_helpers()
	var entry_store: GFStorageFamilyStore = _family_store
	var entry_manager: _StorageTransactionManager = _transaction_manager
	wait_for_async_tasks()
	if (
		not _is_sync_io_admission_current()
		or entry_store != _family_store
		or entry_manager != _transaction_manager
	):
		return ERR_UNAVAILABLE
	if _has_async_executor_work():
		return ERR_BUSY
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		return readiness_error
	var reset_error: Error = _recover_all_pending_family_resets()
	if reset_error != OK:
		return reset_error
	return _transaction_manager._recover_all_catalog_transactions()


## 在不消费授权的情况下复核当前 family 是否仍等于签发 corrupt read 时的观察快照。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param file_name: 必须与 authorization 绑定一致的 canonical logical identity。
## [br]
## @param authorization: 待复核的一次性 reset 授权。
## [br]
## @return 快照、Utility 与 logical identity 都仍精确匹配时返回 true。
func validate_family_reset_authorization_for_framework(file_name: String, authorization: GFStorageFamilyResetAuthorization) -> bool:
	if (
		not _io_admission_open
		or authorization == null
		or not authorization.is_available()
		or not _validate_public_file_name(file_name, "validate_family_reset_authorization_for_framework")
	):
		return false
	var canonical_file_name: String = _canonicalize_storage_file_name(file_name)
	var target_family: Dictionary = _freeze_async_target_family(canonical_file_name)
	if target_family.is_empty():
		return false
	return authorization.validate_for_framework(
		get_instance_id(),
		canonical_file_name,
		GFVariantData.get_option_string(target_family, "file_key"),
		_make_family_observation_token(canonical_file_name)
	)


## 在首个异步请求前替换异步生命周期使用的单调时钟。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param clock: 非空单调时钟。
## [br]
## @return 尚未分配请求且没有排队或活动任务时返回 true。
func set_async_clock_for_framework(clock: GFClock) -> bool:
	if (
		clock == null
		or _next_async_request_id != 1
		or not _async_queue.is_empty()
		or not _async_tasks.is_empty()
	):
		return false
	_clock = clock
	return true


## 查询当前运行时是否具备创建 Storage 异步线程的能力。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @return Godot feature tags 声明 `threads` 时返回 true。
func has_async_thread_capability_for_framework() -> bool:
	return OS.has_feature("threads")


## 启动一个已经完成主线程冻结与校验的 Storage worker。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param task_type: `save`、`load`、`delete` 或 `reset`。
## [br]
## @param thread: 由 Utility 为当前请求独占创建的线程。
## [br]
## @param callback: 只捕获冻结纯数据的 worker Callable。
## [br]
## @return `Thread.start()` 的 Error；参数不合法时返回 `ERR_INVALID_PARAMETER`。
func start_async_worker_for_framework(
	task_type: StringName,
	thread: Thread,
	callback: Callable
) -> Error:
	if (
		thread == null
		or not callback.is_valid()
		or task_type not in [
			&"save",
			&"load",
			&"delete",
			&"reset",
		]
	):
		return ERR_INVALID_PARAMETER
	return thread.start(callback)


## 由请求句柄在线性化点提交 caller 取消、deadline 或 owner 释放。
##
## 尚未接纳的记录会被精确移出队列并形成真实的接纳前取消物理终态；已接纳记录
## 只结束 caller 观察，执行任务、slot 与同文件锁继续保留到 executor work 退出。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param operation: 发起请求的同一 consumer operation。
## [br]
## @param end_kind: `GFStorageAsyncCallerResult.EndKind` 的稳定终结分类。
## [br]
## @param reason: 有界稳定原因。
## [br]
## @return 本次调用首次线性化 caller 终态时返回 true。
func request_async_operation_cancel_for_framework(
	operation: GFStorageAsyncOperation,
	end_kind: int,
	reason: StringName
) -> bool:
	if operation == null:
		return false
	return request_async_state_cancel_for_framework(
		operation.get_request_state_for_framework(),
		end_kind,
		reason
	)


## 在共享生命周期上仲裁等待阶段的取消，不提前释放已接纳的物理任务。
## [br]
## @api framework_internal
## [br]
## @param request_state: 同一 consumer 的无载荷状态。
## [br]
## @param end_kind: caller 终态来源。
## [br]
## @param reason: 有界原因。
## [br]
## @return 是否首次提交 caller 终态。
func request_async_state_cancel_for_framework(
	request_state: GFStorageAsyncRequestState,
	end_kind: int,
	reason: StringName
) -> bool:
	if (
		not Thread.is_main_thread()
		or request_state == null
		or not request_state.is_caller_pending()
	):
		return false
	if not GFStorageAsyncCallerResult.EndKind.values().has(end_kind):
		return false
	var observer: Dictionary = _get_async_state_observer(request_state)
	if (
		observer.is_empty()
		or _get_observer_request_state(observer) != request_state
		or GFVariantData.get_option_int(
			observer,
			"consumer_id",
			0
		) != request_state.get_consumer_id()
	):
		return false

	var record_id: int = GFVariantData.get_option_int(
		observer,
		"record_id",
		0
	)
	var active_index: int = _find_active_async_task_index(record_id)
	if active_index >= 0:
		var active_task: Dictionary = GFVariantData.as_dictionary(_async_tasks[active_index])
		var active_thread: Thread = _get_task_thread(active_task)
		if active_thread != null and not active_thread.is_alive():
			_join_async_task(active_task)
			return false
		var caller_status: GFStorageAsyncCallerResult.Status = (GFStorageAsyncCallerResult.Status.CANCELLED if request_state.get_operation() == GFStorageAsyncOperation.OPERATION_LOAD else GFStorageAsyncCallerResult.Status.OUTCOME_UNKNOWN)
		return _complete_request_caller(
			request_state,
			caller_status,
			end_kind as GFStorageAsyncCallerResult.EndKind,
			reason
		)
	if _async_settling_records.has(record_id):
		return false

	var queued_index: int = _find_queued_async_task_index(record_id)
	var queued_task: Dictionary = {}
	if queued_index >= 0:
		queued_task = GFVariantData.as_dictionary(_async_queue[queued_index])
	return _complete_cancelled_before_acceptance(
		request_state,
		queued_task,
		end_kind as GFStorageAsyncCallerResult.EndKind,
		reason
	)


## 删除一个冻结 delete family 的精确物理成员。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param member_kind: 八个冻结 delete stage kind 之一。
## [br]
## @param path: 已由 exact descriptor 派生的私有绝对成员路径。
## [br]
## @return 删除成功或成员已不存在时返回 `OK`。
func remove_delete_family_member_for_framework(member_kind: StringName, path: String) -> Error:
	if (
		path.is_empty()
		or (
			member_kind
			not in [
				_DELETE_MEMBER_BACKUP,
				_DELETE_MEMBER_TRANSACTION_PREPARE_PENDING,
				_DELETE_MEMBER_TRANSACTION_PREPARE,
				_DELETE_MEMBER_TRANSACTION_COMMIT_PENDING,
				_DELETE_MEMBER_TRANSACTION_COMMIT,
				_DELETE_MEMBER_CANDIDATE,
				_DELETE_MEMBER_RESOURCE_STAGE,
				_DELETE_MEMBER_FINAL,
			]
		)
	):
		return ERR_INVALID_PARAMETER
	return _remove_absolute_file(path)


## 原子移动一个由 exact reset descriptor 派生的 identity root。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param member_kind: catalog 或 family_container。
## [br]
## @param source_path: exact 或 retirement identity root。
## [br]
## @param target_path: 同一 identity 的对应 retirement 或 rollback 位置。
## [br]
## @return 原子 rename 的 Error；参数无效时返回 ERR_INVALID_PARAMETER。
func move_reset_family_member_for_framework(
	member_kind: StringName,
	source_path: String,
	target_path: String
) -> Error:
	if (
		member_kind not in [_RESET_MEMBER_CATALOG, _RESET_MEMBER_FAMILY_CONTAINER]
		or source_path.is_empty()
		or target_path.is_empty()
		or source_path == target_path
		or _absolute_storage_leaf_exists(target_path)
	):
		return ERR_INVALID_PARAMETER
	if not _absolute_storage_leaf_exists(source_path):
		return ERR_FILE_NOT_FOUND
	return _IO_TRACE.rename(source_path, target_path)


## 删除一个 exact reset intent 或 retirement identity root。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param member_kind: catalog、family_container 或 reset_intent。
## [br]
## @param path: 已由 exact descriptor 与 reset ID 派生的私有绝对路径。
## [br]
## @return 删除成功或成员已不存在时返回 OK。
func remove_reset_family_member_for_framework(member_kind: StringName, path: String) -> Error:
	if (
		path.is_empty()
		or (
			member_kind
			not in [
				_RESET_MEMBER_CATALOG,
				_RESET_MEMBER_FAMILY_CONTAINER,
				_RESET_MEMBER_INTENT,
			]
		)
	):
		return ERR_INVALID_PARAMETER
	var entry_budget: Array[int] = [_RESET_MAX_TREE_ENTRIES]
	return _remove_reset_tree(
		path,
		0,
		entry_budget
	)


## 执行 reset recreate claim；测试替身可在精确发布边界注入故障。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param family_store: 已绑定冻结 Storage root 的 family store。
## [br]
## @param descriptor: 当前 logical family 的精确 descriptor。
## [br]
## @schema descriptor: Dictionary，必须精确匹配 make_family_descriptor_for_framework() 的固定字段与派生路径。
## [br]
## @return claim 的 Godot Error。
func claim_reset_family_for_framework(family_store: GFStorageFamilyStore, descriptor: Dictionary) -> Error:
	if family_store == null or descriptor.is_empty():
		return ERR_INVALID_PARAMETER
	return family_store.claim_family_for_framework(descriptor)


# --- 私有/辅助方法 ---

## 在当前调用的诊断作用域中读取逻辑存档与事务成员。
## [br]
## @api private
func _load_data(file_name: String) -> GFStorageReadResult:
	var preserve_json_projection: bool = _json_projection_requested
	_json_projection_requested = false
	if not _io_admission_open:
		var failure: GFStorageReadResult = _make_load_failure(
			"Storage I/O admission is closed.",
			ERR_UNAVAILABLE,
			GFStorageReadResult.FailureKind.UNAVAILABLE
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)
	if not _validate_public_file_name(file_name, "load_data"):
		var failure: GFStorageReadResult = _make_load_failure(
			"Storage file name is invalid.",
			ERR_INVALID_PARAMETER,
			GFStorageReadResult.FailureKind.INVALID_REQUEST
		)
		return _finish_sync_read(failure)

	ignore_pause = true
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		var failure: GFStorageReadResult = _make_readiness_load_failure_for_target(file_name, readiness_error)
		return _finish_sync_read(failure)
	if not _wait_for_async_tasks_for_file(file_name):
		var failure: GFStorageReadResult = _make_load_failure(
			"Storage file is still settling an async result.",
			ERR_BUSY,
			GFStorageReadResult.FailureKind.UNAVAILABLE
		)
		return _finish_sync_read(failure)
	if not _is_sync_io_admission_current():
		var failure: GFStorageReadResult = _make_load_failure(
			"Storage I/O admission closed while waiting for async work.",
			ERR_UNAVAILABLE,
			GFStorageReadResult.FailureKind.UNAVAILABLE
		)
		return _finish_sync_read(failure)
	readiness_error = _ensure_storage_ready()
	if readiness_error != OK:
		var failure: GFStorageReadResult = _make_readiness_load_failure_for_target(file_name, readiness_error)
		return _finish_sync_read(failure)
	var prepare_error: Error = _prepare_family_for_read_after_readiness(file_name)
	if prepare_error != OK:
		var failure_kind: GFStorageReadResult.FailureKind = _classify_load_failure(prepare_error)
		var failure: GFStorageReadResult = _make_load_failure(
			"File not found" if prepare_error == ERR_FILE_NOT_FOUND else "Storage family unavailable",
			prepare_error,
			failure_kind
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)
	return _read_json(file_name, preserve_json_projection)


## 附上本次 I/O 诊断并发布隔离快照。仅已解码的结果沿用原有的完整性通知与日志。
## [br]
## @api private
func _finish_sync_read(
	result: GFStorageReadResult,
	file_name: String = "",
	decoded_path: String = ""
) -> GFStorageReadResult:
	result.io_diagnostic = _IO_TRACE.current(result.error_code)
	if not decoded_path.is_empty():
		var report_error: bool = not result.ok and result.failure_kind != GFStorageReadResult.FailureKind.LIMIT_EXCEEDED
		var notify: bool = _should_emit_load_integrity_failed(result) if not result.ok else result.integrity_status == GFStorageReadResult.IntegrityStatus.INVALID
		# 信号和日志回调可修改当前快照或重入读取；最终快照仍从本次结果生成。
		if (
			report_error
			or (
				notify
				and data_integrity_failed.has_connections()
			)
		):
			last_load_result = result.duplicate_result()
		if notify:
			data_integrity_failed.emit(
				file_name,
				result.error if not result.ok else "Integrity checksum mismatch"
			)
		if report_error:
			if not result.is_integrity_accepted():
				push_warning(
					"[GFStorageUtility][storage_utility.data_integrity_failed] Cannot read data: %s, reason: %s."
					% [decoded_path, result.error]
				)
			else:
				push_error(
					"[GFStorageUtility][storage_utility.data_read_failed] Cannot read data: %s, reason: %s."
					% [decoded_path, result.error]
				)
	last_load_result = result.duplicate_result()
	return result


## 在执行线程为一次操作建立独立诊断范围，返回前把失败详情附到该操作的结果。
## [br]
## @api private
func _run_io_worker(callback: Callable, root: String) -> Variant:
	_IO_TRACE.begin(root)
	var value: Variant = callback.call()
	if value is Dictionary:
		var report: Dictionary = value
		var error: Error = GFVariantData.get_option_int(
			report,
			"error",
			GFVariantData.get_option_int(
				report,
				"error_code",
				OK
			)
		) as Error
		var detail: Dictionary = _IO_TRACE.current(error)
		if not detail.is_empty():
			report["io_diagnostic"] = detail
	elif value is GFStorageReadResult:
		var read: GFStorageReadResult = value
		read.io_diagnostic = _IO_TRACE.current(read.error_code)
	_IO_TRACE.end()
	return value


## 验证目录查询参数、完成恢复后读取逻辑目录清单。
## [br]
## @api private
## [br]
func _query_catalog(
	directory_name: String,
	extension_filter: String,
	recursive: bool,
	options: Dictionary,
	legacy: bool
) -> GFStorageCatalogResult:
	if not _io_admission_open:
		return _catalog_failure(ERR_UNAVAILABLE, GFStorageCatalogResult.FailureKind.UNAVAILABLE)
	if legacy:
		if not _validate_public_directory_name(directory_name, "list_files"):
			return _catalog_failure(ERR_INVALID_PARAMETER, GFStorageCatalogResult.FailureKind.INVALID_REQUEST)
	elif not GFStorageFamilyStore.is_valid_logical_directory_path_for_framework(directory_name):
		return _catalog_failure(ERR_INVALID_PARAMETER, GFStorageCatalogResult.FailureKind.INVALID_REQUEST)
	if not GFStorageFamilyStore.is_valid_extension_filter_for_framework(extension_filter):
		if legacy:
			push_error("[GFStorageUtility][storage_utility.extension_filter_invalid] Cannot list_files: extension_filter is invalid.")
		return _catalog_failure(ERR_INVALID_PARAMETER, GFStorageCatalogResult.FailureKind.INVALID_REQUEST)
	var query_options: Dictionary = options
	if not legacy:
		if not _are_catalog_options_valid(options):
			return _catalog_failure(ERR_INVALID_PARAMETER, GFStorageCatalogResult.FailureKind.INVALID_REQUEST)
		query_options = options.duplicate()
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		if legacy:
			push_error("[GFStorageUtility][storage_utility.list_layout_failed] list_files cannot load the Storage layout, error code: %s." % readiness_error)
		return _catalog_failure(readiness_error, GFStorageCatalogResult.FailureKind.PREPARATION_FAILED)
	var transaction_manager_at_entry: _StorageTransactionManager = _transaction_manager
	var family_store_at_entry: GFStorageFamilyStore = _family_store
	wait_for_async_tasks()
	if (
		not _io_admission_open
		or _transaction_manager != transaction_manager_at_entry
		or _family_store != family_store_at_entry
	):
		return _catalog_failure(ERR_UNAVAILABLE, GFStorageCatalogResult.FailureKind.UNAVAILABLE)
	if not _async_queue.is_empty() or not _async_file_locks.is_empty():
		return _catalog_failure(ERR_BUSY, GFStorageCatalogResult.FailureKind.BUSY)
	readiness_error = _ensure_storage_ready()
	if readiness_error != OK:
		if legacy:
			push_error("[GFStorageUtility][storage_utility.list_recovery_failed] list_files cannot complete Storage recovery, error code: %s." % readiness_error)
		return _catalog_failure(readiness_error, GFStorageCatalogResult.FailureKind.PREPARATION_FAILED)
	var recovery_error: Error = _transaction_manager._recover_all_catalog_transactions()
	if recovery_error != OK:
		_storage_reconciled = false
		if legacy:
			push_error("[GFStorageUtility][storage_utility.list_transaction_failed] list_files cannot complete Storage transactions, error code: %s." % recovery_error)
		return _catalog_failure(recovery_error, GFStorageCatalogResult.FailureKind.RECOVERY_FAILED)
	_storage_reconciled = true
	var max_scan_depth: int = maxi(
		GFVariantData.get_option_int(
			query_options,
			"max_scan_depth",
			DEFAULT_MAX_LIST_DEPTH
		),
		0
	)
	var max_file_count: int = maxi(
		GFVariantData.get_option_int(
			query_options,
			"max_file_count",
			DEFAULT_MAX_LISTED_FILES
		),
		0
	)
	var list_result: Dictionary = _family_store.list_files_for_framework(
		directory_name,
		extension_filter,
		recursive,
		max_scan_depth,
		max_file_count
	)
	var list_error: Error = GFVariantData.get_option_int(
		list_result,
		"error",
		ERR_BUG
	) as Error
	if list_error != OK:
		if legacy:
			push_error("[GFStorageUtility][storage_utility.list_catalog_failed] list_files cannot read the logical catalog, error code: %s." % list_error)
		return _catalog_failure(list_error, GFStorageCatalogResult.FailureKind.CATALOG_FAILED)
	var files_value: Variant = list_result.get("files")
	var complete_value: Variant = list_result.get("complete")
	if files_value is PackedStringArray and complete_value is bool:
		var files: PackedStringArray = files_value
		var complete: bool = complete_value
		var result: GFStorageCatalogResult = GFStorageCatalogResult.new()
		if result.configure_for_framework(
			OK,
			GFStorageCatalogResult.FailureKind.NONE,
			files,
			complete
		):
			return result
	return _catalog_failure(ERR_BUG, GFStorageCatalogResult.FailureKind.CATALOG_FAILED)


## 校验目录查询选项是否仅含已支持的非负整数限制。
## [br]
## @api private
## [br]
func _are_catalog_options_valid(options: Dictionary) -> bool:
	for key: Variant in options:
		if not key is String:
			return false
		var option_name: String = key
		if option_name not in ["max_scan_depth", "max_file_count"]:
			return false
		var value: Variant = options[key]
		if not value is int:
			return false
		var option_value: int = value
		if option_value < 0:
			return false
	return true


## 构造包含指定错误码与失败类别的目录查询结果。
## [br]
## @api private
## [br]
func _catalog_failure(error_code: Error, failure_kind: GFStorageCatalogResult.FailureKind) -> GFStorageCatalogResult:
	var result: GFStorageCatalogResult = GFStorageCatalogResult.new()
	var _configured: bool = result.configure_for_framework(error_code, failure_kind)
	return result


## 创建并配置异步请求操作、消费者及完成观察者。
## [br]
## @api private
## [br]
func _make_async_operation(operation_kind: StringName, options: GFStorageAsyncRequestOptions = null) -> GFStorageAsyncOperation:
	var operation: GFStorageAsyncOperation = GFStorageAsyncOperation.new()
	var request_id: int = _next_async_request_id
	_next_async_request_id += 1
	if _next_async_request_id <= 0:
		_next_async_request_id = 1
	var configured: bool = operation.configure_for_framework(
		request_id,
		operation_kind,
		""
	)
	if not configured:
		return operation
	var consumer_id: int = _next_async_consumer_id
	_next_async_consumer_id += 1
	if _next_async_consumer_id <= 0:
		_next_async_consumer_id = 1
	var options_invalid: bool = options != null and not options.is_valid()
	var effective_options: GFStorageAsyncRequestOptions = null if options_invalid else options
	var consumer_configured: bool = operation.configure_consumer_for_framework(
		consumer_id,
		effective_options,
		_clock,
		Callable(self, &"request_async_operation_cancel_for_framework")
	)
	if not consumer_configured:
		_complete_invalid_async_consumer(operation)
		return operation
	_async_observers[request_id] = {
		"consumer_id": consumer_id,
		"operation": operation,
		"record_id": 0,
	}
	var observer_invocation: GFWeakMethodInvocation = GFWeakMethodInvocation.new(self, &"_on_async_operation_completed_for_observer")
	var observer_callback: Callable = func(_result: GFStorageAsyncResult) -> void:
		var _invocation_result: Dictionary = observer_invocation.invoke([request_id])
	var observer_connect_error: Error = operation.completed.connect(
		observer_callback,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	if observer_connect_error != OK:
		push_error("[GFStorageUtility][storage_utility.physical_terminal_connect_failed] Cannot connect the asynchronous request physical terminal observer.")
	if options_invalid:
		_complete_invalid_async_consumer(operation)
	return operation


## 按操作类型为无效异步请求生成对应失败结果并完成操作。
## [br]
## @api private
## [br]
func _complete_invalid_async_consumer(operation: GFStorageAsyncOperation) -> void:
	match operation.get_operation():
		GFStorageAsyncOperation.OPERATION_SAVE:
			_complete_async_operation(
				operation,
				ERR_INVALID_PARAMETER,
				null,
				GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
			)
		GFStorageAsyncOperation.OPERATION_LOAD:
			var read_result: GFStorageReadResult = _make_load_failure(
				"Storage async request options are invalid.",
				ERR_INVALID_PARAMETER,
				GFStorageReadResult.FailureKind.INVALID_REQUEST
			)
			_complete_async_operation(
				operation,
				read_result.error_code,
				read_result
			)
		GFStorageAsyncOperation.OPERATION_DELETE:
			var delete_result: GFStorageDeleteResult = _make_delete_result(
				ERR_INVALID_PARAMETER,
				GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
				0,
				0,
				0,
				GFStorageDeleteResult.FamilyMember.NONE
			)
			_complete_async_operation(
				operation,
				delete_result.get_error_code(),
				null,
				GFStorageAsyncResult.WriteFailureKind.NONE,
				{},
				delete_result
			)
		GFStorageAsyncOperation.OPERATION_RESET:
			var reset_result: GFStorageFamilyResetResult = _make_reset_invalid_result()
			_complete_async_operation(
				operation,
				reset_result.get_error_code(),
				null,
				GFStorageAsyncResult.WriteFailureKind.NONE,
				{},
				null,
				reset_result
			)


## 冻结执行模式、分配记录编号并将任务加入异步队列。
## [br]
## @api private
## [br]
func _queue_async_task(task: Dictionary) -> void:
	_freeze_async_execution_mode()
	var record_id: int = _next_async_record_id
	_next_async_record_id += 1
	if _next_async_record_id <= 0:
		_next_async_record_id = 1
	task["record_id"] = record_id
	task["state"] = _AsyncTaskState.QUEUED
	var request_state: GFStorageAsyncRequestState = _get_task_request_state(task)
	if request_state != null:
		var observer: Dictionary = _get_async_state_observer(request_state)
		if not observer.is_empty():
			observer["record_id"] = record_id
			observer["file_key"] = _get_task_file_key(task)
	_async_queue.append(task)


## 首次需要时解析并冻结异步任务执行模式。
## [br]
## @api private
## [br]
func _freeze_async_execution_mode() -> void:
	if _async_execution_mode_frozen:
		return
	_effective_async_execution_mode = _resolve_async_execution_mode()
	_async_execution_mode_frozen = true


## 返回已冻结的执行模式或当前解析出的有效模式。
## [br]
## @api private
## [br]
func _get_effective_async_execution_mode() -> AsyncExecutionMode:
	if _async_execution_mode_frozen:
		return _effective_async_execution_mode
	return _resolve_async_execution_mode()


## 根据配置及线程能力选择线程或 cooperative 执行模式。
## [br]
## @api private
## [br]
func _resolve_async_execution_mode() -> AsyncExecutionMode:
	match async_execution_mode:
		AsyncExecutionMode.THREADED:
			return AsyncExecutionMode.THREADED
		AsyncExecutionMode.COOPERATIVE:
			return AsyncExecutionMode.COOPERATIVE
		_:
			return (AsyncExecutionMode.THREADED if has_async_thread_capability_for_framework() else AsyncExecutionMode.COOPERATIVE)


## 入队前轮询调用方生命周期并检查操作是否已完成。
## [br]
## @api private
## [br]
func _cancel_async_operation_before_queue_if_needed(operation: GFStorageAsyncOperation) -> bool:
	if operation == null:
		return false
	var _terminal_linearized: bool = operation.poll_caller_lifecycle_for_framework()
	return operation.is_completed()


## 为规范文件名生成异步任务使用的存储族目标描述。
## [br]
## @api private
## [br]
func _make_async_target_family(canonical_file_name: String) -> Dictionary:
	var storage_root_path: String = _get_save_base_path()
	var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, canonical_file_name)
	return {
		"storage_root_path": storage_root_path,
		"family_id": GFVariantData.get_option_string(descriptor, "family_id"),
		"file_key": GFVariantData.get_option_string(descriptor, "file_key"),
		"catalog_path": GFVariantData.get_option_string(descriptor, "catalog_path"),
		"owner_path": GFVariantData.get_option_string(descriptor, "owner_path"),
		"final_path": GFVariantData.get_option_string(descriptor, "payload_path"),
		"temp_path": GFVariantData.get_option_string(descriptor, "candidate_path"),
		"backup_path": GFVariantData.get_option_string(descriptor, "backup_path"),
		"transaction_path": GFVariantData.get_option_string(descriptor, "transaction_path"),
		"transaction_pending_path": GFVariantData.get_option_string(descriptor, "transaction_pending_path"),
		"transaction_commit_path": GFVariantData.get_option_string(descriptor, "transaction_commit_path"),
		"transaction_commit_pending_path": GFVariantData.get_option_string(descriptor, "transaction_commit_pending_path"),
		"resource_stage_path": GFVariantData.get_option_string(descriptor, "resource_stage_path"),
	}


## 冻结并返回异步任务的目标文件族与路径快照。
## [br]
## @api private
## [br]
func _freeze_async_target_family(canonical_file_name: String) -> Dictionary:
	var target_family: Dictionary = _make_async_target_family(canonical_file_name)
	for required_key: String in [
		"storage_root_path",
		"family_id",
		"file_key",
		"catalog_path",
		"owner_path",
		"final_path",
		"temp_path",
		"backup_path",
		"transaction_path",
		"transaction_pending_path",
		"transaction_commit_path",
		"transaction_commit_pending_path",
		"resource_stage_path",
	]:
		if GFVariantData.get_option_string(target_family, required_key).is_empty():
			return {}
	_storage_root_frozen = true
	return target_family


## 生成并递增异步存储事务编号。
## [br]
## @api private
## [br]
func _make_async_transaction_id() -> String:
	if not _family_store.get_revision_incarnation_for_framework().is_empty():
		return GFUuid.generate_v4()
	var transaction_id: String = (
		"async:%d:%d:%d"
		% [
			get_instance_id(),
			Time.get_ticks_usec(),
			_next_async_transaction_id,
		]
	)
	_next_async_transaction_id += 1
	if _next_async_transaction_id <= 0:
		_next_async_transaction_id = 1
	return transaction_id


## 校验保存请求并将规范化目标及载荷加入异步任务队列。
## [br]
## @api private
## [br]
func _enqueue_async_save(
	file_name: String,
	data: Dictionary,
	operation: GFStorageAsyncOperation,
	operation_name: String
) -> Error:
	_IO_TRACE.begin(GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name))
	var code: Error = _enqueue_async_save_in_scope(
		file_name,
		data,
		operation,
		operation_name
	)
	_IO_TRACE.end()
	return code


## 接纳异步保存，并将文件系统失败归入当前操作。
## [br]
## @api private
func _enqueue_async_save_in_scope(
	file_name: String,
	data: Dictionary,
	operation: GFStorageAsyncOperation,
	operation_name: String
) -> Error:
	if _is_disposing or not _io_admission_open:
		_complete_async_operation(
			operation,
			ERR_UNAVAILABLE,
			null,
			GFStorageAsyncResult.WriteFailureKind.UNAVAILABLE
		)
		save_completed.emit(file_name, ERR_UNAVAILABLE)
		return ERR_UNAVAILABLE
	var canonical_file_name: String = ""
	if _validate_public_file_name(file_name, operation_name):
		canonical_file_name = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		_complete_async_operation(
			operation,
			ERR_INVALID_PARAMETER,
			null,
			GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		)
		save_completed.emit(file_name, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	if operation != null:
		var _updated: bool = operation.set_file_name_for_framework(canonical_file_name)
		if _cancel_async_operation_before_queue_if_needed(operation):
			return ERR_SKIP
	ignore_pause = true
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		_complete_async_operation(
			operation,
			readiness_error,
			null,
			_classify_readiness_write_failure(readiness_error)
		)
		save_completed.emit(file_name, readiness_error)
		return readiness_error
	var target_family: Dictionary = _make_async_target_family(canonical_file_name)
	_queue_async_task(
		{
			"type": &"save",
			"file_name": file_name,
			"storage_file_name": canonical_file_name,
			"storage_root_path": GFVariantData.get_option_string(target_family, "storage_root_path"),
			"family_id": GFVariantData.get_option_string(target_family, "family_id"),
			"file_key": GFVariantData.get_option_string(target_family, "file_key"),
			"catalog_path": GFVariantData.get_option_string(target_family, "catalog_path"),
			"owner_path": GFVariantData.get_option_string(target_family, "owner_path"),
			"final_path": GFVariantData.get_option_string(target_family, "final_path"),
			"temp_path": GFVariantData.get_option_string(target_family, "temp_path"),
			"backup_path": GFVariantData.get_option_string(target_family, "backup_path"),
			"transaction_path": GFVariantData.get_option_string(target_family, "transaction_path"),
			"transaction_pending_path": GFVariantData.get_option_string(target_family, "transaction_pending_path"),
			"transaction_commit_path": GFVariantData.get_option_string(target_family, "transaction_commit_path"),
			"transaction_commit_pending_path": GFVariantData.get_option_string(target_family, "transaction_commit_pending_path"),
			"resource_stage_path": GFVariantData.get_option_string(target_family, "resource_stage_path"),
			"transaction_id": _make_async_transaction_id(),
			"data": data.duplicate(true),
			"codec_options": _get_codec_options(),
			"operation": operation,
		}
	)
	_request_async_start_only()
	return OK


## 校验并登记带载荷转移对象的异步保存任务。
## [br]
## @api private
## [br]
func _enqueue_async_payload_save(
	file_name: String,
	transfer: GFStoragePayloadTransfer,
	operation: GFStorageAsyncOperation,
	operation_name: String
) -> Error:
	_IO_TRACE.begin(GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name))
	var code: Error = _enqueue_async_payload_save_in_scope(
		file_name,
		transfer,
		operation,
		operation_name
	)
	_IO_TRACE.end()
	return code


## 收集预编码载荷保存期间的文件系统诊断。
## [br]
## @api private
func _enqueue_async_payload_save_in_scope(
	file_name: String,
	transfer: GFStoragePayloadTransfer,
	operation: GFStorageAsyncOperation,
	operation_name: String
) -> Error:
	if _is_disposing or not _io_admission_open:
		_complete_async_operation(
			operation,
			ERR_UNAVAILABLE,
			null,
			GFStorageAsyncResult.WriteFailureKind.UNAVAILABLE
		)
		save_completed.emit(file_name, ERR_UNAVAILABLE)
		return ERR_UNAVAILABLE
	var canonical_file_name: String = ""
	if _validate_public_file_name(file_name, operation_name):
		canonical_file_name = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		_complete_async_operation(
			operation,
			ERR_INVALID_PARAMETER,
			null,
			GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		)
		save_completed.emit(file_name, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	var _updated: bool = operation.set_file_name_for_framework(canonical_file_name)
	if transfer == null:
		_complete_async_operation(
			operation,
			ERR_INVALID_PARAMETER,
			null,
			GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		)
		save_completed.emit(file_name, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	if _cancel_async_operation_before_queue_if_needed(operation):
		return ERR_SKIP

	ignore_pause = true
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		_complete_async_operation(
			operation,
			readiness_error,
			null,
			_classify_readiness_write_failure(readiness_error)
		)
		save_completed.emit(file_name, readiness_error)
		return readiness_error
	var target_family: Dictionary = _make_async_target_family(canonical_file_name)
	var target_file_key: String = GFVariantData.get_option_string(target_family, "file_key")
	var codec_options: Dictionary = _get_codec_options()
	var attempt: Dictionary = transfer.begin_attempt_for_framework(
		get_instance_id(),
		canonical_file_name,
		target_file_key,
		codec_options
	)
	if not GFVariantData.get_option_bool(attempt, "ok"):
		_complete_async_operation(
			operation,
			ERR_INVALID_PARAMETER,
			null,
			GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		)
		save_completed.emit(file_name, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER

	var attempt_id: int = GFVariantData.get_option_int(
		attempt,
		"attempt_id",
		0
	)
	var payload_value: Variant = attempt.get("payload")
	if (
		attempt_id <= 0
		or not payload_value is Dictionary
		or not operation.configure_payload_attempt_for_framework(transfer, attempt_id)
	):
		var _finished: bool = transfer.finish_attempt_for_framework(attempt_id)
		_complete_async_operation(
			operation,
			ERR_INVALID_PARAMETER,
			null,
			GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		)
		save_completed.emit(file_name, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER

	var payload: Dictionary = payload_value
	_queue_async_task(
		{
			"type": &"save",
			"file_name": file_name,
			"storage_file_name": canonical_file_name,
			"storage_root_path": GFVariantData.get_option_string(target_family, "storage_root_path"),
			"family_id": GFVariantData.get_option_string(target_family, "family_id"),
			"file_key": target_file_key,
			"catalog_path": GFVariantData.get_option_string(target_family, "catalog_path"),
			"owner_path": GFVariantData.get_option_string(target_family, "owner_path"),
			"final_path": GFVariantData.get_option_string(target_family, "final_path"),
			"temp_path": GFVariantData.get_option_string(target_family, "temp_path"),
			"backup_path": GFVariantData.get_option_string(target_family, "backup_path"),
			"transaction_path": GFVariantData.get_option_string(target_family, "transaction_path"),
			"transaction_pending_path": GFVariantData.get_option_string(target_family, "transaction_pending_path"),
			"transaction_commit_path": GFVariantData.get_option_string(target_family, "transaction_commit_path"),
			"transaction_commit_pending_path": GFVariantData.get_option_string(target_family, "transaction_commit_pending_path"),
			"resource_stage_path": GFVariantData.get_option_string(target_family, "resource_stage_path"),
			"transaction_id": _make_async_transaction_id(),
			"data": payload,
			"codec_options": codec_options,
			"operation": operation,
		}
	)
	_request_async_start_only()
	return OK


## 校验读取请求、冻结文件族目标并加入异步任务队列。
## [br]
## @api private
## [br]
func _enqueue_async_load(
	file_name: String,
	operation: GFStorageAsyncOperation,
	operation_name: String,
	owned_state: GFStorageAsyncRequestState = null
) -> Error:
	_IO_TRACE.begin(GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name))
	var code: Error = _enqueue_async_load_in_scope(
		file_name,
		operation,
		operation_name,
		owned_state
	)
	_IO_TRACE.end()
	return code


## 接纳异步读取并保留准入期间的失败原因。
## [br]
## @api private
func _enqueue_async_load_in_scope(
	file_name: String,
	operation: GFStorageAsyncOperation,
	operation_name: String,
	owned_state: GFStorageAsyncRequestState = null
) -> Error:
	if _is_disposing or not _io_admission_open:
		var unavailable_result: GFStorageReadResult = _make_load_failure(
			"Storage utility is not accepting new I/O.",
			ERR_UNAVAILABLE,
			GFStorageReadResult.FailureKind.UNAVAILABLE
		)
		_deliver_async_load_result(
			file_name,
			operation,
			owned_state,
			unavailable_result
		)
		return ERR_UNAVAILABLE
	var canonical_file_name: String = ""
	if _validate_public_file_name(file_name, operation_name):
		canonical_file_name = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		var failed_result: GFStorageReadResult = _make_load_failure(
			"Storage file name is invalid.",
			ERR_INVALID_PARAMETER,
			GFStorageReadResult.FailureKind.INVALID_REQUEST
		)
		_deliver_async_load_result(
			file_name,
			operation,
			owned_state,
			failed_result
		)
		return ERR_INVALID_PARAMETER
	if operation != null:
		var _updated: bool = operation.set_file_name_for_framework(canonical_file_name)
		if _cancel_async_operation_before_queue_if_needed(operation):
			return ERR_SKIP
	elif owned_state != null:
		var _updated: bool = owned_state.set_file_name_for_framework(canonical_file_name)
		var _terminal_linearized: bool = owned_state.poll_caller_lifecycle_for_framework()
		if owned_state.is_completed():
			return ERR_SKIP
	ignore_pause = true
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		var readiness_result: GFStorageReadResult = _make_readiness_load_failure_for_target(canonical_file_name, readiness_error)
		readiness_result.io_diagnostic = _IO_TRACE.current(readiness_result.error_code)
		_deliver_async_load_result(
			file_name,
			operation,
			owned_state,
			readiness_result
		)
		return readiness_result.error_code
	var target_family: Dictionary = _make_async_target_family(canonical_file_name)
	_queue_async_task(
		{
			"type": &"load",
			"file_name": file_name,
			"storage_file_name": canonical_file_name,
			"storage_root_path": GFVariantData.get_option_string(target_family, "storage_root_path"),
			"family_id": GFVariantData.get_option_string(target_family, "family_id"),
			"file_key": GFVariantData.get_option_string(target_family, "file_key"),
			"catalog_path": GFVariantData.get_option_string(target_family, "catalog_path"),
			"owner_path": GFVariantData.get_option_string(target_family, "owner_path"),
			"final_path": GFVariantData.get_option_string(target_family, "final_path"),
			"temp_path": GFVariantData.get_option_string(target_family, "temp_path"),
			"backup_path": GFVariantData.get_option_string(target_family, "backup_path"),
			"transaction_path": GFVariantData.get_option_string(target_family, "transaction_path"),
			"transaction_pending_path": GFVariantData.get_option_string(target_family, "transaction_pending_path"),
			"transaction_commit_path": GFVariantData.get_option_string(target_family, "transaction_commit_path"),
			"transaction_commit_pending_path": GFVariantData.get_option_string(target_family, "transaction_commit_pending_path"),
			"resource_stage_path": GFVariantData.get_option_string(target_family, "resource_stage_path"),
			"codec_options": _get_codec_options(),
			"operation": operation,
			"request_state": owned_state,
		}
	)
	_request_async_start_only()
	return OK


## 校验删除请求和文件族目标后登记异步删除任务。
## [br]
## @api private
## [br]
func _enqueue_async_delete(
	file_name: String,
	operation: GFStorageAsyncOperation,
	operation_name: String
) -> Error:
	if _is_disposing or not _io_admission_open:
		var unavailable_result: GFStorageDeleteResult = _make_delete_result(
			ERR_UNAVAILABLE,
			GFStorageDeleteResult.FailureKind.UNAVAILABLE,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
		_complete_async_operation(
			operation,
			unavailable_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			unavailable_result
		)
		return ERR_UNAVAILABLE

	var canonical_file_name: String = ""
	if _validate_public_file_name(file_name, operation_name):
		canonical_file_name = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		var invalid_result: GFStorageDeleteResult = _make_delete_result(
			ERR_INVALID_PARAMETER,
			GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
		_complete_async_operation(
			operation,
			invalid_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			invalid_result
		)
		return ERR_INVALID_PARAMETER

	if operation != null:
		var file_name_updated: bool = operation.set_file_name_for_framework(canonical_file_name)
		if not file_name_updated:
			var identity_result: GFStorageDeleteResult = _make_delete_result(
				ERR_INVALID_PARAMETER,
				GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
				0,
				0,
				0,
				GFStorageDeleteResult.FamilyMember.NONE
			)
			_complete_async_operation(
				operation,
				identity_result.get_error_code(),
				null,
				GFStorageAsyncResult.WriteFailureKind.NONE,
				{},
				identity_result
			)
			return ERR_INVALID_PARAMETER
		if _cancel_async_operation_before_queue_if_needed(operation):
			return ERR_SKIP

	var target_family: Dictionary = _freeze_async_target_family(canonical_file_name)
	if target_family.is_empty():
		var target_result: GFStorageDeleteResult = _make_delete_result(
			ERR_INVALID_PARAMETER,
			GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
		_complete_async_operation(
			operation,
			target_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			target_result
		)
		return ERR_INVALID_PARAMETER
	var layout_error: Error = _ensure_storage_layout_ready()
	if layout_error != OK:
		var layout_failure_kind: GFStorageDeleteResult.FailureKind = (GFStorageDeleteResult.FailureKind.CONFLICT if layout_error == ERR_FILE_CORRUPT else GFStorageDeleteResult.FailureKind.IO_FAILED)
		var layout_result: GFStorageDeleteResult = _make_delete_result(
			layout_error,
			layout_failure_kind,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.FAMILY_METADATA
		)
		_complete_async_operation(
			operation,
			layout_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			layout_result
		)
		return layout_error

	_queue_async_task(
		{
			"type": &"delete",
			"file_name": file_name,
			"storage_file_name": canonical_file_name,
			"storage_root_path": GFVariantData.get_option_string(target_family, "storage_root_path"),
			"family_id": GFVariantData.get_option_string(target_family, "family_id"),
			"file_key": GFVariantData.get_option_string(target_family, "file_key"),
			"catalog_path": GFVariantData.get_option_string(target_family, "catalog_path"),
			"owner_path": GFVariantData.get_option_string(target_family, "owner_path"),
			"final_path": GFVariantData.get_option_string(target_family, "final_path"),
			"temp_path": GFVariantData.get_option_string(target_family, "temp_path"),
			"backup_path": GFVariantData.get_option_string(target_family, "backup_path"),
			"transaction_path": GFVariantData.get_option_string(target_family, "transaction_path"),
			"transaction_pending_path": GFVariantData.get_option_string(target_family, "transaction_pending_path"),
			"transaction_commit_path": GFVariantData.get_option_string(target_family, "transaction_commit_path"),
			"transaction_commit_pending_path": GFVariantData.get_option_string(target_family, "transaction_commit_pending_path"),
			"resource_stage_path": GFVariantData.get_option_string(target_family, "resource_stage_path"),
			"operation": operation,
		}
	)
	_request_async_start_only()
	return OK


## 校验重置授权及文件族目标后登记异步重置任务。
## [br]
## @api private
## [br]
func _enqueue_async_reset(
	file_name: String,
	authorization: GFStorageFamilyResetAuthorization,
	operation: GFStorageAsyncOperation,
	operation_name: String
) -> Error:
	if _is_disposing or not _io_admission_open:
		var unavailable_result: GFStorageFamilyResetResult = _make_reset_result(
			ERR_UNAVAILABLE,
			GFStorageFamilyResetResult.FailureKind.UNAVAILABLE,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
		_complete_async_operation(
			operation,
			unavailable_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			null,
			unavailable_result
		)
		return ERR_UNAVAILABLE

	var canonical_file_name: String = ""
	if _validate_public_file_name(file_name, operation_name):
		canonical_file_name = _canonicalize_storage_file_name(file_name)
	if canonical_file_name.is_empty():
		var invalid_result: GFStorageFamilyResetResult = _make_reset_invalid_result()
		_complete_async_operation(
			operation,
			invalid_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			null,
			invalid_result
		)
		return ERR_INVALID_PARAMETER

	if operation != null:
		var file_name_updated: bool = operation.set_file_name_for_framework(canonical_file_name)
		if not file_name_updated:
			var identity_result: GFStorageFamilyResetResult = _make_reset_invalid_result()
			_complete_async_operation(
				operation,
				identity_result.get_error_code(),
				null,
				GFStorageAsyncResult.WriteFailureKind.NONE,
				{},
				null,
				identity_result
			)
			return ERR_INVALID_PARAMETER
		if _cancel_async_operation_before_queue_if_needed(operation):
			return ERR_SKIP

	var target_family: Dictionary = _freeze_async_target_family(canonical_file_name)
	if target_family.is_empty():
		var target_result: GFStorageFamilyResetResult = _make_reset_invalid_result()
		_complete_async_operation(
			operation,
			target_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			null,
			target_result
		)
		return ERR_INVALID_PARAMETER
	if not _claim_family_reset_authorization(
		authorization,
		canonical_file_name,
		target_family
	):
		var unauthorized_result: GFStorageFamilyResetResult = _make_reset_unauthorized_result()
		_complete_async_operation(
			operation,
			unauthorized_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			null,
			unauthorized_result
		)
		return ERR_UNAUTHORIZED

	_queue_async_task(
		{
			"type": &"reset",
			"file_name": file_name,
			"storage_file_name": canonical_file_name,
			"storage_root_path": GFVariantData.get_option_string(target_family, "storage_root_path"),
			"family_id": GFVariantData.get_option_string(target_family, "family_id"),
			"file_key": GFVariantData.get_option_string(target_family, "file_key"),
			"catalog_path": GFVariantData.get_option_string(target_family, "catalog_path"),
			"owner_path": GFVariantData.get_option_string(target_family, "owner_path"),
			"final_path": GFVariantData.get_option_string(target_family, "final_path"),
			"temp_path": GFVariantData.get_option_string(target_family, "temp_path"),
			"backup_path": GFVariantData.get_option_string(target_family, "backup_path"),
			"transaction_path": GFVariantData.get_option_string(target_family, "transaction_path"),
			"transaction_pending_path": GFVariantData.get_option_string(target_family, "transaction_pending_path"),
			"transaction_commit_path": GFVariantData.get_option_string(target_family, "transaction_commit_path"),
			"transaction_commit_pending_path": GFVariantData.get_option_string(target_family, "transaction_commit_pending_path"),
			"resource_stage_path": GFVariantData.get_option_string(target_family, "resource_stage_path"),
			"reset_observation_token": authorization.get_observation_token_for_framework(),
			"operation": operation,
		}
	)
	_request_async_start_only()
	return OK


## 按请求类型构造领域结果并提交异步操作终态。
## [br]
## @api private
## [br]
func _complete_async_operation(
	operation: GFStorageAsyncOperation,
	error_code: Error,
	read_result: GFStorageReadResult,
	write_failure_kind: GFStorageAsyncResult.WriteFailureKind = GFStorageAsyncResult.WriteFailureKind.NONE,
	write_validation_report: Dictionary = {},
	delete_result: GFStorageDeleteResult = null,
	reset_result: GFStorageFamilyResetResult = null
) -> void:
	if operation == null or operation.is_completed():
		return

	var operation_kind: StringName = operation.get_operation()
	match operation_kind:
		GFStorageAsyncOperation.OPERATION_SAVE:
			var detail: Dictionary = _IO_TRACE.current(error_code)
			if not detail.is_empty():
				write_validation_report = write_validation_report.duplicate()
				write_validation_report["io_diagnostic"] = detail
			read_result = null
			delete_result = null
			reset_result = null
		GFStorageAsyncOperation.OPERATION_LOAD:
			write_failure_kind = GFStorageAsyncResult.WriteFailureKind.NONE
			write_validation_report = {}
			delete_result = null
			reset_result = null
		GFStorageAsyncOperation.OPERATION_DELETE:
			read_result = null
			write_failure_kind = GFStorageAsyncResult.WriteFailureKind.NONE
			write_validation_report = {}
			if delete_result == null or not delete_result.is_configured_for_framework():
				delete_result = _make_delete_result_fallback()
			error_code = delete_result.get_error_code()
			reset_result = null
		GFStorageAsyncOperation.OPERATION_RESET:
			read_result = null
			write_failure_kind = GFStorageAsyncResult.WriteFailureKind.NONE
			write_validation_report = {}
			delete_result = null
			if reset_result == null or not reset_result.is_configured_for_framework():
				reset_result = _make_reset_result_fallback()
			error_code = reset_result.get_error_code()

	var ok: bool = error_code == OK
	if operation_kind == GFStorageAsyncOperation.OPERATION_LOAD:
		ok = read_result != null and read_result.ok
	elif operation_kind == GFStorageAsyncOperation.OPERATION_DELETE:
		ok = delete_result != null and delete_result.is_successful()
	elif operation_kind == GFStorageAsyncOperation.OPERATION_RESET:
		ok = reset_result != null and reset_result.is_successful()
	var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
	var configured: bool = result.configure_for_framework(
		operation.get_request_id(),
		operation_kind,
		operation.get_file_name(),
		ok,
		error_code,
		read_result,
		write_failure_kind,
		write_validation_report,
		delete_result,
		GFStorageAsyncResult.SettlementKind.DOMAIN_RESULT,
		reset_result
	)
	if not configured:
		result = _make_async_operation_fallback_result(operation)
	if result == null:
		push_error("[GFStorageUtility][storage_utility.fallback_terminal_failed] Cannot construct the asynchronous request fallback terminal result.")
		return

	var completed: bool = operation.complete_for_framework(result)
	if completed:
		_finalize_async_observer_after_physical_settlement(operation)
		return
	if not operation.is_pending():
		_finalize_async_observer_after_physical_settlement(operation)
		return
	_finish_payload_attempt(operation)
	var fallback_result: GFStorageAsyncResult = _make_async_operation_fallback_result(operation)
	if fallback_result == null:
		push_error("[GFStorageUtility][storage_utility.guaranteed_fallback_terminal_failed] Cannot construct the asynchronous request guaranteed fallback terminal result.")
		return
	var fallback_completed: bool = operation.complete_for_framework(fallback_result)
	if not fallback_completed:
		push_error("[GFStorageUtility][storage_utility.guaranteed_fallback_commit_failed] The asynchronous request could not enter the guaranteed fallback terminal state.")
		return
	_finalize_async_observer_after_physical_settlement(operation)


## 保存操作迟到结算诊断并移除其观察者记录。
## [br]
## @api private
## [br]
func _finalize_async_observer_after_physical_settlement(operation: GFStorageAsyncOperation) -> void:
	if operation == null:
		return
	var diagnostic: Dictionary = operation.take_late_settlement_diagnostic_for_framework()
	if not diagnostic.is_empty():
		_async_late_settlements.append(diagnostic.duplicate(true))
		while _async_late_settlements.size() > _ASYNC_LATE_SETTLEMENT_CAPACITY:
			_async_late_settlements.pop_front()
	var _removed: bool = _async_observers.erase(operation.get_request_id())


## 为异步操作构造配置失败时使用的终态结果。
## [br]
## @api private
## [br]
func _make_async_operation_fallback_result(operation: GFStorageAsyncOperation) -> GFStorageAsyncResult:
	if operation == null:
		return null
	var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
	var configured: bool = false
	match operation.get_operation():
		GFStorageAsyncOperation.OPERATION_SAVE:
			configured = result.configure_for_framework(
				operation.get_request_id(),
				operation.get_operation(),
				operation.get_file_name(),
				false,
				ERR_BUG,
				null,
				GFStorageAsyncResult.WriteFailureKind.IO_FAILED
			)
		GFStorageAsyncOperation.OPERATION_LOAD:
			var read_failure: GFStorageReadResult = _make_load_failure(
				"Storage async result configuration failed.",
				ERR_BUG,
				GFStorageReadResult.FailureKind.IO_FAILED
			)
			configured = result.configure_for_framework(
				operation.get_request_id(),
				operation.get_operation(),
				operation.get_file_name(),
				false,
				read_failure.error_code,
				read_failure
			)
		GFStorageAsyncOperation.OPERATION_DELETE:
			var delete_failure: GFStorageDeleteResult = _make_delete_result_fallback()
			configured = result.configure_for_framework(
				operation.get_request_id(),
				operation.get_operation(),
				operation.get_file_name(),
				false,
				delete_failure.get_error_code(),
				null,
				GFStorageAsyncResult.WriteFailureKind.NONE,
				{},
				delete_failure
			)
		GFStorageAsyncOperation.OPERATION_RESET:
			var reset_failure: GFStorageFamilyResetResult = _make_reset_result_fallback()
			configured = result.configure_for_framework(
				operation.get_request_id(),
				operation.get_operation(),
				operation.get_file_name(),
				false,
				reset_failure.get_error_code(),
				null,
				GFStorageAsyncResult.WriteFailureKind.NONE,
				{},
				null,
				GFStorageAsyncResult.SettlementKind.DOMAIN_RESULT,
				reset_failure
			)
	return result if configured else null


## 从任务字典中读取异步操作对象。
## [br]
## @api private
## [br]
func _get_task_operation(task: Dictionary) -> GFStorageAsyncOperation:
	var value: Variant = GFVariantData.get_option_value(task, "operation")
	if value is GFStorageAsyncOperation:
		var operation: GFStorageAsyncOperation = value
		return operation
	return null


## 优先从任务操作中取得请求状态，否则读取任务字段。
## [br]
## @api private
## [br]
func _get_task_request_state(task: Dictionary) -> GFStorageAsyncRequestState:
	var operation: GFStorageAsyncOperation = _get_task_operation(task)
	if operation != null:
		return operation.get_request_state_for_framework()
	var value: Variant = task.get("request_state")
	if value is GFStorageAsyncRequestState:
		var request_state: GFStorageAsyncRequestState = value
		return request_state
	return null


## 从观察者记录中解析异步请求状态。
## [br]
## @api private
## [br]
func _get_observer_request_state(observer: Dictionary) -> GFStorageAsyncRequestState:
	return _get_task_request_state(observer)


## 按请求编号取得异步状态观察者记录。
## [br]
## @api private
## [br]
func _get_async_state_observer(request_state: GFStorageAsyncRequestState) -> Dictionary:
	if request_state == null:
		return {}
	return GFVariantData.as_dictionary(_async_observers.get(request_state.get_request_id()))


## 从观察者的弱引用中取得仍然存活的读取票据。
## [br]
## @api private
## [br]
func _get_owned_ticket(observer: Dictionary) -> GFStorageOwnedRead:
	var reference_value: Variant = observer.get("owned_ticket")
	if not reference_value is WeakRef:
		return null
	var ticket_ref: WeakRef = reference_value
	var ticket_value: Variant = ticket_ref.get_ref()
	if ticket_value is GFStorageOwnedRead:
		var ticket: GFStorageOwnedRead = ticket_value
		return ticket
	return null


## 提交调用方终态，并在没有操作对象时完成票据通知。
## [br]
## @api private
## [br]
func _complete_request_caller(
	request_state: GFStorageAsyncRequestState,
	status: GFStorageAsyncCallerResult.Status,
	end_kind: GFStorageAsyncCallerResult.EndKind,
	reason: StringName
) -> bool:
	var observer: Dictionary = _get_async_state_observer(request_state)
	var operation: GFStorageAsyncOperation = _get_observer_operation(observer)
	if operation != null:
		return operation.complete_caller_for_framework(
			status,
			end_kind,
			reason
		)
	if not request_state.commit_caller_for_framework(
		status,
		end_kind,
		reason
	):
		return false
	var ticket: GFStorageOwnedRead = _get_owned_ticket(observer)
	if ticket != null:
		var receipt: GFStorageOwnedReadReceipt = _make_owned_read_receipt(
			request_state,
			null,
			GFStorageOwnedReadReceipt.FailureKind.CANCELLED
		)
		var _completed: bool = ticket.complete_for_framework(receipt, null)
	request_state.finish_caller_notification_for_framework()
	return true


## 根据请求状态和读取结果构造轻量读取回执。
## [br]
## @api private
## [br]
func _make_owned_read_receipt(
	request_state: GFStorageAsyncRequestState,
	result: GFStorageReadResult,
	failure_kind: GFStorageOwnedReadReceipt.FailureKind,
	caller_snapshot: Dictionary = {}
) -> GFStorageOwnedReadReceipt:
	var caller: Dictionary = (request_state.get_caller_snapshot_for_framework() if caller_snapshot.is_empty() else caller_snapshot)
	var receipt: GFStorageOwnedReadReceipt = GFStorageOwnedReadReceipt.new()
	# 旧 ReadResult 为无 metadata 的失败提供版本 1 回退；小型回执只报告实际读取证据。
	var has_observed_version: bool = (
		result != null
		and (
			result.ok
			or (
				GFVariantData.is_exact_integer(result.metadata.get(GFStorageCodec.VERSION_KEY))
				and GFVariantData.to_exact_int(result.metadata.get(GFStorageCodec.VERSION_KEY)) > 0
			)
		)
	)
	var configured: bool = receipt.configure_for_framework(
		{
			"request_id": request_state.get_request_id(),
			"consumer_id": request_state.get_consumer_id(),
			"file_name": request_state.get_file_name(),
			"status": GFVariantData.get_option_int(caller, "status"),
			"end_kind": GFVariantData.get_option_int(caller, "end_kind"),
			"error_code": GFVariantData.get_option_int(
				caller,
				"error_code",
				ERR_BUG
			),
			"failure_kind": int(failure_kind),
			"read_failure_kind": int(result.failure_kind) if result != null else int(GFStorageReadResult.FailureKind.NONE),
			"source_version": result.source_data_version if has_observed_version else 0,
			"target_version": result.data_version if has_observed_version else 0,
			"migrated": result.migrated if result != null else false,
			"integrity_checked": result != null and result.integrity_status != GFStorageReadResult.IntegrityStatus.NOT_CHECKED,
			"integrity_ok": result != null and result.integrity_status == GFStorageReadResult.IntegrityStatus.VALID,
			"committed_revision": result.get_captured_revision_for_framework() if result != null else null,
		}
	)
	return receipt if configured else null


## 验证读取终态、安装回执或载荷并结束专属读取请求。
## [br]
## @api private
## [br]
func _complete_owned_read(
	request_state: GFStorageAsyncRequestState,
	result: GFStorageReadResult,
	delivery_supported: bool = true
) -> void:
	if request_state == null or not request_state.is_pending():
		return
	if (
		result == null
		or result.ok != (result.error_code == OK)
		or result.ok != (result.failure_kind == GFStorageReadResult.FailureKind.NONE)
		or result.source_data_version < 0
		or result.data_version < 0
	):
		result = _make_owned_read_fallback()
	var observer: Dictionary = _get_async_state_observer(request_state)
	var ticket: GFStorageOwnedRead = _get_owned_ticket(observer)
	var caller_was_pending: bool = request_state.is_caller_pending()
	var failure_kind: GFStorageOwnedReadReceipt.FailureKind = (GFStorageOwnedReadReceipt.FailureKind.NONE if result.ok else GFStorageOwnedReadReceipt.FailureKind.READ_FAILED)
	var error_code: Error = result.error_code
	var owned_result: GFStorageReadResult = null
	if result.ok and not delivery_supported:
		failure_kind = GFStorageOwnedReadReceipt.FailureKind.UNSUPPORTED_PAYLOAD
		error_code = ERR_UNAVAILABLE
	elif (
		result.ok
		and caller_was_pending
		and ticket != null
		and ticket.get_state() == GFStorageOwnedRead.State.WAITING
	):
		var validation: Dictionary = _validate_thread_payload(
			{ "payload": result.payload, "metadata": result.metadata },
			_PAYLOAD_VALIDATION_MAX_VALUES,
			_PAYLOAD_VALIDATION_MAX_BYTES,
			_PAYLOAD_VALIDATION_MAX_DEPTH,
			false
		)
		if GFVariantData.get_option_bool(validation, "ok"):
			# Migration callbacks may retain aliases. This is the sole delivery isolation copy.
			owned_result = result.duplicate_result()
		else:
			failure_kind = GFStorageOwnedReadReceipt.FailureKind.UNSUPPORTED_PAYLOAD
			error_code = ERR_UNAVAILABLE
	var receipt: GFStorageOwnedReadReceipt = null
	if caller_was_pending and ticket != null:
		var caller_snapshot: Dictionary = {
			"status": int(GFStorageAsyncCallerResult.Status.PHYSICAL_SETTLED),
			"end_kind": int(GFStorageAsyncCallerResult.EndKind.PHYSICAL_SETTLEMENT),
			"error_code": int(error_code),
		}
		receipt = _make_owned_read_receipt(
			request_state,
			result,
			failure_kind,
			caller_snapshot
		)
		if receipt == null:
			result = _make_owned_read_fallback()
			owned_result = null
			error_code = result.error_code
			caller_snapshot["error_code"] = int(error_code)
			receipt = _make_owned_read_receipt(
				request_state,
				result,
				GFStorageOwnedReadReceipt.FailureKind.READ_FAILED,
				caller_snapshot
			)
	var committed: bool = request_state.commit_physical_for_framework(
		GFStorageAsyncResult.SettlementKind.DOMAIN_RESULT,
		error_code == OK,
		error_code,
		GFStorageAsyncCallerResult.EndKind.PHYSICAL_SETTLEMENT,
		&"",
		-1,
		int(result.failure_kind)
	)
	if not committed:
		push_error("[GFStorageUtility][storage_utility.exclusive_read_terminal_failed] The exclusive read cannot commit its physical terminal result.")
		return
	if receipt != null:
		var completed: bool = ticket.complete_for_framework(
			receipt,
			owned_result,
			false
		)
		if not completed:
			push_error("[GFStorageUtility][storage_utility.exclusive_read_install_failed] The exclusive read cannot install its validated terminal result.")
	# File-lock release may invoke quiesce listeners. Install the slot and relinquish
	# all delivery aliases before any callback can claim and drop the result.
	owned_result = null
	_finalize_owned_observer(request_state, observer)
	if receipt != null:
		ticket.notify_completion_for_framework()
	request_state.finish_caller_notification_for_framework()


## 创建专属读取结果配置失败时使用的读取失败结果。
## [br]
## @api private
## [br]
func _make_owned_read_fallback() -> GFStorageReadResult:
	return _make_load_failure(
		"Storage owned read result configuration failed.",
		ERR_BUG,
		GFStorageReadResult.FailureKind.IO_FAILED
	)


## 保存迟到结算诊断、移除观察者并释放文件锁。
## [br]
## @api private
## [br]
func _finalize_owned_observer(request_state: GFStorageAsyncRequestState, observer: Dictionary) -> void:
	var diagnostic: Dictionary = request_state.take_late_settlement_diagnostic_for_framework()
	if not diagnostic.is_empty():
		_async_late_settlements.append(diagnostic)
		while _async_late_settlements.size() > _ASYNC_LATE_SETTLEMENT_CAPACITY:
			_async_late_settlements.pop_front()
	var _removed: bool = _async_observers.erase(request_state.get_request_id())
	_release_async_file_lock_for_record(
		GFVariantData.get_option_int(
			observer,
			"record_id",
			0
		),
		GFVariantData.get_option_string(observer, "file_key")
	)


## 将异步读取结果交付给专属请求或普通读取调用方。
## [br]
## @api private
## [br]
func _deliver_async_load_result(
	file_name: String,
	operation: GFStorageAsyncOperation,
	owned_state: GFStorageAsyncRequestState,
	result: GFStorageReadResult
) -> void:
	if owned_state != null:
		_complete_owned_read(owned_state, result)
		return
	last_load_result = result.duplicate_result()
	_complete_async_operation(
		operation,
		result.error_code,
		result
	)
	load_completed.emit(
		file_name,
		result.duplicate_result()
	)


## 读取任务记录编号。
## [br]
## @api private
## [br]
func _get_task_record_id(task: Dictionary) -> int:
	return GFVariantData.get_option_int(
		task,
		"record_id",
		0
	)


## 按操作请求编号取得异步观察者记录。
## [br]
## @api private
## [br]
func _get_async_observer(operation: GFStorageAsyncOperation) -> Dictionary:
	if operation == null:
		return {}
	var observer_value: Variant = _async_observers.get(operation.get_request_id())
	if observer_value is Dictionary:
		var observer: Dictionary = observer_value
		return observer
	return {}


## 从观察者记录中取得异步操作对象。
## [br]
## @api private
## [br]
func _get_observer_operation(observer: Dictionary) -> GFStorageAsyncOperation:
	var operation_value: Variant = GFVariantData.get_option_value(observer, "operation")
	if operation_value is GFStorageAsyncOperation:
		var operation: GFStorageAsyncOperation = operation_value
		return operation
	return null


## 等待指定逻辑文件的异步任务完成并检查是否仍有待处理任务。
## [br]
## @api private
## [br]
func _wait_for_async_tasks_for_file(file_name: String) -> bool:
	if not _has_pending_async_task_for_file(file_name):
		return true
	wait_for_async_tasks()
	return not _has_pending_async_task_for_file(file_name)


## 检查指定逻辑文件是否持有异步锁或仍在队列中。
## [br]
## @api private
## [br]
func _has_pending_async_task_for_file(file_name: String) -> bool:
	var file_key: String = _get_async_file_key(file_name)
	if _async_file_locks.has(file_key):
		return true
	for task_value: Variant in _async_queue:
		var task: Dictionary = GFVariantData.as_dictionary(task_value)
		if _get_task_file_key(task) == file_key:
			return true
	return false


## 检查当前是否仍允许同步 I/O 且未进入释放过程。
## [br]
## @api private
## [br]
func _is_sync_io_admission_current() -> bool:
	return (
		_io_admission_open
		and not _is_disposing
		and not _async_deferred_dispose_requested
	)


## 检查队列、任务、锁、结算或执行回调中是否仍有异步工作。
## [br]
## @api private
## [br]
func _has_async_executor_work() -> bool:
	return (
		not _async_queue.is_empty()
		or not _async_tasks.is_empty()
		or not _async_file_locks.is_empty()
		or not _async_settling_records.is_empty()
		or _async_execution_depth > 0
		or _async_completion_depth > 0
	)


## 按需创建路径策略、文件操作、文件族和事务帮助器。
## [br]
## @api private
## [br]
func _ensure_storage_helpers() -> void:
	if _path_policy == null:
		_path_policy = _StoragePathPolicy.new(self)
	if _family_store == null:
		_family_store = _GF_STORAGE_FAMILY_STORE_SCRIPT.new()
		var storage_root_path: String = GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name)
		if not storage_root_path.is_empty():
			var _configured: bool = _family_store.configure_for_framework(storage_root_path)
	if _file_ops == null:
		_file_ops = _StorageFileOps.new(self, _path_policy)
	if _transaction_manager == null:
		_transaction_manager = _StorageTransactionManager.new(
			self,
			_path_policy,
			_file_ops,
			_family_store
		)


## 验证存储根路径并确保逻辑文件族目录布局已就绪。
## [br]
## @api private
## [br]
func _ensure_storage_layout_ready() -> Error:
	_ensure_storage_helpers()
	var storage_root_path: String = _get_save_base_path()
	if storage_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	var ancestry_error: Error = _validate_reset_mutation_ancestry(storage_root_path, {})
	if ancestry_error != OK:
		return ancestry_error
	if not _family_store.configure_for_framework(storage_root_path):
		return ERR_INVALID_PARAMETER
	_storage_root_frozen = true
	var layout_error: Error = _family_store.ensure_layout_for_framework()
	if layout_error != OK:
		return layout_error
	return OK


## 确保存储布局可用，并在空闲时恢复待处理重置和目录事务。
## [br]
## @api private
## [br]
func _ensure_storage_ready() -> Error:
	var layout_error: Error = _ensure_storage_layout_ready()
	if layout_error != OK:
		return layout_error
	if not _storage_reconciled:
		# 全局恢复会触及多个 family；异步执行器持有任何 ownership 时只确认 layout，
		# 让当前 worker 在自己的 file lock 内走精确 per-family 恢复，并把全局扫描延后到 idle。
		if _has_async_executor_work():
			return OK
		var reset_recovery_error: Error = _recover_all_pending_family_resets()
		if reset_recovery_error != OK:
			return reset_recovery_error
		var recovery_error: Error = _transaction_manager._recover_all_catalog_transactions()
		if recovery_error != OK:
			return recovery_error
		_storage_reconciled = true
	return OK


## 发现并逐项恢复存储根目录下的待处理文件族重置。
## [br]
## @api private
## [br]
func _recover_all_pending_family_resets() -> Error:
	var storage_root_path: String = _get_save_base_path()
	if storage_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	var ancestry_error: Error = _validate_reset_mutation_ancestry(storage_root_path, {})
	if ancestry_error != OK:
		return ancestry_error
	var families_root: String = storage_root_path.path_join(".gf-storage/v1/families")
	if not DirAccess.dir_exists_absolute(families_root):
		return OK
	var discovery: Dictionary = _discover_pending_reset_logical_names(families_root)
	var discovery_error: Error = GFVariantData.get_option_int(
		discovery,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if discovery_error != OK:
		return discovery_error
	var logical_names: Array[String] = []
	for value: Variant in GFVariantData.get_option_array(discovery, "logical_names"):
		if not value is String:
			return ERR_FILE_CORRUPT
		var logical_name: String = value
		logical_names.append(logical_name)
	logical_names.sort()
	for logical_name: String in logical_names:
		var worker_result: Dictionary = _reset_file_family_thread(storage_root_path, logical_name)
		var reset_result: GFStorageFamilyResetResult = _make_reset_result_from_worker(worker_result)
		var recovery_error: Error = reset_result.get_error_code()
		if recovery_error != OK:
			return recovery_error
	return OK


## 扫描文件族分片并收集含待恢复重置意图的逻辑路径。
## [br]
## @api private
## [br]
func _discover_pending_reset_logical_names(families_root: String) -> Dictionary:
	var logical_names: Dictionary = {}
	var pending_intent_count: Array[int] = [0]
	var first_level: Dictionary = _list_reset_recovery_shards(families_root)
	var first_error: Error = GFVariantData.get_option_int(
		first_level,
		"error",
		ERR_FILE_CANT_READ
	) as Error
	if first_error != OK:
		return { "error": int(first_error), "logical_names": [] }
	for first_entry: Dictionary in GFVariantData.get_option_array(first_level, "entries"):
		var first_name: String = GFVariantData.get_option_string(first_entry, "name")
		if (
			not _is_reset_shard_name(first_name)
			or not GFVariantData.get_option_bool(first_entry, "is_directory")
			or GFVariantData.get_option_bool(first_entry, "is_link")
		):
			return { "error": int(ERR_FILE_CORRUPT), "logical_names": [] }
		var second_path: String = families_root.path_join(first_name)
		var second_level: Dictionary = _list_reset_recovery_shards(second_path)
		var second_error: Error = GFVariantData.get_option_int(
			second_level,
			"error",
			ERR_FILE_CANT_READ
		) as Error
		if second_error != OK:
			return { "error": int(second_error), "logical_names": [] }
		for second_entry: Dictionary in GFVariantData.get_option_array(second_level, "entries"):
			var second_name: String = GFVariantData.get_option_string(second_entry, "name")
			if (
				not _is_reset_shard_name(second_name)
				or not GFVariantData.get_option_bool(second_entry, "is_directory")
				or GFVariantData.get_option_bool(second_entry, "is_link")
			):
				return { "error": int(ERR_FILE_CORRUPT), "logical_names": [] }
			var family_parent: String = second_path.path_join(second_name)
			var family_discovery: Error = _discover_reset_intents_in_family_parent(
				family_parent,
				logical_names,
				pending_intent_count
			)
			if family_discovery != OK:
				return { "error": int(family_discovery), "logical_names": [] }
	return { "error": int(OK), "logical_names": logical_names.keys(), }


## 列出并排序单个重置恢复目录的受限条目。
## [br]
## @api private
## [br]
func _list_reset_recovery_shards(path: String, entry_budget: Array[int] = []) -> Dictionary:
	var directory: DirAccess = _IO_TRACE.open_directory(path)
	if directory == null:
		return { "error": int(ERR_FILE_CANT_OPEN), "entries": [] }
	var begin_error: Error = directory.list_dir_begin()
	if begin_error != OK:
		return { "error": int(begin_error), "entries": [] }
	var entries: Array[Dictionary] = []
	var entry: String = directory.get_next()
	while not entry.is_empty():
		if entries.size() >= _RESET_MAX_SHARD_ENTRIES:
			directory.list_dir_end()
			return { "error": int(ERR_OUT_OF_MEMORY), "entries": [] }
		if (not entry_budget.is_empty() and not _consume_reset_scan_budget(entry_budget)):
			directory.list_dir_end()
			return { "error": int(ERR_OUT_OF_MEMORY), "entries": [] }
		entries.append(
			{
				"name": entry,
				"is_directory": directory.current_is_dir(),
				"is_link": directory.is_link(entry),
			}
		)
		entry = directory.get_next()
	directory.list_dir_end()
	entries.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return (GFVariantData.get_option_string(left, "name") < (GFVariantData.get_option_string(right, "name")))
	)
	return { "error": int(OK), "entries": entries }


## 检查文件族父目录中的重置意图并收集待恢复逻辑路径。
## [br]
## @api private
## [br]
func _discover_reset_intents_in_family_parent(
	family_parent: String,
	logical_names: Dictionary,
	pending_intent_count: Array[int]
) -> Error:
	if pending_intent_count.is_empty():
		return ERR_INVALID_PARAMETER
	var directory: DirAccess = _IO_TRACE.open_directory(family_parent)
	if directory == null:
		return ERR_FILE_CANT_OPEN
	var begin_error: Error = directory.list_dir_begin()
	if begin_error != OK:
		return begin_error
	var malformed_pending_paths: Array[String] = []
	var entry: String = directory.get_next()
	while not entry.is_empty():
		if not entry.contains(_RESET_INTENT_SUFFIX):
			entry = directory.get_next()
			continue
		if directory.is_link(entry) or directory.current_is_dir():
			directory.list_dir_end()
			return ERR_FILE_CORRUPT
		pending_intent_count[0] += 1
		if pending_intent_count[0] > _RESET_MAX_PENDING_INTENTS:
			directory.list_dir_end()
			return ERR_OUT_OF_MEMORY
		var intent_path: String = family_parent.path_join(entry)
		var intent: Dictionary = _read_reset_intent(intent_path)
		if intent.is_empty():
			if not _is_reset_intent_pending_leaf_shape(entry):
				directory.list_dir_end()
				return ERR_FILE_CORRUPT
			malformed_pending_paths.append(intent_path)
			entry = directory.get_next()
			continue
		var logical_name: String = GFVariantData.get_option_string(intent, "logical_path")
		var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
			_get_save_base_path(),
			logical_name
		)
		var reset_id: String = _reset_id_from_intent_leaf(
			entry,
			GFVariantData.get_option_string(descriptor, "family_path").get_file() + _RESET_STAGING_SEPARATOR
		)
		if (
			descriptor.is_empty()
			or GFVariantData.get_option_string(descriptor, "family_path").get_base_dir() != family_parent
			or not _reset_intent_matches_descriptor(
				intent,
				descriptor,
				reset_id
			)
		):
			if _is_reset_intent_pending_leaf_shape(entry):
				malformed_pending_paths.append(intent_path)
				entry = directory.get_next()
				continue
			directory.list_dir_end()
			return ERR_FILE_CORRUPT
		logical_names[logical_name] = true
		entry = directory.get_next()
	directory.list_dir_end()
	for malformed_pending_path: String in malformed_pending_paths:
		var cleanup_error: Error = _remove_absolute_file(malformed_pending_path)
		if cleanup_error != OK:
			return cleanup_error
	return OK


## 判断名称是否符合存储文件族分片目录的格式。
## [br]
## @api private
## [br]
static func _is_reset_shard_name(value: String) -> bool:
	if value.length() != 2:
		return false
	for index: int in range(2):
		var character: String = value.substr(index, 1)
		if not "0123456789abcdef".contains(character):
			return false
	return true


## 判断名称是否符合待发布重置意图文件的暂存形态。
## [br]
## @api private
## [br]
static func _is_reset_intent_pending_leaf_shape(leaf_name: String) -> bool:
	var pending_marker: String = _RESET_INTENT_SUFFIX + ".pending-"
	var pending_index: int = leaf_name.find(pending_marker)
	if pending_index <= 0:
		return false
	var pending_id: String = leaf_name.substr(pending_index + pending_marker.length())
	if not GFUuid.is_valid(pending_id, 4):
		return false
	var exact_leaf: String = leaf_name.substr(0, pending_index) + _RESET_INTENT_SUFFIX
	var stem: String = exact_leaf.trim_suffix(_RESET_INTENT_SUFFIX)
	var reset_separator_index: int = stem.rfind(_RESET_STAGING_SEPARATOR)
	if reset_separator_index <= 0:
		return false
	var family_id: String = stem.substr(0, reset_separator_index)
	var reset_id: String = stem.substr(reset_separator_index + _RESET_STAGING_SEPARATOR.length())
	return GFUuid.is_valid(family_id, 8) and GFUuid.is_valid(reset_id, 4)


## 释放各存储帮助器并清空其实例引用。
## [br]
## @api private
## [br]
func _release_storage_helpers() -> void:
	if _transaction_manager != null:
		_transaction_manager._dispose()
	if _file_ops != null:
		_file_ops._dispose()
	if _path_policy != null:
		_path_policy._dispose()
	_transaction_manager = null
	_file_ops = null
	_family_store = null
	_path_policy = null
	_storage_reconciled = false


## 确保给定绝对目录存在，并返回目录创建错误码。
## [br]
## @api private
## [br]
func _ensure_directory_absolute(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	if DirAccess.dir_exists_absolute(path):
		return OK
	return _IO_TRACE.mkdir(path)


## 将底层错误码映射为读取失败类别。
## [br]
## @api private
## [br]
func _classify_load_failure(error: Error) -> GFStorageReadResult.FailureKind:
	match error:
		OK:
			return GFStorageReadResult.FailureKind.NONE
		ERR_INVALID_PARAMETER:
			return GFStorageReadResult.FailureKind.INVALID_REQUEST
		ERR_FILE_NOT_FOUND:
			return GFStorageReadResult.FailureKind.NOT_FOUND
		ERR_FILE_CORRUPT:
			return GFStorageReadResult.FailureKind.CORRUPT
		ERR_UNAVAILABLE:
			return GFStorageReadResult.FailureKind.UNAVAILABLE
		_:
			return GFStorageReadResult.FailureKind.IO_FAILED


## 将存储准备阶段错误码映射为读取失败类别。
## [br]
## @api private
## [br]
func _classify_readiness_load_failure(error: Error) -> GFStorageReadResult.FailureKind:
	match error:
		ERR_INVALID_PARAMETER:
			return GFStorageReadResult.FailureKind.INVALID_REQUEST
		ERR_UNAVAILABLE:
			return GFStorageReadResult.FailureKind.UNAVAILABLE
		_:
			return GFStorageReadResult.FailureKind.IO_FAILED


## 为指定读取目标构造存储准备阶段的失败结果。
## [br]
## @api private
## [br]
func _make_readiness_load_failure_for_target(canonical_file_name: String, readiness_error: Error) -> GFStorageReadResult:
	var target_preparation: Dictionary = _prepare_family_for_read_after_readiness_result(canonical_file_name)
	var target_error: Error = GFVariantData.get_option_int(
		target_preparation,
		"error",
		ERR_BUG
	) as Error
	var target_descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
		_get_save_base_path(),
		canonical_file_name
	)
	if (
		target_error == ERR_FILE_CORRUPT
		and (GFVariantData.get_option_bool(target_preparation, "target_provenance"))
		and not target_descriptor.is_empty()
		and (
			_validate_reset_mutation_ancestry(
				_get_save_base_path(),
				target_descriptor
			)
			== OK
		)
	):
		var target_result: GFStorageReadResult = _make_load_failure(
			"Storage family unavailable",
			ERR_FILE_CORRUPT,
			GFStorageReadResult.FailureKind.CORRUPT
		)
		_bind_read_result_origin(target_result, canonical_file_name)
		return target_result
	return _make_load_failure(
		"Storage recovery is unavailable",
		readiness_error,
		_classify_readiness_load_failure(readiness_error)
	)


## 将存储准备阶段错误码映射为异步写入失败类别。
## [br]
## @api private
## [br]
func _classify_readiness_write_failure(error: Error) -> GFStorageAsyncResult.WriteFailureKind:
	match error:
		ERR_INVALID_PARAMETER:
			return GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		ERR_UNAVAILABLE:
			return GFStorageAsyncResult.WriteFailureKind.UNAVAILABLE
		_:
			return GFStorageAsyncResult.WriteFailureKind.IO_FAILED


## 启动目录枚举并返回 Godot 错误码。
## [br]
## @api private
## [br]
func _begin_dir_listing(dir: DirAccess) -> Error:
	return dir.list_dir_begin()


## 从目标字典中移除指定键。
## [br]
## @api private
## [br]
func _erase_dictionary_key(target: Dictionary, key: Variant) -> void:
	var erased: bool = target.erase(key)
	if erased:
		return


## 将字符串追加到 PackedStringArray。
## [br]
## @api private
## [br]
func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return


## 将缺失字段的默认值合并到读取数据字典中。
## [br]
## @api private
## [br]
func _merge_default_values(
	target: Dictionary,
	defaults: Dictionary,
	delivery_validation: Dictionary = {},
	projection: GFStorageReadResult = null
) -> Dictionary:
	if projection != null:
		projection.applied_defaults_for_framework = defaults
	if delivery_validation.is_empty():
		return GFVariantData.deep_merge_defaults(target, defaults)
	# Borrow untouched values until the final bounded validation and delivery copy.
	# Validating all defaults would reject branches that never enter the result.
	var merge_state: Dictionary = { "visited_entries": 0, "supported": true }
	# Native typed conversions share one preflight budget across the whole merge.
	var validation_state: _ThreadPayloadValidationState = _ThreadPayloadValidationState.new()
	validation_state._max_values = _PAYLOAD_VALIDATION_MAX_VALUES
	validation_state._max_bytes = _PAYLOAD_VALIDATION_MAX_BYTES
	validation_state._max_depth = _PAYLOAD_VALIDATION_MAX_DEPTH
	var merged: Dictionary = _merge_owned_default_candidate(
		target,
		defaults,
		merge_state,
		validation_state,
		0
	)
	if not GFVariantData.get_option_bool(merge_state, "supported"):
		delivery_validation["supported"] = false
		return target
	return merged


## 递归构造补齐默认字段后的专属读取候选字典。
## [br]
## @api private
## [br]
func _merge_owned_default_candidate(
	target: Dictionary,
	defaults: Dictionary,
	merge_state: Dictionary,
	validation_state: _ThreadPayloadValidationState,
	depth: int
) -> Dictionary:
	var visited_entries: int = (GFVariantData.get_option_int(merge_state, "visited_entries") + target.size() + defaults.size())
	if depth > _PAYLOAD_VALIDATION_MAX_DEPTH or visited_entries > _PAYLOAD_VALIDATION_MAX_VALUES:
		merge_state["supported"] = false
		return {}
	merge_state["visited_entries"] = visited_entries
	if not _is_thread_payload_container_type_safe(target, TYPE_DICTIONARY):
		merge_state["supported"] = false
		return {}
	var merged: Dictionary = target.duplicate()
	for default_key: Variant in defaults:
		if merged.get_typed_key_builtin() != TYPE_NIL:
			_validate_thread_payload_value(
				default_key,
				"",
				[],
				depth + 1,
				validation_state,
				false
			)
			if not validation_state._failure_kind.is_empty():
				merge_state["supported"] = false
				return {}
		if not _is_owned_default_type_compatible(
			default_key,
			merged.get_typed_key_builtin()
		):
			merge_state["supported"] = false
			return {}
		var target_key: Variant = _get_owned_default_target_key(merged, default_key)
		var default_value: Variant = defaults[default_key]
		if not merged.has(target_key):
			if merged.is_typed():
				_validate_thread_payload_value(
					default_value,
					"",
					[],
					depth + 1,
					validation_state,
					false
				)
				if not validation_state._failure_kind.is_empty():
					merge_state["supported"] = false
					return {}
			if not _is_owned_default_type_compatible(
				default_value,
				merged.get_typed_value_builtin()
			):
				merge_state["supported"] = false
				return {}
			merged[target_key] = default_value
			continue
		var target_value: Variant = merged[target_key]
		if target_value is Dictionary and default_value is Dictionary:
			var target_dictionary: Dictionary = target_value
			var default_dictionary: Dictionary = default_value
			merged[target_key] = _merge_owned_default_candidate(
				target_dictionary,
				default_dictionary,
				merge_state,
				validation_state,
				depth + 1
			)
			if not GFVariantData.get_option_bool(merge_state, "supported"):
				return {}
	return merged


## 判断值能否安全赋给指定的内置 Variant 类型。
## [br]
## @api private
## [br]
func _is_owned_default_type_compatible(value: Variant, target_type: int) -> bool:
	var value_type: int = typeof(value)
	if not _is_thread_payload_value_type_supported(value_type as Variant.Type):
		return false
	if target_type == TYPE_NIL or target_type == value_type:
		return true
	# Dictionary assignment uses Godot Variant::can_convert_strict before conversion.
	# Keep this local preflight aligned with its pure built-in cases; do not log an
	# engine assignment error and then publish a successful partial merge.
	match target_type:
		TYPE_BOOL, TYPE_INT, TYPE_FLOAT:
			return value_type in [
				TYPE_BOOL,
				TYPE_INT,
				TYPE_FLOAT,
			]
		TYPE_STRING:
			return value_type in [TYPE_NODE_PATH, TYPE_STRING_NAME]
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return value_type == TYPE_STRING
		TYPE_VECTOR2:
			return value_type == TYPE_VECTOR2I
		TYPE_VECTOR2I:
			return value_type == TYPE_VECTOR2
		TYPE_VECTOR3:
			return value_type == TYPE_VECTOR3I
		TYPE_VECTOR3I:
			return value_type == TYPE_VECTOR3
		TYPE_VECTOR4:
			return value_type == TYPE_VECTOR4I
		TYPE_VECTOR4I:
			return value_type == TYPE_VECTOR4
		TYPE_RECT2:
			return value_type == TYPE_RECT2I
		TYPE_RECT2I:
			return value_type == TYPE_RECT2
		TYPE_TRANSFORM2D:
			return value_type == TYPE_TRANSFORM3D
		TYPE_TRANSFORM3D:
			return value_type in [
				TYPE_TRANSFORM2D,
				TYPE_QUATERNION,
				TYPE_BASIS,
				TYPE_PROJECTION,
			]
		TYPE_QUATERNION:
			return value_type == TYPE_BASIS
		TYPE_BASIS:
			return value_type == TYPE_QUATERNION
		TYPE_PROJECTION:
			return value_type == TYPE_TRANSFORM3D
		TYPE_COLOR:
			if value is String:
				var color_text: String = value
				var invalid_color: Color = Color(
					-1,
					-1,
					-1,
					-1
				)
				return Color.from_string(color_text, invalid_color) != invalid_color
			return value_type == TYPE_INT
		TYPE_ARRAY:
			return value_type >= TYPE_PACKED_BYTE_ARRAY and value_type <= TYPE_PACKED_VECTOR4_ARRAY
		TYPE_PACKED_COLOR_ARRAY:
			if value is Array:
				var color_values: Array = value
				for color_value: Variant in color_values:
					if color_value is String and not _is_owned_default_type_compatible(color_value, TYPE_COLOR):
						return false
				return true
			return false
		TYPE_PACKED_BYTE_ARRAY, \
		TYPE_PACKED_INT32_ARRAY, \
		TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, \
		TYPE_PACKED_FLOAT64_ARRAY, \
		TYPE_PACKED_STRING_ARRAY, \
		TYPE_PACKED_VECTOR2_ARRAY, \
		TYPE_PACKED_VECTOR3_ARRAY, \
		TYPE_PACKED_VECTOR4_ARRAY:
			return value_type == TYPE_ARRAY
	return false


## 在字符串与 StringName 键等价时选择目标字典中已有的键形式。
## [br]
## @api private
## [br]
func _get_owned_default_target_key(target: Dictionary, key: Variant) -> Variant:
	if target.has(key):
		return key
	if target.get_typed_key_builtin() not in [
		TYPE_NIL,
		TYPE_STRING,
		TYPE_STRING_NAME,
	]:
		return key
	if key is StringName:
		var name_key: StringName = key
		var text_key: String = String(name_key)
		if target.has(text_key):
			return text_key
	elif key is String:
		var text_key: String = key
		var name_key: StringName = StringName(text_key)
		if target.has(name_key):
			return name_key
	return key


## 将 Variant 读取为 Thread；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_thread_value(value: Variant) -> Thread:
	if value is Thread:
		return value
	return null


## 将 Variant 读取为 Callable；类型不符时返回空 Callable。
## [br]
## @api private
## [br]
func _get_callable_value(value: Variant) -> Callable:
	if value is Callable:
		var callback: Callable = value
		return callback
	return Callable()


## 从异步任务记录取得工作线程。
## [br]
## @api private
## [br]
func _get_task_thread(task: Dictionary) -> Thread:
	return _get_thread_value(GFVariantData.get_option_value(task, "thread"))


## 从任务记录读取其执行模式。
## [br]
## @api private
## [br]
func _get_task_execution_mode(task: Dictionary) -> AsyncExecutionMode:
	var raw_mode: int = GFVariantData.get_option_int(
		task,
		"execution_mode",
		AsyncExecutionMode.THREADED
	)
	if AsyncExecutionMode.values().has(raw_mode):
		return raw_mode as AsyncExecutionMode
	return AsyncExecutionMode.THREADED


## 从任务记录读取内部调度状态。
## [br]
## @api private
## [br]
func _get_task_state(task: Dictionary) -> _AsyncTaskState:
	var raw_state: int = GFVariantData.get_option_int(
		task,
		"state",
		_AsyncTaskState.QUEUED
	)
	if _AsyncTaskState.values().has(raw_state):
		return raw_state as _AsyncTaskState
	return _AsyncTaskState.QUEUED


## 读取任务对外使用的原始文件名。
## [br]
## @api private
## [br]
func _get_task_file_name(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "file_name")


## 读取任务使用的规范存储文件名。
## [br]
## @api private
## [br]
func _get_task_storage_file_name(task: Dictionary) -> String:
	return GFVariantData.get_option_string(
		task,
		"storage_file_name",
		_get_task_file_name(task)
	)


## 读取任务冻结的存储根路径。
## [br]
## @api private
## [br]
func _get_task_storage_root_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "storage_root_path")


## 读取任务目标文件族编号。
## [br]
## @api private
## [br]
func _get_task_family_id(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "family_id")


## 读取任务目标逻辑文件键。
## [br]
## @api private
## [br]
func _get_task_file_key(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "file_key")


## 读取任务目标文件族目录清单路径。
## [br]
## @api private
## [br]
func _get_task_catalog_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "catalog_path")


## 读取任务目标文件族所有权记录路径。
## [br]
## @api private
## [br]
func _get_task_owner_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "owner_path")


## 读取任务目标载荷的最终路径。
## [br]
## @api private
## [br]
func _get_task_final_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "final_path")


## 读取任务目标候选暂存路径。
## [br]
## @api private
## [br]
func _get_task_temp_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "temp_path")


## 读取任务目标备份路径。
## [br]
## @api private
## [br]
func _get_task_backup_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "backup_path")


## 读取任务目标事务记录路径。
## [br]
## @api private
## [br]
func _get_task_transaction_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "transaction_path")


## 读取任务目标事务准备记录暂存路径。
## [br]
## @api private
## [br]
func _get_task_transaction_pending_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "transaction_pending_path")


## 读取任务目标事务提交记录路径。
## [br]
## @api private
## [br]
func _get_task_transaction_commit_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "transaction_commit_path")


## 读取任务目标事务提交记录暂存路径。
## [br]
## @api private
## [br]
func _get_task_transaction_commit_pending_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "transaction_commit_pending_path")


## 读取任务目标资源阶段文件路径。
## [br]
## @api private
## [br]
func _get_task_resource_stage_path(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "resource_stage_path")


## 读取任务的事务编号。
## [br]
## @api private
## [br]
func _get_task_transaction_id(task: Dictionary) -> String:
	return GFVariantData.get_option_string(task, "transaction_id")


## 读取任务类型标识。
## [br]
## @api private
## [br]
func _get_task_type(task: Dictionary) -> StringName:
	return GFVariantData.get_option_string_name(task, "type")


## 从任务记录读取指定字典字段的副本。
## [br]
## @api private
## [br]
func _get_task_dictionary(task: Dictionary, key: String) -> Dictionary:
	return GFVariantData.get_option_dictionary(task, key)


## 从任务记录读取指定字典字段引用。
## [br]
## @api private
## [br]
func _get_task_dictionary_reference(task: Dictionary, key: String) -> Dictionary:
	var value: Variant = task.get(key)
	if value is Dictionary:
		var dictionary: Dictionary = value
		return dictionary
	return {}


## 从工作结果中读取错误码，字段缺失时使用指定默认值。
## [br]
## @api private
## [br]
func _get_result_error(result: Dictionary, default_value: Error = ERR_BUG) -> Error:
	return GFVariantData.get_option_int(
		result,
		"error",
		default_value
	) as Error


## 驱动异步任务结算与调度，并在 cooperative 模式推进任务。
## [br]
## @api private
## [br]
func _poll_async_tasks() -> void:
	_request_async_scheduler_run()


## 请求异步调度循环运行或在当前循环退出后再次运行。
## [br]
## @api private
## [br]
func _request_async_scheduler_run() -> void:
	_async_scheduler_requested = true
	if _async_scheduler_running:
		return
	_async_scheduler_running = true
	var cooperative_eligible_record_ids: Array[int] = []
	for task: Dictionary in _async_tasks:
		if (_get_task_execution_mode(task) == AsyncExecutionMode.COOPERATIVE and _get_task_state(task) == _AsyncTaskState.ACCEPTED):
			cooperative_eligible_record_ids.append(_get_task_record_id(task))
	var cooperative_execution_budget: int = 1
	while _async_scheduler_requested:
		_async_scheduler_requested = false
		_harvest_finished_async_tasks()
		_poll_async_operation_lifecycles()
		if (cooperative_execution_budget > 0 and _run_next_cooperative_async_task(cooperative_eligible_record_ids)):
			cooperative_execution_budget -= 1
		if not _is_disposing:
			_start_queued_async_tasks()
	_async_scheduler_running = false


## 请求启动可运行的异步任务而不等待其完成。
## [br]
## @api private
## [br]
func _request_async_start_only() -> void:
	if _get_effective_async_execution_mode() == AsyncExecutionMode.COOPERATIVE:
		return
	_async_start_only_requested = true
	if _async_start_only_running or _is_disposing:
		return
	_async_start_only_running = true
	while _async_start_only_requested and not _is_disposing:
		_async_start_only_requested = false
		_start_queued_async_tasks()
	_async_start_only_running = false


## 收集已结束的线程任务并完成其结算处理。
## [br]
## @api private
## [br]
func _harvest_finished_async_tasks() -> void:
	var active_tasks: Array[Dictionary] = _async_tasks.duplicate()
	for task: Dictionary in active_tasks:
		var thread: Thread = _get_task_thread(task)
		if thread == null or thread.is_alive():
			continue
		_join_async_task(task)


## 在 cooperative 模式中运行指定候选集合中的下一个可执行任务。
## [br]
## @api private
## [br]
func _run_next_cooperative_async_task(eligible_record_ids: Array[int]) -> bool:
	var active_tasks: Array[Dictionary] = _async_tasks.duplicate()
	for task: Dictionary in active_tasks:
		if (
			_get_task_execution_mode(task) != AsyncExecutionMode.COOPERATIVE
			or _get_task_state(task) != _AsyncTaskState.ACCEPTED
			or _get_task_record_id(task) not in eligible_record_ids
		):
			continue
		_start_async_task(task)
		return true
	return false


## 轮询异步请求的调用方生命周期并处理终止请求。
## [br]
## @api private
## [br]
func _poll_async_operation_lifecycles() -> void:
	var observer_values: Array = _async_observers.values().duplicate()
	for observer_value: Variant in observer_values:
		var observer: Dictionary = GFVariantData.as_dictionary(observer_value)
		var request_state: GFStorageAsyncRequestState = _get_observer_request_state(observer)
		if request_state == null or not request_state.is_caller_pending():
			continue
		var _terminal_linearized: bool = request_state.poll_caller_lifecycle_for_framework()


## 当异步执行器无待处理工作时完成静默请求。
## [br]
## @api private
## [br]
func _try_complete_quiesce() -> void:
	if (
		_quiesce_completion == null
		or not _quiesce_completion.is_pending()
		or not _async_tasks.is_empty()
		or not _async_queue.is_empty()
		or not _async_file_locks.is_empty()
	):
		return
	var _succeeded: bool = _quiesce_completion.succeed()


## 等待并收集所有异步任务的结算结果。
## [br]
## @api private
## [br]
func _wait_for_async_tasks() -> void:
	_harvest_finished_async_tasks()
	_poll_async_operation_lifecycles()
	_cancel_all_queued_async_tasks_for_dispose()
	while not _async_tasks.is_empty() or not _async_queue.is_empty():
		_start_queued_async_tasks(true)
		if _async_tasks.is_empty():
			break
		var task: Dictionary = GFVariantData.as_dictionary(_async_tasks.front())
		if task.is_empty():
			break
		_join_async_task(task)


## 按执行模式和并发限制启动队列中的可运行任务。
## [br]
## @api private
## [br]
func _start_queued_async_tasks(allow_during_dispose: bool = false) -> void:
	if (
		(
			_is_disposing
			or _async_deferred_dispose_requested
		)
		and not allow_during_dispose
	):
		return
	var execution_mode: AsyncExecutionMode = _get_effective_async_execution_mode()
	var active_task_limit: int = (1 if execution_mode == AsyncExecutionMode.COOPERATIVE else maxi(max_async_thread_count, 1))
	while (
		(
			allow_during_dispose
			or (
				not _is_disposing
				and not _async_deferred_dispose_requested
			)
		)
		and _async_tasks.size() < active_task_limit
	):
		var task_index: int = _find_startable_async_task_index()
		if task_index < 0:
			return

		var task: Dictionary = GFVariantData.as_dictionary(_async_queue[task_index])
		var request_state: GFStorageAsyncRequestState = _get_task_request_state(task)
		if request_state != null:
			var _terminal_linearized: bool = request_state.poll_caller_lifecycle_for_framework()
			if (
				(
					_is_disposing
					or _async_deferred_dispose_requested
				)
				and not allow_during_dispose
			):
				return
			task_index = _find_queued_async_task_index(_get_task_record_id(task))
			if task_index < 0:
				continue
			if not request_state.mark_worker_accepted_for_framework():
				var _cancelled: bool = _cancel_queued_async_task(
					task,
					GFStorageAsyncCallerResult.EndKind.EXPLICIT_CANCEL,
					&"request_not_accepted"
				)
				continue

		_async_queue.remove_at(task_index)
		task["state"] = _AsyncTaskState.ACCEPTED
		task["execution_mode"] = execution_mode
		_async_tasks.append(task)
		var file_key: String = _get_task_file_key(task)
		if not file_key.is_empty():
			_async_file_locks[file_key] = _get_task_record_id(task)
		if execution_mode == AsyncExecutionMode.THREADED:
			_start_async_task(task)


## 查找当前可启动的队列任务索引。
## [br]
## @api private
## [br]
func _find_startable_async_task_index() -> int:
	for i: int in range(_async_queue.size()):
		var task: Dictionary = GFVariantData.as_dictionary(_async_queue[i])
		var file_key: String = _get_task_file_key(task)
		if file_key.is_empty() or not _async_file_locks.has(file_key):
			return i
	return -1


## 验证并启动单个任务的线程或 cooperative 执行过程。
## [br]
## @api private
## [br]
func _start_async_task(task: Dictionary) -> void:
	_IO_TRACE.begin(_get_task_storage_root_path(task))
	_start_async_task_in_scope(task)
	_IO_TRACE.end()


## 在当前操作内准备任务、分派执行并报告准入失败。
## [br]
## @api private
func _start_async_task_in_scope(task: Dictionary) -> void:
	var storage_file_name: String = _get_task_storage_file_name(task)
	var task_type: StringName = _get_task_type(task)
	var target_error: Error = _validate_frozen_async_target(task)
	if target_error != OK:
		if _begin_async_task_settlement(task):
			_emit_async_start_failed(
				task,
				target_error,
				GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST,
				"Frozen target validation failed",
				GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
				GFStorageFamilyResetResult.FailureKind.INVALID_REQUEST
			)
			_end_async_task_settlement(task)
		return
	if (_get_task_execution_mode(task) == AsyncExecutionMode.THREADED and not has_async_thread_capability_for_framework()):
		_settle_async_task_start_failure(
			task,
			ERR_CANT_CREATE,
			_has_exact_active_task_ownership(task)
		)
		return
	if task_type not in [&"delete", &"reset"]:
		var recovery_result: Dictionary = _recover_frozen_async_transaction(task)
		var recovery_error: Error = GFVariantData.get_option_int(
			recovery_result,
			"error",
			ERR_BUG
		) as Error
		if recovery_error != OK:
			if _begin_async_task_settlement(task):
				_emit_async_start_failed(
					task,
					recovery_error,
					GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
					"Transaction recovery failed",
					GFStorageDeleteResult.FailureKind.THREAD_START_FAILED,
					GFStorageFamilyResetResult.FailureKind.THREAD_START_FAILED,
					GFVariantData.get_option_bool(recovery_result, "target_provenance")
				)
				_end_async_task_settlement(task)
			return

	var callback: Callable = Callable()
	if task_type == &"save":
		callback = (
			Callable(self, "_save_data_thread").bind(
				storage_file_name,
				_get_task_final_path(task),
				_get_task_temp_path(task),
				_get_task_backup_path(task),
				_get_task_transaction_path(task),
				_get_task_transaction_pending_path(task),
				_get_task_transaction_commit_path(task),
				_get_task_transaction_commit_pending_path(task),
				_get_task_transaction_id(task),
				_get_task_dictionary_reference(task, "data"),
				_make_worker_codec_options(task)
			)
		)
	elif task_type == &"load":
		callback = (
			Callable(self, "_load_data_thread").bind(
				storage_file_name,
				_get_task_final_path(task),
				_make_worker_codec_options(task)
			)
		)
	elif task_type == &"delete":
		callback = (
			Callable(self, "_delete_file_thread").bind(
				_get_task_storage_root_path(task),
				storage_file_name
			)
		)
	elif task_type == &"reset":
		callback = (
			Callable(self, "_reset_file_family_thread").bind(
				_get_task_storage_root_path(task),
				storage_file_name,
				GFVariantData.get_option_string(task, "reset_observation_token")
			)
		)
	if not callback.is_valid():
		_settle_async_task_start_failure(
			task,
			ERR_INVALID_PARAMETER,
			_has_exact_active_task_ownership(task)
		)
		return
	if task_type in [&"save", &"load"]:
		callback = _run_io_worker.bind(
			callback,
			_get_task_storage_root_path(task)
		)
	if _get_task_execution_mode(task) == AsyncExecutionMode.COOPERATIVE:
		_run_cooperative_async_task(task, callback)
		return

	var thread: Thread = Thread.new()
	_async_execution_depth += 1
	var error: Error = start_async_worker_for_framework(
		task_type,
		thread,
		callback
	)
	_async_execution_depth = maxi(
		_async_execution_depth - 1,
		0
	)
	var worker_started: bool = thread.is_started()
	var ownership_valid: bool = _has_exact_active_task_ownership(task)
	if worker_started:
		task["thread"] = thread
		task["state"] = _AsyncTaskState.RUNNING
		if not ownership_valid and not _restore_exact_active_task_ownership(task):
			push_error("[GFStorageUtility][storage_utility.started_worker_ownership_lost] The worker lost exact active/file-lock ownership after starting.")
			var emergency_result: Variant = thread.wait_to_finish()
			_begin_unowned_async_task_settlement(task)
			_complete_finished_async_task(task, emergency_result)
			_end_async_task_settlement(task)
			return
		_run_deferred_async_dispose_if_ready()
		return

	var start_error: Error = error if error != OK else ERR_CANT_CREATE
	_settle_async_task_start_failure(
		task,
		start_error,
		ownership_valid
	)


## 在 cooperative 执行模式下调用任务工作回调并记录结果。
## [br]
## @api private
## [br]
func _run_cooperative_async_task(task: Dictionary, callback: Callable) -> void:
	task["state"] = _AsyncTaskState.RUNNING
	_async_execution_depth += 1
	var result_variant: Variant = callback.call()
	_async_execution_depth = maxi(
		_async_execution_depth - 1,
		0
	)
	var ownership_valid: bool = _has_exact_active_task_ownership(task)
	if not ownership_valid and not _restore_exact_active_task_ownership(task):
		push_error("[GFStorageUtility][storage_utility.cooperative_worker_ownership_lost] The cooperative worker lost exact active/file-lock ownership.")
		_begin_unowned_async_task_settlement(task)
		_complete_finished_async_task(task, result_variant)
		_end_async_task_settlement(task)
		return
	if not _begin_async_task_settlement(task):
		push_error("[GFStorageUtility][storage_utility.cooperative_settling_ownership_failed] The cooperative worker cannot acquire settling ownership.")
		return
	_complete_finished_async_task(task, result_variant)
	_end_async_task_settlement(task)


## 将任务启动失败转换为对应操作的终态结果。
## [br]
## @api private
## [br]
func _settle_async_task_start_failure(
	task: Dictionary,
	error: Error,
	ownership_valid: bool
) -> void:
	if ownership_valid and _begin_async_task_settlement(task):
		_emit_async_start_failed(task, error)
		_end_async_task_settlement(task)
		return
	push_error("[GFStorageUtility][storage_utility.unstarted_worker_ownership_lost] The worker did not start and lost exact active/file-lock ownership.")
	_begin_unowned_async_task_settlement(task)
	_emit_async_start_failed(task, error)
	_end_async_task_settlement(task)


## 等待线程任务结束并保存其工作结果。
## [br]
## @api private
## [br]
func _join_async_task(task: Dictionary) -> void:
	var active_index: int = _find_active_async_task_index(_get_task_record_id(task))
	if active_index < 0:
		return
	if _get_task_execution_mode(task) == AsyncExecutionMode.COOPERATIVE:
		if _get_task_state(task) == _AsyncTaskState.ACCEPTED:
			_start_async_task(task)
		return
	var thread: Thread = _get_task_thread(task)
	if thread == null:
		return
	var result_variant: Variant = thread.wait_to_finish()
	if not _begin_async_task_settlement(task):
		push_error("[GFStorageUtility][storage_utility.finished_worker_settling_failed] Cannot acquire settling ownership after the worker exited.")
		return
	_complete_finished_async_task(task, result_variant)
	_end_async_task_settlement(task)


## 登记任务进入结算阶段并检查其当前所有权。
## [br]
## @api private
## [br]
func _begin_async_task_settlement(task: Dictionary) -> bool:
	var record_id: int = _get_task_record_id(task)
	var file_key: String = _get_task_file_key(task)
	if (
		record_id <= 0
		or _async_settling_records.has(record_id)
		or _find_active_async_task_index(record_id) < 0
		or (
			not file_key.is_empty()
			and GFVariantData.get_option_int(
				_async_file_locks,
				file_key,
				0
			) != record_id
		)
	):
		return false
	var active_index: int = _find_active_async_task_index(record_id)
	_async_tasks.remove_at(active_index)
	task["state"] = _AsyncTaskState.SETTLING
	task["settlement_depth_owned"] = true
	_async_settling_records[record_id] = { "file_key": file_key, }
	_async_completion_depth += 1
	return true


## 登记不再持有活动所有权的任务结算记录。
## [br]
## @api private
## [br]
func _begin_unowned_async_task_settlement(task: Dictionary) -> void:
	var active_index: int = _find_active_async_task_index(_get_task_record_id(task))
	if active_index >= 0:
		_async_tasks.remove_at(active_index)
	task["state"] = _AsyncTaskState.SETTLING
	task["settlement_depth_owned"] = true
	_async_completion_depth += 1


## 结束指定任务的结算登记。
## [br]
## @api private
## [br]
func _end_async_task_settlement(task: Dictionary) -> void:
	_release_async_file_lock_for_record(
		_get_task_record_id(task),
		_get_task_file_key(task)
	)
	if GFVariantData.get_option_bool(
		task,
		"settlement_depth_owned",
		false
	):
		task["settlement_depth_owned"] = false
		_async_completion_depth = maxi(
			_async_completion_depth - 1,
			0
		)
	_run_deferred_async_dispose_if_ready()


## 按记录编号和文件键释放对应的异步文件锁。
## [br]
## @api private
## [br]
func _release_async_file_lock_for_record(record_id: int, file_key: String) -> void:
	if record_id <= 0:
		return
	var settling_value: Variant = _async_settling_records.get(record_id)
	if not settling_value is Dictionary:
		return
	var settling_record: Dictionary = settling_value
	if GFVariantData.get_option_string(settling_record, "file_key") != file_key:
		return
	if (
		not file_key.is_empty()
		and GFVariantData.get_option_int(
			_async_file_locks,
			file_key,
			0
		) == record_id
	):
		_erase_dictionary_key(_async_file_locks, file_key)
	var _settling_removed: bool = _async_settling_records.erase(record_id)
	_try_complete_quiesce()


## 依据任务记录释放其异步文件锁。
## [br]
## @api private
## [br]
func _release_async_file_lock_for_task(task: Dictionary) -> void:
	_release_async_file_lock_for_record(
		_get_task_record_id(task),
		_get_task_file_key(task)
	)


## 检查任务是否仍拥有对应文件键和活动记录。
## [br]
## @api private
## [br]
func _has_exact_active_task_ownership(task: Dictionary) -> bool:
	var record_id: int = _get_task_record_id(task)
	if record_id <= 0 or _find_active_async_task_index(record_id) < 0:
		return false
	var file_key: String = _get_task_file_key(task)
	return (
		file_key.is_empty()
		or GFVariantData.get_option_int(
			_async_file_locks,
			file_key,
			0
		) == record_id
	)


## 在所有权匹配时恢复任务的活动登记。
## [br]
## @api private
## [br]
func _restore_exact_active_task_ownership(task: Dictionary) -> bool:
	var record_id: int = _get_task_record_id(task)
	if record_id <= 0 or _async_settling_records.has(record_id):
		return false
	var file_key: String = _get_task_file_key(task)
	var lock_owner: int = GFVariantData.get_option_int(
		_async_file_locks,
		file_key,
		0
	)
	if not file_key.is_empty() and lock_owner not in [0, record_id]:
		return false
	if _find_active_async_task_index(record_id) < 0:
		_async_tasks.append(task)
	if not file_key.is_empty():
		_async_file_locks[file_key] = record_id
	return true


## 在执行及完成回调退出后处理延后的 dispose 请求。
## [br]
## @api private
## [br]
func _run_deferred_async_dispose_if_ready() -> void:
	if (
		not _async_deferred_dispose_requested
		or _is_disposing
		or _async_completion_depth > 0
		or _async_execution_depth > 0
	):
		return
	_async_deferred_dispose_requested = false
	dispose()


## 查找活动任务列表中指定记录编号的索引。
## [br]
## @api private
## [br]
func _find_active_async_task_index(record_id: int) -> int:
	if record_id <= 0:
		return -1
	for index: int in range(_async_tasks.size()):
		var task: Dictionary = GFVariantData.as_dictionary(_async_tasks[index])
		if _get_task_record_id(task) == record_id:
			return index
	return -1


## 查找待运行队列中指定记录编号的索引。
## [br]
## @api private
## [br]
func _find_queued_async_task_index(record_id: int) -> int:
	if record_id <= 0:
		return -1
	for index: int in range(_async_queue.size()):
		var task: Dictionary = GFVariantData.as_dictionary(_async_queue[index])
		if _get_task_record_id(task) == record_id:
			return index
	return -1


## 逐个处理 dispose 时队列中的待运行任务。
## [br]
## @api private
## [br]
func _cancel_all_queued_async_tasks_for_dispose() -> void:
	var queued_tasks: Array[Dictionary] = _async_queue.duplicate()
	for task: Dictionary in queued_tasks:
		var request_state: GFStorageAsyncRequestState = _get_task_request_state(task)
		if request_state != null:
			var _cancelled: bool = _complete_cancelled_before_acceptance(
				request_state,
				task,
				GFStorageAsyncCallerResult.EndKind.UTILITY_DISPOSED,
				&"utility_disposed"
			)
			continue
		var queued_index: int = _find_queued_async_task_index(_get_task_record_id(task))
		if queued_index >= 0:
			_async_queue.remove_at(queued_index)
		_complete_legacy_queued_dispose(task)


## 完成旧式队列任务在 dispose 时的失败结果。
## [br]
## @api private
## [br]
func _complete_legacy_queued_dispose(task: Dictionary) -> void:
	var file_name: String = _get_task_file_name(task)
	match _get_task_type(task):
		&"save":
			save_completed.emit(file_name, ERR_UNAVAILABLE)
		&"load":
			var failed_result: GFStorageReadResult = _make_load_failure(
				"Storage utility disposed before task started.",
				ERR_UNAVAILABLE,
				GFStorageReadResult.FailureKind.UNAVAILABLE
			)
			last_load_result = failed_result.duplicate_result()
			load_completed.emit(
				file_name,
				failed_result.duplicate_result()
			)


## 取消待运行任务并按请求类型交付取消终态。
## [br]
## @api private
## [br]
func _cancel_queued_async_task(
	task: Dictionary,
	end_kind: GFStorageAsyncCallerResult.EndKind,
	reason: StringName
) -> bool:
	var request_state: GFStorageAsyncRequestState = _get_task_request_state(task)
	if request_state == null:
		return false
	return _complete_cancelled_before_acceptance(
		request_state,
		task,
		end_kind,
		reason
	)


## 为尚未接受执行的请求提交调用方取消终态。
## [br]
## @api private
## [br]
func _complete_cancelled_before_acceptance(
	request_state: GFStorageAsyncRequestState,
	task: Dictionary,
	end_kind: GFStorageAsyncCallerResult.EndKind,
	reason: StringName
) -> bool:
	if request_state == null or not request_state.is_caller_pending():
		return false
	if not task.is_empty() and _get_task_request_state(task) != request_state:
		return false
	var observer: Dictionary = _get_async_state_observer(request_state)
	var operation: GFStorageAsyncOperation = _get_observer_operation(observer)
	if operation != null:
		return _complete_legacy_cancelled_before_acceptance(
			operation,
			task,
			end_kind,
			reason
		)
	if not request_state.mark_physical_cancel_requested_for_framework():
		return false
	if not task.is_empty():
		var queued_index: int = _find_queued_async_task_index(_get_task_record_id(task))
		if queued_index < 0:
			return false
		_async_queue.remove_at(queued_index)
	if not (
		request_state.commit_physical_for_framework(
			GFStorageAsyncResult.SettlementKind.CANCELLED,
			false,
			ERR_SKIP,
			end_kind,
			reason
		)
	):
		return false
	var ticket: GFStorageOwnedRead = _get_owned_ticket(observer)
	var receipt: GFStorageOwnedReadReceipt = _make_owned_read_receipt(
		request_state,
		null,
		GFStorageOwnedReadReceipt.FailureKind.CANCELLED
	)
	if ticket != null:
		var _completed: bool = ticket.complete_for_framework(
			receipt,
			null,
			false
		)
	_finalize_owned_observer(request_state, observer)
	if ticket != null:
		ticket.notify_completion_for_framework()
	request_state.finish_caller_notification_for_framework()
	_request_async_start_only()
	return true


## 为未使用请求状态对象的旧式请求交付取消结果。
## [br]
## @api private
## [br]
func _complete_legacy_cancelled_before_acceptance(
	operation: GFStorageAsyncOperation,
	task: Dictionary,
	end_kind: GFStorageAsyncCallerResult.EndKind,
	reason: StringName
) -> bool:
	if operation == null or not operation.is_caller_pending():
		return false
	if not task.is_empty() and _get_task_operation(task) != operation:
		return false
	_finish_payload_attempt(operation)
	if not operation.is_payload_attempt_ready_for_settlement_for_framework():
		var degraded: bool = operation.complete_caller_for_framework(
			GFStorageAsyncCallerResult.Status.OUTCOME_UNKNOWN,
			end_kind,
			reason
		)
		if degraded:
			_request_async_start_only()
		return degraded
	var cancelled_result: GFStorageAsyncResult = GFStorageAsyncResult.new()
	if not (
		cancelled_result.configure_cancelled_for_framework(
			operation.get_request_id(),
			operation.get_operation(),
			operation.get_file_name()
		)
	):
		push_error("[GFStorageUtility][storage_utility.pre_admission_terminal_failed] Pre-admission cancellation cannot construct a closed physical terminal result.")
		return false
	if not operation.mark_physical_cancel_requested_for_framework():
		return false
	if not task.is_empty():
		var queued_index: int = _find_queued_async_task_index(_get_task_record_id(task))
		if queued_index < 0:
			push_error("[GFStorageUtility][storage_utility.pre_admission_record_lost] Pre-admission cancellation lost the authoritative queued record.")
			return false
		_async_queue.remove_at(queued_index)
	var completed: bool = operation.complete_for_framework(
		cancelled_result,
		end_kind,
		reason
	)
	if not completed:
		push_error("[GFStorageUtility][storage_utility.pre_admission_commit_failed] Pre-admission cancellation could not commit the guaranteed physical terminal result.")
		return false
	_finalize_async_observer_after_physical_settlement(operation)
	_request_async_start_only()
	return true


## 检查任务冻结的目标路径描述是否仍有效。
## [br]
## @api private
## [br]
func _validate_frozen_async_target(task: Dictionary) -> Error:
	var storage_file_name: String = _get_task_storage_file_name(task)
	var storage_root_path: String = _get_task_storage_root_path(task)
	_ensure_storage_helpers()
	if (storage_file_name.is_empty() or not (_path_policy._is_valid_frozen_storage_root_path(storage_root_path))):
		return ERR_INVALID_PARAMETER
	var expected: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, storage_file_name)
	if (
		expected.is_empty()
		or _get_task_family_id(task) != GFVariantData.get_option_string(expected, "family_id")
		or _get_task_file_key(task) != GFVariantData.get_option_string(expected, "file_key")
		or _get_task_catalog_path(task) != GFVariantData.get_option_string(expected, "catalog_path")
		or _get_task_owner_path(task) != GFVariantData.get_option_string(expected, "owner_path")
		or _get_task_final_path(task) != GFVariantData.get_option_string(expected, "payload_path")
		or _get_task_temp_path(task) != GFVariantData.get_option_string(expected, "candidate_path")
		or _get_task_backup_path(task) != GFVariantData.get_option_string(expected, "backup_path")
		or _get_task_transaction_path(task) != GFVariantData.get_option_string(expected, "transaction_path")
		or (_get_task_transaction_pending_path(task) != GFVariantData.get_option_string(expected, "transaction_pending_path"))
		or (_get_task_transaction_commit_path(task) != GFVariantData.get_option_string(expected, "transaction_commit_path"))
		or (_get_task_transaction_commit_pending_path(task) != GFVariantData.get_option_string(expected, "transaction_commit_pending_path"))
		or _get_task_resource_stage_path(task) != GFVariantData.get_option_string(expected, "resource_stage_path")
	):
		return ERR_INVALID_PARAMETER
	return OK


## 按任务冻结的文件族目标执行该文件的事务恢复。
## [br]
## @api private
## [br]
func _recover_frozen_async_transaction(task: Dictionary) -> Dictionary:
	var storage_file_name: String = _get_task_storage_file_name(task)
	var storage_root_path: String = _get_task_storage_root_path(task)
	var expected: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, storage_file_name)
	if expected.is_empty():
		return { "error": int(ERR_INVALID_PARAMETER), "target_provenance": false }
	var ancestry_error: Error = _validate_reset_mutation_ancestry(storage_root_path, expected)
	if ancestry_error != OK:
		return { "error": int(ancestry_error), "target_provenance": false }
	var frozen_family_store: GFStorageFamilyStore = _GF_STORAGE_FAMILY_STORE_SCRIPT.new()
	if not frozen_family_store.configure_for_framework(storage_root_path):
		return { "error": int(ERR_INVALID_PARAMETER), "target_provenance": false }
	var layout_error: Error = frozen_family_store.ensure_layout_for_framework()
	if layout_error != OK:
		return { "error": int(layout_error), "target_provenance": false }
	var reset_recovery_result: Dictionary = _resume_pending_reset_for_file_result(storage_root_path, storage_file_name)
	var reset_recovery_error: Error = GFVariantData.get_option_int(
		reset_recovery_result,
		"error",
		ERR_BUG
	) as Error
	var target_provenance: bool = GFVariantData.get_option_bool(reset_recovery_result, "target_provenance")
	if reset_recovery_error != OK:
		return reset_recovery_result
	var family_error: Error
	if _get_task_type(task) == &"save":
		family_error = frozen_family_store.claim_family_for_framework(expected)
	else:
		family_error = frozen_family_store.validate_family_for_framework(expected)
	if family_error != OK:
		return { "error": int(family_error), "target_provenance": target_provenance, }
	var frozen_transaction_manager: _StorageTransactionManager = _StorageTransactionManager.new(
		self,
		_FrozenStoragePathPolicy.new(storage_root_path),
		_file_ops,
		frozen_family_store
	)
	var recovery_error: Error = frozen_transaction_manager._recover_frozen_file_family(
		storage_file_name,
		_get_task_final_path(task),
		_get_task_temp_path(task),
		_get_task_backup_path(task),
		_get_task_transaction_path(task),
		_get_task_transaction_commit_path(task)
	)
	frozen_transaction_manager._dispose()
	return { "error": int(recovery_error), "target_provenance": target_provenance, }


## 生成启动失败诊断并按任务类型完成异步请求。
## [br]
## @api private
## [br]
func _emit_async_start_failed(
	task: Dictionary,
	error: Error,
	write_failure_kind: GFStorageAsyncResult.WriteFailureKind = (GFStorageAsyncResult.WriteFailureKind.THREAD_START_FAILED),
	failure_reason: String = "Thread start failed",
	delete_failure_kind: GFStorageDeleteResult.FailureKind = GFStorageDeleteResult.FailureKind.THREAD_START_FAILED,
	reset_failure_kind: GFStorageFamilyResetResult.FailureKind = (GFStorageFamilyResetResult.FailureKind.THREAD_START_FAILED),
	load_has_target_provenance: bool = false
) -> void:
	var file_name: String = _get_task_file_name(task)
	var task_type: StringName = _get_task_type(task)
	var operation: GFStorageAsyncOperation = _get_task_operation(task)
	if task_type == &"save":
		push_error(
			"[GFStorageUtility][storage_utility.async_save_failed] Asynchronous save failed: %s, reason: %s, error code: %s."
			% [
				file_name,
				failure_reason,
				error,
			]
		)
		_finish_payload_attempt(operation)
		_complete_async_operation(
			operation,
			error,
			null,
			write_failure_kind
		)
		_release_async_file_lock_for_task(task)
		save_completed.emit(file_name, error)
	elif task_type == &"load":
		if error != ERR_FILE_NOT_FOUND:
			push_error(
				"[GFStorageUtility][storage_utility.async_load_failed] Asynchronous load failed: %s, reason: %s, error code: %s."
				% [
					file_name,
					failure_reason,
					error,
				]
			)
		var failure_kind: GFStorageReadResult.FailureKind = _classify_load_failure(error)
		var failed_result: GFStorageReadResult = _make_load_failure(
			"%s: %s"
			% [failure_reason, error_string(error)],
			error,
			failure_kind
		)
		failed_result.io_diagnostic = _IO_TRACE.current(failed_result.error_code)
		if load_has_target_provenance:
			_bind_read_result_origin(
				failed_result,
				_get_task_storage_file_name(task)
			)
		var owned_state: GFStorageAsyncRequestState = _get_task_request_state(task) if operation == null else null
		if owned_state != null:
			_complete_owned_read(owned_state, failed_result)
			_release_async_file_lock_for_task(task)
			return
		last_load_result = failed_result.duplicate_result()
		_complete_async_operation(
			operation,
			failed_result.error_code,
			failed_result
		)
		_release_async_file_lock_for_task(task)
		load_completed.emit(
			file_name,
			failed_result.duplicate_result()
		)
	elif task_type == &"delete":
		push_error(
			"[GFStorageUtility][storage_utility.async_remove_failed] Asynchronous removal failed: %s, reason: %s, error code: %s."
			% [
				file_name,
				failure_reason,
				error,
			]
		)
		var delete_result: GFStorageDeleteResult = _make_delete_result(
			error,
			delete_failure_kind,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
		_complete_async_operation(
			operation,
			delete_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			delete_result
		)
		_release_async_file_lock_for_task(task)
	elif task_type == &"reset":
		push_error(
			"[GFStorageUtility][storage_utility.async_family_reset_failed] Asynchronous family reset failed: %s, reason: %s, error code: %s."
			% [
				file_name,
				failure_reason,
				error,
			]
		)
		var reset_result: GFStorageFamilyResetResult = _make_reset_result(
			error,
			reset_failure_kind,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
		_complete_async_operation(
			operation,
			reset_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			null,
			reset_result
		)
		_release_async_file_lock_for_task(task)


## 将工作回调结果转换为保存、读取、删除或重置终态。
## [br]
## @api private
## [br]
func _complete_finished_async_task(task: Dictionary, result_variant: Variant) -> void:
	var file_name: String = _get_task_file_name(task)
	var task_type: StringName = _get_task_type(task)
	var operation: GFStorageAsyncOperation = _get_task_operation(task)
	if task_type == &"save":
		var save_result: Dictionary = GFVariantData.as_dictionary(result_variant)
		var error: Error = ERR_BUG
		var write_failure_kind: GFStorageAsyncResult.WriteFailureKind = GFStorageAsyncResult.WriteFailureKind.IO_FAILED
		var validation_report: Dictionary = {}
		if not save_result.is_empty():
			error = _get_result_error(save_result, ERR_BUG)
			write_failure_kind = _to_write_failure_kind(
				GFVariantData.get_option_int(
					save_result,
					"write_failure_kind",
					GFStorageAsyncResult.WriteFailureKind.IO_FAILED
				)
			)
			validation_report = GFVariantData.get_option_dictionary(save_result, "validation_report")
			if save_result.has("io_diagnostic"):
				validation_report["io_diagnostic"] = save_result.io_diagnostic
		_finish_payload_attempt(operation)
		_complete_async_operation(
			operation,
			error,
			null,
			write_failure_kind,
			validation_report
		)
		_release_async_file_lock_for_task(task)
		save_completed.emit(file_name, error)
	elif task_type == &"load":
		_complete_async_load(
			task,
			result_variant,
			operation
		)
	elif task_type == &"delete":
		var delete_result: GFStorageDeleteResult = _make_delete_result_from_worker(result_variant)
		_complete_async_operation(
			operation,
			delete_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			delete_result
		)
		_release_async_file_lock_for_task(task)
	elif task_type == &"reset":
		var reset_result: GFStorageFamilyResetResult = _make_reset_result_from_worker(result_variant)
		_complete_async_operation(
			operation,
			reset_result.get_error_code(),
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			null,
			reset_result
		)
		_release_async_file_lock_for_task(task)


## 结束异步保存操作的载荷尝试状态。
## [br]
## @api private
## [br]
func _finish_payload_attempt(operation: GFStorageAsyncOperation) -> void:
	if operation == null:
		return
	var _finished: bool = operation.finish_payload_attempt_for_framework()


## 将整数限制到异步写入失败类别范围并映射枚举值。
## [br]
## @api private
## [br]
func _to_write_failure_kind(value: int) -> GFStorageAsyncResult.WriteFailureKind:
	if GFStorageAsyncResult.WriteFailureKind.values().has(value):
		return value as GFStorageAsyncResult.WriteFailureKind
	return GFStorageAsyncResult.WriteFailureKind.IO_FAILED


## 配置删除结果对象，失败时回退到标准 I/O 失败结果。
## [br]
## @api private
## [br]
func _make_delete_result(
	error_code: Error,
	failure_kind: GFStorageDeleteResult.FailureKind,
	existing_member_count: int,
	removed_member_count: int,
	remaining_member_count: int,
	failed_member: GFStorageDeleteResult.FamilyMember
) -> GFStorageDeleteResult:
	var result: GFStorageDeleteResult = GFStorageDeleteResult.new()
	var configured: bool = result.configure_for_framework(
		error_code,
		failure_kind,
		existing_member_count,
		removed_member_count,
		remaining_member_count,
		failed_member
	)
	return result if configured else _make_delete_result_fallback()


## 构造标准删除 I/O 失败回退结果。
## [br]
## @api private
## [br]
func _make_delete_result_fallback() -> GFStorageDeleteResult:
	var result: GFStorageDeleteResult = GFStorageDeleteResult.new()
	var configured: bool = result.configure_for_framework(
		ERR_BUG,
		GFStorageDeleteResult.FailureKind.IO_FAILED,
		0,
		0,
		0,
		GFStorageDeleteResult.FamilyMember.FAMILY_METADATA
	)
	if not configured:
		push_error("[GFStorageUtility][storage_utility.remove_fallback_configuration_failed] Cannot configure the removal fallback result.")
	return result


## 验证 worker 字典字段和枚举范围并转换为删除结果。
## [br]
## @api private
## [br]
func _make_delete_result_from_worker(result_variant: Variant) -> GFStorageDeleteResult:
	if not result_variant is Dictionary:
		return _make_delete_result_fallback()
	var raw_result: Dictionary = result_variant
	var required_keys: Array[String] = [
		"error_code",
		"failure_kind",
		"existing_member_count",
		"removed_member_count",
		"remaining_member_count",
		"failed_member",
	]
	if raw_result.size() != required_keys.size():
		return _make_delete_result_fallback()
	for required_key: String in required_keys:
		if not raw_result.has(required_key):
			return _make_delete_result_fallback()

	var error_code_value: Variant = raw_result.get("error_code")
	var failure_kind_value: Variant = raw_result.get("failure_kind")
	var existing_count_value: Variant = raw_result.get("existing_member_count")
	var removed_count_value: Variant = raw_result.get("removed_member_count")
	var remaining_count_value: Variant = raw_result.get("remaining_member_count")
	var failed_member_value: Variant = raw_result.get("failed_member")
	if (
		not error_code_value is int
		or not failure_kind_value is int
		or not existing_count_value is int
		or not removed_count_value is int
		or not remaining_count_value is int
		or not failed_member_value is int
	):
		return _make_delete_result_fallback()

	var numeric_error_code: int = error_code_value
	var numeric_failure_kind: int = failure_kind_value
	var existing_member_count: int = existing_count_value
	var removed_member_count: int = removed_count_value
	var remaining_member_count: int = remaining_count_value
	var numeric_failed_member: int = failed_member_value
	if (
		numeric_error_code < OK
		or numeric_error_code > ERR_PRINTER_ON_FIRE
		or not GFStorageDeleteResult.FailureKind.values().has(numeric_failure_kind)
		or not GFStorageDeleteResult.FamilyMember.values().has(numeric_failed_member)
	):
		return _make_delete_result_fallback()
	var result: GFStorageDeleteResult = GFStorageDeleteResult.new()
	var configured: bool = result.configure_for_framework(
		numeric_error_code as Error,
		numeric_failure_kind as GFStorageDeleteResult.FailureKind,
		existing_member_count,
		removed_member_count,
		remaining_member_count,
		numeric_failed_member as GFStorageDeleteResult.FamilyMember
	)
	return result if configured else _make_delete_result_fallback()


## 配置文件族重置结果对象，失败时使用标准回退结果。
## [br]
## @api private
## [br]
func _make_reset_result(
	error_code: Error,
	failure_kind: GFStorageFamilyResetResult.FailureKind,
	source_kind: GFStorageFamilyResetResult.SourceKind,
	failed_phase: GFStorageFamilyResetResult.Phase,
	retired_member_count: int,
	recreated_member_count: int,
	remaining_evidence_count: int,
	failed_member: GFStorageFamilyResetResult.FamilyMember
) -> GFStorageFamilyResetResult:
	var result: GFStorageFamilyResetResult = GFStorageFamilyResetResult.new()
	var configured: bool = result.configure_for_framework(
		error_code,
		failure_kind,
		source_kind,
		failed_phase,
		retired_member_count,
		recreated_member_count,
		remaining_evidence_count,
		failed_member
	)
	return result if configured else _make_reset_result_fallback()


## 构造标准文件族重置 I/O 失败回退结果。
## [br]
## @api private
## [br]
func _make_reset_result_fallback() -> GFStorageFamilyResetResult:
	var result: GFStorageFamilyResetResult = GFStorageFamilyResetResult.new()
	var configured: bool = result.configure_for_framework(
		ERR_BUG,
		GFStorageFamilyResetResult.FailureKind.IO_FAILED,
		GFStorageFamilyResetResult.SourceKind.UNKNOWN,
		GFStorageFamilyResetResult.Phase.PREFLIGHT,
		0,
		0,
		0,
		GFStorageFamilyResetResult.FamilyMember.NONE
	)
	if not configured:
		push_error("[GFStorageUtility][storage_utility.family_reset_fallback_configuration_failed] Cannot configure the family reset fallback result.")
	return result


## 构造无效重置请求结果。
## [br]
## @api private
## [br]
func _make_reset_invalid_result() -> GFStorageFamilyResetResult:
	return _make_reset_result(
		ERR_INVALID_PARAMETER,
		GFStorageFamilyResetResult.FailureKind.INVALID_REQUEST,
		GFStorageFamilyResetResult.SourceKind.UNKNOWN,
		GFStorageFamilyResetResult.Phase.PREFLIGHT,
		0,
		0,
		0,
		GFStorageFamilyResetResult.FamilyMember.NONE
	)


## 构造未授权重置请求结果。
## [br]
## @api private
## [br]
func _make_reset_unauthorized_result() -> GFStorageFamilyResetResult:
	return _make_reset_result(
		ERR_UNAUTHORIZED,
		GFStorageFamilyResetResult.FailureKind.UNAUTHORIZED,
		GFStorageFamilyResetResult.SourceKind.UNKNOWN,
		GFStorageFamilyResetResult.Phase.PREFLIGHT,
		0,
		0,
		0,
		GFStorageFamilyResetResult.FamilyMember.NONE
	)


## 验证 worker 字典字段和枚举范围并转换为文件族重置结果。
## [br]
## @api private
## [br]
func _make_reset_result_from_worker(result_variant: Variant) -> GFStorageFamilyResetResult:
	if not result_variant is Dictionary:
		return _make_reset_result_fallback()
	var raw_result: Dictionary = result_variant
	var required_keys: Array[String] = [
		"error_code",
		"failure_kind",
		"source_kind",
		"failed_phase",
		"retired_member_count",
		"recreated_member_count",
		"remaining_evidence_count",
		"failed_member",
	]
	if raw_result.size() != required_keys.size():
		return _make_reset_result_fallback()
	for required_key: String in required_keys:
		if not raw_result.has(required_key):
			return _make_reset_result_fallback()
	for required_key: String in required_keys:
		if not raw_result.get(required_key) is int:
			return _make_reset_result_fallback()

	var numeric_error_code: int = raw_result.get("error_code")
	var numeric_failure_kind: int = raw_result.get("failure_kind")
	var numeric_source_kind: int = raw_result.get("source_kind")
	var numeric_failed_phase: int = raw_result.get("failed_phase")
	var retired_member_count: int = raw_result.get("retired_member_count")
	var recreated_member_count: int = raw_result.get("recreated_member_count")
	var remaining_evidence_count: int = raw_result.get("remaining_evidence_count")
	var numeric_failed_member: int = raw_result.get("failed_member")
	if (
		numeric_error_code < OK
		or numeric_error_code > ERR_PRINTER_ON_FIRE
		or not GFStorageFamilyResetResult.FailureKind.values().has(numeric_failure_kind)
		or not GFStorageFamilyResetResult.SourceKind.values().has(numeric_source_kind)
		or not GFStorageFamilyResetResult.Phase.values().has(numeric_failed_phase)
		or not GFStorageFamilyResetResult.FamilyMember.values().has(numeric_failed_member)
	):
		return _make_reset_result_fallback()
	return _make_reset_result(
		numeric_error_code as Error,
		numeric_failure_kind as GFStorageFamilyResetResult.FailureKind,
		numeric_source_kind as GFStorageFamilyResetResult.SourceKind,
		numeric_failed_phase as GFStorageFamilyResetResult.Phase,
		retired_member_count,
		recreated_member_count,
		remaining_evidence_count,
		numeric_failed_member as GFStorageFamilyResetResult.FamilyMember
	)


## 将文件族 claim 状态名称映射为重置失败成员枚举。
## [br]
## @api private
## [br]
static func _reset_failed_member_from_claim_state(failed_member: StringName) -> GFStorageFamilyResetResult.FamilyMember:
	match failed_member:
		&"family_container":
			return GFStorageFamilyResetResult.FamilyMember.FAMILY_CONTAINER
		&"catalog":
			return GFStorageFamilyResetResult.FamilyMember.CATALOG
		&"none":
			return GFStorageFamilyResetResult.FamilyMember.NONE
		_:
			return GFStorageFamilyResetResult.FamilyMember.OWNER


## 使用工具实例、规范文件名、文件键和观测令牌领取重置授权。
## [br]
## @api private
## [br]
func _claim_family_reset_authorization(
	authorization: GFStorageFamilyResetAuthorization,
	canonical_file_name: String,
	target_family: Dictionary
) -> bool:
	return (
		authorization != null
		and (
			authorization.claim_for_framework(
				get_instance_id(),
				canonical_file_name,
				GFVariantData.get_option_string(target_family, "file_key"),
				_make_family_observation_token(canonical_file_name)
			)
		)
	)


## 为损坏读取结果绑定工具来源、文件族键和当前观测令牌。
## [br]
## @api private
## [br]
func _bind_read_result_origin(result: GFStorageReadResult, canonical_file_name: String) -> void:
	if (
		result == null
		or result.ok
		or result.error_code == OK
		or result.failure_kind != GFStorageReadResult.FailureKind.CORRUPT
		or canonical_file_name.is_empty()
	):
		return
	var target_family: Dictionary = _make_async_target_family(canonical_file_name)
	var file_key: String = GFVariantData.get_option_string(target_family, "file_key")
	var observation_token: String = _make_family_observation_token(canonical_file_name)
	if file_key.is_empty() or observation_token.is_empty():
		return
	var _bound: bool = result.bind_origin_for_framework(
		get_instance_id(),
		canonical_file_name,
		file_key,
		_read_result_origin_token,
		observation_token
	)


## 根据文件族路径及各事务成员当前状态生成观测令牌。
## [br]
## @api private
## [br]
func _make_family_observation_token(canonical_file_name: String, storage_root_path: String = "") -> String:
	var resolved_storage_root_path: String = (_get_save_base_path() if storage_root_path.is_empty() else storage_root_path)
	var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(resolved_storage_root_path, canonical_file_name)
	if descriptor.is_empty():
		return ""
	var records: Array[String] = []
	var path_keys: Array[String] = [
		"catalog_path",
		"family_path",
		"owner_path",
		"payload_path",
		"candidate_path",
		"backup_path",
		"transaction_path",
		"transaction_pending_path",
		"transaction_commit_path",
		"transaction_commit_pending_path",
		"resource_stage_path",
	]
	var state_path: String = (GFVariantData.get_option_string(descriptor, "family_path").path_join("committed-state.json"))
	if (
		FileAccess.file_exists(state_path)
		or DirAccess.dir_exists_absolute(state_path)
		or _absolute_storage_path_is_link(state_path)
	):
		descriptor["revision_state_path"] = state_path
		path_keys.append("revision_state_path")
	for path_key: String in path_keys:
		var path: String = GFVariantData.get_option_string(descriptor, path_key)
		if path.is_empty():
			return ""
		if _absolute_storage_path_is_link(path):
			records.append(path_key + ":link")
		elif FileAccess.file_exists(path):
			var digest: String = FileAccess.get_sha256(path)
			if digest.is_empty():
				return ""
			records.append(path_key + ":file:" + digest)
		elif DirAccess.dir_exists_absolute(path):
			records.append(path_key + ":directory")
		else:
			records.append(path_key + ":missing")
	return JSON.stringify(records).sha256_text()


## 应用迁移并交付异步读取结果，同时发出迁移或完整性信号。
## [br]
## @api private
## [br]
func _complete_async_load(
	task: Dictionary,
	result_variant: Variant,
	operation: GFStorageAsyncOperation
) -> void:
	var file_name: String = _get_task_file_name(task)
	var result_data: Dictionary = GFVariantData.as_dictionary(result_variant)
	var result: GFStorageReadResult
	if result_data.is_empty():
		result = _make_load_failure(
			"Async load failed",
			ERR_CANT_ACQUIRE_RESOURCE,
			GFStorageReadResult.FailureKind.IO_FAILED
		)
	else:
		result = GFStorageReadResult.from_dict(result_data)
	var captured_revision: GFStorageRevisionResult = null
	var revision_value: Variant = result_data.get("_gf_committed_revision")
	if revision_value is GFStorageRevisionResult:
		captured_revision = revision_value
	var from_version: int = result.data_version if result != null else 0
	var owned_state: GFStorageAsyncRequestState = _get_task_request_state(task) if operation == null else null
	var delivery_validation: Dictionary = { "supported": true } if owned_state != null else {}
	result = _apply_schema_migrations(
		file_name,
		result,
		false,
		delivery_validation
	)
	result.capture_revision_for_framework(captured_revision)
	_bind_read_result_origin(
		result,
		_get_task_storage_file_name(task)
	)
	var migration_to_version: int = result.data_version if result != null else from_version
	var should_emit_migrated: bool = (
		result != null
		and result.ok
		and result.migrated
		and migration_to_version > from_version
	)
	var integrity_failure: String = ""
	if owned_state != null:
		if not result.ok and _should_emit_load_integrity_failed(result):
			integrity_failure = result.error
		elif result.integrity_status == GFStorageReadResult.IntegrityStatus.INVALID:
			integrity_failure = "Integrity checksum mismatch"
		_complete_owned_read(
			owned_state,
			result,
			GFVariantData.get_option_bool(delivery_validation, "supported")
		)
		_release_async_file_lock_for_task(task)
		if should_emit_migrated:
			data_migrated.emit(
				file_name,
				from_version,
				migration_to_version
			)
		if not integrity_failure.is_empty():
			data_integrity_failed.emit(file_name, integrity_failure)
		return
	last_load_result = result.duplicate_result()
	if not result.ok:
		if _should_emit_load_integrity_failed(result):
			integrity_failure = result.error
		_complete_async_operation(
			operation,
			result.error_code,
			result
		)
		_release_async_file_lock_for_task(task)
		if should_emit_migrated:
			data_migrated.emit(
				file_name,
				from_version,
				migration_to_version
			)
		if not integrity_failure.is_empty():
			data_integrity_failed.emit(file_name, integrity_failure)
		load_completed.emit(
			file_name,
			result.duplicate_result()
		)
		return

	if result.integrity_status == GFStorageReadResult.IntegrityStatus.INVALID:
		integrity_failure = "Integrity checksum mismatch"
	_complete_async_operation(
		operation,
		OK,
		result
	)
	_release_async_file_lock_for_task(task)
	if should_emit_migrated:
		data_migrated.emit(
			file_name,
			from_version,
			migration_to_version
		)
	if not integrity_failure.is_empty():
		data_integrity_failed.emit(file_name, integrity_failure)
	load_completed.emit(
		file_name,
		result.duplicate_result()
	)


## 判断读取失败是否应发出完整性失败信号。
## [br]
## @api private
## [br]
func _should_emit_load_integrity_failed(result: GFStorageReadResult) -> bool:
	if result == null:
		return false
	if (
		result.failure_kind == GFStorageReadResult.FailureKind.LIMIT_EXCEEDED
		or result.error_code == ERR_FILE_NOT_FOUND
		or result.error_code == ERR_FILE_CANT_OPEN
		or result.error == "File is empty"
	):
		return false
	return true


## 按排序后的逻辑文件名构造准备或提交事务标记。
## [br]
## @api private
## [br]
static func _make_transaction_marker(
	file_names: Array[String],
	file_key: String,
	transaction_id: String,
	committed: bool,
	had_final_by_file: Dictionary
) -> Dictionary:
	var sorted_file_names: Array[String] = file_names.duplicate()
	sorted_file_names.sort()
	var members: Array[Dictionary] = []
	for member_file_name: String in sorted_file_names:
		members.append(
			{
				"logical_path": member_file_name,
				"family_id": GFStorageFamilyStore.make_family_id_for_framework(member_file_name),
				"had_final": GFVariantData.get_option_bool(had_final_by_file, member_file_name),
			}
		)
	return {
		"schema": _TRANSACTION_COMMIT_SCHEMA if committed else _TRANSACTION_PREPARE_SCHEMA,
		"schema_version": _TRANSACTION_MARKER_SCHEMA_VERSION,
		"transaction_id": transaction_id,
		"owner": { "logical_path": file_key, "family_id": GFStorageFamilyStore.make_family_id_for_framework(file_key), },
		"members": members,
		"committed": committed,
	}


## 校验事务标记 schema、所有者及唯一文件成员字段。
## [br]
## @api private
## [br]
static func _is_valid_single_file_transaction_marker(marker: Dictionary, file_name: String) -> bool:
	if marker.size() != 6:
		return false
	var committed_value: Variant = marker.get("committed")
	if not committed_value is bool:
		return false
	var committed: bool = committed_value
	var schema_value: Variant = marker.get("schema")
	if (not schema_value is String or (schema_value != (_TRANSACTION_COMMIT_SCHEMA if committed else _TRANSACTION_PREPARE_SCHEMA))):
		return false
	var schema_version_value: Variant = marker.get("schema_version")
	var transaction_value: Variant = marker.get("transaction_id")
	var owner_value: Variant = marker.get("owner")
	var members_value: Variant = marker.get("members")
	if (
		not transaction_value is String
		or not owner_value is Dictionary
		or not members_value is Array
	):
		return false
	var schema_version: int = GFVariantData.to_exact_int(schema_version_value, -1)
	var marker_transaction_id: String = transaction_value
	var owner: Dictionary = owner_value
	var owner_logical_path_value: Variant = owner.get("logical_path")
	var owner_family_id_value: Variant = owner.get("family_id")
	if (
		schema_version != _TRANSACTION_MARKER_SCHEMA_VERSION
		or marker_transaction_id.is_empty()
		or owner.size() != 2
		or not owner_logical_path_value is String
		or not owner_family_id_value is String
		or owner_logical_path_value != file_name
		or owner_family_id_value != GFStorageFamilyStore.make_family_id_for_framework(file_name)
	):
		return false
	var members: Array = members_value
	if members.size() != 1:
		return false
	var only_member_value: Variant = members[0]
	if not only_member_value is Dictionary:
		return false
	var only_member: Dictionary = only_member_value
	var member_logical_path_value: Variant = only_member.get("logical_path")
	var member_family_id_value: Variant = only_member.get("family_id")
	return (
		only_member.size() == 3
		and member_logical_path_value is String
		and member_family_id_value is String
		and member_logical_path_value == file_name
		and member_family_id_value == GFStorageFamilyStore.make_family_id_for_framework(file_name)
		and only_member.get("had_final") is bool
	)


## 检查并删除逻辑文件族成员，返回带成员计数的 worker 结果。
## [br]
## @api private
## [br]
func _delete_file_thread(storage_root_path: String, logical_name: String) -> Dictionary:
	var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, logical_name)
	if descriptor.is_empty():
		return _make_delete_worker_result(
			ERR_INVALID_PARAMETER,
			GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
	var reset_recovery_error: Error = _resume_pending_reset_for_file(storage_root_path, logical_name)
	if reset_recovery_error != OK:
		return _make_delete_metadata_worker_failure(reset_recovery_error, 0)
	var members: Array[Dictionary] = _make_delete_family_members(descriptor)
	if members.size() != 8:
		return _make_delete_worker_result(
			ERR_INVALID_PARAMETER,
			GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
	var existing_member_count: int = _count_existing_delete_members(members)

	var family_store: GFStorageFamilyStore = _GF_STORAGE_FAMILY_STORE_SCRIPT.new()
	if not family_store.configure_for_framework(storage_root_path):
		return _make_delete_worker_result(
			ERR_INVALID_PARAMETER,
			GFStorageDeleteResult.FailureKind.INVALID_REQUEST,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
	var layout_error: Error = family_store.ensure_layout_for_framework()
	if layout_error != OK:
		return _make_delete_metadata_worker_failure(layout_error, existing_member_count)
	var family_error: Error = family_store.validate_family_for_framework(descriptor)
	if family_error == ERR_FILE_NOT_FOUND:
		return _make_delete_worker_result(
			ERR_FILE_NOT_FOUND,
			GFStorageDeleteResult.FailureKind.NOT_FOUND,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)
	if family_error != OK:
		return _make_delete_metadata_worker_failure(family_error, existing_member_count)
	if not family_store.get_revision_incarnation_for_framework().is_empty():
		for path_key: String in [
			"transaction_path",
			"transaction_pending_path",
			"transaction_commit_path",
			"transaction_commit_pending_path",
		]:
			if FileAccess.file_exists(GFVariantData.get_option_string(descriptor, path_key)):
				return _make_delete_worker_result(
					ERR_BUSY,
					GFStorageDeleteResult.FailureKind.CONFLICT,
					existing_member_count,
					0,
					existing_member_count,
					GFStorageDeleteResult.FamilyMember.TRANSACTION_EVIDENCE
				)
	if existing_member_count == 0:
		return _make_delete_worker_result(
			ERR_FILE_NOT_FOUND,
			GFStorageDeleteResult.FailureKind.NOT_FOUND,
			0,
			0,
			0,
			GFStorageDeleteResult.FamilyMember.NONE
		)

	var evidence_error: Error = _validate_delete_transaction_evidence(logical_name, descriptor)
	if evidence_error != OK:
		return _make_delete_worker_result(
			evidence_error,
			(GFStorageDeleteResult.FailureKind.CONFLICT if evidence_error == ERR_FILE_CORRUPT else GFStorageDeleteResult.FailureKind.IO_FAILED),
			existing_member_count,
			0,
			existing_member_count,
			GFStorageDeleteResult.FamilyMember.TRANSACTION_EVIDENCE
		)

	var existing_paths: Dictionary = {}
	for member: Dictionary in members:
		var member_path: String = GFVariantData.get_option_string(member, "path")
		if FileAccess.file_exists(member_path):
			existing_paths[member_path] = true
	var removed_member_count: int = 0
	for member: Dictionary in members:
		var member_path: String = GFVariantData.get_option_string(member, "path")
		if not existing_paths.has(member_path):
			continue
		var member_kind: StringName = GFVariantData.get_option_string_name(member, "kind")
		var numeric_family_member: int = GFVariantData.get_option_int(
			member,
			"family_member",
			GFStorageDeleteResult.FamilyMember.FAMILY_METADATA
		)
		var family_member: GFStorageDeleteResult.FamilyMember = (numeric_family_member as GFStorageDeleteResult.FamilyMember)
		var remove_error: Error = remove_delete_family_member_for_framework(member_kind, member_path)
		var member_still_exists: bool = (FileAccess.file_exists(member_path) or DirAccess.dir_exists_absolute(member_path))
		if not member_still_exists:
			removed_member_count += 1
		if remove_error != OK or member_still_exists:
			return _make_delete_worker_result(
				remove_error if remove_error != OK else FAILED,
				GFStorageDeleteResult.FailureKind.IO_FAILED,
				existing_member_count,
				removed_member_count,
				existing_member_count - removed_member_count,
				family_member
			)
	return _make_delete_worker_result(
		OK,
		GFStorageDeleteResult.FailureKind.NONE,
		existing_member_count,
		removed_member_count,
		0,
		GFStorageDeleteResult.FamilyMember.NONE
	)


## 按删除顺序生成文件族成员描述并拒绝空路径或重复路径。
## [br]
## @api private
## [br]
func _make_delete_family_members(descriptor: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = [
		{
			"kind": _DELETE_MEMBER_BACKUP,
			"family_member": GFStorageDeleteResult.FamilyMember.BACKUP,
			"path": GFVariantData.get_option_string(descriptor, "backup_path"),
		},
		{
			"kind": _DELETE_MEMBER_TRANSACTION_PREPARE_PENDING,
			"family_member": GFStorageDeleteResult.FamilyMember.TRANSACTION_EVIDENCE,
			"path": GFVariantData.get_option_string(descriptor, "transaction_pending_path"),
		},
		{
			"kind": _DELETE_MEMBER_TRANSACTION_PREPARE,
			"family_member": GFStorageDeleteResult.FamilyMember.TRANSACTION_EVIDENCE,
			"path": GFVariantData.get_option_string(descriptor, "transaction_path"),
		},
		{
			"kind": _DELETE_MEMBER_TRANSACTION_COMMIT_PENDING,
			"family_member": GFStorageDeleteResult.FamilyMember.TRANSACTION_EVIDENCE,
			"path": GFVariantData.get_option_string(descriptor, "transaction_commit_pending_path"),
		},
		{
			"kind": _DELETE_MEMBER_TRANSACTION_COMMIT,
			"family_member": GFStorageDeleteResult.FamilyMember.TRANSACTION_EVIDENCE,
			"path": GFVariantData.get_option_string(descriptor, "transaction_commit_path"),
		},
		{
			"kind": _DELETE_MEMBER_CANDIDATE,
			"family_member": GFStorageDeleteResult.FamilyMember.CANDIDATE,
			"path": GFVariantData.get_option_string(descriptor, "candidate_path"),
		},
		{
			"kind": _DELETE_MEMBER_RESOURCE_STAGE,
			"family_member": GFStorageDeleteResult.FamilyMember.RESOURCE_STAGE,
			"path": GFVariantData.get_option_string(descriptor, "resource_stage_path"),
		},
		{
			"kind": _DELETE_MEMBER_FINAL,
			"family_member": GFStorageDeleteResult.FamilyMember.FINAL,
			"path": GFVariantData.get_option_string(descriptor, "payload_path"),
		},
	]
	var unique_paths: Dictionary = {}
	for member: Dictionary in result:
		var member_path: String = GFVariantData.get_option_string(member, "path")
		if member_path.is_empty() or unique_paths.has(member_path):
			return []
		unique_paths[member_path] = true
	return result


## 统计成员列表中当前存在的文件数。
## [br]
## @api private
## [br]
func _count_existing_delete_members(members: Array[Dictionary]) -> int:
	var result: int = 0
	for member: Dictionary in members:
		if FileAccess.file_exists(GFVariantData.get_option_string(member, "path")):
			result += 1
	return result


## 将元数据错误转换为删除 worker 失败结果。
## [br]
## @api private
## [br]
func _make_delete_metadata_worker_failure(error_code: Error, existing_member_count: int) -> Dictionary:
	var failure_kind: GFStorageDeleteResult.FailureKind = (GFStorageDeleteResult.FailureKind.CONFLICT if error_code == ERR_FILE_CORRUPT else GFStorageDeleteResult.FailureKind.IO_FAILED)
	return _make_delete_worker_result(
		error_code,
		failure_kind,
		existing_member_count,
		0,
		existing_member_count,
		GFStorageDeleteResult.FamilyMember.FAMILY_METADATA
	)


## 验证文件族目录内准备和提交事务记录的一致性。
## [br]
## @api private
## [br]
func _validate_delete_transaction_evidence(logical_name: String, descriptor: Dictionary) -> Error:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	if family_path.is_empty():
		return ERR_INVALID_PARAMETER
	if _absolute_storage_leaf_exists(family_path):
		if (_absolute_storage_path_is_link(family_path) or not DirAccess.dir_exists_absolute(family_path)):
			return ERR_FILE_CORRUPT
	else:
		return OK
	var evidence: Array[Dictionary] = [
		{
			"path": GFVariantData.get_option_string(descriptor, "transaction_pending_path"),
			"committed": false,
			"phase": &"prepare",
		},
		{
			"path": GFVariantData.get_option_string(descriptor, "transaction_path"),
			"committed": false,
			"phase": &"prepare",
		},
		{
			"path": GFVariantData.get_option_string(descriptor, "transaction_commit_pending_path"),
			"committed": true,
			"phase": &"commit",
		},
		{
			"path": GFVariantData.get_option_string(descriptor, "transaction_commit_path"),
			"committed": true,
			"phase": &"commit",
		},
	]
	var prepare_reference: Dictionary = {}
	var commit_reference: Dictionary = {}
	for evidence_entry: Dictionary in evidence:
		var evidence_path: String = GFVariantData.get_option_string(evidence_entry, "path")
		if _absolute_storage_path_is_link(evidence_path):
			return ERR_FILE_CORRUPT
		if not FileAccess.file_exists(evidence_path):
			continue
		var marker_read: Dictionary = _read_transaction_record_result_absolute(evidence_path)
		var marker_error: Error = GFVariantData.get_option_int(
			marker_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if marker_error != OK:
			return marker_error
		var marker: Dictionary = GFVariantData.get_option_dictionary(marker_read, "record")
		var expected_committed: bool = GFVariantData.get_option_bool(evidence_entry, "committed")
		if (
			marker.is_empty()
			or not _is_valid_single_file_transaction_marker(marker, logical_name)
			or GFVariantData.get_option_bool(marker, "committed") != expected_committed
		):
			return ERR_FILE_CORRUPT
		var phase: StringName = GFVariantData.get_option_string_name(evidence_entry, "phase")
		if phase == &"prepare":
			if prepare_reference.is_empty():
				prepare_reference = marker
			elif not _single_transaction_records_match(
				prepare_reference,
				marker,
				logical_name
			):
				return ERR_FILE_CORRUPT
		else:
			if commit_reference.is_empty():
				commit_reference = marker
			elif not _single_transaction_records_match(
				commit_reference,
				marker,
				logical_name
			):
				return ERR_FILE_CORRUPT
	if (
		not prepare_reference.is_empty()
		and not commit_reference.is_empty()
		and not _single_transaction_snapshots_match(
			prepare_reference,
			commit_reference,
			logical_name
		)
	):
		return ERR_FILE_CORRUPT
	return OK


## 检查单文件事务准备与提交记录是否描述同一事务快照。
## [br]
## @api private
## [br]
func _single_transaction_snapshots_match(
	prepare_record: Dictionary,
	commit_record: Dictionary,
	logical_name: String
) -> bool:
	return (
		_is_valid_single_file_transaction_marker(prepare_record, logical_name)
		and _is_valid_single_file_transaction_marker(commit_record, logical_name)
		and not GFVariantData.get_option_bool(prepare_record, "committed")
		and GFVariantData.get_option_bool(commit_record, "committed")
		and (GFVariantData.get_option_string(prepare_record, "transaction_id") == GFVariantData.get_option_string(commit_record, "transaction_id"))
		and (GFVariantData.get_option_dictionary(prepare_record, "owner") == GFVariantData.get_option_dictionary(commit_record, "owner"))
		and (GFVariantData.get_option_array(prepare_record, "members") == GFVariantData.get_option_array(commit_record, "members"))
	)


## 创建由异步删除 worker 返回的字段化结果字典。
## [br]
## @api private
## [br]
func _make_delete_worker_result(
	error_code: Error,
	failure_kind: GFStorageDeleteResult.FailureKind,
	existing_member_count: int,
	removed_member_count: int,
	remaining_member_count: int,
	failed_member: GFStorageDeleteResult.FamilyMember
) -> Dictionary:
	return {
		"error_code": int(error_code),
		"failure_kind": int(failure_kind),
		"existing_member_count": existing_member_count,
		"removed_member_count": removed_member_count,
		"remaining_member_count": remaining_member_count,
		"failed_member": int(failed_member),
	}


## 恢复指定逻辑文件待处理的重置并返回错误码。
## [br]
## @api private
## [br]
func _resume_pending_reset_for_file(storage_root_path: String, logical_name: String) -> Error:
	var result: Dictionary = _resume_pending_reset_for_file_result(storage_root_path, logical_name)
	return GFVariantData.get_option_int(
		result,
		"error",
		ERR_BUG
	) as Error


## 检查文件族布局与重置意图，并在需要时运行重置 worker。
## [br]
## @api private
## [br]
func _resume_pending_reset_for_file_result(storage_root_path: String, logical_name: String) -> Dictionary:
	var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, logical_name)
	if descriptor.is_empty():
		return { "error": int(ERR_INVALID_PARAMETER), "target_provenance": false }
	var family_store: GFStorageFamilyStore = _GF_STORAGE_FAMILY_STORE_SCRIPT.new()
	if not family_store.configure_for_framework(storage_root_path):
		return { "error": int(ERR_INVALID_PARAMETER), "target_provenance": false }
	var ancestry_error: Error = _validate_reset_mutation_ancestry(storage_root_path, descriptor)
	if ancestry_error != OK:
		return { "error": int(ancestry_error), "target_provenance": false }
	var layout_inspection: Dictionary = family_store.inspect_layout_for_reset_for_framework()
	var layout_status: StringName = GFVariantData.get_option_string_name(layout_inspection, "status")
	if layout_status == &"missing":
		return { "error": int(OK), "target_provenance": false }
	if layout_status == &"future":
		return { "error": int(ERR_UNAVAILABLE), "target_provenance": false }
	if layout_status == &"corrupt":
		return { "error": int(ERR_FILE_CORRUPT), "target_provenance": false }
	if layout_status != &"current":
		var layout_error: Error = GFVariantData.get_option_int(
			layout_inspection,
			"error",
			ERR_FILE_CANT_READ
		) as Error
		return { "error": int(layout_error), "target_provenance": false }
	var intent_lookup: Dictionary = _find_reset_intent(descriptor)
	var lookup_error: Error = GFVariantData.get_option_int(
		intent_lookup,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if lookup_error != OK:
		return { "error": int(lookup_error), "target_provenance": true }
	if not GFVariantData.get_option_bool(intent_lookup, "exists"):
		return { "error": int(OK), "target_provenance": true }
	var worker_result: Dictionary = _reset_file_family_thread(storage_root_path, logical_name)
	var worker_reset_result: GFStorageFamilyResetResult = _make_reset_result_from_worker(worker_result)
	return { "error": int(worker_reset_result.get_error_code()), "target_provenance": (worker_reset_result.get_error_code() == OK or (worker_reset_result.get_failed_member() != GFStorageFamilyResetResult.FamilyMember.LAYOUT)), }


## 执行文件族重置 worker 并返回结构化阶段结果。
## [br]
## @api private
## [br]
func _reset_file_family_thread(
	storage_root_path: String,
	logical_name: String,
	expected_observation_token: String = ""
) -> Dictionary:
	var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, logical_name)
	if descriptor.is_empty():
		return _make_reset_worker_result(
			ERR_INVALID_PARAMETER,
			GFStorageFamilyResetResult.FailureKind.INVALID_REQUEST,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
	if (not expected_observation_token.is_empty() and _make_family_observation_token(logical_name, storage_root_path) != expected_observation_token):
		return _make_reset_worker_result(
			ERR_UNAUTHORIZED,
			GFStorageFamilyResetResult.FailureKind.UNAUTHORIZED,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
	var family_store: GFStorageFamilyStore = _GF_STORAGE_FAMILY_STORE_SCRIPT.new()
	if not family_store.configure_for_framework(storage_root_path):
		return _make_reset_worker_result(
			ERR_INVALID_PARAMETER,
			GFStorageFamilyResetResult.FailureKind.INVALID_REQUEST,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)
	var ancestry_error: Error = _validate_reset_mutation_ancestry(storage_root_path, descriptor)
	if ancestry_error != OK:
		return _make_reset_worker_result(
			ancestry_error,
			GFStorageFamilyResetResult.FailureKind.CONFLICT,
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.LAYOUT
		)

	var layout_inspection: Dictionary = family_store.inspect_layout_for_reset_for_framework()
	var layout_status: StringName = GFVariantData.get_option_string_name(layout_inspection, "status")
	var layout_error: Error = GFVariantData.get_option_int(
		layout_inspection,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	match layout_status:
		&"current":
			pass
		&"missing":
			return _make_reset_worker_result(
				ERR_FILE_NOT_FOUND,
				GFStorageFamilyResetResult.FailureKind.NOT_FOUND,
				GFStorageFamilyResetResult.SourceKind.MISSING,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				0,
				GFStorageFamilyResetResult.FamilyMember.NONE
			)
		&"future":
			return _make_reset_worker_result(
				ERR_UNAVAILABLE,
				GFStorageFamilyResetResult.FailureKind.UNSUPPORTED_LAYOUT,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				0,
				GFStorageFamilyResetResult.FamilyMember.LAYOUT
			)
		&"corrupt":
			return _make_reset_worker_result(
				ERR_FILE_CORRUPT,
				GFStorageFamilyResetResult.FailureKind.CONFLICT,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				0,
				GFStorageFamilyResetResult.FamilyMember.LAYOUT
			)
		_:
			return _make_reset_worker_result(
				layout_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				0,
				GFStorageFamilyResetResult.FamilyMember.LAYOUT
			)

	var intent_lookup: Dictionary = _find_reset_intent(descriptor)
	var intent_error: Error = GFVariantData.get_option_int(
		intent_lookup,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if intent_error != OK:
		return _make_reset_worker_result(
			intent_error,
			(GFStorageFamilyResetResult.FailureKind.CONFLICT if intent_error == ERR_FILE_CORRUPT else GFStorageFamilyResetResult.FailureKind.IO_FAILED),
			GFStorageFamilyResetResult.SourceKind.UNKNOWN,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			_count_reset_evidence(descriptor, {}),
			GFStorageFamilyResetResult.FamilyMember.RESET_INTENT
		)
	var catalog_path: String = GFVariantData.get_option_string(descriptor, "catalog_path")
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var has_exact_catalog: bool = _absolute_storage_leaf_exists(catalog_path)
	var has_exact_family: bool = _absolute_storage_leaf_exists(family_path)
	var has_existing_intent: bool = GFVariantData.get_option_bool(intent_lookup, "exists")
	var resuming_existing_intent: bool = has_existing_intent
	if (
		not has_existing_intent
		and not has_exact_catalog
		and not has_exact_family
	):
		return _make_reset_worker_result(
			ERR_FILE_NOT_FOUND,
			GFStorageFamilyResetResult.FailureKind.NOT_FOUND,
			GFStorageFamilyResetResult.SourceKind.MISSING,
			GFStorageFamilyResetResult.Phase.PREFLIGHT,
			0,
			0,
			0,
			GFStorageFamilyResetResult.FamilyMember.NONE
		)

	var source_kind: GFStorageFamilyResetResult.SourceKind
	var reset_id: String
	var intent_path: String
	var initial_retired_member_count: int = 0
	if has_existing_intent:
		reset_id = GFVariantData.get_option_string(intent_lookup, "reset_id")
		intent_path = GFVariantData.get_option_string(intent_lookup, "intent_path")
		var numeric_source_kind: int = GFVariantData.get_option_int(
			intent_lookup,
			"source_kind",
			GFStorageFamilyResetResult.SourceKind.UNKNOWN
		)
		if not GFStorageFamilyResetResult.SourceKind.values().has(numeric_source_kind):
			return _make_reset_worker_result(
				ERR_FILE_CORRUPT,
				GFStorageFamilyResetResult.FailureKind.CONFLICT,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				_count_reset_evidence(descriptor, intent_lookup),
				GFStorageFamilyResetResult.FamilyMember.RESET_INTENT
			)
		source_kind = numeric_source_kind as GFStorageFamilyResetResult.SourceKind
		initial_retired_member_count = GFVariantData.get_option_int(intent_lookup, "initial_retired_member_count")
	else:
		var multi_member_evidence: Dictionary = _inspect_multi_member_reset_evidence(logical_name, descriptor)
		if (
			(
				(
					GFVariantData.get_option_int(
						multi_member_evidence,
						"error",
						ERR_FILE_CORRUPT
					)
				)
				== OK
			)
			and not (GFVariantData.get_option_bool(multi_member_evidence, "is_valid_multi"))
		):
			multi_member_evidence = _inspect_reverse_multi_member_reset_evidence(
				storage_root_path,
				logical_name,
				descriptor
			)
		var multi_member_error: Error = GFVariantData.get_option_int(
			multi_member_evidence,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if multi_member_error != OK:
			return _make_reset_worker_result(
				multi_member_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				_count_reset_evidence(descriptor, {}),
				GFStorageFamilyResetResult.FamilyMember.MUTABLE_EVIDENCE
			)
		if GFVariantData.get_option_bool(multi_member_evidence, "is_valid_multi"):
			return _make_reset_worker_result(
				ERR_BUSY,
				GFStorageFamilyResetResult.FailureKind.CONFLICT,
				GFStorageFamilyResetResult.SourceKind.STRUCTURAL_IDENTITY,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				_count_reset_evidence(descriptor, {}),
				GFStorageFamilyResetResult.FamilyMember.MUTABLE_EVIDENCE
			)
		var family_error: Error = family_store.validate_family_for_framework(descriptor)
		var evidence_error: Error = _validate_delete_transaction_evidence(logical_name, descriptor)
		if family_error not in [
			OK,
			ERR_FILE_NOT_FOUND,
			ERR_FILE_CORRUPT,
		]:
			return _make_reset_worker_result(
				family_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				_count_reset_evidence(descriptor, {}),
				GFStorageFamilyResetResult.FamilyMember.FAMILY_CONTAINER
			)
		if evidence_error not in [OK, ERR_FILE_CORRUPT]:
			return _make_reset_worker_result(
				evidence_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				GFStorageFamilyResetResult.SourceKind.UNKNOWN,
				GFStorageFamilyResetResult.Phase.PREFLIGHT,
				0,
				0,
				_count_reset_evidence(descriptor, {}),
				GFStorageFamilyResetResult.FamilyMember.MUTABLE_EVIDENCE
			)
		source_kind = (GFStorageFamilyResetResult.SourceKind.PAYLOAD_ONLY if family_error == OK and evidence_error == OK else GFStorageFamilyResetResult.SourceKind.STRUCTURAL_IDENTITY)
		reset_id = GFUuid.generate_v4()
		intent_path = _make_reset_intent_path(descriptor, reset_id)
		initial_retired_member_count = int(has_exact_catalog) + int(has_exact_family)
		var intent: Dictionary = _make_reset_intent(
			descriptor,
			reset_id,
			source_kind,
			initial_retired_member_count
		)
		var publish_error: Error = _publish_reset_intent(intent_path, intent)
		if publish_error != OK:
			return _make_reset_worker_result(
				publish_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				source_kind,
				GFStorageFamilyResetResult.Phase.RETIRE,
				0,
				0,
				_count_reset_evidence(descriptor, {}),
				GFStorageFamilyResetResult.FamilyMember.RESET_INTENT
			)
		intent_lookup = {
			"error": int(OK),
			"exists": true,
			"reset_id": reset_id,
			"intent_path": intent_path,
			"source_kind": int(source_kind),
			"initial_retired_member_count": initial_retired_member_count,
		}

	var retired_paths: Dictionary = _make_reset_retired_paths(descriptor, reset_id)
	var retired_catalog_path: String = GFVariantData.get_option_string(retired_paths, "catalog_path")
	var retired_family_path: String = GFVariantData.get_option_string(retired_paths, "family_path")
	if retired_catalog_path.is_empty() or retired_family_path.is_empty():
		return _make_reset_worker_result(
			ERR_INVALID_PARAMETER,
			GFStorageFamilyResetResult.FailureKind.INVALID_REQUEST,
			source_kind,
			GFStorageFamilyResetResult.Phase.RETIRE,
			0,
			0,
			_count_reset_evidence(descriptor, intent_lookup),
			GFStorageFamilyResetResult.FamilyMember.RESET_INTENT
		)

	var retired_family_exists: bool = _absolute_storage_leaf_exists(retired_family_path)
	var retired_catalog_exists: bool = _absolute_storage_leaf_exists(retired_catalog_path)
	var exact_claim_state: Dictionary = (family_store.inspect_reset_claim_for_framework(descriptor) if resuming_existing_intent else {})
	var exact_is_fresh: bool = (
		resuming_existing_intent
		and GFVariantData.get_option_int(
			exact_claim_state,
			"error",
			FAILED
		) == OK
		and GFVariantData.get_option_string_name(exact_claim_state, "state") == &"complete"
	)
	var retired_member_count: int = (initial_retired_member_count if exact_is_fresh else int(retired_family_exists) + int(retired_catalog_exists))
	var moved_family_now: bool = false
	if (
		not exact_is_fresh
		and not retired_family_exists
		and _absolute_storage_leaf_exists(family_path)
	):
		var move_family_error: Error = move_reset_family_member_for_framework(
			_RESET_MEMBER_FAMILY_CONTAINER,
			family_path,
			retired_family_path
		)
		if move_family_error != OK:
			return _make_reset_worker_result(
				move_family_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				source_kind,
				GFStorageFamilyResetResult.Phase.RETIRE,
				retired_member_count,
				0,
				_count_reset_evidence(descriptor, intent_lookup),
				GFStorageFamilyResetResult.FamilyMember.FAMILY_CONTAINER
			)
		retired_family_exists = true
		moved_family_now = true
		retired_member_count += 1
	if (
		not exact_is_fresh
		and not retired_catalog_exists
		and _absolute_storage_leaf_exists(catalog_path)
	):
		var move_catalog_error: Error = move_reset_family_member_for_framework(
			_RESET_MEMBER_CATALOG,
			catalog_path,
			retired_catalog_path
		)
		if move_catalog_error != OK:
			if moved_family_now:
				var _rollback_error: Error = move_reset_family_member_for_framework(
					_RESET_MEMBER_FAMILY_CONTAINER,
					retired_family_path,
					family_path
				)
			return _make_reset_worker_result(
				move_catalog_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				source_kind,
				GFStorageFamilyResetResult.Phase.RETIRE,
				_count_existing_reset_retired_roots(retired_paths),
				0,
				_count_reset_evidence(descriptor, intent_lookup),
				GFStorageFamilyResetResult.FamilyMember.CATALOG
			)
		retired_catalog_exists = true
		retired_member_count += 1

	var recreated_member_count: int = 0
	if not exact_is_fresh:
		var preclaim_state: Dictionary = family_store.inspect_reset_claim_for_framework(descriptor)
		var preclaim_state_name: StringName = GFVariantData.get_option_string_name(preclaim_state, "state")
		var preclaim_error: Error = GFVariantData.get_option_int(
			preclaim_state,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if preclaim_error != OK or preclaim_state_name not in [&"empty", &"owner_only"]:
			recreated_member_count = clampi(
				GFVariantData.get_option_int(preclaim_state, "recreated_member_count"),
				0,
				3
			)
			return _make_reset_worker_result(
				ERR_FILE_CORRUPT if preclaim_error == OK else preclaim_error,
				(GFStorageFamilyResetResult.FailureKind.CONFLICT if preclaim_error in [OK, ERR_FILE_CORRUPT] else GFStorageFamilyResetResult.FailureKind.IO_FAILED),
				source_kind,
				GFStorageFamilyResetResult.Phase.RECREATE,
				retired_member_count,
				recreated_member_count,
				_count_reset_evidence(descriptor, intent_lookup),
				_reset_failed_member_from_claim_state(GFVariantData.get_option_string_name(preclaim_state, "failed_member"))
			)
		var recreate_error: Error = claim_reset_family_for_framework(family_store, descriptor)
		if recreate_error != OK:
			var recreated_state: Dictionary = family_store.inspect_reset_claim_for_framework(descriptor)
			recreated_member_count = clampi(
				GFVariantData.get_option_int(recreated_state, "recreated_member_count"),
				0,
				3
			)
			var failed_member: GFStorageFamilyResetResult.FamilyMember = _reset_failed_member_from_claim_state(GFVariantData.get_option_string_name(recreated_state, "failed_member"))
			return _make_reset_worker_result(
				recreate_error,
				(GFStorageFamilyResetResult.FailureKind.CONFLICT if recreate_error == ERR_FILE_CORRUPT else GFStorageFamilyResetResult.FailureKind.IO_FAILED),
				source_kind,
				GFStorageFamilyResetResult.Phase.RECREATE,
				retired_member_count,
				recreated_member_count,
				_count_reset_evidence(descriptor, intent_lookup),
				failed_member
			)
	var completed_claim_state: Dictionary = family_store.inspect_reset_claim_for_framework(descriptor)
	var completed_claim_error: Error = GFVariantData.get_option_int(
		completed_claim_state,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if (completed_claim_error != OK or ((GFVariantData.get_option_string_name(completed_claim_state, "state")) != &"complete")):
		recreated_member_count = clampi(
			GFVariantData.get_option_int(completed_claim_state, "recreated_member_count"),
			0,
			3
		)
		return _make_reset_worker_result(
			ERR_FILE_CORRUPT if completed_claim_error == OK else completed_claim_error,
			(GFStorageFamilyResetResult.FailureKind.CONFLICT if completed_claim_error in [OK, ERR_FILE_CORRUPT] else GFStorageFamilyResetResult.FailureKind.IO_FAILED),
			source_kind,
			GFStorageFamilyResetResult.Phase.RECREATE,
			retired_member_count,
			recreated_member_count,
			_count_reset_evidence(descriptor, intent_lookup),
			_reset_failed_member_from_claim_state(GFVariantData.get_option_string_name(completed_claim_state, "failed_member"))
		)
	recreated_member_count = 3

	if _absolute_storage_leaf_exists(retired_family_path):
		var cleanup_family_error: Error = remove_reset_family_member_for_framework(_RESET_MEMBER_FAMILY_CONTAINER, retired_family_path)
		if cleanup_family_error != OK:
			return _make_reset_worker_result(
				cleanup_family_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				source_kind,
				GFStorageFamilyResetResult.Phase.CLEANUP,
				retired_member_count,
				recreated_member_count,
				_count_reset_evidence(
					descriptor,
					intent_lookup,
					true
				),
				GFStorageFamilyResetResult.FamilyMember.FAMILY_CONTAINER
			)
	if _absolute_storage_leaf_exists(retired_catalog_path):
		var cleanup_catalog_error: Error = remove_reset_family_member_for_framework(_RESET_MEMBER_CATALOG, retired_catalog_path)
		if cleanup_catalog_error != OK:
			return _make_reset_worker_result(
				cleanup_catalog_error,
				GFStorageFamilyResetResult.FailureKind.IO_FAILED,
				source_kind,
				GFStorageFamilyResetResult.Phase.CLEANUP,
				retired_member_count,
				recreated_member_count,
				_count_reset_evidence(
					descriptor,
					intent_lookup,
					true
				),
				GFStorageFamilyResetResult.FamilyMember.CATALOG
			)
	var cleanup_intent_error: Error = remove_reset_family_member_for_framework(_RESET_MEMBER_INTENT, intent_path)
	if cleanup_intent_error != OK:
		return _make_reset_worker_result(
			cleanup_intent_error,
			GFStorageFamilyResetResult.FailureKind.IO_FAILED,
			source_kind,
			GFStorageFamilyResetResult.Phase.CLEANUP,
			retired_member_count,
			recreated_member_count,
			_count_reset_evidence(
				descriptor,
				intent_lookup,
				true
			),
			GFStorageFamilyResetResult.FamilyMember.RESET_INTENT
		)
	return _make_reset_worker_result(
		OK,
		GFStorageFamilyResetResult.FailureKind.NONE,
		source_kind,
		GFStorageFamilyResetResult.Phase.NONE,
		retired_member_count,
		recreated_member_count,
		0,
		GFStorageFamilyResetResult.FamilyMember.NONE
	)


## 创建重置 worker 结果字典并限制计数字段范围。
## [br]
## @api private
## [br]
func _make_reset_worker_result(
	error_code: Error,
	failure_kind: GFStorageFamilyResetResult.FailureKind,
	source_kind: GFStorageFamilyResetResult.SourceKind,
	failed_phase: GFStorageFamilyResetResult.Phase,
	retired_member_count: int,
	recreated_member_count: int,
	remaining_evidence_count: int,
	failed_member: GFStorageFamilyResetResult.FamilyMember
) -> Dictionary:
	return {
		"error_code": int(error_code),
		"failure_kind": int(failure_kind),
		"source_kind": int(source_kind),
		"failed_phase": int(failed_phase),
		"retired_member_count": clampi(
			retired_member_count,
			0,
			2
		),
		"recreated_member_count": clampi(
			recreated_member_count,
			0,
			3
		),
		"remaining_evidence_count": clampi(
			remaining_evidence_count,
			0,
			5
		),
		"failed_member": int(failed_member),
	}


## 生成包含逻辑文件族标识和初始退役数量的重置意图。
## [br]
## @api private
## [br]
func _make_reset_intent(
	descriptor: Dictionary,
	reset_id: String,
	source_kind: GFStorageFamilyResetResult.SourceKind,
	initial_retired_member_count: int
) -> Dictionary:
	return {
		"schema": _RESET_INTENT_SCHEMA,
		"schema_version": _RESET_INTENT_SCHEMA_VERSION,
		"reset_id": reset_id,
		"logical_path": GFVariantData.get_option_string(descriptor, "logical_path"),
		"logical_sha256": GFVariantData.get_option_string(descriptor, "logical_sha256"),
		"family_id": GFVariantData.get_option_string(descriptor, "family_id"),
		"source_kind": int(source_kind),
		"initial_retired_member_count": initial_retired_member_count,
	}


## 根据文件族描述和有效 UUID 生成重置意图路径。
## [br]
## @api private
## [br]
func _make_reset_intent_path(descriptor: Dictionary, reset_id: String) -> String:
	if not GFUuid.is_valid(reset_id, 4):
		return ""
	return (GFVariantData.get_option_string(descriptor, "family_path") + _RESET_STAGING_SEPARATOR + reset_id + _RESET_INTENT_SUFFIX)


## 生成指定重置编号对应的目录清单和文件族退役路径。
## [br]
## @api private
## [br]
func _make_reset_retired_paths(descriptor: Dictionary, reset_id: String) -> Dictionary:
	if not GFUuid.is_valid(reset_id, 4):
		return {}
	var suffix: String = _RESET_STAGING_SEPARATOR + reset_id
	return { "catalog_path": GFVariantData.get_option_string(descriptor, "catalog_path") + suffix, "family_path": GFVariantData.get_option_string(descriptor, "family_path") + suffix, }


## 从完整或暂存意图文件名提取并校验重置 UUID。
## [br]
## @api private
## [br]
static func _reset_id_from_intent_leaf(leaf_name: String, prefix: String) -> String:
	if prefix.is_empty() or not leaf_name.begins_with(prefix):
		return ""
	var pending_marker: String = _RESET_INTENT_SUFFIX + ".pending-"
	var pending_index: int = leaf_name.find(pending_marker)
	var exact_leaf: String = leaf_name
	if pending_index >= 0:
		var pending_id: String = leaf_name.substr(pending_index + pending_marker.length())
		if not GFUuid.is_valid(pending_id, 4):
			return ""
		exact_leaf = leaf_name.substr(0, pending_index) + _RESET_INTENT_SUFFIX
	if not exact_leaf.ends_with(_RESET_INTENT_SUFFIX):
		return ""
	var reset_id: String = (exact_leaf.trim_prefix(prefix).trim_suffix(_RESET_INTENT_SUFFIX))
	return reset_id if GFUuid.is_valid(reset_id, 4) else ""


## 通过暂存文件写入、回读校验和重命名发布重置意图。
## [br]
## @api private
## [br]
func _publish_reset_intent(path: String, intent: Dictionary) -> Error:
	if path.is_empty() or not _is_valid_reset_intent(intent):
		return ERR_INVALID_PARAMETER
	if FileAccess.file_exists(path):
		return (
			OK
			if _reset_intents_match(
				_read_reset_intent(path),
				intent
			)
			else ERR_FILE_CORRUPT
		)
	var parent_error: Error = _ensure_directory_absolute(path.get_base_dir())
	if parent_error != OK:
		return parent_error
	var pending_path: String = path + ".pending-" + GFUuid.generate_v4()
	var file: FileAccess = _IO_TRACE.open(pending_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var write_error: Error = _IO_TRACE.write_string(
		file,
		JSON.stringify(intent, "\t")
	)
	file.close()
	if write_error != OK:
		var _pending_cleanup_error: Error = _remove_absolute_file(pending_path)
		return write_error
	if not _reset_intents_match(
		_read_reset_intent(pending_path),
		intent
	):
		var _invalid_cleanup_error: Error = _remove_absolute_file(pending_path)
		return ERR_FILE_CORRUPT
	var publish_error: Error = _IO_TRACE.rename(pending_path, path)
	if publish_error == OK:
		return OK
	if (
		FileAccess.file_exists(path)
		and _reset_intents_match(
			_read_reset_intent(path),
			intent
		)
	):
		var _race_cleanup_error: Error = _remove_absolute_file(pending_path)
		return OK
	return publish_error


## 扫描目标文件族意图文件，验证并规范化待发布记录。
## [br]
## @api private
## [br]
func _find_reset_intent(descriptor: Dictionary) -> Dictionary:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var family_parent: String = family_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(family_parent):
		return { "error": int(OK), "exists": false }
	var directory: DirAccess = _IO_TRACE.open_directory(family_parent)
	if directory == null:
		return { "error": int(ERR_FILE_CANT_OPEN), "exists": false }
	var begin_error: Error = directory.list_dir_begin()
	if begin_error != OK:
		return { "error": int(begin_error), "exists": false }
	var prefix: String = family_path.get_file() + _RESET_STAGING_SEPARATOR
	var pending_marker: String = _RESET_INTENT_SUFFIX + ".pending-"
	var exact_candidates: Array[String] = []
	var pending_candidates: Array[String] = []
	var target_candidate_count: int = 0
	var entry: String = directory.get_next()
	while not entry.is_empty():
		var is_target_like: bool = entry.begins_with(prefix) and entry.contains(_RESET_INTENT_SUFFIX)
		if not is_target_like:
			entry = directory.get_next()
			continue
		target_candidate_count += 1
		if target_candidate_count > _RESET_MAX_PENDING_INTENTS:
			directory.list_dir_end()
			return { "error": int(ERR_OUT_OF_MEMORY), "exists": false }
		var pending_marker_index: int = entry.find(pending_marker)
		var is_exact_intent: bool = entry.begins_with(prefix) and entry.ends_with(_RESET_INTENT_SUFFIX)
		var is_pending_intent: bool = (
			entry.begins_with(prefix)
			and pending_marker_index > prefix.length()
			and (
				GFUuid.is_valid(
					entry.substr(pending_marker_index + pending_marker.length()),
					4
				)
			)
		)
		if (
			(
				not is_exact_intent
				and not is_pending_intent
			)
			or directory.is_link(entry)
			or directory.current_is_dir()
		):
			directory.list_dir_end()
			return { "error": int(ERR_FILE_CORRUPT), "exists": false }
		if is_exact_intent:
			if not exact_candidates.is_empty():
				directory.list_dir_end()
				return { "error": int(ERR_FILE_CORRUPT), "exists": false }
			exact_candidates.append(family_parent.path_join(entry))
		else:
			pending_candidates.append(family_parent.path_join(entry))
		entry = directory.get_next()
	directory.list_dir_end()
	exact_candidates.sort()
	pending_candidates.sort()
	if exact_candidates.is_empty() and pending_candidates.is_empty():
		return { "error": int(OK), "exists": false }
	var records: Array[Dictionary] = []
	for candidate_path: String in exact_candidates + pending_candidates:
		var leaf_name: String = candidate_path.get_file()
		var pending_index: int = leaf_name.find(pending_marker)
		var is_pending: bool = pending_index >= 0
		var exact_leaf: String = (leaf_name.substr(0, pending_index) + _RESET_INTENT_SUFFIX if is_pending else leaf_name)
		var reset_id: String = (exact_leaf.trim_prefix(prefix).trim_suffix(_RESET_INTENT_SUFFIX))
		var intent: Dictionary = _read_reset_intent(candidate_path)
		if (
			not GFUuid.is_valid(reset_id, 4)
			or not _reset_intent_matches_descriptor(
				intent,
				descriptor,
				reset_id
			)
		):
			if is_pending:
				var cleanup_staging_error: Error = _remove_absolute_file(candidate_path)
				if cleanup_staging_error != OK:
					return { "error": int(cleanup_staging_error), "exists": false }
				continue
			return { "error": int(ERR_FILE_CORRUPT), "exists": false }
		records.append(
			{
				"path": candidate_path,
				"exact_path": family_parent.path_join(exact_leaf),
				"reset_id": reset_id,
				"intent": intent,
				"pending": is_pending,
			}
		)
	if records.is_empty():
		return { "error": int(OK), "exists": false }
	var canonical_record: Dictionary = records[0]
	var canonical_reset_id: String = GFVariantData.get_option_string(canonical_record, "reset_id")
	var canonical_intent: Dictionary = GFVariantData.get_option_dictionary(canonical_record, "intent")
	for record: Dictionary in records:
		if (
			GFVariantData.get_option_string(record, "reset_id") != canonical_reset_id
			or not _reset_intents_match(
				GFVariantData.get_option_dictionary(record, "intent"),
				canonical_intent
			)
		):
			return { "error": int(ERR_FILE_CORRUPT), "exists": false }

	var intent_path: String = (exact_candidates[0] if not exact_candidates.is_empty() else GFVariantData.get_option_string(canonical_record, "exact_path"))
	if exact_candidates.is_empty():
		var source_pending_path: String = GFVariantData.get_option_string(canonical_record, "path")
		var publish_error: Error = _IO_TRACE.rename(source_pending_path, intent_path)
		if publish_error != OK:
			if (
				not FileAccess.file_exists(intent_path)
				or not _reset_intents_match(
					_read_reset_intent(intent_path),
					canonical_intent
				)
			):
				return { "error": int(publish_error), "exists": false }
	for pending_path: String in pending_candidates:
		if not FileAccess.file_exists(pending_path):
			continue
		var cleanup_error: Error = _remove_absolute_file(pending_path)
		if cleanup_error != OK:
			return { "error": int(cleanup_error), "exists": false }
	return {
		"error": int(OK),
		"exists": true,
		"reset_id": canonical_reset_id,
		"intent_path": intent_path,
		"source_kind": GFVariantData.get_option_int(
			canonical_intent,
			"source_kind",
			GFStorageFamilyResetResult.SourceKind.UNKNOWN
		),
		"initial_retired_member_count": GFVariantData.get_option_int(canonical_intent, "initial_retired_member_count"),
	}


## 限制文件大小并读取、解析和验证 JSON 重置意图。
## [br]
## @api private
## [br]
func _read_reset_intent(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file: FileAccess = _IO_TRACE.open(path, FileAccess.READ)
	if file == null:
		return {}
	var length: int = file.get_length()
	if length <= 0 or length > _RESET_MAX_INTENT_BYTES:
		file.close()
		return {}
	var text: String = file.get_as_text()
	var read_error: Error = file.get_error()
	file.close()
	if read_error != OK:
		return {}
	var parser: JSON = JSON.new()
	if parser.parse(text) != OK or not parser.data is Dictionary:
		return {}
	var intent: Dictionary = parser.data
	return intent if _is_valid_reset_intent(intent) else {}


## 校验重置意图的字段数量、schema、UUID 和枚举取值。
## [br]
## @api private
## [br]
static func _is_valid_reset_intent(intent: Dictionary) -> bool:
	if intent.size() != 8:
		return false
	var source_kind: int = GFVariantData.to_exact_int(
		intent.get("source_kind"),
		-1
	)
	var initial_retired_member_count: int = GFVariantData.to_exact_int(
		intent.get("initial_retired_member_count"),
		-1
	)
	return (
		intent.get("schema") is String
		and intent.get("schema") == _RESET_INTENT_SCHEMA
		and GFVariantData.to_exact_int(
			intent.get("schema_version"),
			-1
		) == _RESET_INTENT_SCHEMA_VERSION
		and intent.get("reset_id") is String
		and GFUuid.is_valid(
			GFVariantData.get_option_string(intent, "reset_id"),
			4
		)
		and intent.get("logical_path") is String
		and intent.get("logical_sha256") is String
		and intent.get("family_id") is String
		and (source_kind in [GFStorageFamilyResetResult.SourceKind.PAYLOAD_ONLY, GFStorageFamilyResetResult.SourceKind.STRUCTURAL_IDENTITY,])
		and initial_retired_member_count in [1, 2]
	)


## 检查重置意图是否匹配指定 UUID 和文件族描述。
## [br]
## @api private
## [br]
func _reset_intent_matches_descriptor(
	intent: Dictionary,
	descriptor: Dictionary,
	reset_id: String
) -> bool:
	return (
		_is_valid_reset_intent(intent)
		and GFVariantData.get_option_string(intent, "reset_id") == reset_id
		and (GFVariantData.get_option_string(intent, "logical_path") == GFVariantData.get_option_string(descriptor, "logical_path"))
		and (GFVariantData.get_option_string(intent, "logical_sha256") == GFVariantData.get_option_string(descriptor, "logical_sha256"))
		and (GFVariantData.get_option_string(intent, "family_id") == GFVariantData.get_option_string(descriptor, "family_id"))
	)


## 逐字段比较两份有效重置意图记录。
## [br]
## @api private
## [br]
static func _reset_intents_match(left: Dictionary, right: Dictionary) -> bool:
	return (
		_is_valid_reset_intent(left)
		and _is_valid_reset_intent(right)
		and GFVariantData.get_option_string(left, "schema") == GFVariantData.get_option_string(right, "schema")
		and (
			GFVariantData.to_exact_int(
				left.get("schema_version"),
				-1
			)
			== GFVariantData.to_exact_int(
				right.get("schema_version"),
				-1
			)
		)
		and GFVariantData.get_option_string(left, "reset_id") == GFVariantData.get_option_string(right, "reset_id")
		and (GFVariantData.get_option_string(left, "logical_path") == GFVariantData.get_option_string(right, "logical_path"))
		and (GFVariantData.get_option_string(left, "logical_sha256") == GFVariantData.get_option_string(right, "logical_sha256"))
		and GFVariantData.get_option_string(left, "family_id") == GFVariantData.get_option_string(right, "family_id")
		and (
			GFVariantData.to_exact_int(
				left.get("source_kind"),
				-1
			)
			== GFVariantData.to_exact_int(
				right.get("source_kind"),
				-1
			)
		)
		and (
			GFVariantData.to_exact_int(
				left.get("initial_retired_member_count"),
				-1
			)
			== GFVariantData.to_exact_int(
				right.get("initial_retired_member_count"),
				-1
			)
		)
	)


## 统计当前存在的退役目录清单和文件族根路径。
## [br]
## @api private
## [br]
func _count_existing_reset_retired_roots(retired_paths: Dictionary) -> int:
	var count: int = 0
	var catalog_path: String = GFVariantData.get_option_string(retired_paths, "catalog_path")
	var family_path: String = GFVariantData.get_option_string(retired_paths, "family_path")
	if _absolute_storage_leaf_exists(catalog_path):
		count += 1
	if _absolute_storage_leaf_exists(family_path):
		count += 1
	return count


## 统计指定文件族中可见的重置相关证据成员。
## [br]
## @api private
## [br]
func _count_reset_evidence(
	descriptor: Dictionary,
	intent_lookup: Dictionary,
	exclude_recreated_exact_claim: bool = false
) -> int:
	var count: int = 0
	var catalog_path: String = GFVariantData.get_option_string(descriptor, "catalog_path")
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	if not exclude_recreated_exact_claim and _absolute_storage_leaf_exists(catalog_path):
		count += 1
	if not exclude_recreated_exact_claim and _absolute_storage_leaf_exists(family_path):
		count += 1
	count += _count_reset_intent_artifacts(descriptor)
	if GFVariantData.get_option_bool(intent_lookup, "exists"):
		var retired_paths: Dictionary = _make_reset_retired_paths(
			descriptor,
			GFVariantData.get_option_string(intent_lookup, "reset_id")
		)
		count += _count_existing_reset_retired_roots(retired_paths)
	return clampi(
		count,
		0,
		5
	)


## 统计目标文件族关联的重置意图文件数量。
## [br]
## @api private
## [br]
func _count_reset_intent_artifacts(descriptor: Dictionary) -> int:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var family_parent: String = family_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(family_parent):
		return 0
	var directory: DirAccess = _IO_TRACE.open_directory(family_parent)
	if directory == null or directory.list_dir_begin() != OK:
		return 0
	var prefix: String = family_path.get_file() + _RESET_STAGING_SEPARATOR
	var count: int = 0
	var entry: String = directory.get_next()
	while not entry.is_empty():
		if (entry.begins_with(prefix) and (entry.contains(_RESET_INTENT_SUFFIX))):
			count += 1
			if count >= 5:
				directory.list_dir_end()
				return 5
		entry = directory.get_next()
	directory.list_dir_end()
	return count


## 检查多成员重置相关的文件族和事务证据。
## [br]
## @api private
## [br]
func _inspect_multi_member_reset_evidence(logical_name: String, descriptor: Dictionary) -> Dictionary:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	if family_path.is_empty():
		return { "error": int(ERR_INVALID_PARAMETER), "is_valid_multi": false }
	if not _absolute_storage_leaf_exists(family_path):
		return { "error": int(OK), "is_valid_multi": false }
	if (_absolute_storage_path_is_link(family_path) or not DirAccess.dir_exists_absolute(family_path)):
		return { "error": int(OK), "is_valid_multi": false }
	for entry: Dictionary in [
		{ "path": GFVariantData.get_option_string(descriptor, "transaction_pending_path"), "committed": false },
		{ "path": GFVariantData.get_option_string(descriptor, "transaction_path"), "committed": false },
		{ "path": GFVariantData.get_option_string(descriptor, "transaction_commit_pending_path"), "committed": true },
		{ "path": GFVariantData.get_option_string(descriptor, "transaction_commit_path"), "committed": true },
	]:
		var path: String = GFVariantData.get_option_string(entry, "path")
		if _absolute_storage_path_is_link(path):
			continue
		if not FileAccess.file_exists(path):
			continue
		var marker_read: Dictionary = _read_transaction_record_result_absolute(path)
		var marker_error: Error = GFVariantData.get_option_int(
			marker_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if marker_error == ERR_FILE_CORRUPT:
			continue
		if marker_error != OK:
			return { "error": int(marker_error), "is_valid_multi": false }
		var marker: Dictionary = GFVariantData.get_option_dictionary(marker_read, "record")
		if _is_valid_multi_member_reset_marker(
			marker,
			logical_name,
			GFVariantData.get_option_bool(entry, "committed")
		):
			return { "error": int(OK), "is_valid_multi": true }
	return { "error": int(OK), "is_valid_multi": false }


## 返回反向扫描可使用的目录条目预算。
## [br]
## @api private
## [br]
func _get_reset_reverse_scan_entry_limit() -> int:
	return _RESET_MAX_REVERSE_SCAN_ENTRIES


## 反向检查其他文件族记录是否包含指向目标文件的事务成员。
## [br]
## @api private
## [br]
func _inspect_reverse_multi_member_reset_evidence(
	storage_root_path: String,
	logical_name: String,
	target_descriptor: Dictionary
) -> Dictionary:
	var families_root: String = storage_root_path.path_join(".gf-storage/v1/families")
	if not DirAccess.dir_exists_absolute(families_root):
		return { "error": int(OK), "is_valid_multi": false }
	var target_family_path: String = GFVariantData.get_option_string(target_descriptor, "family_path")
	var entry_budget: Array[int] = [
		maxi(
			0,
			_get_reset_reverse_scan_entry_limit()
		),
	]
	var first_level: Dictionary = _list_reset_recovery_shards(families_root, entry_budget)
	var first_error: Error = GFVariantData.get_option_int(
		first_level,
		"error",
		ERR_FILE_CANT_READ
	) as Error
	if first_error != OK:
		return { "error": int(first_error), "is_valid_multi": false }
	var first_entries: Array = GFVariantData.get_option_array(first_level, "entries")
	var family_entry_count: int = 0
	for first_entry_value: Variant in first_entries:
		if not first_entry_value is Dictionary:
			return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
		var first_entry: Dictionary = first_entry_value
		var first_name: String = GFVariantData.get_option_string(first_entry, "name")
		if (
			not _is_reset_shard_name(first_name)
			or not GFVariantData.get_option_bool(first_entry, "is_directory")
			or GFVariantData.get_option_bool(first_entry, "is_link")
		):
			return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
		var second_root: String = families_root.path_join(first_name)
		var second_level: Dictionary = _list_reset_recovery_shards(second_root, entry_budget)
		var second_error: Error = GFVariantData.get_option_int(
			second_level,
			"error",
			ERR_FILE_CANT_READ
		) as Error
		if second_error != OK:
			return { "error": int(second_error), "is_valid_multi": false }
		var second_entries: Array = GFVariantData.get_option_array(second_level, "entries")
		for second_entry_value: Variant in second_entries:
			if not second_entry_value is Dictionary:
				return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
			var second_entry: Dictionary = second_entry_value
			var second_name: String = GFVariantData.get_option_string(second_entry, "name")
			if (
				not _is_reset_shard_name(second_name)
				or not GFVariantData.get_option_bool(second_entry, "is_directory")
				or GFVariantData.get_option_bool(second_entry, "is_link")
			):
				return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
			var family_parent: String = second_root.path_join(second_name)
			var family_directory: DirAccess = _IO_TRACE.open_directory(family_parent)
			if family_directory == null:
				return { "error": int(ERR_FILE_CANT_OPEN), "is_valid_multi": false }
			var begin_error: Error = family_directory.list_dir_begin()
			if begin_error != OK:
				return { "error": int(begin_error), "is_valid_multi": false }
			var family_leaf: String = family_directory.get_next()
			while not family_leaf.is_empty():
				family_entry_count += 1
				if family_entry_count > _RESET_MAX_TREE_ENTRIES:
					family_directory.list_dir_end()
					return { "error": int(ERR_OUT_OF_MEMORY), "is_valid_multi": false, }
				if not _consume_reset_scan_budget(entry_budget):
					family_directory.list_dir_end()
					return { "error": int(ERR_OUT_OF_MEMORY), "is_valid_multi": false, }
				var family_path: String = family_parent.path_join(family_leaf)
				var is_family_identity: bool = GFUuid.is_valid(family_leaf, 8)
				var compact_family_id: String = family_leaf.replace("-", "")
				var is_surviving_family: bool = (is_family_identity and family_path != target_family_path)
				if (
					is_surviving_family
					and (
						compact_family_id.substr(0, 2) != first_name
						or compact_family_id.substr(2, 2) != second_name
					)
				):
					family_directory.list_dir_end()
					return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false, }
				if (
					is_surviving_family
					and (
						not family_directory.current_is_dir()
						or family_directory.is_link(family_leaf)
					)
				):
					family_directory.list_dir_end()
					return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false, }
				if is_surviving_family:
					var surviving_evidence: Dictionary = _inspect_surviving_family_for_reset_target(
						family_path,
						family_leaf,
						logical_name,
						entry_budget
					)
					var surviving_error: Error = GFVariantData.get_option_int(
						surviving_evidence,
						"error",
						ERR_FILE_CORRUPT
					) as Error
					if surviving_error != OK:
						family_directory.list_dir_end()
						return { "error": int(surviving_error), "is_valid_multi": false, }
					if GFVariantData.get_option_bool(surviving_evidence, "is_valid_multi"):
						family_directory.list_dir_end()
						return { "error": int(OK), "is_valid_multi": true }
				family_leaf = family_directory.get_next()
			family_directory.list_dir_end()
	return { "error": int(OK), "is_valid_multi": false }


## 检查目标文件族及保留成员中与重置目标相关的标记。
## [br]
## @api private
## [br]
func _inspect_surviving_family_for_reset_target(
	family_path: String,
	owner_family_id: String,
	target_logical_name: String,
	entry_budget: Array[int]
) -> Dictionary:
	if entry_budget.is_empty():
		return { "error": int(ERR_INVALID_PARAMETER), "is_valid_multi": false }
	if (_absolute_storage_path_is_link(family_path) or not DirAccess.dir_exists_absolute(family_path)):
		return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
	var committed_by_leaf: Dictionary = {
		"transaction.prepare.pending.json": false,
		"transaction.prepare.json": false,
		"transaction.commit.pending.json": true,
		"transaction.commit.json": true,
	}
	var directory: DirAccess = _IO_TRACE.open_directory(family_path)
	if directory == null:
		return { "error": int(ERR_FILE_CANT_OPEN), "is_valid_multi": false }
	var begin_error: Error = directory.list_dir_begin()
	if begin_error != OK:
		return { "error": int(begin_error), "is_valid_multi": false }
	var marker_entries: Array[Dictionary] = []
	var family_entry: String = directory.get_next()
	while not family_entry.is_empty():
		if not _consume_reset_scan_budget(entry_budget):
			directory.list_dir_end()
			return { "error": int(ERR_OUT_OF_MEMORY), "is_valid_multi": false }
		if committed_by_leaf.has(family_entry):
			if directory.current_is_dir() or directory.is_link(family_entry):
				directory.list_dir_end()
				return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
			marker_entries.append({ "leaf": family_entry, "committed": GFVariantData.get_option_bool(committed_by_leaf, family_entry), })
		family_entry = directory.get_next()
	directory.list_dir_end()
	marker_entries.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return (GFVariantData.get_option_string(left, "leaf") < (GFVariantData.get_option_string(right, "leaf")))
	)
	for marker_entry: Dictionary in marker_entries:
		var marker_path: String = family_path.path_join(GFVariantData.get_option_string(marker_entry, "leaf"))
		if _absolute_storage_path_is_link(marker_path):
			return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
		var marker_read: Dictionary = _read_transaction_record_result_absolute(marker_path)
		var marker_error: Error = GFVariantData.get_option_int(
			marker_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if marker_error != OK:
			return { "error": int(marker_error), "is_valid_multi": false }
		var marker: Dictionary = GFVariantData.get_option_dictionary(marker_read, "record")
		var owner: Dictionary = GFVariantData.get_option_dictionary(marker, "owner")
		var owner_logical_path: String = GFVariantData.get_option_string(owner, "logical_path")
		var expected_committed: bool = GFVariantData.get_option_bool(marker_entry, "committed")
		var committed_value: Variant = marker.get("committed")
		var valid_single: bool = (
			committed_value is bool
			and committed_value == expected_committed
			and _is_valid_single_file_transaction_marker(marker, owner_logical_path)
		)
		var valid_multi: bool = _is_valid_multi_member_transaction_marker(marker, expected_committed)
		if (
			GFVariantData.get_option_string(owner, "family_id") != owner_family_id
			or (
				not valid_single
				and not valid_multi
			)
		):
			return { "error": int(ERR_FILE_CORRUPT), "is_valid_multi": false }
		if (
			valid_multi
			and _is_valid_multi_member_reset_marker(
				marker,
				target_logical_name,
				expected_committed
			)
		):
			return { "error": int(OK), "is_valid_multi": true }
	return { "error": int(OK), "is_valid_multi": false }


## 验证包含目标逻辑路径的多成员重置事务标记。
## [br]
## @api private
## [br]
static func _is_valid_multi_member_reset_marker(
	marker: Dictionary,
	logical_name: String,
	expected_committed: bool
) -> bool:
	if not _is_valid_multi_member_transaction_marker(marker, expected_committed):
		return false
	for member_value: Variant in GFVariantData.get_option_array(marker, "members"):
		if not member_value is Dictionary:
			return false
		var member: Dictionary = member_value
		if GFVariantData.get_option_string(member, "logical_path") == logical_name:
			return true
	return false


## 验证多成员事务标记的公共字段和成员清单形态。
## [br]
## @api private
## [br]
static func _is_valid_multi_member_transaction_marker(marker: Dictionary, expected_committed: bool) -> bool:
	if marker.size() != 6:
		return false
	if not marker.get("committed") is bool or marker.get("committed") != expected_committed:
		return false
	var expected_schema: String = _TRANSACTION_COMMIT_SCHEMA if expected_committed else _TRANSACTION_PREPARE_SCHEMA
	if not marker.get("schema") is String or marker.get("schema") != expected_schema:
		return false
	if (
		GFVariantData.to_exact_int(
			marker.get("schema_version"),
			-1
		) != _TRANSACTION_MARKER_SCHEMA_VERSION
		or not marker.get("transaction_id") is String
		or GFVariantData.get_option_string(marker, "transaction_id").is_empty()
		or not marker.get("owner") is Dictionary
		or not marker.get("members") is Array
	):
		return false
	var members: Array = GFVariantData.get_option_array(marker, "members")
	if members.size() <= 1 or members.size() > _MAX_TRANSACTION_FILES:
		return false
	var seen: Dictionary = {}
	var previous_member_path: String = ""
	for member_value: Variant in members:
		if not member_value is Dictionary:
			return false
		var member: Dictionary = member_value
		var member_path: String = GFVariantData.get_option_string(member, "logical_path")
		if (
			member.size() != 3
			or not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(member_path)
			or seen.has(member_path)
			or (
				not previous_member_path.is_empty()
				and member_path <= previous_member_path
			)
			or (GFVariantData.get_option_string(member, "family_id") != GFStorageFamilyStore.make_family_id_for_framework(member_path))
			or not member.get("had_final") is bool
		):
			return false
		seen[member_path] = true
		previous_member_path = member_path
	var owner: Dictionary = GFVariantData.get_option_dictionary(marker, "owner")
	var owner_path: String = GFVariantData.get_option_string(owner, "logical_path")
	return (
		owner.size() == 2
		and seen.has(owner_path)
		and (GFVariantData.get_option_string(owner, "family_id") == GFStorageFamilyStore.make_family_id_for_framework(owner_path))
	)


## 递减共享扫描预算，并报告是否仍可继续扫描。
## [br]
## @api private
## [br]
static func _consume_reset_scan_budget(entry_budget: Array[int], amount: int = 1) -> bool:
	if (
		entry_budget.is_empty()
		or amount < 0
		or entry_budget[0] < amount
	):
		return false
	entry_budget[0] -= amount
	return true


## 按深度和条目预算递归删除重置退役目录树。
## [br]
## @api private
## [br]
func _remove_reset_tree(
	path: String,
	depth: int,
	entry_budget: Array[int]
) -> Error:
	if (
		path.is_empty()
		or entry_budget.is_empty()
		or depth > _RESET_MAX_TREE_DEPTH
	):
		return ERR_INVALID_PARAMETER
	if _absolute_storage_path_is_link(path):
		return DirAccess.remove_absolute(path)
	if FileAccess.file_exists(path):
		return DirAccess.remove_absolute(path)
	if not DirAccess.dir_exists_absolute(path):
		return OK
	# Windows 允许删除某些无法再附加枚举通配符的长路径空目录。
	# 仅尝试删除当前叶节点。目录非空时继续执行原有的有界遍历与链接检查。
	if DirAccess.remove_absolute(path) == OK:
		return OK
	var directory: DirAccess = _IO_TRACE.open_directory(path)
	if directory == null:
		return ERR_FILE_CANT_OPEN
	var begin_error: Error = directory.list_dir_begin()
	if begin_error != OK:
		return begin_error
	var entries: Array[Dictionary] = []
	var entry: String = directory.get_next()
	while not entry.is_empty():
		entry_budget[0] -= 1
		if entry_budget[0] < 0:
			directory.list_dir_end()
			return ERR_OUT_OF_MEMORY
		entries.append(
			{
				"name": entry,
				"is_directory": directory.current_is_dir(),
				"is_link": directory.is_link(entry),
			}
		)
		entry = directory.get_next()
	directory.list_dir_end()
	for entry_data: Dictionary in entries:
		var child_path: String = path.path_join(GFVariantData.get_option_string(entry_data, "name"))
		var remove_error: Error
		if GFVariantData.get_option_bool(entry_data, "is_link"):
			remove_error = DirAccess.remove_absolute(child_path)
		elif GFVariantData.get_option_bool(entry_data, "is_directory"):
			remove_error = _remove_reset_tree(
				child_path,
				depth + 1,
				entry_budget
			)
		else:
			remove_error = DirAccess.remove_absolute(child_path)
		if remove_error != OK:
			return remove_error
	return DirAccess.remove_absolute(path)


## 判断绝对路径本身或其路径组件是否为链接。
## [br]
## @api private
## [br]
static func _absolute_storage_path_is_link(path: String) -> bool:
	var parent_path: String = path.get_base_dir()
	var leaf_name: String = path.get_file()
	if parent_path.is_empty() or leaf_name.is_empty():
		return false
	var parent: DirAccess = _IO_TRACE.open_directory(parent_path)
	return parent != null and parent.is_link(leaf_name)


## 检查绝对路径叶节点是否作为文件、目录或链接存在。
## [br]
## @api private
## [br]
static func _absolute_storage_leaf_exists(path: String) -> bool:
	return (
		FileAccess.file_exists(path)
		or DirAccess.dir_exists_absolute(path)
		or _absolute_storage_path_is_link(path)
	)


## 在重置变更前检查存储根路径和祖先组件状态。
## [br]
## @api private
## [br]
static func _validate_reset_mutation_ancestry(storage_root_path: String, descriptor: Dictionary) -> Error:
	if (
		storage_root_path != "user://"
		and (
			not storage_root_path.begins_with("user://")
			or storage_root_path.ends_with("/")
		)
	):
		return ERR_INVALID_PARAMETER
	var target_directories: Array[String] = [
		storage_root_path,
		storage_root_path.path_join(".gf-storage"),
		storage_root_path.path_join(".gf-storage/v1"),
		storage_root_path.path_join(".gf-storage/v1/catalog"),
		storage_root_path.path_join(".gf-storage/v1/families"),
	]
	if not descriptor.is_empty():
		for key: String in ["catalog_path", "family_path"]:
			var identity_path: String = GFVariantData.get_option_string(descriptor, key)
			if identity_path.is_empty():
				return ERR_INVALID_PARAMETER
			target_directories.append(identity_path.get_base_dir())
	var visited: Dictionary = {}
	for target_directory: String in target_directories:
		var relative_path: String
		if storage_root_path == "user://":
			if not target_directory.begins_with("user://"):
				return ERR_INVALID_PARAMETER
			relative_path = target_directory.trim_prefix("user://")
		else:
			if (target_directory != storage_root_path and not target_directory.begins_with(storage_root_path + "/")):
				return ERR_INVALID_PARAMETER
			relative_path = target_directory.trim_prefix(storage_root_path).trim_prefix("/")
		var current_path: String = storage_root_path
		if current_path != "user://":
			var root_relative_path: String = current_path.trim_prefix("user://")
			current_path = "user://"
			for root_segment: String in root_relative_path.split("/", false):
				current_path = current_path.path_join(root_segment)
				var root_error: Error = _validate_reset_directory_component(current_path, visited)
				if root_error != OK:
					return root_error
		for segment: String in relative_path.split("/", false):
			current_path = current_path.path_join(segment)
			var component_error: Error = _validate_reset_directory_component(current_path, visited)
			if component_error != OK:
				return component_error
	return OK


## 验证重置路径中的单个目录组件是否可安全访问。
## [br]
## @api private
## [br]
static func _validate_reset_directory_component(path: String, visited: Dictionary) -> Error:
	if visited.has(path):
		return OK
	visited[path] = true
	if _absolute_storage_path_is_link(path) or FileAccess.file_exists(path):
		return ERR_FILE_CORRUPT
	return OK


## 验证并编码载荷，执行单文件事务写入并发布提交版本。
## [br]
## @api private
## [br]
func _save_data_thread(
	file_name: String,
	final_path: String,
	temp_path: String,
	backup_path: String,
	transaction_path: String,
	transaction_pending_path: String,
	transaction_commit_path: String,
	transaction_commit_pending_path: String,
	transaction_id: String,
	data: Dictionary,
	codec_options: Dictionary
) -> Dictionary:
	var validation_report: Dictionary = _validate_thread_payload(data)
	if not GFVariantData.get_option_bool(validation_report, "ok"):
		return _make_thread_save_result(
			ERR_INVALID_DATA,
			GFStorageAsyncResult.WriteFailureKind.PAYLOAD_INVALID,
			validation_report
		)

	var thread_codec: GFStorageCodec = GFStorageCodec.new()
	var prepared_write: Dictionary = _prepare_encoded_write(
		thread_codec,
		data,
		codec_options
	)
	var encoding_error: Error = GFVariantData.get_option_int(
		prepared_write,
		"error",
		ERR_INVALID_DATA
	) as Error
	if encoding_error != OK:
		var failure_kind: GFStorageAsyncResult.WriteFailureKind = GFStorageAsyncResult.WriteFailureKind.ENCODE_FAILED
		if encoding_error == ERR_OUT_OF_MEMORY:
			failure_kind = GFStorageAsyncResult.WriteFailureKind.LIMIT_EXCEEDED
		elif encoding_error == ERR_INVALID_PARAMETER:
			failure_kind = GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
		return _make_thread_save_result(
			encoding_error,
			failure_kind,
			validation_report
		)
	var bytes_value: Variant = prepared_write.get("bytes")
	if not bytes_value is PackedByteArray:
		return _make_thread_save_result(
			ERR_INVALID_DATA,
			GFStorageAsyncResult.WriteFailureKind.ENCODE_FAILED,
			validation_report
		)
	var bytes: PackedByteArray = bytes_value
	var dir_error: Error = _ensure_absolute_parent_directory(final_path)
	if dir_error != OK:
		return _make_thread_save_result(
			dir_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)
	var had_final: bool = FileAccess.file_exists(final_path)
	var had_final_by_file: Dictionary = { file_name: had_final }
	var prepare_record: Dictionary = _make_transaction_marker(
		[file_name],
		file_name,
		transaction_id,
		false,
		had_final_by_file
	)
	var marker_error: Error = _publish_single_transaction_record_absolute(
		transaction_path,
		transaction_pending_path,
		prepare_record,
		file_name
	)
	if marker_error != OK:
		return _make_thread_save_result(
			marker_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)

	var write_error: Error = _write_buffer_absolute(temp_path, bytes)
	if write_error != OK:
		var cleanup_error: Error = _abort_single_absolute_transaction(
			temp_path,
			backup_path,
			transaction_path,
			transaction_pending_path,
			transaction_commit_path,
			transaction_commit_pending_path
		)
		return _make_thread_save_result(
			write_error if cleanup_error == OK else cleanup_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)

	if had_final:
		var backup_error: Error = _IO_TRACE.rename(final_path, backup_path)
		if backup_error != OK:
			var rollback_error: Error = _rollback_single_absolute_transaction(
				final_path,
				temp_path,
				backup_path,
				transaction_path,
				transaction_pending_path,
				transaction_commit_path,
				transaction_commit_pending_path,
				had_final
			)
			return _make_thread_save_result(
				backup_error if rollback_error == OK else rollback_error,
				GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
				validation_report
			)

	var commit_error: Error = _IO_TRACE.rename(temp_path, final_path)
	if commit_error != OK:
		var rollback_error: Error = _rollback_single_absolute_transaction(
			final_path,
			temp_path,
			backup_path,
			transaction_path,
			transaction_pending_path,
			transaction_commit_path,
			transaction_commit_pending_path,
			had_final
		)
		return _make_thread_save_result(
			commit_error if rollback_error == OK else rollback_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)

	var commit_record: Dictionary = _make_transaction_marker(
		[file_name],
		file_name,
		transaction_id,
		true,
		had_final_by_file
	)
	var complete_marker_error: Error = _publish_single_transaction_record_absolute(
		transaction_commit_path,
		transaction_commit_pending_path,
		commit_record,
		file_name
	)
	if complete_marker_error != OK:
		var rollback_error: Error = _rollback_single_absolute_transaction(
			final_path,
			temp_path,
			backup_path,
			transaction_path,
			transaction_pending_path,
			transaction_commit_path,
			transaction_commit_pending_path,
			had_final
		)
		return _make_thread_save_result(
			complete_marker_error if rollback_error == OK else rollback_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)

	var terminal_error: Error = _validate_single_committed_absolute_transaction(final_path, temp_path)
	if terminal_error != OK:
		return _make_thread_save_result(
			terminal_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)
	var revision_error: Error = GFStorageRevisionStore.publish_for_framework(
		GFVariantData.get_option_dictionary(codec_options, "_gf_revision_context"),
		transaction_id,
		Callable(self, "_write_plain_json_absolute")
	)
	if revision_error != OK:
		return _make_thread_save_result(
			revision_error,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED,
			validation_report
		)
	var _cleanup_error: Error = _finalize_single_absolute_transaction(
		final_path,
		temp_path,
		backup_path,
		transaction_path,
		transaction_pending_path,
		transaction_commit_path,
		transaction_commit_pending_path
	)
	return _make_thread_save_result(
		OK,
		GFStorageAsyncResult.WriteFailureKind.NONE,
		validation_report
	)


## 构造异步保存 worker 返回的错误、失败类别和校验报告。
## [br]
## @api private
## [br]
func _make_thread_save_result(
	error_code: Error,
	write_failure_kind: GFStorageAsyncResult.WriteFailureKind,
	validation_report: Dictionary
) -> Dictionary:
	return {
		"error": error_code,
		"write_failure_kind": int(write_failure_kind),
		"validation_report": validation_report,
	}


## 递归校验载荷类型、循环引用、有限数值及访问和字节预算。
## [br]
## @api private
## [br]
func _validate_thread_payload(
	payload: Dictionary,
	max_values: int = _PAYLOAD_VALIDATION_MAX_VALUES,
	max_bytes: int = _PAYLOAD_VALIDATION_MAX_BYTES,
	max_depth: int = _PAYLOAD_VALIDATION_MAX_DEPTH,
	collect_failure_path: bool = true
) -> Dictionary:
	var state: _ThreadPayloadValidationState = _ThreadPayloadValidationState.new()
	state._max_values = maxi(max_values, 1)
	state._max_bytes = maxi(max_bytes, 1)
	state._max_depth = maxi(max_depth, 1)
	_validate_thread_payload_value(
		payload,
		"$" if collect_failure_path else "",
		[],
		0,
		state,
		collect_failure_path
	)
	var failure_kind: String = state._failure_kind
	return {
		"ok": failure_kind.is_empty(),
		"failure_kind": failure_kind,
		"failure_path": state._failure_path,
		"path_segments": state._failure_path_segments.duplicate(true),
		"variant_type": state._variant_type,
		"variant_type_name": state._variant_type_name,
		"visited_values": state._visited_values,
		"visited_bytes": state._visited_bytes,
	}


## 递归检查单个载荷值并更新预算、失败位置和类型信息。
## [br]
## @api private
## [br]
func _validate_thread_payload_value(
	value: Variant,
	path: String,
	path_segments: Array[Dictionary],
	depth: int,
	state: _ThreadPayloadValidationState,
	collect_failure_path: bool
) -> void:
	if not state._failure_kind.is_empty():
		return
	var visited_values: int = state._visited_values + 1
	state._visited_values = visited_values
	if visited_values > state._max_values:
		_set_payload_validation_failure(
			state,
			&"value_budget_exceeded",
			path,
			path_segments,
			typeof(value)
		)
		return
	if depth > state._max_depth:
		_set_payload_validation_failure(
			state,
			&"depth_limit_exceeded",
			path,
			path_segments,
			typeof(value)
		)
		return

	var value_type: Variant.Type = typeof(value) as Variant.Type
	if not _is_thread_payload_value_type_supported(value_type):
		_set_payload_validation_failure(
			state,
			&"unsupported_variant_type",
			path,
			path_segments,
			value_type
		)
		return
	if not _is_thread_payload_container_type_safe(value, value_type):
		_set_payload_validation_failure(
			state,
			&"unsupported_typed_container",
			path,
			path_segments,
			value_type
		)
		return
	if not _charge_thread_payload_bytes(
		value,
		value_type,
		path,
		path_segments,
		state
	):
		return
	var packed_element_count: int = _get_packed_array_element_count(value, value_type)
	if packed_element_count > 0:
		visited_values += packed_element_count
		state._visited_values = visited_values
		if visited_values > state._max_values:
			_set_payload_validation_failure(
				state,
				&"value_budget_exceeded",
				path,
				path_segments,
				value_type
			)
			return
	if not _is_thread_payload_value_finite(value, value_type):
		_set_payload_validation_failure(
			state,
			&"non_finite_number",
			path,
			path_segments,
			value_type
		)
		return
	if value_type != TYPE_ARRAY and value_type != TYPE_DICTIONARY:
		return

	var active_collections: Array = state._active_collections
	for collection: Variant in active_collections:
		if is_same(collection, value):
			_set_payload_validation_failure(
				state,
				&"circular_reference",
				path,
				path_segments,
				value_type
			)
			return
	active_collections.append(value)
	state._active_collections = active_collections
	if value_type == TYPE_ARRAY:
		var array: Array = value
		for index: int in range(array.size()):
			var item_path: String = ""
			var item_segments: Array[Dictionary] = path_segments
			if collect_failure_path:
				item_path = (
					"%s[%d]"
					% [path, index]
				)
				item_segments = path_segments.duplicate()
				item_segments.append({ "kind": "array_index", "index": index, })
			_validate_thread_payload_value(
				array[index],
				item_path,
				item_segments,
				depth + 1,
				state,
				collect_failure_path
			)
			if not state._failure_kind.is_empty():
				break
	else:
		var dictionary: Dictionary = value
		var entry_index: int = 0
		for key: Variant in dictionary:
			var key_path: String = ""
			var key_segments: Array[Dictionary] = path_segments
			if collect_failure_path:
				key_path = (
					"%s{key:%d}"
					% [path, entry_index]
				)
				key_segments = path_segments.duplicate()
				key_segments.append({ "kind": "dictionary_key", "entry_index": entry_index, })
			_validate_thread_payload_value(
				key,
				key_path,
				key_segments,
				depth + 1,
				state,
				collect_failure_path
			)
			if not state._failure_kind.is_empty():
				break
			var value_path: String = ""
			var value_segments: Array[Dictionary] = path_segments
			if collect_failure_path:
				value_path = (
					"%s{value:%d}"
					% [path, entry_index]
				)
				value_segments = path_segments.duplicate()
				value_segments.append({ "kind": "dictionary_value", "entry_index": entry_index, })
			_validate_thread_payload_value(
				dictionary[key],
				value_path,
				value_segments,
				depth + 1,
				state,
				collect_failure_path
			)
			if not state._failure_kind.is_empty():
				break
			entry_index += 1
	var _removed_collection: Variant = active_collections.pop_back()
	state._active_collections = active_collections


## 判断 Variant 类型是否属于线程载荷允许处理的内置类型。
## [br]
## @api private
## [br]
func _is_thread_payload_value_type_supported(value_type: Variant.Type) -> bool:
	return (
		value_type
		in [
			TYPE_NIL,
			TYPE_BOOL,
			TYPE_INT,
			TYPE_FLOAT,
			TYPE_STRING,
			TYPE_VECTOR2,
			TYPE_VECTOR2I,
			TYPE_RECT2,
			TYPE_RECT2I,
			TYPE_VECTOR3,
			TYPE_VECTOR3I,
			TYPE_TRANSFORM2D,
			TYPE_VECTOR4,
			TYPE_VECTOR4I,
			TYPE_PLANE,
			TYPE_QUATERNION,
			TYPE_AABB,
			TYPE_BASIS,
			TYPE_TRANSFORM3D,
			TYPE_PROJECTION,
			TYPE_COLOR,
			TYPE_STRING_NAME,
			TYPE_NODE_PATH,
			TYPE_DICTIONARY,
			TYPE_ARRAY,
			TYPE_PACKED_BYTE_ARRAY,
			TYPE_PACKED_INT32_ARRAY,
			TYPE_PACKED_INT64_ARRAY,
			TYPE_PACKED_FLOAT32_ARRAY,
			TYPE_PACKED_FLOAT64_ARRAY,
			TYPE_PACKED_STRING_ARRAY,
			TYPE_PACKED_VECTOR2_ARRAY,
			TYPE_PACKED_VECTOR3_ARRAY,
			TYPE_PACKED_COLOR_ARRAY,
			TYPE_PACKED_VECTOR4_ARRAY,
		]
	)


## 检查数组或字典的类型化元素及脚本类型是否受支持。
## [br]
## @api private
## [br]
func _is_thread_payload_container_type_safe(value: Variant, value_type: Variant.Type) -> bool:
	if value_type == TYPE_ARRAY:
		var array: Array = value
		if not array.is_typed():
			return true
		if array.get_typed_script() != null or not array.get_typed_class_name().is_empty():
			return false
		return _is_thread_payload_value_type_supported(array.get_typed_builtin() as Variant.Type)
	if value_type == TYPE_DICTIONARY:
		var dictionary: Dictionary = value
		if not dictionary.is_typed():
			return true
		if (
			dictionary.get_typed_key_script() != null
			or dictionary.get_typed_value_script() != null
			or not dictionary.get_typed_key_class_name().is_empty()
			or not dictionary.get_typed_value_class_name().is_empty()
		):
			return false
		return (_is_thread_payload_value_type_supported(dictionary.get_typed_key_builtin() as Variant.Type) and _is_thread_payload_value_type_supported(dictionary.get_typed_value_builtin() as Variant.Type))
	return true


## 按剩余字节预算计量一个载荷值并记录超限错误。
## [br]
## @api private
## [br]
func _charge_thread_payload_bytes(
	value: Variant,
	value_type: Variant.Type,
	path: String,
	path_segments: Array[Dictionary],
	state: _ThreadPayloadValidationState
) -> bool:
	var max_bytes: int = state._max_bytes
	var visited_bytes: int = state._visited_bytes
	var remaining_bytes: int = maxi(
		max_bytes - visited_bytes,
		0
	)
	var byte_count: int = _measure_thread_payload_bytes(
		value,
		value_type,
		remaining_bytes
	)
	if byte_count > remaining_bytes:
		state._visited_bytes = max_bytes + 1
		_set_payload_validation_failure(
			state,
			&"byte_budget_exceeded",
			path,
			path_segments,
			value_type
		)
		return false
	state._visited_bytes = visited_bytes + byte_count
	return true


## 按 Variant 类型估算载荷值的存储字节数并受限提前返回。
## [br]
## @api private
## [br]
func _measure_thread_payload_bytes(
	value: Variant,
	value_type: Variant.Type,
	limit: int
) -> int:
	match value_type:
		TYPE_NIL:
			return 0
		TYPE_BOOL:
			return 1
		TYPE_INT, TYPE_FLOAT:
			return 8
		TYPE_STRING:
			var text: String = value
			return _measure_utf8_bytes_bounded(text, limit)
		TYPE_STRING_NAME:
			var string_name_value: StringName = value
			return _measure_utf8_bytes_bounded(
				String(string_name_value),
				limit
			)
		TYPE_NODE_PATH:
			var node_path_value: NodePath = value
			return _measure_utf8_bytes_bounded(
				String(node_path_value),
				limit
			)
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return 16
		TYPE_RECT2, TYPE_RECT2I, TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION, TYPE_COLOR:
			return 32
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return 24
		TYPE_TRANSFORM2D:
			return 48
		TYPE_PLANE:
			return 32
		TYPE_AABB:
			return 48
		TYPE_BASIS:
			return 72
		TYPE_TRANSFORM3D:
			return 96
		TYPE_PROJECTION:
			return 128
		TYPE_ARRAY, TYPE_DICTIONARY:
			return 16
		TYPE_PACKED_BYTE_ARRAY:
			var packed_bytes: PackedByteArray = value
			return _bounded_byte_product(
				packed_bytes.size(),
				1,
				limit
			)
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				4,
				limit
			)
		TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				8,
				limit
			)
		TYPE_PACKED_VECTOR2_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				8,
				limit
			)
		TYPE_PACKED_VECTOR3_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				12,
				limit
			)
		TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_VECTOR4_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				16,
				limit
			)
		TYPE_PACKED_STRING_ARRAY:
			var packed_strings: PackedStringArray = value
			var total_bytes: int = 0
			for text: String in packed_strings:
				var text_bytes: int = _measure_utf8_bytes_bounded(
					text,
					maxi(
						limit - total_bytes,
						0
					)
				)
				total_bytes += text_bytes
				if total_bytes > limit:
					return limit + 1
			return total_bytes
	return limit + 1


## 在给定上限内计算元素数量与元素宽度的乘积。
## [br]
## @api private
## [br]
func _bounded_byte_product(
	element_count: int,
	element_width: int,
	limit: int
) -> int:
	if element_count < 0 or element_width <= 0:
		return limit + 1
	var maximum_element_count: int = int(float(limit) / float(element_width))
	if element_count > maximum_element_count:
		return limit + 1
	return element_count * element_width


## 逐码点计算 UTF-8 字节数并在超出上限时停止。
## [br]
## @api private
## [br]
func _measure_utf8_bytes_bounded(text: String, limit: int) -> int:
	var byte_count: int = 0
	for index: int in range(text.length()):
		var codepoint: int = text.unicode_at(index)
		if codepoint <= 0x7f:
			byte_count += 1
		elif codepoint <= 0x7ff:
			byte_count += 2
		elif codepoint <= 0xffff:
			byte_count += 3
		else:
			byte_count += 4
		if byte_count > limit:
			return limit + 1
	return byte_count


## 返回支持的 PackedArray 中元素数量。
## [br]
## @api private
## [br]
func _get_packed_array_element_count(value: Variant, value_type: Variant.Type) -> int:
	match value_type:
		TYPE_PACKED_BYTE_ARRAY:
			var packed_bytes: PackedByteArray = value
			return packed_bytes.size()
		TYPE_PACKED_INT32_ARRAY:
			var packed_int_32: PackedInt32Array = value
			return packed_int_32.size()
		TYPE_PACKED_INT64_ARRAY:
			var packed_int_64: PackedInt64Array = value
			return packed_int_64.size()
		TYPE_PACKED_FLOAT32_ARRAY:
			var packed_float_32: PackedFloat32Array = value
			return packed_float_32.size()
		TYPE_PACKED_FLOAT64_ARRAY:
			var packed_float_64: PackedFloat64Array = value
			return packed_float_64.size()
		TYPE_PACKED_STRING_ARRAY:
			var packed_strings: PackedStringArray = value
			return packed_strings.size()
		TYPE_PACKED_VECTOR2_ARRAY:
			var packed_vector_2: PackedVector2Array = value
			return packed_vector_2.size()
		TYPE_PACKED_VECTOR3_ARRAY:
			var packed_vector_3: PackedVector3Array = value
			return packed_vector_3.size()
		TYPE_PACKED_COLOR_ARRAY:
			var packed_colors: PackedColorArray = value
			return packed_colors.size()
		TYPE_PACKED_VECTOR4_ARRAY:
			var packed_vector_4: PackedVector4Array = value
			return packed_vector_4.size()
	return 0


## 检查浮点、几何类型和对应 PackedArray 中的数值是否有限。
## [br]
## @api private
## [br]
func _is_thread_payload_value_finite(value: Variant, value_type: Variant.Type) -> bool:
	match value_type:
		TYPE_FLOAT:
			var float_value: float = value
			return _is_finite_float(float_value)
		TYPE_VECTOR2:
			var vector_2: Vector2 = value
			return _are_finite_floats([vector_2.x, vector_2.y])
		TYPE_RECT2:
			var rect_2: Rect2 = value
			return _are_finite_floats(
				[
					rect_2.position.x,
					rect_2.position.y,
					rect_2.size.x,
					rect_2.size.y,
				]
			)
		TYPE_VECTOR3:
			var vector_3: Vector3 = value
			return _are_finite_floats(
				[
					vector_3.x,
					vector_3.y,
					vector_3.z,
				]
			)
		TYPE_TRANSFORM2D:
			var transform_2d: Transform2D = value
			return _are_finite_floats(
				[
					transform_2d.x.x,
					transform_2d.x.y,
					transform_2d.y.x,
					transform_2d.y.y,
					transform_2d.origin.x,
					transform_2d.origin.y,
				]
			)
		TYPE_VECTOR4:
			var vector_4: Vector4 = value
			return _are_finite_floats(
				[
					vector_4.x,
					vector_4.y,
					vector_4.z,
					vector_4.w,
				]
			)
		TYPE_PLANE:
			var plane: Plane = value
			return _are_finite_floats(
				[
					plane.normal.x,
					plane.normal.y,
					plane.normal.z,
					plane.d,
				]
			)
		TYPE_QUATERNION:
			var quaternion: Quaternion = value
			return _are_finite_floats(
				[
					quaternion.x,
					quaternion.y,
					quaternion.z,
					quaternion.w,
				]
			)
		TYPE_AABB:
			var bounds: AABB = value
			return _are_finite_floats(
				[
					bounds.position.x,
					bounds.position.y,
					bounds.position.z,
					bounds.size.x,
					bounds.size.y,
					bounds.size.z,
				]
			)
		TYPE_BASIS:
			var basis: Basis = value
			return _are_finite_floats(
				[
					basis.x.x,
					basis.x.y,
					basis.x.z,
					basis.y.x,
					basis.y.y,
					basis.y.z,
					basis.z.x,
					basis.z.y,
					basis.z.z,
				]
			)
		TYPE_TRANSFORM3D:
			var transform_3d: Transform3D = value
			return (_is_thread_payload_value_finite(transform_3d.basis, TYPE_BASIS) and _is_thread_payload_value_finite(transform_3d.origin, TYPE_VECTOR3))
		TYPE_PROJECTION:
			var projection: Projection = value
			return (
				_is_thread_payload_value_finite(projection.x, TYPE_VECTOR4)
				and _is_thread_payload_value_finite(projection.y, TYPE_VECTOR4)
				and _is_thread_payload_value_finite(projection.z, TYPE_VECTOR4)
				and _is_thread_payload_value_finite(projection.w, TYPE_VECTOR4)
			)
		TYPE_COLOR:
			var color: Color = value
			return _are_finite_floats(
				[
					color.r,
					color.g,
					color.b,
					color.a,
				]
			)
		TYPE_PACKED_FLOAT32_ARRAY:
			var packed_float_32: PackedFloat32Array = value
			for item: float in packed_float_32:
				if not _is_finite_float(item):
					return false
		TYPE_PACKED_FLOAT64_ARRAY:
			var packed_float_64: PackedFloat64Array = value
			for item: float in packed_float_64:
				if not _is_finite_float(item):
					return false
		TYPE_PACKED_VECTOR2_ARRAY:
			var packed_vector_2: PackedVector2Array = value
			for item: Vector2 in packed_vector_2:
				if not _is_thread_payload_value_finite(item, TYPE_VECTOR2):
					return false
		TYPE_PACKED_VECTOR3_ARRAY:
			var packed_vector_3: PackedVector3Array = value
			for item: Vector3 in packed_vector_3:
				if not _is_thread_payload_value_finite(item, TYPE_VECTOR3):
					return false
		TYPE_PACKED_COLOR_ARRAY:
			var packed_color: PackedColorArray = value
			for item: Color in packed_color:
				if not _is_thread_payload_value_finite(item, TYPE_COLOR):
					return false
		TYPE_PACKED_VECTOR4_ARRAY:
			var packed_vector_4: PackedVector4Array = value
			for item: Vector4 in packed_vector_4:
				if not _is_thread_payload_value_finite(item, TYPE_VECTOR4):
					return false
	return true


## 检查数组内所有浮点数是否有限。
## [br]
## @api private
## [br]
func _are_finite_floats(values: Array[float]) -> bool:
	for value: float in values:
		if not _is_finite_float(value):
			return false
	return true


## 判断浮点值既非 NaN 也非无穷大。
## [br]
## @api private
## [br]
func _is_finite_float(value: float) -> bool:
	return not is_nan(value) and not is_inf(value)


## 写入首个载荷校验错误类型、路径和 Variant 类型信息。
## [br]
## @api private
## [br]
func _set_payload_validation_failure(
	state: _ThreadPayloadValidationState,
	failure_kind: StringName,
	path: String,
	path_segments: Array[Dictionary],
	value_type: Variant.Type
) -> void:
	state._failure_kind = String(failure_kind)
	state._failure_path = path
	state._failure_path_segments = path_segments.duplicate(true)
	state._variant_type = int(value_type)
	state._variant_type_name = type_string(value_type)


## 从绝对路径读取载荷、解码并返回结构化读取结果。
## [br]
## @api private
## [br]
func _load_data_thread(
	_file_name: String,
	path: String,
	codec_options: Dictionary
) -> Dictionary:
	if path.is_empty():
		return _make_thread_load_failure(
			"Storage path is invalid",
			ERR_INVALID_PARAMETER,
			GFStorageReadResult.FailureKind.INVALID_REQUEST
		)
	if not FileAccess.file_exists(path):
		return _make_thread_load_failure(
			"File not found",
			ERR_FILE_NOT_FOUND,
			GFStorageReadResult.FailureKind.NOT_FOUND
		)

	var file: FileAccess = _IO_TRACE.open(path, FileAccess.READ)
	if file == null:
		return _make_thread_load_failure(
			"File open failed: %s" % error_string(FileAccess.get_open_error()),
			ERR_FILE_CANT_OPEN,
			GFStorageReadResult.FailureKind.IO_FAILED
		)

	var expected_length: int = file.get_length()
	var read_limit: int = GFVariantData.get_option_int(
		codec_options,
		"max_read_bytes",
		64 * 1024 * 1024
	)
	if read_limit <= 0:
		file.close()
		return _make_thread_load_failure(
			"Read byte limit must be positive",
			ERR_INVALID_PARAMETER,
			GFStorageReadResult.FailureKind.INVALID_REQUEST
		)
	if expected_length > read_limit:
		file.close()
		return _make_thread_load_failure(
			"File exceeds max_read_bytes",
			ERR_OUT_OF_MEMORY,
			GFStorageReadResult.FailureKind.LIMIT_EXCEEDED
		)
	if expected_length <= 0:
		file.close()
		return _make_thread_load_failure(
			"File is empty",
			ERR_FILE_CORRUPT,
			GFStorageReadResult.FailureKind.CORRUPT
		)
	var bytes: PackedByteArray = file.get_buffer(expected_length)
	var read_error: Error = file.get_error()
	file.close()
	if (
		bytes.size() != expected_length
		or (
			read_error != OK
			and read_error != ERR_FILE_EOF
		)
	):
		return _make_thread_load_failure(
			"File read failed: %s" % error_string(read_error),
			read_error if read_error not in [OK, ERR_FILE_EOF] else ERR_FILE_CANT_READ,
			GFStorageReadResult.FailureKind.IO_FAILED
		)

	var thread_codec: GFStorageCodec = GFStorageCodec.new()
	var revision: GFStorageRevisionResult = GFStorageRevisionStore.read_for_framework(GFVariantData.get_option_dictionary(codec_options, "_gf_revision_context"))
	if (revision.get_status() not in [GFStorageRevisionResult.Status.AVAILABLE, GFStorageRevisionResult.Status.UNSUPPORTED]):
		return _make_thread_load_failure(
			"Committed revision could not be read",
			revision.get_error_code(),
			_classify_load_failure(revision.get_error_code())
		)
	var result: Dictionary = thread_codec.decode(bytes, codec_options).to_dict()
	result["_gf_committed_revision"] = revision
	return result


## 构造异步读取 worker 使用的失败结果字典。
## [br]
## @api private
## [br]
func _make_thread_load_failure(
	error_message: String,
	error_code: Error,
	failure_kind: GFStorageReadResult.FailureKind
) -> Dictionary:
	return (
		GFStorageReadResult.new().configure_failure(
			error_message,
			error_code,
			{},
			GFStorageReadResult.IntegrityStatus.NOT_CHECKED,
			0,
			failure_kind
		).to_dict()
	)


## 委托文件操作帮助器确保绝对路径的父目录存在。
## [br]
## @api private
## [br]
func _ensure_absolute_parent_directory(path: String) -> Error:
	_ensure_storage_helpers()
	return _file_ops._ensure_absolute_parent_directory(path)


## 委托文件操作帮助器写入绝对路径的字节缓冲区。
## [br]
## @api private
## [br]
func _write_buffer_absolute(path: String, bytes: PackedByteArray) -> Error:
	_ensure_storage_helpers()
	return _file_ops._write_buffer_absolute(path, bytes)


## 读取源文件全部字节并写入目标绝对路径。
## [br]
## @api private
## [br]
func _copy_file_bytes(source_path: String, target_path: String) -> Error:
	if source_path.is_empty() or target_path.is_empty():
		return ERR_INVALID_PARAMETER
	var source_file: FileAccess = _IO_TRACE.open(source_path, FileAccess.READ)
	if source_file == null:
		return FileAccess.get_open_error()

	var bytes: PackedByteArray = source_file.get_buffer(source_file.get_length())
	var read_error: Error = source_file.get_error()
	source_file.close()
	if read_error != OK:
		return read_error
	return _write_buffer_absolute(target_path, bytes)


## 委托文件操作帮助器写入绝对路径的明文 JSON 字典。
## [br]
## @api private
## [br]
func _write_plain_json_absolute(path: String, data: Dictionary) -> Error:
	_ensure_storage_helpers()
	return _file_ops._write_plain_json_absolute(path, data)


## 委托文件操作帮助器移除存在的绝对文件。
## [br]
## @api private
## [br]
func _remove_absolute_file_if_exists(path: String) -> void:
	_ensure_storage_helpers()
	_file_ops._remove_absolute_file_if_exists(path)


## 移除绝对路径文件；空路径报参数错误，不存在时视为成功。
## [br]
## @api private
## [br]
func _remove_absolute_file(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	if not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(path)


## 校验事务记录后通过暂存文件写入并原子重命名发布。
## [br]
## @api private
## [br]
func _publish_single_transaction_record_absolute(
	path: String,
	pending_path: String,
	record: Dictionary,
	file_name: String
) -> Error:
	if not _is_valid_single_file_transaction_marker(record, file_name):
		return ERR_INVALID_DATA
	if FileAccess.file_exists(path):
		return _match_single_transaction_record_at_path(
			record,
			path,
			file_name
		)
	if FileAccess.file_exists(pending_path):
		var pending_match_error: Error = _match_single_transaction_record_at_path(
			record,
			pending_path,
			file_name
		)
		if pending_match_error != OK:
			return pending_match_error
	else:
		var write_error: Error = _write_plain_json_absolute(pending_path, record)
		if write_error != OK:
			return write_error
		var written_match_error: Error = _match_single_transaction_record_at_path(
			record,
			pending_path,
			file_name
		)
		if written_match_error != OK:
			return written_match_error
	var publish_error: Error = _IO_TRACE.rename(pending_path, path)
	if publish_error == OK:
		return OK
	if not FileAccess.file_exists(path):
		return publish_error
	var published_match_error: Error = _match_single_transaction_record_at_path(
		record,
		path,
		file_name
	)
	if published_match_error != OK:
		return published_match_error
	var _pending_cleanup_error: Error = _remove_absolute_file(pending_path)
	return OK


## 读取事务记录并与预期单文件记录逐字段比较。
## [br]
## @api private
## [br]
func _match_single_transaction_record_at_path(
	expected: Dictionary,
	path: String,
	file_name: String
) -> Error:
	var read_result: Dictionary = _read_transaction_record_result_absolute(path)
	var read_error: Error = GFVariantData.get_option_int(
		read_result,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if read_error != OK:
		return read_error
	return (
		OK
		if _single_transaction_records_match(
			expected,
			GFVariantData.get_option_dictionary(read_result, "record"),
			file_name
		)
		else ERR_FILE_CORRUPT
	)


## 限制记录大小并读取、解析绝对路径上的 JSON 事务记录。
## [br]
## @api private
## [br]
static func _read_transaction_record_result_absolute(path: String) -> Dictionary:
	if path.is_empty():
		return { "error": int(ERR_INVALID_PARAMETER), "record": {} }
	if not FileAccess.file_exists(path):
		return { "error": int(ERR_FILE_NOT_FOUND), "record": {} }
	var file: FileAccess = _IO_TRACE.open(path, FileAccess.READ)
	if file == null:
		return { "error": int(FileAccess.get_open_error()), "record": {} }
	var expected_length: int = file.get_length()
	var length_error: Error = file.get_error()
	if length_error != OK:
		file.close()
		return { "error": int(length_error), "record": {} }
	if expected_length <= 0 or expected_length > 64 * 1024:
		file.close()
		return { "error": int(ERR_FILE_CORRUPT), "record": {} }
	var bytes: PackedByteArray = file.get_buffer(expected_length)
	var read_error: Error = file.get_error()
	file.close()
	if (
		bytes.size() != expected_length
		or (
			read_error != OK
			and read_error != ERR_FILE_EOF
		)
	):
		return {
			"error": int(read_error if read_error not in [OK, ERR_FILE_EOF] else ERR_FILE_CANT_READ),
			"record": {},
		}
	var json_parser: JSON = JSON.new()
	var parse_error: Error = json_parser.parse(bytes.get_string_from_utf8())
	if parse_error != OK:
		return { "error": int(ERR_FILE_CORRUPT), "record": {} }
	var parsed: Variant = json_parser.data
	if not parsed is Dictionary:
		return { "error": int(ERR_FILE_CORRUPT), "record": {} }
	return { "error": int(OK), "record": GFVariantData.as_dictionary(parsed) }


## 返回绝对路径事务记录读取结果中的记录字典。
## [br]
## @api private
## [br]
func _read_transaction_record_absolute(path: String) -> Dictionary:
	return GFVariantData.get_option_dictionary(
		_read_transaction_record_result_absolute(path),
		"record"
	)


## 验证两份单文件事务记录并比较事务编号、状态和成员快照。
## [br]
## @api private
## [br]
func _single_transaction_records_match(
	expected: Dictionary,
	actual: Dictionary,
	file_name: String
) -> bool:
	return (
		_is_valid_single_file_transaction_marker(expected, file_name)
		and _is_valid_single_file_transaction_marker(actual, file_name)
		and (GFVariantData.get_option_string(expected, "transaction_id") == GFVariantData.get_option_string(actual, "transaction_id"))
		and GFVariantData.get_option_bool(expected, "committed") == GFVariantData.get_option_bool(actual, "committed")
		and (GFVariantData.get_option_dictionary(expected, "owner") == GFVariantData.get_option_dictionary(actual, "owner"))
		and GFVariantData.get_option_array(expected, "members") == GFVariantData.get_option_array(actual, "members")
	)


## 清理尚未进入备份或提交阶段的单文件事务暂存文件。
## [br]
## @api private
## [br]
func _abort_single_absolute_transaction(
	temp_path: String,
	backup_path: String,
	transaction_path: String,
	transaction_pending_path: String,
	transaction_commit_path: String,
	transaction_commit_pending_path: String
) -> Error:
	if FileAccess.file_exists(backup_path) or FileAccess.file_exists(transaction_commit_path):
		return ERR_FILE_CORRUPT
	for cleanup_path: String in [
		temp_path,
		transaction_commit_pending_path,
		transaction_pending_path,
		transaction_path,
	]:
		var cleanup_error: Error = _remove_absolute_file(cleanup_path)
		if cleanup_error != OK:
			return cleanup_error
	return OK


## 按原文件是否存在恢复单文件事务并清理事务证据。
## [br]
## @api private
## [br]
func _rollback_single_absolute_transaction(
	final_path: String,
	temp_path: String,
	backup_path: String,
	transaction_path: String,
	transaction_pending_path: String,
	transaction_commit_path: String,
	transaction_commit_pending_path: String,
	had_final: bool
) -> Error:
	if had_final:
		if FileAccess.file_exists(backup_path):
			var remove_new_final: Error = _remove_absolute_file(final_path)
			if remove_new_final != OK:
				return remove_new_final
			var restore_error: Error = _IO_TRACE.rename(backup_path, final_path)
			if restore_error != OK:
				return restore_error
		elif not FileAccess.file_exists(final_path):
			return ERR_FILE_CORRUPT
	else:
		if FileAccess.file_exists(backup_path):
			return ERR_FILE_CORRUPT
		var remove_new_file: Error = _remove_absolute_file(final_path)
		if remove_new_file != OK:
			return remove_new_file
	var remove_candidate: Error = _remove_absolute_file(temp_path)
	if remove_candidate != OK:
		return remove_candidate
	if FileAccess.file_exists(final_path) != had_final:
		return ERR_FILE_CORRUPT
	for evidence_path: String in [
		transaction_commit_pending_path,
		transaction_commit_path,
		transaction_pending_path,
		transaction_path,
	]:
		var cleanup_error: Error = _remove_absolute_file(evidence_path)
		if cleanup_error != OK:
			return cleanup_error
	return OK


## 移除已完成单文件事务留下的备份和标记文件。
## [br]
## @api private
## [br]
func _finalize_single_absolute_transaction(
	_final_path: String,
	_temp_path: String,
	backup_path: String,
	transaction_path: String,
	transaction_pending_path: String,
	transaction_commit_path: String,
	transaction_commit_pending_path: String
) -> Error:
	for cleanup_path: String in [
		backup_path,
		transaction_pending_path,
		transaction_path,
		transaction_commit_pending_path,
		transaction_commit_path,
	]:
		var cleanup_error: Error = _remove_absolute_file(cleanup_path)
		if cleanup_error != OK:
			return cleanup_error
	return OK


## 检查最终文件存在且候选临时文件已移除。
## [br]
## @api private
## [br]
func _validate_single_committed_absolute_transaction(final_path: String, temp_path: String) -> Error:
	return (OK if (FileAccess.file_exists(final_path) and not (FileAccess.file_exists(temp_path))) else ERR_FILE_CORRUPT)


## 通过路径策略取得当前 Storage 根绝对路径。
## [br]
## @api private
## [br]
func _get_save_base_path() -> String:
	_ensure_storage_helpers()
	return _path_policy._get_save_base_path()


## 根据当前 Storage 根路径生成逻辑文件族描述。
## [br]
## @api private
## [br]
func _make_family_descriptor(file_name: String) -> Dictionary:
	_ensure_storage_helpers()
	return GFStorageFamilyStore.make_family_descriptor_for_framework(
		_get_save_base_path(),
		file_name
	)


## 为文件族生成包含当前版本 incarnation 的 revision 上下文。
## [br]
## @api private
## [br]
func _make_revision_context(file_name: String) -> Dictionary:
	return GFStorageRevisionStore.make_context_for_framework(
		_make_family_descriptor(file_name),
		_family_store.get_revision_incarnation_for_framework()
	)


## 从任务复制 codec 选项并补入冻结目标的 revision 上下文。
## [br]
## @api private
## [br]
func _make_worker_codec_options(task: Dictionary) -> Dictionary:
	var options: Dictionary = _get_task_dictionary(task, "codec_options")
	var frozen_store: GFStorageFamilyStore = _GF_STORAGE_FAMILY_STORE_SCRIPT.new()
	var configured: bool = frozen_store.configure_for_framework(_get_task_storage_root_path(task))
	if not configured:
		return options
	options["_gf_revision_context"] = GFStorageRevisionStore.make_context_for_framework(
		GFStorageFamilyStore.make_family_descriptor_for_framework(
			_get_task_storage_root_path(task),
			_get_task_storage_file_name(task)
		),
		frozen_store.get_revision_incarnation_for_framework()
	)
	return options


## 确保存储就绪、恢复待处理重置并领取文件族后恢复事务。
## [br]
## @api private
## [br]
func _prepare_family_for_write(file_name: String) -> Error:
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		return readiness_error
	var reset_recovery_error: Error = _resume_pending_reset_for_file(
		_get_save_base_path(),
		file_name
	)
	if reset_recovery_error != OK:
		return reset_recovery_error
	var descriptor: Dictionary = _make_family_descriptor(file_name)
	if descriptor.is_empty():
		return ERR_INVALID_PARAMETER
	var claim_error: Error = _family_store.claim_family_for_framework(descriptor)
	if claim_error != OK:
		return claim_error
	var recovery_error: Error = _recover_transaction_files([file_name])
	return recovery_error


## 确保存储就绪后准备指定文件族供读取。
## [br]
## @api private
## [br]
func _prepare_family_for_read(file_name: String) -> Error:
	var readiness_error: Error = _ensure_storage_ready()
	if readiness_error != OK:
		return readiness_error
	return _prepare_family_for_read_after_readiness(file_name)


## 读取准备结果字典中的错误码。
## [br]
## @api private
## [br]
func _prepare_family_for_read_after_readiness(file_name: String) -> Error:
	var result: Dictionary = _prepare_family_for_read_after_readiness_result(file_name)
	return GFVariantData.get_option_int(
		result,
		"error",
		ERR_BUG
	) as Error


## 在存储已就绪时恢复重置和文件事务并返回准备结果。
## [br]
## @api private
## [br]
func _prepare_family_for_read_after_readiness_result(file_name: String) -> Dictionary:
	var reset_recovery_result: Dictionary = _resume_pending_reset_for_file_result(
		_get_save_base_path(),
		file_name
	)
	var reset_recovery_error: Error = GFVariantData.get_option_int(
		reset_recovery_result,
		"error",
		ERR_BUG
	) as Error
	var target_provenance: bool = GFVariantData.get_option_bool(reset_recovery_result, "target_provenance")
	if reset_recovery_error != OK:
		return reset_recovery_result
	var descriptor: Dictionary = _make_family_descriptor(file_name)
	if descriptor.is_empty():
		return { "error": int(ERR_INVALID_PARAMETER), "target_provenance": false }
	var validate_error: Error = _family_store.validate_family_for_framework(descriptor)
	if validate_error != OK:
		return { "error": int(validate_error), "target_provenance": target_provenance, }
	var recovery_error: Error = _recover_transaction_files([file_name])
	if recovery_error != OK:
		return { "error": int(recovery_error), "target_provenance": target_provenance, }
	var payload_exists: bool = FileAccess.file_exists(GFVariantData.get_option_string(descriptor, "payload_path"))
	return { "error": int(OK if payload_exists else ERR_FILE_NOT_FOUND), "target_provenance": target_provenance, }


## 解析框架私有相对路径或逻辑文件名对应的绝对存储路径。
## [br]
## @api private
## [br]
func _resolve_internal_storage_path(file_name: String) -> String:
	var storage_root_path: String = _get_save_base_path()
	if storage_root_path.is_empty():
		return ""
	if GFStorageFamilyStore.is_valid_private_relative_path_for_framework(file_name):
		return ("user://" + file_name if storage_root_path == "user://" else storage_root_path + "/" + file_name)
	var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(storage_root_path, file_name)
	return GFVariantData.get_option_string(descriptor, "payload_path")


## 委托路径策略解析公开逻辑文件名的完整路径。
## [br]
## @api private
## [br]
func _get_full_path(file_name: String) -> String:
	_ensure_storage_helpers()
	return _path_policy._get_full_path(file_name)


## 从文件族描述取得资源写入阶段的相对路径。
## [br]
## @api private
## [br]
func _get_resource_temp_filename(file_name: String) -> String:
	return GFVariantData.get_option_string(
		_make_family_descriptor(file_name),
		"resource_stage_relative_path"
	)


## 检查路径扩展名是否位于有效的 Resource 读取允许列表。
## [br]
## @api private
## [br]
func _is_resource_load_extension_allowed(path: String) -> bool:
	var extension: String = path.get_extension()
	if extension.is_empty():
		return false
	for allowed_extension: String in allowed_resource_load_extensions:
		if (GFStorageFamilyStore.is_valid_extension_filter_for_framework(allowed_extension) and allowed_extension == extension):
			return true
	return false


## 检查非空类型提示是否精确出现在允许列表中。
## [br]
## @api private
## [br]
func _is_resource_load_type_hint_allowed(type_hint: String) -> bool:
	if allowed_resource_load_type_hints.is_empty():
		return false
	for allowed_type_hint: String in allowed_resource_load_type_hints:
		if allowed_type_hint.strip_edges() == type_hint:
			return true
	return false


## 按 Godot 类名、脚本全局名或脚本路径匹配资源类型提示。
## [br]
## @api private
## [br]
func _is_loaded_resource_compatible(resource: Resource, type_hint: String) -> bool:
	if resource == null or type_hint.is_empty():
		return false
	if resource.is_class(type_hint):
		return true

	var script: Script = _get_script_value(resource.get_script())
	while script != null:
		if GFVariantData.to_text(script.get_global_name()) == type_hint or script.resource_path == type_hint:
			return true
		script = script.get_base_script()
	return false


## 将 Variant 读取为 Script；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_script_value(value: Variant) -> Script:
	if value is Script:
		return value
	return null


## 委托路径策略解析规范化目录名对应的完整路径。
## [br]
## @api private
## [br]
func _get_full_directory_path_from_normalized(directory_name: String) -> String:
	_ensure_storage_helpers()
	return _path_policy._get_full_directory_path_from_normalized(directory_name)


## 委托路径策略规范化存储目录名。
## [br]
## @api private
## [br]
func _normalize_storage_directory_name(directory_name: String) -> String:
	_ensure_storage_helpers()
	return _path_policy._normalize_storage_directory_name(directory_name)


## 递归扫描目录并按扩展名和条目限制追加相对文件名。
## [br]
## @api private
## [br]
func _append_listed_files(
	directory_path: String,
	relative_prefix: String,
	extension_filter: String,
	recursive: bool,
	result: PackedStringArray,
	depth: int,
	max_scan_depth: int,
	max_file_count: int,
	scan_state: Dictionary
) -> void:
	if directory_path.is_empty():
		return
	if not _can_append_listed_file(result, max_file_count):
		_warn_list_file_limit(max_file_count, scan_state)
		return

	var dir: DirAccess = _IO_TRACE.open_directory(directory_path)
	if dir == null:
		return

	var list_error: Error = _begin_dir_listing(dir)
	if list_error != OK:
		return
	var entry_name: String = dir.get_next()
	while not entry_name.is_empty():
		if not _can_append_listed_file(result, max_file_count):
			_warn_list_file_limit(max_file_count, scan_state)
			break

		if entry_name.begins_with("."):
			entry_name = dir.get_next()
			continue

		if dir.current_is_dir():
			if (
				recursive
				and _can_scan_list_deeper(
					directory_path.path_join(entry_name),
					depth,
					max_scan_depth,
					scan_state
				)
			):
				_append_listed_files(
					directory_path.path_join(entry_name),
					_get_storage_relative_file_path(relative_prefix, entry_name),
					extension_filter,
					recursive,
					result,
					depth + 1,
					max_scan_depth,
					max_file_count,
					scan_state
				)
		elif _file_matches_extension(entry_name, extension_filter):
			_append_packed_string(
				result,
				_get_storage_relative_file_path(relative_prefix, entry_name)
			)
		entry_name = dir.get_next()
	dir.list_dir_end()


## 根据最大扫描深度判断是否继续递归，并在受限时记录警告。
## [br]
## @api private
## [br]
func _can_scan_list_deeper(
	path: String,
	current_depth: int,
	max_scan_depth: int,
	scan_state: Dictionary
) -> bool:
	if max_scan_depth <= 0 or current_depth < max_scan_depth:
		return true
	_warn_list_depth_limit(
		path,
		max_scan_depth,
		scan_state
	)
	return false


## 检查文件清单是否仍可追加条目。
## [br]
## @api private
## [br]
func _can_append_listed_file(result: PackedStringArray, max_file_count: int) -> bool:
	return max_file_count <= 0 or result.size() < max_file_count


## 创建目录扫描过程使用的警告状态字典。
## [br]
## @api private
## [br]
func _make_list_scan_state() -> Dictionary:
	return { "count_warning_emitted": false, "depth_warning_emitted": false, }


## 首次达到文件数量上限时记录对应警告。
## [br]
## @api private
## [br]
func _warn_list_file_limit(max_file_count: int, scan_state: Dictionary) -> void:
	if max_file_count <= 0 or GFVariantData.get_option_bool(
		scan_state,
		"count_warning_emitted",
		false
	):
		return
	scan_state["count_warning_emitted"] = true
	push_warning("[GFStorageUtility][storage_utility.file_count_limit] list_files reached max_file_count=%d; remaining files were skipped." % max_file_count)


## 首次达到目录深度上限时记录对应警告。
## [br]
## @api private
## [br]
func _warn_list_depth_limit(
	path: String,
	max_scan_depth: int,
	scan_state: Dictionary
) -> void:
	if max_scan_depth <= 0 or GFVariantData.get_option_bool(
		scan_state,
		"depth_warning_emitted",
		false
	):
		return
	scan_state["depth_warning_emitted"] = true
	push_warning(
		"[GFStorageUtility][storage_utility.scan_depth_limit] list_files reached max_scan_depth=%d; deeper directory skipped: %s."
		% [max_scan_depth, path]
	)


## 组合规范化目录名和文件名作为存储相对路径。
## [br]
## @api private
## [br]
func _get_storage_relative_file_path(directory_name: String, file_name: String) -> String:
	if directory_name.is_empty():
		return file_name
	return directory_name.path_join(file_name)


## 委托路径策略规范化目录枚举使用的扩展名过滤器。
## [br]
## @api private
## [br]
func _normalize_extension_filter(extension_filter: String) -> String:
	_ensure_storage_helpers()
	return _path_policy._normalize_extension_filter(extension_filter)


## 检查文件名是否匹配给定扩展名过滤器。
## [br]
## @api private
## [br]
func _file_matches_extension(file_name: String, extension_filter: String) -> bool:
	_ensure_storage_helpers()
	return _path_policy._file_matches_extension(file_name, extension_filter)


## 委托路径策略清理并验证 Storage 相对路径。
## [br]
## @api private
## [br]
func _sanitize_storage_relative_path(path: String, label: String) -> String:
	_ensure_storage_helpers()
	return _path_policy._sanitize_storage_relative_path(path, label)


## 委托路径策略规范化逻辑文件名。
## [br]
## @api private
## [br]
func _canonicalize_storage_file_name(path: String, label: String = "file_name") -> String:
	_ensure_storage_helpers()
	return _path_policy._canonicalize_file_name(path, label)


## 验证公开文件操作使用的逻辑文件名。
## [br]
## @api private
## [br]
func _validate_public_file_name(file_name: String, operation: String) -> bool:
	if file_name.is_empty():
		push_error("[GFStorageUtility][storage_utility.filename_empty] %s failed: file_name is empty." % operation)
		return false
	if not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(file_name):
		push_error("[GFStorageUtility][storage_utility.filename_profile_invalid] %s failed: file_name does not satisfy the portable logical path profile." % operation)
		return false
	return not _get_save_base_path().is_empty()


## 验证公开 Resource 操作使用的文件名。
## [br]
## @api private
## [br]
func _validate_public_resource_file_name(file_name: String, operation: String) -> bool:
	if not _validate_public_file_name(file_name, operation):
		return false
	var extension: String = file_name.get_extension()
	if (extension.is_empty() or not GFStorageFamilyStore.is_valid_extension_filter_for_framework(extension)):
		push_error("[GFStorageUtility][storage_utility.resource_extension_noncanonical] %s failed: the Resource logical path must include a canonical lowercase extension." % operation)
		return false
	return true


## 验证公开目录枚举操作使用的目录名。
## [br]
## @api private
## [br]
func _validate_public_directory_name(directory_name: String, operation: String) -> bool:
	if not GFStorageFamilyStore.is_valid_logical_directory_path_for_framework(directory_name):
		push_error("[GFStorageUtility][storage_utility.directory_name_invalid] %s failed: directory_name is invalid." % operation)
		return false
	return not _get_save_base_path().is_empty()


## 判断路径是否表示父目录路径或包含父目录跳转。
## [br]
## @api private
## [br]
func _is_parent_directory_path(path: String) -> bool:
	_ensure_storage_helpers()
	return _path_policy._is_parent_directory_path(path)


## 检查路径是否符合当前 Storage 路径策略。
## [br]
## @api private
## [br]
func _is_safe_storage_path(path: String, label: String) -> bool:
	_ensure_storage_helpers()
	return _path_policy._is_safe_storage_path(path, label)


## 从文件族描述取得用于异步锁的逻辑文件键。
## [br]
## @api private
## [br]
func _get_async_file_key(file_name: String) -> String:
	return GFVariantData.get_option_string(
		_make_family_descriptor(file_name),
		"file_key"
	)


## 委托文件操作帮助器移除根目录内存在的相对文件。
## [br]
## @api private
## [br]
func _remove_file_if_exists(path: String) -> void:
	_ensure_storage_helpers()
	_file_ops._remove_file_if_exists(path)


## 取得事务管理器生成的候选临时文件名。
## [br]
## @api private
## [br]
func _get_temp_filename(file_name: String) -> String:
	_ensure_storage_helpers()
	return _transaction_manager._get_temp_filename(file_name)


## 取得事务管理器生成的备份文件名。
## [br]
## @api private
## [br]
func _get_backup_filename(file_name: String) -> String:
	_ensure_storage_helpers()
	return _transaction_manager._get_backup_filename(file_name)


## 取得事务准备记录文件名。
## [br]
## @api private
## [br]
func _get_transaction_filename(file_name: String) -> String:
	_ensure_storage_helpers()
	return _transaction_manager._get_transaction_filename(file_name)


## 取得事务准备记录暂存文件名。
## [br]
## @api private
## [br]
func _get_transaction_pending_filename(file_name: String) -> String:
	_ensure_storage_helpers()
	return _transaction_manager._get_transaction_pending_filename(file_name)


## 取得事务提交记录文件名。
## [br]
## @api private
## [br]
func _get_transaction_commit_filename(file_name: String) -> String:
	_ensure_storage_helpers()
	return _transaction_manager._get_transaction_commit_filename(file_name)


## 取得事务提交记录暂存文件名。
## [br]
## @api private
## [br]
func _get_transaction_commit_pending_filename(file_name: String) -> String:
	_ensure_storage_helpers()
	return _transaction_manager._get_transaction_commit_pending_filename(file_name)


## 委托事务管理器清理指定文件组的事务文件。
## [br]
## @api private
## [br]
func _cleanup_transaction_files(file_names: Array[String]) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._cleanup_transaction_files(file_names)


## 委托事务管理器恢复指定逻辑文件的事务。
## [br]
## @api private
## [br]
func _recover_transaction_files(file_names: Array[String]) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._recover_transaction_files(file_names)


## 委托事务管理器恢复指定逻辑文件组的事务。
## [br]
## @api private
## [br]
func _recover_transaction_group(file_names: Array[String]) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._recover_transaction_group(file_names)


## 委托事务管理器恢复指定逻辑文件的事务状态。
## [br]
## @api private
## [br]
func _recover_transaction_file(file_name: String) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._recover_transaction_file(file_name)


## 委托事务管理器提交指定逻辑文件组。
## [br]
## @api private
## [br]
func _commit_transaction(file_names: Array[String], markers_prepared: bool = false) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._commit_transaction(file_names, markers_prepared)


## 委托事务管理器按事务状态回滚指定逻辑文件组。
## [br]
## @api private
## [br]
func _rollback_transaction(file_names: Array[String], transaction_state: Dictionary) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._rollback_transaction(file_names, transaction_state)


## 委托事务管理器写入指定事务阶段的记录标记。
## [br]
## @api private
## [br]
func _write_transaction_markers(file_names: Array[String], committed: bool) -> Error:
	_ensure_storage_helpers()
	return _transaction_manager._write_transaction_markers(file_names, committed)


## 委托事务管理器读取指定逻辑文件的事务标记。
## [br]
## @api private
## [br]
func _read_transaction_marker(file_name: String) -> Dictionary:
	_ensure_storage_helpers()
	return _transaction_manager._read_transaction_marker(file_name)


## 从事务标记读取成员路径并使用回退文件名补足。
## [br]
## @api private
## [br]
func _get_transaction_marker_files(marker: Dictionary, fallback_file_name: String) -> Array[String]:
	_ensure_storage_helpers()
	return _transaction_manager._get_transaction_marker_files(marker, fallback_file_name)


## 委托事务管理器检查文件组是否处于已提交状态。
## [br]
## @api private
## [br]
func _is_transaction_group_committed(file_names: Array[String]) -> bool:
	_ensure_storage_helpers()
	return _transaction_manager._is_transaction_group_committed(file_names)


## 委托事务管理器去重并规范指定文件名列表。
## [br]
## @api private
## [br]
func _unique_file_names(file_names: Array[String]) -> Array[String]:
	_ensure_storage_helpers()
	return _transaction_manager._unique_file_names(file_names)


## 委托文件操作帮助器移动两个根目录内的文件路径。
## [br]
## @api private
## [br]
func _move_file(from_path: String, to_path: String) -> Error:
	_ensure_storage_helpers()
	return _file_ops._move_file(from_path, to_path)


## 委托文件操作帮助器写入编码后的 JSON 存档。
## [br]
## @api private
## [br]
func _write_json(file_name: String, data: Dictionary) -> Error:
	_ensure_storage_helpers()
	return _file_ops._write_json(file_name, data)


## 委托文件帮助器写入已通过两项预算的字节；保留预备时的 codec 文档，不再次编码。
## [br]
## @api private
## [br]
func _write_prepared_bytes(file_name: String, bytes: PackedByteArray) -> Error:
	_ensure_storage_helpers()
	return _file_ops._write_prepared_bytes(file_name, bytes)


## 仅使用调用方冻结的选项编码一次，并检查最终物理字节预算；失败不产生可写字节且不执行 I/O。
## [br]
## @api private
## [br]
static func _prepare_encoded_write(
	active_codec: GFStorageCodec,
	data: Dictionary,
	codec_options: Dictionary
) -> Dictionary:
	var max_read_value: Variant = codec_options.get("max_read_bytes")
	if active_codec == null or not max_read_value is int:
		return {
			"ok": false,
			"error": ERR_INVALID_PARAMETER,
			"bytes": PackedByteArray(),
		}
	var max_read: int = max_read_value
	if max_read <= 0:
		return {
			"ok": false,
			"error": ERR_INVALID_PARAMETER,
			"bytes": PackedByteArray(),
		}
	var encoded_result: Dictionary = active_codec.encode_result(data, codec_options)
	var encoding_error: Error = GFVariantData.get_option_int(
		encoded_result,
		"error",
		ERR_INVALID_DATA
	) as Error
	if not GFVariantData.get_option_bool(encoded_result, "ok") or encoding_error != OK:
		return {
			"ok": false,
			"error": encoding_error if encoding_error != OK else ERR_INVALID_DATA,
			"bytes": PackedByteArray(),
		}
	var bytes_value: Variant = encoded_result.get("bytes")
	if not bytes_value is PackedByteArray:
		return {
			"ok": false,
			"error": ERR_INVALID_DATA,
			"bytes": PackedByteArray(),
		}
	var bytes: PackedByteArray = bytes_value
	if bytes.is_empty():
		return {
			"ok": false,
			"error": ERR_INVALID_DATA,
			"bytes": PackedByteArray(),
		}
	if bytes.size() > max_read:
		return {
			"ok": false,
			"error": ERR_OUT_OF_MEMORY,
			"bytes": PackedByteArray(),
		}
	return {
		"ok": true,
		"error": OK,
		"bytes": bytes,
	}


## 委托文件操作帮助器写入未经过存档 codec 的 JSON 字典。
## [br]
## @api private
## [br]
func _write_plain_json(file_name: String, data: Dictionary) -> Error:
	_ensure_storage_helpers()
	return _file_ops._write_plain_json(file_name, data)


## 委托文件操作帮助器确保逻辑文件的父目录存在。
## [br]
## @api private
## [br]
func _ensure_parent_directory(path: String) -> Error:
	_ensure_storage_helpers()
	return _file_ops._ensure_parent_directory(path)


## 读取存档字节、revision 和 codec 数据，并应用 schema 迁移。
## [br]
## @api private
## [br]
func _read_json(file_name: String, preserve_json_projection: bool = false) -> GFStorageReadResult:
	var path: String = _get_full_path(file_name)
	if not FileAccess.file_exists(path):
		var failure: GFStorageReadResult = _make_load_failure(
			"File not found",
			ERR_FILE_NOT_FOUND,
			GFStorageReadResult.FailureKind.NOT_FOUND
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)

	var file: FileAccess = _IO_TRACE.open(path, FileAccess.READ)
	if file == null:
		var open_error: Error = FileAccess.get_open_error()
		push_error(
			"[GFStorageUtility][storage_utility.file_open_read_failed] Cannot read file: %s, error code: %s."
			% [path, open_error]
		)
		var failure: GFStorageReadResult = _make_load_failure(
			"File open failed: %s" % error_string(open_error),
			open_error,
			GFStorageReadResult.FailureKind.IO_FAILED
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)

	var expected_length: int = file.get_length()
	if expected_length > max_read_bytes:
		file.close()
		var failure: GFStorageReadResult = _make_load_failure(
			"File exceeds max_read_bytes",
			ERR_OUT_OF_MEMORY,
			GFStorageReadResult.FailureKind.LIMIT_EXCEEDED
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)
	if expected_length <= 0:
		file.close()
		var failure: GFStorageReadResult = _make_load_failure(
			"File is empty",
			ERR_FILE_CORRUPT,
			GFStorageReadResult.FailureKind.CORRUPT
		)
		failure.payload_corrupt_for_framework = true
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)
	var bytes: PackedByteArray = file.get_buffer(expected_length)
	var read_error: Error = file.get_error()
	file.close()
	if (
		bytes.size() != expected_length
		or (
			read_error != OK
			and read_error != ERR_FILE_EOF
		)
	):
		var reported_read_error: Error = (read_error if read_error not in [OK, ERR_FILE_EOF] else ERR_FILE_CANT_READ)
		push_error(
			"[GFStorageUtility][storage_utility.file_read_incomplete] Cannot read the complete file: %s, error code: %s."
			% [path, reported_read_error]
		)
		var failure: GFStorageReadResult = _make_load_failure(
			"File read failed: %s" % error_string(reported_read_error),
			reported_read_error,
			GFStorageReadResult.FailureKind.IO_FAILED
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)

	var revision: GFStorageRevisionResult = GFStorageRevisionStore.read_for_framework(_make_revision_context(file_name))
	if (revision.get_status() not in [GFStorageRevisionResult.Status.AVAILABLE, GFStorageRevisionResult.Status.UNSUPPORTED]):
		var failure: GFStorageReadResult = _make_load_failure(
			"Committed revision could not be read",
			revision.get_error_code(),
			_classify_load_failure(revision.get_error_code())
		)
		_bind_read_result_origin(failure, file_name)
		return _finish_sync_read(failure)
	var active_codec: GFStorageCodec = _get_codec()
	var codec_options: Dictionary = _get_codec_options()
	var result: GFStorageReadResult = (active_codec.decode_with_json_projection_for_framework(bytes, codec_options) if preserve_json_projection else active_codec.decode(bytes, codec_options))
	result.payload_corrupt_for_framework = not result.ok and result.failure_kind == GFStorageReadResult.FailureKind.CORRUPT
	if preserve_json_projection and result.data_version < save_version:
		result.capture_json_input_before_migration_for_framework()
	result = _apply_schema_migrations(
		file_name,
		result,
		true,
		{},
		preserve_json_projection
	)
	result.capture_revision_for_framework(revision)
	_bind_read_result_origin(result, file_name)
	return _finish_sync_read(
		result,
		file_name,
		path
	)


## 返回当前 codec；codec 字段为空时创建默认实例。
## [br]
## @api private
## [br]
func _get_codec() -> GFStorageCodec:
	if codec == null:
		codec = GFStorageCodec.new()
	return codec


## 从当前公开设置构建 codec 选项和物理读取预算快照；队列与 worker 不再读取可变 codec 配置。
## [br]
## @api private
## [br]
func _get_codec_options() -> Dictionary:
	var active_codec: GFStorageCodec = _get_codec()
	return {
		"format": file_format,
		"use_compression": use_compression,
		"normalize_json_numbers": normalize_json_numbers,
		"use_integrity_checksum": use_integrity_checksum,
		"strict_integrity": strict_integrity,
		"require_integrity_checksum": require_integrity_checksum,
		"include_metadata": include_storage_metadata,
		"version": save_version,
		"obfuscation_key": encrypt_key,
		"max_read_bytes": max_read_bytes,
		"max_decode_bytes": active_codec.max_decode_bytes,
	}


## 处理未来版本、迁移链和默认字段合并并更新读取结果。
## [br]
## @api private
## [br]
func _apply_schema_migrations(
	file_name: String,
	result: GFStorageReadResult,
	emit_migrated_signal: bool = true,
	delivery_validation: Dictionary = {},
	capture_projection_defaults: bool = false
) -> GFStorageReadResult:
	if result == null or not result.ok:
		return result
	var from_version: int = result.data_version
	var to_version: int = save_version
	var projection: GFStorageReadResult = result if capture_projection_defaults else null
	if from_version > to_version:
		return _fail_future_storage_version(
			result,
			from_version,
			to_version
		)
	if from_version >= to_version:
		if not default_values_for_new_keys.is_empty():
			result.payload = _merge_default_values(
				result.payload,
				default_values_for_new_keys,
				delivery_validation,
				projection
			)
		return result

	var migration_chain: Array[int] = _resolve_migration_chain(from_version, to_version)
	if (
		(
			strict_schema_migrations
			or not _migration_steps.is_empty()
		)
		and migration_chain.is_empty()
	):
		return _fail_schema_migration(
			result,
			from_version,
			to_version
		)

	var migrated_payload: Dictionary = {}
	if _has_migrate_data_override():
		var previous_projection: GFStorageReadResult = _migration_projection
		_migration_projection = projection
		migrated_payload = migrate_data(
			result.payload,
			from_version,
			to_version
		)
		_migration_projection = previous_projection
	else:
		var execution: Dictionary = _execute_registered_migrations(
			result.payload,
			from_version,
			to_version,
			delivery_validation
		)
		if not delivery_validation.is_empty() and not GFVariantData.get_option_bool(delivery_validation, "supported"):
			return result
		if not GFVariantData.get_option_bool(
			execution,
			"ok",
			false
		):
			return _make_migration_failure(
				result,
				GFVariantData.get_option_string(
					execution,
					"error",
					"Storage migration failed."
				),
				GFStorageReadResult.FailureKind.MIGRATION_FAILED
			)
		migrated_payload = GFVariantData.get_option_dictionary(execution, "payload")
		if not default_values_for_new_keys.is_empty():
			migrated_payload = _merge_default_values(
				migrated_payload,
				default_values_for_new_keys,
				delivery_validation,
				projection
			)
	var migrated_metadata: Dictionary = result.metadata.duplicate(true)
	migrated_metadata[GFStorageCodec.VERSION_KEY] = to_version
	result.payload = migrated_payload
	result.metadata = migrated_metadata
	result.data_version = to_version
	result.migrated = true
	if emit_migrated_signal:
		data_migrated.emit(
			file_name,
			from_version,
			to_version
		)
	return result


## 检查 Storage 子类脚本是否覆盖 migrate_data。
## [br]
## @api private
## [br]
func _has_migrate_data_override() -> bool:
	var script: Script = _get_script_value(get_script())
	var framework_method_count: int = _count_script_methods(GFStorageUtility, &"migrate_data")
	while script != null and script != GFStorageUtility:
		if _count_script_methods(script, &"migrate_data") > framework_method_count:
			return true
		script = script.get_base_script()
	return false


## 统计脚本方法列表中名称与指定值相同的条目。
## [br]
## @api private
## [br]
func _count_script_methods(script: Script, method_name: StringName) -> int:
	if script == null:
		return 0
	var count: int = 0
	for method: Dictionary in script.get_script_method_list():
		if GFVariantData.get_option_string(method, "name") == String(method_name):
			count += 1
	return count


## 按解析出的迁移链逐步调用已登记迁移回调。
## [br]
## @api private
## [br]
func _execute_registered_migrations(
	data: Dictionary,
	from_version: int,
	to_version: int,
	delivery_validation: Dictionary = {}
) -> Dictionary:
	var migrated: Dictionary = data.duplicate(true)
	var chain: Array[int] = _resolve_migration_chain(from_version, to_version)
	if chain.is_empty():
		return { "ok": true, "payload": migrated }

	var current_version: int = from_version
	for next_version: int in chain:
		var entry: Dictionary = GFVariantData.get_option_dictionary(
			_migration_steps,
			_make_migration_key(current_version, next_version)
		)
		var callback: Callable = _get_callable_value(
			GFVariantData.get_option_value(
				entry,
				"callback",
				Callable()
			)
		)
		if not callback.is_valid():
			return {
				"ok": false,
				"error": (
					"Migration step %d -> %d is no longer callable."
					% [current_version, next_version,]
				),
			}

		var step_result: Variant = callback.call(
			migrated.duplicate(true),
			current_version,
			next_version
		)
		if not step_result is Dictionary:
			return {
				"ok": false,
				"error": (
					"Migration step %d -> %d must return Dictionary."
					% [current_version, next_version,]
				),
			}
		migrated = GFVariantData.as_dictionary(step_result)
		if not delivery_validation.is_empty() and not _validate_owned_migration_output(migrated, delivery_validation):
			return { "ok": false }
		current_version = next_version
	return { "ok": true, "payload": migrated }


## 用异步载荷限制验证迁移输出并更新交付支持标志。
## [br]
## @api private
## [br]
func _validate_owned_migration_output(payload: Dictionary, delivery_validation: Dictionary) -> bool:
	var validation: Dictionary = _validate_thread_payload(
		payload,
		_PAYLOAD_VALIDATION_MAX_VALUES,
		_PAYLOAD_VALIDATION_MAX_BYTES,
		_PAYLOAD_VALIDATION_MAX_DEPTH,
		false
	)
	var supported: bool = GFVariantData.get_option_bool(validation, "ok")
	delivery_validation["supported"] = supported
	return supported


## 使用已登记迁移步骤搜索版本区间内的最短可达链。
## [br]
## @api private
## [br]
func _resolve_migration_chain(from_version: int, to_version: int) -> Array[int]:
	if from_version >= to_version:
		return []
	var queue: Array[Dictionary] = [
		{ "version": from_version, "chain": [], },
	]
	var best_depth_by_version: Dictionary = { from_version: 0 }
	while not queue.is_empty():
		var candidate_path: Dictionary = queue.pop_front()
		var current_version: int = GFVariantData.get_option_int(candidate_path, "version")
		var current_chain: Array[int] = _to_int_array(GFVariantData.get_option_array(candidate_path, "chain"))
		var next_versions: Array[int] = _get_migration_targets(current_version, to_version)
		for next_version: int in next_versions:
			var next_chain: Array[int] = current_chain.duplicate()
			next_chain.append(next_version)
			if next_version == to_version:
				return next_chain
			var next_depth: int = next_chain.size()
			if (best_depth_by_version.has(next_version) and GFVariantData.get_option_int(best_depth_by_version, next_version) <= next_depth):
				continue
			best_depth_by_version[next_version] = next_depth
			queue.append({ "version": next_version, "chain": next_chain, })
	if not _migration_steps.is_empty():
		push_warning(
			"[GFStorageUtility][storage_utility.migration_chain_missing] No complete migration chain found: %d -> %d."
			% [from_version, to_version]
		)
	return []


## 将缺少完整迁移链的读取转换为迁移失败结果。
## [br]
## @api private
## [br]
func _fail_schema_migration(
	result: GFStorageReadResult,
	from_version: int,
	to_version: int
) -> GFStorageReadResult:
	var error_message: String = (
		"Missing migration chain: %d -> %d"
		% [from_version, to_version]
	)
	return _make_migration_failure(
		result,
		error_message,
		GFStorageReadResult.FailureKind.MIGRATION_FAILED
	)


## 将高于当前目标版本的读取转换为未来版本失败结果。
## [br]
## @api private
## [br]
func _fail_future_storage_version(
	result: GFStorageReadResult,
	from_version: int,
	to_version: int
) -> GFStorageReadResult:
	var error_message: String = (
		"Unsupported future storage version: %d > %d"
		% [from_version, to_version]
	)
	return _make_migration_failure(
		result,
		error_message,
		GFStorageReadResult.FailureKind.FUTURE_VERSION
	)


## 返回当前版本可达且不超过目标版本的已登记迁移目标。
## [br]
## @api private
## [br]
func _get_migration_targets(from_version: int, to_version: int) -> Array[int]:
	var result: Array[int] = []
	for entry: Dictionary in _migration_steps.values():
		if GFVariantData.get_option_int(
			entry,
			"from_version",
			0
		) != from_version:
			continue
		var candidate: int = GFVariantData.get_option_int(
			entry,
			"to_version",
			0
		)
		if (
			candidate <= from_version
			or candidate > to_version
			or result.has(candidate)
		):
			continue
		result.append(candidate)
	result.sort_custom(
		func(left: int, right: int) -> bool:
			return left > right
	)
	return result


## 将数组元素逐项转换为整数数组。
## [br]
## @api private
## [br]
func _to_int_array(values: Array) -> Array[int]:
	var result: Array[int] = []
	for value: Variant in values:
		result.append(GFVariantData.to_int(value))
	return result


## 按起止版本生成登记迁移步骤使用的键。
## [br]
## @api private
## [br]
func _make_migration_key(from_version: int, to_version: int) -> String:
	return (
		"%d>%d"
		% [from_version, to_version]
	)


## 构造包含错误信息、错误码和失败类别的读取失败结果。
## [br]
## @api private
## [br]
func _make_load_failure(
	error_message: String,
	error_code: Error,
	failure_kind: GFStorageReadResult.FailureKind = GFStorageReadResult.FailureKind.IO_FAILED
) -> GFStorageReadResult:
	return (
		GFStorageReadResult.new().configure_failure(
			error_message,
			error_code,
			{},
			GFStorageReadResult.IntegrityStatus.NOT_CHECKED,
			0,
			failure_kind
		)
	)


## 保留读取元数据和完整性状态并生成迁移失败结果。
## [br]
## @api private
## [br]
func _make_migration_failure(
	result: GFStorageReadResult,
	error_message: String,
	failure_kind: GFStorageReadResult.FailureKind
) -> GFStorageReadResult:
	if result == null:
		return _make_load_failure(
			error_message,
			ERR_INVALID_DATA,
			failure_kind
		)
	return (
		GFStorageReadResult.new().configure_failure(
			error_message,
			ERR_INVALID_DATA,
			result.metadata,
			result.integrity_status,
			result.document_schema_version,
			failure_kind
		)
	)


# --- 信号处理函数 ---

## 核对观察记录中的操作身份后完成物理结算观察，再按原记录标识释放文件锁，避免晚到完成通知解锁新任务。
## [br]
## @api private
func _on_async_operation_completed_for_observer(request_id: int) -> void:
	var observer_value: Variant = _async_observers.get(request_id)
	if not observer_value is Dictionary:
		return
	var observer: Dictionary = observer_value
	var operation: GFStorageAsyncOperation = _get_observer_operation(observer)
	if operation == null or operation.get_request_id() != request_id:
		return
	var record_id: int = GFVariantData.get_option_int(
		observer,
		"record_id",
		0
	)
	var file_key: String = GFVariantData.get_option_string(observer, "file_key")
	_finalize_async_observer_after_physical_settlement(operation)
	_release_async_file_lock_for_record(record_id, file_key)


# --- 内部类 ---

## 承载异步载荷递归校验过程中的计量与失败信息。
## [br]
## @api private
## [br]
class _ThreadPayloadValidationState:


	# --- 私有变量 ---

	## 已访问值的累计数，包含额外计入的键或打包项；失败报告保留超限时计数。
	## [br]
	## @api private
	var _visited_values: int = 0

	## 估算工作字节累计量；越界时可写为上限加一，不是实际编码长度。
	## [br]
	## @api private
	var _visited_bytes: int = 0

	## 入口规范化后的值数量预算，限制递归扫描规模。
	## [br]
	## @api private
	var _max_values: int = 0

	## 入口规范化后的估算字节预算，阻止超大文本或集合继续展开。
	## [br]
	## @api private
	var _max_bytes: int = 0

	## 最大递归深度，各子值访问时核对。
	## [br]
	## @api private
	var _max_depth: int = 0

	## 当前递归路径上的容器引用，用于发现环；离开时移除，允许跨分支共享。
	## [br]
	## @api private
	var _active_collections: Array = []

	## 首个失败类型；非空后后续递归立即停止。
	## [br]
	## @api private
	var _failure_kind: String = ""

	## 首个失败位置的可读路径，供报告展示。
	## [br]
	## @api private
	var _failure_path: String = ""

	## 失败位置的结构化路径副本，保留键或下标供机器定位。
	## [br]
	## @api private
	var _failure_path_segments: Array[Dictionary] = []

	## 失败值的 Variant 类型枚举；无失败时保持 TYPE_NIL。
	## [br]
	## @api private
	var _variant_type: int = TYPE_NIL

	## 失败值的可读类型名，与类型枚举同时记录。
	## [br]
	## @api private
	var _variant_type_name: String = ""


## 为 Storage 根目录和逻辑相对路径提供规范化与校验。
## [br]
## @api private
## [br]
class _StoragePathPolicy:


	# --- 私有变量 ---

	## 提供当前设置与路径解析的工具引用；dispose 清空以解除相互持有。
	## [br]
	## @api private
	var _owner: Object


	# --- Godot 生命周期方法 ---

	## 绑定工具对象，后续解析读取其当前配置。
	## [br]
	## @api private
	func _init(p_owner: Object) -> void:
		_owner = p_owner


	# --- 私有/辅助方法 ---

	## 清空工具引用；随后不应再请求依赖 owner 的解析。
	## [br]
	## @api private
	func _dispose() -> void:
		_owner = null


	## 通过 NodePath 读取工具属性；owner 已解除时返回 null。
	## [br]
	## @api private
	func _get_owner_property(property_name: String) -> Variant:
		if _owner == null:
			return null
		return _owner.get_indexed(NodePath(property_name))


	## 把属性转换为文本，null 使用回退值；显式支持 StringName 与 NodePath。
	## [br]
	## @api private
	func _get_string_property(property_name: String, fallback: String = "") -> String:
		var value: Variant = _get_owner_property(property_name)
		if value is String:
			return value
		if value is StringName:
			var string_name_value: StringName = value
			return String(string_name_value)
		if value is NodePath:
			var node_path_value: NodePath = value
			return String(node_path_value)
		if value == null:
			return fallback
		return str(value)


	## 以当前 save_dir_name 构造 user:// 下的可移植存储根；配置无效时报错并返回空串。
	## [br]
	## @api private
	func _get_save_base_path() -> String:
		var save_dir_name: String = _get_string_property("save_dir_name")
		var storage_root_path: String = GFStorageFamilyStore.make_storage_root_path_for_framework(save_dir_name)
		if storage_root_path.is_empty():
			push_error("[GFStorageUtility][storage_utility.root_profile_invalid] save_dir_name must satisfy the portable logical directory profile.")
		return storage_root_path


	## 统一为正斜杠后按 Godot 规则判断绝对路径。
	## [br]
	## @api private
	func _is_absolute_storage_path(path: String) -> bool:
		return path.replace("\\", "/").is_absolute_path()


	## 检测控制字符、DEL 和跨平台禁用字符；不在此解析路径段。
	## [br]
	## @api private
	func _has_invalid_storage_root_character(path: String) -> bool:
		const FORBIDDEN_CHARACTERS: String = "<>:\"|?*"
		for index: int in range(path.length()):
			var codepoint: int = path.unicode_at(index)
			if codepoint < 32 or codepoint == 127:
				return true
			if FORBIDDEN_CHARACTERS.contains(String.chr(codepoint)):
				return true
		return false


	## 仅接受 user:// 或其下符合逻辑目录规则的根，不接纳任意绝对目录。
	## [br]
	## @api private
	func _is_valid_frozen_storage_root_path(storage_root_path: String) -> bool:
		if storage_root_path == "user://":
			return true
		if not storage_root_path.begins_with("user://"):
			return false
		var relative_root: String = storage_root_path.trim_prefix("user://")
		return GFStorageFamilyStore.is_valid_logical_directory_path_for_framework(relative_root)


	## 只接纳合法内部相对路径或逻辑文件名，再委托 owner 解析当前 family 路径。
	## [br]
	## @api private
	func _get_full_path(file_name: String) -> String:
		if (not GFStorageFamilyStore.is_valid_private_relative_path_for_framework(file_name) and not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(file_name)):
			return ""
		var resolved: Variant = _owner.call("_resolve_internal_storage_path", file_name)
		return GFVariantData.to_text(resolved)


	## 验证目录名后拼接当前根；空目录返回根，user:// 用显式连接保留协议。
	## [br]
	## @api private
	func _get_full_directory_path_from_normalized(directory_name: String) -> String:
		if not GFStorageFamilyStore.is_valid_logical_directory_path_for_framework(directory_name):
			return ""
		var storage_root_path: String = _get_save_base_path()
		if storage_root_path.is_empty() or directory_name.is_empty():
			return storage_root_path
		if storage_root_path == "user://":
			return "user://" + directory_name
		return storage_root_path.path_join(directory_name)


	## 合法目录原样保留；非法输入返回固定哨兵供后续拒绝，不尝试修复。
	## [br]
	## @api private
	func _normalize_storage_directory_name(directory_name: String) -> String:
		if directory_name.is_empty():
			return ""
		return (directory_name if (GFStorageFamilyStore.is_valid_logical_directory_path_for_framework(directory_name)) else "_invalid_storage_directory")


	## 合法筛选原样保留；非法值转换为哨兵，避免变成空筛选而放行。
	## [br]
	## @api private
	func _normalize_extension_filter(extension_filter: String) -> String:
		return (extension_filter if (GFStorageFamilyStore.is_valid_extension_filter_for_framework(extension_filter)) else "_invalid_extension_filter")


	## 空筛选匹配全部，否则对扩展名做区分大小写的精确比较。
	## [br]
	## @api private
	func _file_matches_extension(file_name: String, extension_filter: String) -> bool:
		return extension_filter.is_empty() or file_name.get_extension() == extension_filter


	## 严格验证可移植逻辑文件路径；失败记录参数标签并返回空串，不做修复。
	## [br]
	## @api private
	func _sanitize_storage_relative_path(path: String, label: String) -> String:
		if not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(path):
			push_error("[GFStorageUtility][storage_utility.path_profile_invalid] %s does not satisfy the portable logical path profile." % label)
			return ""
		return path


	## 检测正斜杠路径开头或中间的父目录形式；完整分段检查另由 _contains_parent_segment 提供。
	## [br]
	## @api private
	func _is_parent_directory_path(path: String) -> bool:
		return (
			path == ".."
			or path.begins_with("../")
			or path.contains("/../")
		)


	## 统一分隔符后逐段拒绝精确的 ..，覆盖末尾父目录段。
	## [br]
	## @api private
	func _contains_parent_segment(path: String) -> bool:
		for segment: String in path.replace("\\", "/").split("/", true):
			if segment == "..":
				return true
		return false


	## 沿用严格路径验证，合法名称保持原值，不修正非法输入。
	## [br]
	## @api private
	func _canonicalize_file_name(path: String, label: String) -> String:
		return _sanitize_storage_relative_path(path, label)


	## 按逻辑文件路径规则判定，非法时记录带上下文标签的错误。
	## [br]
	## @api private
	func _is_safe_storage_path(path: String, label: String) -> bool:
		if GFStorageFamilyStore.is_valid_logical_file_path_for_framework(path):
			return true
		push_error("[GFStorageUtility][storage_utility.path_profile_invalid] %s does not satisfy the portable logical path profile." % label)
		return false


## 使用任务创建时冻结的 Storage 根路径解析目标文件。
## [br]
## @api private
## [br]
class _FrozenStoragePathPolicy extends _StoragePathPolicy:


	# --- 私有变量 ---

	## 任务创建时冻结的存储根；后续工具配置变化不改变任务归属。
	## [br]
	## @api private
	var _storage_root_path: String


	# --- Godot 生命周期方法 ---

	## 保存调用方冻结的根路径，不重新读取工具配置。
	## [br]
	## @api private
	func _init(storage_root_path: String) -> void:
		_storage_root_path = storage_root_path


	# --- 私有/辅助方法 ---

	## 返回任务固定根，覆盖基类对当前配置的读取。
	## [br]
	## @api private
	func _get_save_base_path() -> String:
		return _storage_root_path


	## 内部路径拼接冻结根，逻辑文件通过 family descriptor 取得 payload 路径，避免根漂移。
	## [br]
	## @api private
	func _get_full_path(file_name: String) -> String:
		if GFStorageFamilyStore.is_valid_private_relative_path_for_framework(file_name):
			return ("user://" + file_name if _storage_root_path == "user://" else _storage_root_path + "/" + file_name)
		var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(_storage_root_path, file_name)
		return GFVariantData.get_option_string(descriptor, "payload_path")


	## 按逻辑路径规则严格验证名称，冻结根不放宽相对路径约束。
	## [br]
	## @api private
	func _canonicalize_file_name(path: String, label: String) -> String:
		return _sanitize_storage_relative_path(path, label)


## 集中执行经过路径策略约束的文件读写和移动操作。
## [br]
## @api private
## [br]
class _StorageFileOps:


	# --- 私有变量 ---

	## 提供编码器和配置的工具引用，dispose 时清空。
	## [br]
	## @api private
	var _owner: Object

	## 共享路径策略，决定文件映射到当前根还是任务冻结根。
	## [br]
	## @api private
	var _path_policy: _StoragePathPolicy


	# --- Godot 生命周期方法 ---

	## 保存工具和路径策略引用，实际写入时再读取编码设置。
	## [br]
	## @api private
	func _init(p_owner: Object, p_path_policy: _StoragePathPolicy) -> void:
		_owner = p_owner
		_path_policy = p_path_policy


	# --- 私有/辅助方法 ---

	## 清空工具和策略引用，释放后不再接受文件操作。
	## [br]
	## @api private
	func _dispose() -> void:
		_owner = null
		_path_policy = null


	## 通过 NodePath 读取工具属性；owner 已解除时返回 null。
	## [br]
	## @api private
	func _get_owner_property(property_name: String) -> Variant:
		if _owner == null:
			return null
		return _owner.get_indexed(NodePath(property_name))


	## 布尔原样读取，整数按非零、浮点按非近零转换，其余使用回退值。
	## [br]
	## @api private
	func _get_bool_property(property_name: String, fallback: bool = false) -> bool:
		var value: Variant = _get_owner_property(property_name)
		if value is bool:
			return value
		if value is int:
			var int_value: int = value
			return int_value != 0
		if value is float:
			var float_value: float = value
			return not is_zero_approx(float_value)
		return fallback


	## 从工具取得编码器；类型不符时使用默认 GFStorageCodec。
	## [br]
	## @api private
	func _get_codec() -> GFStorageCodec:
		var codec_value: Variant = _owner.call("_get_codec")
		if codec_value is GFStorageCodec:
			return codec_value
		return GFStorageCodec.new()


	## 读取编码选项，类型不符时返回空字典；不复制有效字典。
	## [br]
	## @api private
	func _get_codec_options() -> Dictionary:
		var options_value: Variant = _owner.call("_get_codec_options")
		if options_value is Dictionary:
			return options_value
		return {}


	## 尽力删除文件，失败仅警告；需传播错误的事务步骤使用返回 Error 的版本。
	## [br]
	## @api private
	func _remove_absolute_if_exists(path: String) -> void:
		var remove_error: Error = _remove_absolute(path)
		if remove_error != OK:
			push_warning("[GFStorageUtility][storage_utility.file_remove_failed] Cannot remove file, error code: %s." % remove_error)


	## 文件不存在视为成功，否则透传绝对路径删除结果；不递归删除目录。
	## [br]
	## @api private
	func _remove_absolute(path: String) -> Error:
		if not FileAccess.file_exists(path):
			return OK
		return DirAccess.remove_absolute(path)


	## 确保父目录存在，空路径拒绝，user:// 根无需创建；只返回错误不记录日志。
	## [br]
	## @api private
	func _ensure_absolute_parent_directory(path: String) -> Error:
		if path.is_empty():
			return ERR_INVALID_PARAMETER
		var base_dir: String = path.get_base_dir()
		if base_dir.is_empty() or base_dir == "user://":
			return OK
		if DirAccess.dir_exists_absolute(base_dir):
			return OK
		return _IO_TRACE.mkdir(base_dir)


	## 确保写入父目录存在；创建失败记录路径与错误码并向上传递。
	## [br]
	## @api private
	func _ensure_parent_directory(path: String) -> Error:
		if path.is_empty():
			return ERR_INVALID_PARAMETER
		var base_dir: String = path.get_base_dir()
		if base_dir.is_empty() or base_dir == "user://":
			return OK
		if DirAccess.dir_exists_absolute(base_dir):
			return OK

		var error: Error = _IO_TRACE.mkdir(base_dir)
		if error != OK:
			push_error(
				"[GFStorageUtility][storage_utility.directory_create_failed] Cannot create directory: %s, error code: %s."
				% [base_dir, error]
			)
		return error


	## 直接覆写绝对目标，写后读取错误并关闭文件；不创建目录或执行路径策略。
	## [br]
	## @api private
	func _write_buffer_absolute(path: String, bytes: PackedByteArray) -> Error:
		if path.is_empty():
			return ERR_INVALID_PARAMETER
		var file: FileAccess = _IO_TRACE.open(path, FileAccess.WRITE)
		if file == null:
			return FileAccess.get_open_error()
		var error: Error = _IO_TRACE.write_buffer(file, bytes)
		file.close()
		return error


	## 写制表符缩进的明文 JSON；不经过存储编码器，也不创建父目录。
	## [br]
	## @api private
	func _write_plain_json_absolute(path: String, data: Dictionary) -> Error:
		if path.is_empty():
			return ERR_INVALID_PARAMETER
		var file: FileAccess = _IO_TRACE.open(path, FileAccess.WRITE)
		if file == null:
			return FileAccess.get_open_error()
		var error: Error = _IO_TRACE.write_string(
			file,
			JSON.stringify(data, "\t")
		)
		file.close()
		return error


	## 沿用忽略不存在、失败仅警告的绝对文件删除路径。
	## [br]
	## @api private
	func _remove_absolute_file_if_exists(path: String) -> void:
		_remove_absolute_if_exists(path)


	## 对已解析路径尽力删除，不再次当作逻辑文件名解析。
	## [br]
	## @api private
	func _remove_file_if_exists(path: String) -> void:
		_remove_absolute_if_exists(path)


	## 拒绝空路径和缺失源文件后执行重命名；目录准备与冲突处理由调用方负责。
	## [br]
	## @api private
	func _move_file(from_path: String, to_path: String) -> Error:
		if from_path.is_empty() or to_path.is_empty():
			return ERR_INVALID_PARAMETER
		if not FileAccess.file_exists(from_path):
			return ERR_FILE_NOT_FOUND
		return _IO_TRACE.rename(from_path, to_path)


	## 经当前编码器和两项预算预备字节后委托写入；预算或编码失败不打开目标。
	## [br]
	## @api private
	func _write_json(file_name: String, data: Dictionary) -> Error:
		var codec: GFStorageCodec = _get_codec()
		var codec_options: Dictionary = _get_codec_options()
		var prepared_write: Dictionary = GFStorageUtility._prepare_encoded_write(
			codec,
			data,
			codec_options
		)
		var encoding_error: Error = GFVariantData.get_option_int(
			prepared_write,
			"error",
			ERR_INVALID_DATA
		) as Error
		if encoding_error != OK:
			return encoding_error
		var bytes_value: Variant = prepared_write.get("bytes")
		if not bytes_value is PackedByteArray:
			return ERR_INVALID_DATA
		var bytes: PackedByteArray = bytes_value
		return _write_prepared_bytes(file_name, bytes)


	## 按策略定位并写入调用方预备的非空字节；不改变编码内容或预算快照。
	## [br]
	## @api private
	func _write_prepared_bytes(file_name: String, bytes: PackedByteArray) -> Error:
		var path: String = _path_policy._get_full_path(file_name)
		if path.is_empty():
			return ERR_INVALID_PARAMETER
		if bytes.is_empty():
			return ERR_INVALID_DATA
		var dir_error: Error = _ensure_parent_directory(path)
		if dir_error != OK:
			return dir_error
		var file: FileAccess = _IO_TRACE.open(path, FileAccess.WRITE)
		if file == null:
			push_error(
				"[GFStorageUtility][storage_utility.file_open_write_failed] Cannot open file for writing: %s, error code: %s."
				% [path, FileAccess.get_open_error()]
			)
			return FileAccess.get_open_error()

		var write_error: Error = _IO_TRACE.write_buffer(file, bytes)
		file.close()
		if write_error != OK:
			push_error(
				"[GFStorageUtility][storage_utility.file_write_failed] Cannot write file: %s, error code: %s."
				% [path, write_error]
			)
		return write_error


	## 按策略定位并创建父目录后写明文 JSON，供事务证据避开业务编码器。
	## [br]
	## @api private
	func _write_plain_json(file_name: String, data: Dictionary) -> Error:
		var path: String = _path_policy._get_full_path(file_name)
		if path.is_empty():
			return ERR_INVALID_PARAMETER
		var dir_error: Error = _ensure_parent_directory(path)
		if dir_error != OK:
			return dir_error
		var file: FileAccess = _IO_TRACE.open(path, FileAccess.WRITE)
		if file == null:
			push_error(
				"[GFStorageUtility][storage_utility.file_open_write_failed] Cannot open file for writing: %s, error code: %s."
				% [path, FileAccess.get_open_error()]
			)
			return FileAccess.get_open_error()

		var write_error: Error = _IO_TRACE.write_string(
			file,
			JSON.stringify(data, "\t")
		)
		file.close()
		if write_error != OK:
			push_error(
				"[GFStorageUtility][storage_utility.file_write_failed] Cannot write file: %s, error code: %s."
				% [path, write_error]
			)
		return write_error


## 为逻辑文件族执行事务标记、提交、回滚和恢复。
## [br]
## @api private
## [br]
class _StorageTransactionManager:


	# --- 私有变量 ---

	## 提供 revision 写入回调的工具引用；dispose 清空以解除协作关系。
	## [br]
	## @api private
	var _owner: Object

	## 事务成员路径的共享解析策略，可绑定当前根或冻结根。
	## [br]
	## @api private
	var _path_policy: _StoragePathPolicy

	## 执行文件移动、写入和删除的协作者；本类负责决定事务顺序。
	## [br]
	## @api private
	var _file_ops: _StorageFileOps

	## 验证 family 所有权及读取 revision incarnation 的协作者。
	## [br]
	## @api private
	var _family_store: GFStorageFamilyStore

	## 本管理器的递增事务序号；旧布局与时钟组合生成标识，revision 布局使用 UUID。
	## [br]
	## @api private
	var _next_transaction_id: int = 1


	# --- Godot 生命周期方法 ---

	## 绑定事务所需工具、路径、文件操作和 family store，不复制这些协作者。
	## [br]
	## @api private
	func _init(
		p_owner: Object,
		p_path_policy: _StoragePathPolicy,
		p_file_ops: _StorageFileOps,
		p_family_store: GFStorageFamilyStore
	) -> void:
		_owner = p_owner
		_path_policy = p_path_policy
		_file_ops = p_file_ops
		_family_store = p_family_store


	# --- 私有/辅助方法 ---

	## 清空全部协作者引用；不会在此自动提交、回滚或删除事务证据。
	## [br]
	## @api private
	func _dispose() -> void:
		_owner = null
		_path_policy = null
		_file_ops = null
		_family_store = null


	## 从同根 family descriptor 取得候选载荷相对路径，供写入提交前的新内容。
	## [br]
	## @api private
	func _get_temp_filename(file_name: String) -> String:
		return GFVariantData.get_option_string(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			"candidate_relative_path"
		)


	## 从 family descriptor 取得旧载荷备份相对路径，供提交失败恢复。
	## [br]
	## @api private
	func _get_backup_filename(file_name: String) -> String:
		return GFVariantData.get_option_string(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			"backup_relative_path"
		)


	## 取得正式 prepare 记录相对路径，表示一组文件原状态已被登记。
	## [br]
	## @api private
	func _get_transaction_filename(file_name: String) -> String:
		return GFVariantData.get_option_string(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			"transaction_relative_path"
		)


	## 取得 prepare 记录的暂存相对路径，写入验证后才提升为正式记录。
	## [br]
	## @api private
	func _get_transaction_pending_filename(file_name: String) -> String:
		return GFVariantData.get_option_string(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			"transaction_pending_relative_path"
		)


	## 取得正式 commit 证据相对路径，供全组提交判定与恢复使用。
	## [br]
	## @api private
	func _get_transaction_commit_filename(file_name: String) -> String:
		return GFVariantData.get_option_string(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			"transaction_commit_relative_path"
		)


	## 取得 commit 证据暂存相对路径，避免半写入的 JSON 被当作正式提交。
	## [br]
	## @api private
	func _get_transaction_commit_pending_filename(file_name: String) -> String:
		return GFVariantData.get_option_string(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			"transaction_commit_pending_relative_path"
		)


	## 仅在无备份和正式 commit 证据时清理候选与资源暂存，然后清理 prepare；疑似已推进提交的状态返回损坏而不盲删。
	## [br]
	## @api private
	func _cleanup_transaction_files(file_names: Array[String]) -> Error:
		file_names = _unique_file_names(file_names)
		for file_name: String in file_names:
			if (FileAccess.file_exists(_path_policy._get_full_path(_get_backup_filename(file_name))) or FileAccess.file_exists(_path_policy._get_full_path(_get_transaction_commit_filename(file_name)))):
				return ERR_FILE_CORRUPT
			for cleanup_path: String in [
				_path_policy._get_full_path(_get_temp_filename(file_name)),
				GFVariantData.get_option_string(
					GFStorageFamilyStore.make_family_descriptor_for_framework(
						_path_policy._get_save_base_path(),
						file_name
					),
					"resource_stage_path"
				),
			]:
				var cleanup_error: Error = _file_ops._remove_absolute(cleanup_path)
				if cleanup_error != OK:
					return cleanup_error
		return _cleanup_prepare_records(file_names)


	## 枚举已认领 family 并逐个触发目标恢复，遇到首个目录或事务错误即停止，不绕过损坏项。
	## [br]
	## @api private
	func _recover_all_catalog_transactions() -> Error:
		var descriptors_result: Dictionary = _family_store.list_claimed_family_descriptors_for_framework()
		var descriptors_error: Error = GFVariantData.get_option_int(
			descriptors_result,
			"error",
			OK
		) as Error
		if descriptors_error != OK:
			return descriptors_error
		for descriptor_value: Variant in GFVariantData.get_option_array(descriptors_result, "descriptors"):
			var descriptor: Dictionary = GFVariantData.as_dictionary(descriptor_value)
			var logical_path: String = GFVariantData.get_option_string(descriptor, "logical_path")
			var recovery_error: Error = _recover_transaction_file(logical_path)
			if recovery_error != OK:
				return recovery_error
		return OK


	## 对指定成员先协调 pending 并验证记录，再发现完整事务组恢复；未被组覆盖的成员随后单独恢复。
	## [br]
	## @api private
	func _recover_transaction_files(file_names: Array[String]) -> Error:
		file_names = _unique_file_names(file_names)
		var recovered_files: Dictionary = {}
		for file_name: String in file_names:
			var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			)
			var family_error: Error = _family_store.validate_family_for_framework(descriptor)
			if family_error == ERR_FILE_NOT_FOUND:
				continue
			if family_error != OK:
				return family_error
			var pending_error: Error = _reconcile_pending_records_for_file(file_name)
			if pending_error != OK:
				return pending_error
			var record_error: Error = _validate_final_transaction_records_for_file(file_name)
			if record_error != OK:
				return record_error
			var marker_read: Dictionary = _read_first_transaction_marker_result(file_name)
			var marker_error: Error = GFVariantData.get_option_int(
				marker_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if marker_error == ERR_FILE_NOT_FOUND:
				continue
			if marker_error != OK:
				return marker_error
			var marker: Dictionary = GFVariantData.get_option_dictionary(marker_read, "record")

			var transaction_files_result: Dictionary = _discover_transaction_marker_files(marker, file_name)
			var transaction_files_error: Error = GFVariantData.get_option_int(
				transaction_files_result,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if transaction_files_error != OK:
				return transaction_files_error
			var transaction_files: Array[String] = []
			transaction_files.assign(GFVariantData.get_option_array(transaction_files_result, "files"))
			var recovery_error: Error = _recover_transaction_group(transaction_files)
			if recovery_error != OK:
				return recovery_error
			for transaction_file_name: String in transaction_files:
				recovered_files[transaction_file_name] = true

		for file_name: String in file_names:
			if not recovered_files.has(file_name):
				var recovery_error: Error = _recover_transaction_file(file_name)
				if recovery_error != OK:
					return recovery_error
		return OK


	## 逐项证明传入的冻结载荷、候选、备份及两类标记路径与当前策略一致，再恢复该文件所属事务。
	## [br]
	## @api private
	func _recover_frozen_file_family(
		file_name: String,
		final_path: String,
		temp_path: String,
		backup_path: String,
		transaction_path: String,
		transaction_commit_path: String
	) -> Error:
		if (
			_path_policy._get_full_path(file_name) != final_path
			or _path_policy._get_full_path(_get_temp_filename(file_name)) != temp_path
			or _path_policy._get_full_path(_get_backup_filename(file_name)) != backup_path
			or _path_policy._get_full_path(_get_transaction_filename(file_name)) != transaction_path
			or _path_policy._get_full_path(_get_transaction_commit_filename(file_name)) != transaction_commit_path
		):
			return ERR_INVALID_PARAMETER
		return _recover_transaction_file(file_name)


	## 验证显式路径与策略解析一致后，仅按单成员事务组恢复；不把任意绝对路径当作恢复授权。
	## [br]
	## @api private
	func _recover_single_file_family(
		file_name: String,
		final_path: String,
		temp_path: String,
		backup_path: String,
		transaction_path: String
	) -> Error:
		if (
			_path_policy._get_full_path(file_name) != final_path
			or _path_policy._get_full_path(_get_temp_filename(file_name)) != temp_path
			or _path_policy._get_full_path(_get_backup_filename(file_name)) != backup_path
			or _path_policy._get_full_path(_get_transaction_filename(file_name)) != transaction_path
		):
			return ERR_INVALID_PARAMETER
		return _recover_transaction_group([file_name])


	## 按排序去重的成员集验证 family、pending 与证据一致性，再根据完整 commit、prepare 或已完成清理状态选择收尾或回滚。
	## 证据不全且不能证明终态时返回损坏，保留文件供后续诊断。
	## [br]
	## @api private
	func _recover_transaction_group(file_names: Array[String]) -> Error:
		file_names = _unique_file_names(file_names)
		file_names.sort()
		if file_names.is_empty():
			return ERR_INVALID_PARAMETER
		for file_name: String in file_names:
			var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			)
			var family_error: Error = _family_store.validate_family_for_framework(descriptor)
			if family_error != OK:
				return family_error
			var pending_error: Error = _reconcile_pending_records_for_file(file_name)
			if pending_error != OK:
				return pending_error
			var record_error: Error = _validate_final_transaction_records_for_file(file_name)
			if record_error != OK:
				return record_error

		var transaction_reference_read: Dictionary = _find_transaction_reference(file_names)
		var transaction_reference_error: Error = GFVariantData.get_option_int(
			transaction_reference_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if transaction_reference_error == ERR_FILE_NOT_FOUND:
			return _validate_stable_group_without_evidence(file_names)
		if transaction_reference_error != OK:
			return transaction_reference_error
		var transaction_reference: Dictionary = GFVariantData.get_option_dictionary(transaction_reference_read, "record")
		if (
			_get_transaction_marker_files(
				transaction_reference,
				GFVariantData.get_option_string(
					GFVariantData.get_option_dictionary(transaction_reference, "owner"),
					"logical_path"
				),
				file_names
			)
			!= file_names
		):
			return ERR_FILE_CORRUPT

		var prepare_count: int = 0
		var commit_count: int = 0
		for file_name: String in file_names:
			var prepare_read: Dictionary = _read_transaction_marker_result(file_name)
			var prepare_error: Error = GFVariantData.get_option_int(
				prepare_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if prepare_error == OK:
				var prepare: Dictionary = GFVariantData.get_option_dictionary(prepare_read, "record")
				if not _markers_share_snapshot(
					transaction_reference,
					prepare,
					file_name,
					false
				):
					return ERR_FILE_CORRUPT
				prepare_count += 1
			elif prepare_error != ERR_FILE_NOT_FOUND:
				return prepare_error
			var commit_read: Dictionary = _read_transaction_commit_marker_result(file_name)
			var commit_error: Error = GFVariantData.get_option_int(
				commit_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if commit_error == OK:
				var commit: Dictionary = GFVariantData.get_option_dictionary(commit_read, "record")
				if not _markers_share_snapshot(
					transaction_reference,
					commit,
					file_name,
					true
				):
					return ERR_FILE_CORRUPT
				commit_count += 1
			elif commit_error != ERR_FILE_NOT_FOUND:
				return commit_error

		if commit_count == file_names.size():
			return _finalize_committed_group(file_names)
		if commit_count > 0:
			if prepare_count == file_names.size():
				return _rollback_group_from_record(file_names, transaction_reference)
			if (prepare_count == 0 and _group_matches_committed_cleanup(file_names, transaction_reference)):
				return _finalize_committed_group(file_names)
			return ERR_FILE_CORRUPT
		if prepare_count == file_names.size():
			return _rollback_group_from_record(file_names, transaction_reference)
		if (prepare_count > 0 and _group_matches_rolled_back_state(file_names, transaction_reference)):
			return _cleanup_prepare_records(file_names)
		return ERR_FILE_CORRUPT


	## 先协调该成员的 pending 与正式记录；有证据则发现整组恢复，无证据则验证稳定单文件状态。
	## [br]
	## @api private
	func _recover_transaction_file(file_name: String) -> Error:
		var pending_error: Error = _reconcile_pending_records_for_file(file_name)
		if pending_error != OK:
			return pending_error
		var record_error: Error = _validate_final_transaction_records_for_file(file_name)
		if record_error != OK:
			return record_error
		var marker_read: Dictionary = _read_first_transaction_marker_result(file_name)
		var marker_error: Error = GFVariantData.get_option_int(
			marker_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if marker_error == ERR_FILE_NOT_FOUND:
			return _validate_stable_group_without_evidence([file_name])
		if marker_error != OK:
			return marker_error
		var marker: Dictionary = GFVariantData.get_option_dictionary(marker_read, "record")
		var transaction_files_result: Dictionary = _discover_transaction_marker_files(marker, file_name)
		var transaction_files_error: Error = GFVariantData.get_option_int(
			transaction_files_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if transaction_files_error != OK:
			return transaction_files_error
		var transaction_files: Array[String] = []
		transaction_files.assign(GFVariantData.get_option_array(transaction_files_result, "files"))
		return _recover_transaction_group(transaction_files)


	## 验证 prepare/commit 暂存记录后提升或删除同内容旧暂存；与正式记录冲突则保留并报错。
	## commit 暂存没有 prepare 依据时拒绝提升，重命名失败后只接纳内容一致的正式记录。
	## [br]
	## @api private
	func _reconcile_pending_records_for_file(file_name: String) -> Error:
		for committed: bool in [false, true]:
			var final_path: String = _path_policy._get_full_path((_get_transaction_commit_filename(file_name) if committed else _get_transaction_filename(file_name)))
			var pending_path: String = _path_policy._get_full_path((_get_transaction_commit_pending_filename(file_name) if committed else _get_transaction_pending_filename(file_name)))
			if not FileAccess.file_exists(pending_path):
				continue
			var pending_read: Dictionary = _read_transaction_marker_result_absolute(pending_path)
			var pending_error: Error = GFVariantData.get_option_int(
				pending_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if pending_error != OK:
				return pending_error
			var pending: Dictionary = GFVariantData.get_option_dictionary(pending_read, "record")
			if (not _is_valid_marker_for_member(pending, file_name) or GFVariantData.get_option_bool(pending, "committed") != committed):
				return ERR_FILE_CORRUPT
			if FileAccess.file_exists(final_path):
				var final_read: Dictionary = _read_transaction_marker_result_absolute(final_path)
				var final_error: Error = GFVariantData.get_option_int(
					final_read,
					"error",
					ERR_FILE_CORRUPT
				) as Error
				if final_error != OK:
					return final_error
				var final_record: Dictionary = GFVariantData.get_option_dictionary(final_read, "record")
				if not _transaction_records_match(final_record, pending):
					return ERR_FILE_CORRUPT
				var remove_stale_pending: Error = _file_ops._remove_absolute(pending_path)
				if remove_stale_pending != OK:
					return remove_stale_pending
				continue
			if (committed and not (FileAccess.file_exists(_path_policy._get_full_path(_get_transaction_filename(file_name))))):
				return ERR_FILE_CORRUPT
			var promote_error: Error = _IO_TRACE.rename(pending_path, final_path)
			if promote_error != OK:
				if not FileAccess.file_exists(final_path):
					return promote_error
				var promoted_read: Dictionary = _read_transaction_marker_result_absolute(final_path)
				var promoted_error: Error = GFVariantData.get_option_int(
					promoted_read,
					"error",
					ERR_FILE_CORRUPT
				) as Error
				if promoted_error != OK:
					return promoted_error
				var promoted: Dictionary = GFVariantData.get_option_dictionary(promoted_read, "record")
				if not _transaction_records_match(pending, promoted):
					return ERR_FILE_CORRUPT
				var remove_raced_pending: Error = _file_ops._remove_absolute(pending_path)
				if remove_raced_pending != OK:
					return remove_raced_pending
		return OK


	## 检查存在的正式记录是否属于该成员及对应 prepare/commit 类型；不存在不算错误，组完整性另查。
	## [br]
	## @api private
	func _validate_final_transaction_records_for_file(file_name: String) -> Error:
		for committed: bool in [false, true]:
			var record_path: String = _path_policy._get_full_path((_get_transaction_commit_filename(file_name) if committed else _get_transaction_filename(file_name)))
			if not FileAccess.file_exists(record_path):
				continue
			var record_read: Dictionary = _read_transaction_marker_result_absolute(record_path)
			var read_error: Error = GFVariantData.get_option_int(
				record_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if read_error != OK:
				return read_error
			var record: Dictionary = GFVariantData.get_option_dictionary(record_read, "record")
			if (not _is_valid_marker_for_member(record, file_name) or GFVariantData.get_option_bool(record, "committed") != committed):
				return ERR_FILE_CORRUPT
		return OK


	## 按成员顺序优先读取 prepare、再读 commit；只有不存在才继续搜索，遇到损坏立即返回该错误。
	## [br]
	## @api private
	func _find_transaction_reference(file_names: Array[String]) -> Dictionary:
		for file_name: String in file_names:
			var prepare_read: Dictionary = _read_transaction_marker_result(file_name)
			var prepare_error: Error = GFVariantData.get_option_int(
				prepare_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if prepare_error == OK:
				return prepare_read
			if prepare_error != ERR_FILE_NOT_FOUND:
				return prepare_read
			var commit_read: Dictionary = _read_transaction_commit_marker_result(file_name)
			var commit_error: Error = GFVariantData.get_option_int(
				commit_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if commit_error != ERR_FILE_NOT_FOUND:
				return commit_read
		return { "error": int(ERR_FILE_NOT_FOUND), "record": {} }


	## 无事务证据时拒绝残留候选或备份，清理资源暂存并检查 revision 状态；不凭无标记就假定载荷可用。
	## [br]
	## @api private
	func _validate_stable_group_without_evidence(file_names: Array[String]) -> Error:
		for file_name: String in file_names:
			for sidecar_path: String in [_path_policy._get_full_path(_get_temp_filename(file_name)), _path_policy._get_full_path(_get_backup_filename(file_name)),]:
				if FileAccess.file_exists(sidecar_path):
					return ERR_FILE_CORRUPT
			var resource_stage_path: String = GFVariantData.get_option_string(
				GFStorageFamilyStore.make_family_descriptor_for_framework(
					_path_policy._get_save_base_path(),
					file_name
				),
				"resource_stage_path"
			)
			var cleanup_error: Error = _file_ops._remove_absolute(resource_stage_path)
			if cleanup_error != OK:
				return cleanup_error
			var revision: GFStorageRevisionResult = GFStorageRevisionStore.read_for_framework(_revision_context(file_name))
			if (
				revision.get_status()
				not in [
					GFStorageRevisionResult.Status.AVAILABLE,
					GFStorageRevisionResult.Status.NOT_FOUND,
					GFStorageRevisionResult.Status.UNSUPPORTED,
				]
			):
				return revision.get_error_code()
		return OK


	## 证明各成员正式载荷存在、候选及备份已消失，且 revision 与事务标识一致，用于识别提交清理的中断点。
	## [br]
	## @api private
	func _group_matches_committed_cleanup(file_names: Array[String], transaction_reference: Dictionary) -> bool:
		for file_name: String in file_names:
			if not FileAccess.file_exists(_path_policy._get_full_path(file_name)):
				return false
			if (FileAccess.file_exists(_path_policy._get_full_path(_get_temp_filename(file_name))) or FileAccess.file_exists(_path_policy._get_full_path(_get_backup_filename(file_name)))):
				return false
			if not (
				GFStorageRevisionStore.matches_for_framework(
					_revision_context(file_name),
					GFVariantData.get_option_string(transaction_reference, "transaction_id")
				)
			):
				return false
		return true


	## 核对正式文件存在性与原 had_final 一致，并要求无候选或备份；只证明文件布局，不比较旧内容哈希。
	## [br]
	## @api private
	func _group_matches_rolled_back_state(file_names: Array[String], transaction_reference: Dictionary) -> bool:
		for file_name: String in file_names:
			var final_exists: bool = FileAccess.file_exists(_path_policy._get_full_path(file_name))
			if final_exists != _get_marker_had_final(transaction_reference, file_name):
				return false
			if (FileAccess.file_exists(_path_policy._get_full_path(_get_temp_filename(file_name))) or FileAccess.file_exists(_path_policy._get_full_path(_get_backup_filename(file_name)))):
				return false
		return true


	## 先验证已提交载荷布局，再发布 revision，最后清理证据；前一步失败时保留后续证据不清理。
	## [br]
	## @api private
	func _finalize_committed_group(file_names: Array[String]) -> Error:
		var terminal_error: Error = _validate_committed_group_state(file_names)
		if terminal_error != OK:
			return terminal_error
		var revision_error: Error = _publish_committed_revisions(file_names)
		if revision_error != OK:
			return revision_error
		return _cleanup_committed_group_evidence(file_names)


	## 以当前策略根和 family store 的 incarnation 构造该逻辑文件的 revision 路径上下文。
	## [br]
	## @api private
	func _revision_context(file_name: String) -> Dictionary:
		return GFStorageRevisionStore.make_context_for_framework(
			GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			),
			_family_store.get_revision_incarnation_for_framework()
		)


	## 旧布局没有 incarnation 时跳过；否则从事务证据读取同一个 commit id，逐成员发布 revision，失败即保留证据返回。
	## [br]
	## @api private
	func _publish_committed_revisions(file_names: Array[String]) -> Error:
		if _family_store.get_revision_incarnation_for_framework().is_empty():
			return OK
		var reference_read: Dictionary = _find_transaction_reference(file_names)
		if GFVariantData.get_option_int(
			reference_read,
			"error",
			ERR_FILE_CORRUPT
		) != OK:
			return ERR_FILE_CORRUPT
		var transaction_reference: Dictionary = GFVariantData.get_option_dictionary(reference_read, "record")
		var commit_id: String = GFVariantData.get_option_string(transaction_reference, "transaction_id")
		for file_name: String in file_names:
			var publish_error: Error = GFStorageRevisionStore.publish_for_framework(
				_revision_context(file_name),
				commit_id,
				Callable(_owner, "_write_plain_json_absolute")
			)
			if publish_error != OK:
				return publish_error
		return OK


	## 要求每个正式载荷已存在且候选已移走；备份允许残留，后续清理阶段负责删除。
	## [br]
	## @api private
	func _validate_committed_group_state(file_names: Array[String]) -> Error:
		for file_name: String in file_names:
			if not FileAccess.file_exists(_path_policy._get_full_path(file_name)):
				return ERR_FILE_CORRUPT
			if FileAccess.file_exists(_path_policy._get_full_path(_get_temp_filename(file_name))):
				return ERR_FILE_CORRUPT
		return OK


	## 先删备份和资源暂存，再删 prepare，最后删 commit，使中断清理仍保留可识别证据。
	## [br]
	## @api private
	func _cleanup_committed_group_evidence(file_names: Array[String]) -> Error:
		for file_name: String in file_names:
			for cleanup_path: String in [
				_path_policy._get_full_path(_get_backup_filename(file_name)),
				GFVariantData.get_option_string(
					GFStorageFamilyStore.make_family_descriptor_for_framework(
						_path_policy._get_save_base_path(),
						file_name
					),
					"resource_stage_path"
				),
			]:
				var cleanup_error: Error = _file_ops._remove_absolute(cleanup_path)
				if cleanup_error != OK:
					return cleanup_error
		var prepare_cleanup_error: Error = _cleanup_prepare_records(file_names)
		if prepare_cleanup_error != OK:
			return prepare_cleanup_error
		return _cleanup_commit_records(file_names)


	## 按 had_final 恢复备份或删除本次新增文件，同时清候选和资源暂存；验证回滚布局后先删 commit 再删 prepare。
	## [br]
	## @api private
	func _rollback_group_from_record(file_names: Array[String], transaction_reference: Dictionary) -> Error:
		for file_name: String in file_names:
			var final_path: String = _path_policy._get_full_path(file_name)
			var temp_path: String = _path_policy._get_full_path(_get_temp_filename(file_name))
			var backup_path: String = _path_policy._get_full_path(_get_backup_filename(file_name))
			var had_final: bool = _get_marker_had_final(transaction_reference, file_name)
			if had_final:
				if FileAccess.file_exists(backup_path):
					var remove_new_final: Error = _file_ops._remove_absolute(final_path)
					if remove_new_final != OK:
						return remove_new_final
					var restore_error: Error = _file_ops._move_file(backup_path, final_path)
					if restore_error != OK:
						return restore_error
				elif not FileAccess.file_exists(final_path):
					return ERR_FILE_CORRUPT
			else:
				if FileAccess.file_exists(backup_path):
					return ERR_FILE_CORRUPT
				var remove_new_file: Error = _file_ops._remove_absolute(final_path)
				if remove_new_file != OK:
					return remove_new_file
			var remove_candidate: Error = _file_ops._remove_absolute(temp_path)
			if remove_candidate != OK:
				return remove_candidate
			var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			)
			var remove_resource_stage: Error = _file_ops._remove_absolute(GFVariantData.get_option_string(descriptor, "resource_stage_path"))
			if remove_resource_stage != OK:
				return remove_resource_stage
		if not _group_matches_rolled_back_state(file_names, transaction_reference):
			return ERR_FILE_CORRUPT
		var commit_cleanup_error: Error = _cleanup_commit_records(file_names)
		if commit_cleanup_error != OK:
			return commit_cleanup_error
		return _cleanup_prepare_records(file_names)


	## 逐成员删除 prepare 暂存与正式记录，遇到首个错误停止；缺失记录按文件操作规则视为成功。
	## [br]
	## @api private
	func _cleanup_prepare_records(file_names: Array[String]) -> Error:
		for file_name: String in file_names:
			for path: String in [_path_policy._get_full_path(_get_transaction_pending_filename(file_name)), _path_policy._get_full_path(_get_transaction_filename(file_name)),]:
				var cleanup_error: Error = _file_ops._remove_absolute(path)
				if cleanup_error != OK:
					return cleanup_error
		return OK


	## 逐成员删除 commit 暂存与正式证据，遇到首个错误停止，供回滚或成功收尾调用。
	## [br]
	## @api private
	func _cleanup_commit_records(file_names: Array[String]) -> Error:
		for file_name: String in file_names:
			for path: String in [_path_policy._get_full_path(_get_transaction_commit_pending_filename(file_name)), _path_policy._get_full_path(_get_transaction_commit_filename(file_name)),]:
				var cleanup_error: Error = _file_ops._remove_absolute(path)
				if cleanup_error != OK:
					return cleanup_error
		return OK


	## 准备全组证据后先备份旧载荷、再提升候选、发布 commit 和 revision；中途文件错误尝试恢复并优先报告恢复失败。
	## revision 发布失败保留证据供重试；最终清理失败仅警告，载荷提交仍返回 OK。
	## [br]
	## @api private
	func _commit_transaction(file_names: Array[String], markers_prepared: bool = false) -> Error:
		file_names = _unique_file_names(file_names)
		file_names.sort()
		if file_names.is_empty():
			return ERR_INVALID_PARAMETER
		if markers_prepared:
			var prepared_error: Error = _validate_transaction_group(file_names)
			if prepared_error != OK:
				return prepared_error
		else:
			var marker_error: Error = _write_transaction_markers(file_names, false)
			if marker_error != OK:
				return marker_error

		for file_name: String in file_names:
			var backup_path: String = _path_policy._get_full_path(_get_backup_filename(file_name))
			var final_path: String = _path_policy._get_full_path(file_name)
			if FileAccess.file_exists(final_path):
				var backup_error: Error = _file_ops._move_file(final_path, backup_path)
				if backup_error != OK:
					var rollback_error: Error = _recover_transaction_group(file_names)
					return backup_error if rollback_error == OK else rollback_error

		for file_name: String in file_names:
			var temp_path: String = _path_policy._get_full_path(_get_temp_filename(file_name))
			var final_path: String = _path_policy._get_full_path(file_name)
			var commit_error: Error = _file_ops._move_file(temp_path, final_path)
			if commit_error != OK:
				var rollback_error: Error = _recover_transaction_group(file_names)
				return commit_error if rollback_error == OK else rollback_error

		var complete_marker_error: Error = _write_transaction_markers(file_names, true)
		if complete_marker_error != OK:
			var rollback_error: Error = _recover_transaction_group(file_names)
			return complete_marker_error if rollback_error == OK else rollback_error

		var terminal_error: Error = _validate_committed_group_state(file_names)
		if terminal_error != OK:
			return terminal_error
		var revision_error: Error = _publish_committed_revisions(file_names)
		if revision_error != OK:
			# payload 已提交；保留全组证据，下一次 target recovery 重试同一 token。
			return revision_error
		var cleanup_error: Error = _cleanup_committed_group_evidence(file_names)
		if cleanup_error != OK:
			push_warning("[GFStorageUtility][storage_utility.transaction_cleanup_pending] The transaction committed, but evidence cleanup has not completed, error code: %s." % cleanup_error)
		return OK


	## 以磁盘现存事务记录为回滚依据，忽略传入的旧状态字典；找不到证据视为损坏而不推断原布局。
	## [br]
	## @api private
	func _rollback_transaction(file_names: Array[String], _transaction_state: Dictionary) -> Error:
		file_names = _unique_file_names(file_names)
		file_names.sort()
		var transaction_reference_read: Dictionary = _find_transaction_reference(file_names)
		var transaction_reference_error: Error = GFVariantData.get_option_int(
			transaction_reference_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if transaction_reference_error != OK:
			return (ERR_FILE_CORRUPT if transaction_reference_error == ERR_FILE_NOT_FOUND else transaction_reference_error)
		var transaction_reference: Dictionary = GFVariantData.get_option_dictionary(transaction_reference_read, "record")
		return _rollback_group_from_record(file_names, transaction_reference)


	## prepare 捕获全组 had_final 并创建事务标识；commit 必须复用一致的 prepare 快照。
	## 逐成员通过暂存发布证据，prepare 发布失败时尝试撤销部分准备，返回原发布错误。
	## [br]
	## @api private
	func _write_transaction_markers(file_names: Array[String], committed: bool) -> Error:
		file_names = _unique_file_names(file_names)
		file_names.sort()
		if file_names.is_empty() or file_names.size() > GFStorageUtility._MAX_TRANSACTION_FILES:
			return ERR_INVALID_PARAMETER
		var transaction_id: String
		var had_final_by_file: Dictionary = {}
		if committed:
			var first_prepare_read: Dictionary = _read_transaction_marker_result(file_names[0])
			var first_prepare_error: Error = GFVariantData.get_option_int(
				first_prepare_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if first_prepare_error != OK:
				return (ERR_FILE_CORRUPT if first_prepare_error == ERR_FILE_NOT_FOUND else first_prepare_error)
			var first_prepare: Dictionary = GFVariantData.get_option_dictionary(first_prepare_read, "record")
			if not _is_valid_marker_for_member(
				first_prepare,
				file_names[0]
			):
				return ERR_FILE_CORRUPT
			transaction_id = GFVariantData.get_option_string(first_prepare, "transaction_id")
			for file_name: String in file_names:
				var prepare_read: Dictionary = _read_transaction_marker_result(file_name)
				var prepare_error: Error = GFVariantData.get_option_int(
					prepare_read,
					"error",
					ERR_FILE_CORRUPT
				) as Error
				if prepare_error != OK:
					return (ERR_FILE_CORRUPT if prepare_error == ERR_FILE_NOT_FOUND else prepare_error)
				var prepare_marker: Dictionary = GFVariantData.get_option_dictionary(prepare_read, "record")
				if not _markers_share_snapshot(
					first_prepare,
					prepare_marker,
					file_name,
					false
				):
					return ERR_FILE_CORRUPT
				had_final_by_file[file_name] = _get_marker_had_final(first_prepare, file_name)
		else:
			transaction_id = (
				"%d:%d"
				% [Time.get_ticks_usec(), _next_transaction_id]
				if _family_store.get_revision_incarnation_for_framework().is_empty()
				else GFUuid.generate_v4()
			)
			_next_transaction_id += 1
			for file_name: String in file_names:
				had_final_by_file[file_name] = FileAccess.file_exists(_path_policy._get_full_path(file_name))
		for file_name: String in file_names:
			var marker: Dictionary = GFStorageUtility._make_transaction_marker(
				file_names,
				file_name,
				transaction_id,
				committed,
				had_final_by_file
			)
			var marker_path: String = _path_policy._get_full_path((_get_transaction_commit_filename(file_name) if committed else _get_transaction_filename(file_name)))
			var pending_path: String = _path_policy._get_full_path((_get_transaction_commit_pending_filename(file_name) if committed else _get_transaction_pending_filename(file_name)))
			var error: Error = _publish_transaction_record(
				marker_path,
				pending_path,
				marker
			)
			if error != OK:
				if not committed:
					var _aborted: Error = _abort_partial_prepare(file_names, transaction_id)
				return error
		return OK


	## 读取 prepare 内容的便利包装，丢弃错误码；失败返回空记录，需区分错误的调用方使用 result 版本。
	## [br]
	## @api private
	func _read_transaction_marker(file_name: String) -> Dictionary:
		return GFVariantData.get_option_dictionary(
			_read_transaction_marker_result(file_name),
			"record"
		)


	## 读取 commit 内容的便利包装；缺失或失败以空记录表示，不携带错误原因。
	## [br]
	## @api private
	func _read_transaction_commit_marker(file_name: String) -> Dictionary:
		return GFVariantData.get_option_dictionary(
			_read_transaction_commit_marker_result(file_name),
			"record"
		)


	## 经路径策略定位 prepare 并返回保留读取错误码的结果。
	## [br]
	## @api private
	func _read_transaction_marker_result(file_name: String) -> Dictionary:
		var path: String = _path_policy._get_full_path(_get_transaction_filename(file_name))
		return _read_transaction_marker_result_absolute(path)


	## 经路径策略定位 commit 证据并返回保留读取错误码的结果。
	## [br]
	## @api private
	func _read_transaction_commit_marker_result(file_name: String) -> Dictionary:
		var path: String = _path_policy._get_full_path(_get_transaction_commit_filename(file_name))
		return _read_transaction_marker_result_absolute(path)


	## 优先读取 prepare；只有确实不存在时才回退 commit，不以 commit 掩盖损坏的 prepare。
	## [br]
	## @api private
	func _read_first_transaction_marker_result(file_name: String) -> Dictionary:
		var prepare_read: Dictionary = _read_transaction_marker_result(file_name)
		var prepare_error: Error = GFVariantData.get_option_int(
			prepare_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if prepare_error != ERR_FILE_NOT_FOUND:
			return prepare_read
		return _read_transaction_commit_marker_result(file_name)


	## 先验证记录归属，再写并回读暂存，最后重命名发布；已存在正式记录只有内容一致才可复用。
	## 发布重命名失败但正式内容一致时视为成功，残留暂存删除失败不覆盖成功结果。
	## [br]
	## @api private
	func _publish_transaction_record(
		path: String,
		pending_path: String,
		record: Dictionary
	) -> Error:
		var owner: Dictionary = GFVariantData.get_option_dictionary(record, "owner")
		var owner_file_name: String = GFVariantData.get_option_string(owner, "logical_path")
		if not _is_valid_marker_for_member(record, owner_file_name):
			return ERR_INVALID_DATA
		if FileAccess.file_exists(path):
			return _match_transaction_record_at_path(record, path)
		if FileAccess.file_exists(pending_path):
			var pending_match_error: Error = _match_transaction_record_at_path(record, pending_path)
			if pending_match_error != OK:
				return pending_match_error
		else:
			var write_error: Error = _file_ops._write_plain_json_absolute(pending_path, record)
			if write_error != OK:
				return write_error
			var written_match_error: Error = _match_transaction_record_at_path(record, pending_path)
			if written_match_error != OK:
				return written_match_error
		var publish_error: Error = _IO_TRACE.rename(pending_path, path)
		if publish_error == OK:
			return OK
		if not FileAccess.file_exists(path):
			return publish_error
		var published_match_error: Error = _match_transaction_record_at_path(record, path)
		if published_match_error != OK:
			return published_match_error
		var _pending_cleanup_error: Error = _file_ops._remove_absolute(pending_path)
		return OK


	## 仅在无候选、备份或 commit 时撤销部分 prepare；已有正式 prepare 必须属于目标事务，避免删去其他事务证据。
	## [br]
	## @api private
	func _abort_partial_prepare(file_names: Array[String], transaction_id: String) -> Error:
		for file_name: String in file_names:
			if (
				FileAccess.file_exists(_path_policy._get_full_path(_get_temp_filename(file_name)))
				or FileAccess.file_exists(_path_policy._get_full_path(_get_backup_filename(file_name)))
				or FileAccess.file_exists(_path_policy._get_full_path(_get_transaction_commit_filename(file_name)))
			):
				return ERR_FILE_CORRUPT
		for file_name: String in file_names:
			var prepare_path: String = _path_policy._get_full_path(_get_transaction_filename(file_name))
			if FileAccess.file_exists(prepare_path):
				var prepare_read: Dictionary = _read_transaction_marker_result_absolute(prepare_path)
				var prepare_error: Error = GFVariantData.get_option_int(
					prepare_read,
					"error",
					ERR_FILE_CORRUPT
				) as Error
				if prepare_error != OK:
					return prepare_error
				var prepare: Dictionary = GFVariantData.get_option_dictionary(prepare_read, "record")
				if GFVariantData.get_option_string(prepare, "transaction_id") != transaction_id:
					return ERR_FILE_CORRUPT
				var remove_prepare_error: Error = _file_ops._remove_absolute(prepare_path)
				if remove_prepare_error != OK:
					return remove_prepare_error
			var remove_pending_error: Error = _file_ops._remove_absolute(_path_policy._get_full_path(_get_transaction_pending_filename(file_name)))
			if remove_pending_error != OK:
				return remove_pending_error
		return OK


	## 两份记录均须对期望 owner 有效，再比较事务标识、提交状态、owner 与完整成员快照。
	## [br]
	## @api private
	func _transaction_records_match(expected: Dictionary, actual: Dictionary) -> bool:
		var expected_owner: Dictionary = GFVariantData.get_option_dictionary(expected, "owner")
		var owner_file_name: String = GFVariantData.get_option_string(expected_owner, "logical_path")
		if not _is_valid_marker_for_member(expected, owner_file_name):
			return false
		if not _is_valid_marker_for_member(actual, owner_file_name):
			return false
		return (
			(GFVariantData.get_option_string(expected, "transaction_id") == GFVariantData.get_option_string(actual, "transaction_id"))
			and (GFVariantData.get_option_bool(expected, "committed") == GFVariantData.get_option_bool(actual, "committed"))
			and (GFVariantData.get_option_dictionary(expected, "owner") == GFVariantData.get_option_dictionary(actual, "owner"))
			and GFVariantData.get_option_array(expected, "members") == GFVariantData.get_option_array(actual, "members")
		)


	## 验证候选记录归属及期望提交状态，再比较事务标识与成员快照；不同成员的 owner 可以不同。
	## [br]
	## @api private
	func _markers_share_snapshot(
		transaction_reference: Dictionary,
		candidate: Dictionary,
		candidate_owner: String,
		expected_committed: bool
	) -> bool:
		return (
			_is_valid_marker_for_member(candidate, candidate_owner)
			and GFVariantData.get_option_bool(candidate, "committed") == expected_committed
			and (GFVariantData.get_option_string(transaction_reference, "transaction_id") == GFVariantData.get_option_string(candidate, "transaction_id"))
			and (GFVariantData.get_option_array(transaction_reference, "members") == GFVariantData.get_option_array(candidate, "members"))
		)


	## 从成员快照读取指定逻辑文件原先是否存在；缺少成员时返回 false，调用方需先验证组完整性。
	## [br]
	## @api private
	func _get_marker_had_final(marker: Dictionary, file_name: String) -> bool:
		for member_value: Variant in GFVariantData.get_option_array(marker, "members"):
			var member: Dictionary = GFVariantData.as_dictionary(member_value)
			if GFVariantData.get_option_string(member, "logical_path") == file_name:
				return GFVariantData.get_option_bool(member, "had_final")
		return false


	## 读取磁盘记录并与期望快照比较；传播读取错误，内容不一致返回损坏。
	## [br]
	## @api private
	func _match_transaction_record_at_path(expected: Dictionary, path: String) -> Error:
		var read_result: Dictionary = _read_transaction_marker_result_absolute(path)
		var read_error: Error = GFVariantData.get_option_int(
			read_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if read_error != OK:
			return read_error
		return (
			OK
			if _transaction_records_match(
				expected,
				GFVariantData.get_option_dictionary(read_result, "record")
			)
			else ERR_FILE_CORRUPT
		)


	## 统一委托外层的受限事务记录读取器，保留错误码和记录结构。
	## [br]
	## @api private
	func _read_transaction_marker_result_absolute(path: String) -> Dictionary:
		return GFStorageUtility._read_transaction_record_result_absolute(path)


	## 绝对路径读取的内容包装；丢弃错误码，失败以空记录表示。
	## [br]
	## @api private
	func _read_transaction_marker_absolute(path: String) -> Dictionary:
		return GFVariantData.get_option_dictionary(
			_read_transaction_marker_result_absolute(path),
			"record"
		)


	## 验证记录属于指定成员后取出声明的排序成员；若提供非空允许集，则要求集合完全一致。
	## [br]
	## @api private
	func _get_transaction_marker_files(
		marker: Dictionary,
		fallback_file_name: String,
		allowed_file_names: Array[String] = []
	) -> Array[String]:
		fallback_file_name = _canonicalize_marker_file_name(fallback_file_name)
		if (fallback_file_name.is_empty() or not _is_valid_marker_for_member(marker, fallback_file_name)):
			return []
		var result: Array[String] = []
		for member_value: Variant in GFVariantData.get_option_array(marker, "members"):
			var member: Dictionary = GFVariantData.as_dictionary(member_value)
			result.append(GFVariantData.get_option_string(member, "logical_path"))
		var canonical_allowed_file_names: Array[String] = _unique_file_names(allowed_file_names)
		canonical_allowed_file_names.sort()
		if not canonical_allowed_file_names.is_empty() and result != canonical_allowed_file_names:
			return []
		return result


	## 取得声明成员后逐项验证 family 所有权；缺失或损坏成员转换为事务损坏，不恢复记录之外的路径。
	## [br]
	## @api private
	func _discover_transaction_marker_files(marker: Dictionary, fallback_file_name: String) -> Dictionary:
		var declared_files: Array[String] = _get_transaction_marker_files(marker, fallback_file_name)
		if declared_files.is_empty():
			return { "error": int(ERR_FILE_CORRUPT), "files": [] }
		for file_name: String in declared_files:
			var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			)
			var family_error: Error = _family_store.validate_family_for_framework(descriptor)
			if family_error != OK:
				return {
					"error": int((ERR_FILE_CORRUPT if family_error in [ERR_FILE_NOT_FOUND, ERR_FILE_CORRUPT] else family_error)),
					"files": [],
				}
		return { "error": int(OK), "files": declared_files }


	## 检查每个成员都有一致的 commit 快照；不在此发布 revision 或清理旁路文件。
	## [br]
	## @api private
	func _is_transaction_group_committed(file_names: Array[String]) -> bool:
		return _is_transaction_group_in_state(file_names, true)


	## 规范化成员集后逐项核对状态、完整成员快照和事务标识；检查 prepare 状态时还拒绝现存 commit。
	## [br]
	## @api private
	func _is_transaction_group_in_state(file_names: Array[String], committed: bool) -> bool:
		file_names = _unique_file_names(file_names)
		file_names.sort()
		if file_names.is_empty():
			return false
		var transaction_reference: Dictionary = {}
		for file_name: String in file_names:
			var marker: Dictionary = (_read_transaction_commit_marker(file_name) if committed else _read_transaction_marker(file_name))
			var marker_files: Array[String] = _get_transaction_marker_files(
				marker,
				file_name,
				file_names
			)
			if (
				marker.is_empty()
				or GFVariantData.get_option_bool(marker, "committed") != committed
				or marker_files != file_names
			):
				return false
			if transaction_reference.is_empty():
				transaction_reference = marker
			elif not _markers_share_snapshot(
				transaction_reference,
				marker,
				file_name,
				committed
			):
				return false
			if (not committed and (FileAccess.file_exists(_path_policy._get_full_path(_get_transaction_commit_filename(file_name))))):
				return false
		return true


	## 验证各 family 及完整一致的未提交 prepare 快照，供调用方声明已准备时使用；不执行恢复或写文件。
	## [br]
	## @api private
	func _validate_transaction_group(file_names: Array[String]) -> Error:
		file_names = _unique_file_names(file_names)
		file_names.sort()
		if file_names.is_empty():
			return ERR_INVALID_PARAMETER
		var transaction_reference: Dictionary = {}
		for file_name: String in file_names:
			var descriptor: Dictionary = GFStorageFamilyStore.make_family_descriptor_for_framework(
				_path_policy._get_save_base_path(),
				file_name
			)
			var family_error: Error = _family_store.validate_family_for_framework(descriptor)
			if family_error != OK:
				return family_error
			var marker_read: Dictionary = _read_transaction_marker_result(file_name)
			var marker_error: Error = GFVariantData.get_option_int(
				marker_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
			if marker_error != OK:
				return (ERR_FILE_CORRUPT if marker_error == ERR_FILE_NOT_FOUND else marker_error)
			var marker: Dictionary = GFVariantData.get_option_dictionary(marker_read, "record")
			if not _is_valid_marker_for_member(marker, file_name):
				return ERR_FILE_CORRUPT
			if GFVariantData.get_option_bool(marker, "committed"):
				return ERR_FILE_CORRUPT
			if _get_transaction_marker_files(
				marker,
				file_name,
				file_names
			) != file_names:
				return ERR_FILE_CORRUPT
			if transaction_reference.is_empty():
				transaction_reference = marker
			elif not _markers_share_snapshot(
				transaction_reference,
				marker,
				file_name,
				false
			):
				return ERR_FILE_CORRUPT
		return OK


	## 严格验证六字段事务记录、schema/版本、owner 和排序唯一的成员列表，要求 owner 在组内且数量受限。
	## 事务标识这里只要求非空文本，不把所有历史记录都限定为 UUID。
	## [br]
	## @api private
	func _is_valid_marker_for_member(marker: Dictionary, file_name: String) -> bool:
		if marker.size() != 6:
			return false
		var committed_value: Variant = marker.get("committed")
		if not committed_value is bool:
			return false
		var committed: bool = committed_value
		var schema_value: Variant = marker.get("schema")
		var transaction_id_value: Variant = marker.get("transaction_id")
		var expected_schema: String = (GFStorageUtility._TRANSACTION_COMMIT_SCHEMA if committed else GFStorageUtility._TRANSACTION_PREPARE_SCHEMA)
		if not schema_value is String or not transaction_id_value is String:
			return false
		var schema: String = schema_value
		var transaction_id: String = transaction_id_value
		if (
			schema != expected_schema
			or (
				GFVariantData.to_exact_int(
					marker.get("schema_version"),
					-1
				)
				!= GFStorageUtility._TRANSACTION_MARKER_SCHEMA_VERSION
			)
			or transaction_id.is_empty()
		):
			return false
		var owner_value: Variant = marker.get("owner")
		var members_value: Variant = marker.get("members")
		if not owner_value is Dictionary or not members_value is Array:
			return false
		var owner: Dictionary = GFVariantData.as_dictionary(owner_value)
		var owner_logical_path_value: Variant = owner.get("logical_path")
		var owner_family_id_value: Variant = owner.get("family_id")
		if (
			owner.size() != 2
			or not owner_logical_path_value is String
			or not owner_family_id_value is String
			or owner_logical_path_value != file_name
			or owner_family_id_value != GFStorageFamilyStore.make_family_id_for_framework(file_name)
		):
			return false
		var previous_file_name: String = ""
		var member_count: int = 0
		var has_owner: bool = false
		for member_value: Variant in GFVariantData.get_option_array(marker, "members"):
			var member: Dictionary = GFVariantData.as_dictionary(member_value)
			var member_logical_path_value: Variant = member.get("logical_path")
			var member_family_id_value: Variant = member.get("family_id")
			if not member_logical_path_value is String or not member_family_id_value is String:
				return false
			var member_file_name: String = member_logical_path_value
			if (
				member.size() != 3
				or not GFStorageFamilyStore.is_valid_logical_file_path_for_framework(member_file_name)
				or member_family_id_value != GFStorageFamilyStore.make_family_id_for_framework(member_file_name)
				or not member.get("had_final") is bool
				or (
					not previous_file_name.is_empty()
					and member_file_name <= previous_file_name
				)
			):
				return false
			previous_file_name = member_file_name
			member_count += 1
			has_owner = has_owner or member_file_name == file_name
		return (
			member_count > 0
			and member_count <= GFStorageUtility._MAX_TRANSACTION_FILES
			and has_owner
		)


	## 通过路径策略严格验证并去重，保留首次出现顺序；非法名称丢弃，调用方按需另行排序。
	## [br]
	## @api private
	func _unique_file_names(file_names: Array[String]) -> Array[String]:
		var result: Array[String] = []
		for raw_file_name: String in file_names:
			var file_name: String = _path_policy._canonicalize_file_name(raw_file_name, "file_name")
			if not file_name.is_empty() and not result.has(file_name):
				result.append(file_name)
		return result


	## 只保留合法的可移植逻辑文件路径，非法输入返回空串且不输出额外日志。
	## [br]
	## @api private
	func _canonicalize_marker_file_name(file_name: String) -> String:
		return (file_name if (GFStorageFamilyStore.is_valid_logical_file_path_for_framework(file_name)) else "")
