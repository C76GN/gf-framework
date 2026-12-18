# GFHistoryTransfer: 单栈、双栈保存和恢复共用一个条目游标。提交资格由外层操作统一裁决。
# @api framework_internal
# @layer standard/utilities/history
extends "res://addons/gf/standard/command/gf_undo_capture_cursor.gd"


# --- 常量 ---

## 历史条目也需要保留容器身份，包含命令自己的外层字段。
## [br]
## @api private
const _ENTRY_CAPTURE = preload("res://addons/gf/standard/command/gf_undo_snapshot_capture.gd")

## 与架构预检共用回调签名规则。
## [br]
## @api private
const _ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 保存、恢复与整栈预检使用相同的纯数据准入规则。
## [br]
## @api private
const _DATA = preload("res://addons/gf/kernel/core/gf_data_value_capture.gd")

## 按条目限制复制成本，给已准入的快照留出外层字典和元数据的空间。
## [br]
## @api private
## [br]
## @schema _ENTRY_LIMITS: Maximum graph depth, visits and estimated bytes per serialized command.
const _ENTRY_LIMITS: Dictionary = {
	"max_depth": 256,
	"max_items": 1_000_000,
	"max_estimated_bytes": 64 * 1024 * 1024,
}


# --- 公共变量 ---

## 传输方向。
## [br]
## @api framework_internal
var restoring: bool = false

## 已交给历史栈或全局恢复凭证的条目由接收方管理。
## [br]
## @api framework_internal
var transferred: bool = false

## 恢复成功前不对外暴露的撤销栈。
## [br]
## @api framework_internal
var undo: Array[Entry] = []

## 恢复成功前不对外暴露的重做栈。
## [br]
## @api framework_internal
var redo: Array[Entry] = []

## 保持被替换的命令存活，直到操作发布终态、解锁并完成通知。
## [br]
## @api framework_internal
## [br]
## @schema retired: Old undo and redo command arrays, empty before publication.
var retired: Array[Array] = []


# --- 私有变量 ---

## 按撤销、重做顺序读取的来源。单栈只有一项。
## [br]
## @api private
## [br]
## @schema _inputs: One or two stacks of commands or serialized dictionaries.
var _inputs: Array[Array] = []

## 当前栈。
## [br]
## @api private
var _stack: int = 0

## 当前条目。
## [br]
## @api private
var _index: int = 0

## 项目提供的构建器。
## [br]
## @api private
var _builder: Callable

## 仅在构建器声明强类型字典时保存键值类型，随条目检查。
## [br]
## @api private
var _dictionary_types: PackedStringArray

## 历史是否仍为开始时的版本。
## [br]
## @api private
var _current: Callable

## 只在有效恢复中注入依赖。
## [br]
## @api private
var _inject: Callable

## 一个条目的预检、身份索引和复制进度。
## [br]
## @api private
var _entry: _ENTRY_CAPTURE

## 顺序记录已读取的命令版本。用户持有的命令引用可以绕过历史工具更新其快照。
## [br]
## @api private
var _versions: PackedInt64Array = PackedInt64Array()

## 尚未交付的撤销数据。
## [br]
## @api private
## [br]
## @schema _saved_undo: Isolated serialized commands.
var _saved_undo: Array[Dictionary] = []

## 尚未交付的重做数据。
## [br]
## @api private
## [br]
## @schema _saved_redo: Isolated serialized commands.
var _saved_redo: Array[Dictionary] = []


# --- Godot 生命周期方法 ---

## 不复制栈或访问命令。
## [br]
## @api private
func _init() -> void:
	stage = &"entry"
	report = {
		"ok": true,
		"error_kind": "",
		"error_path": "",
		"stack": "",
		"index": -1,
	}


# --- 框架内部方法 ---

## 逐条核对快照内共享引用，独立条目之间没有身份约束。外层结构和值由协调器核对。
## [br]
## @api framework_internal
## [br]
## @param actual: 重新导出的双栈。
## [br]
## @schema actual: Dictionary containing undo and redo arrays.
## [br]
## @param expected: 恢复目标或回滚基线。
## [br]
## @schema expected: Dictionary containing undo and redo arrays of the same lengths as actual.
## [br]
## @return 每条命令内部的容器引用关系是否一致。
static func entries_match(actual: Dictionary, expected: Dictionary) -> bool:
	for key: String in ["undo", "redo"]:
		var rows: Array = actual[key]
		var targets: Array = expected[key]
		for index: int in rows.size():
			if not _ACCESS.snapshots_equal(
				rows[index],
				targets[index]
			):
				return false
	return true


## 解包单栈或双栈。分步恢复在读取每个条目时再检查类型。
## [br]
## @api framework_internal
## [br]
## @param data: 数组或双栈字典。
## [br]
## @schema data: An array of entries or a dictionary containing undo and redo arrays.
## [br]
## @param full: 是否要求双栈。
## [br]
## @return 结构无效时返回空数组并记录失败。
## [br]
## @schema return: Ordered entry arrays for undo and optionally redo. Empty on invalid input.
func unpack(data: Variant, full: bool) -> Array[Array]:
	if not full and data is Array:
		return [data]
	if full and data is Dictionary:
		var saved: Dictionary = data
		var undo_entries: Variant = saved.get("undo")
		var redo_entries: Variant = saved.get("redo")
		if undo_entries is Array and redo_entries is Array:
			return [undo_entries, redo_entries]
	reject("invalid_stacks")
	return []


## 在架构写入首个 Model 前检查历史封装和每条命令的完整数据图，不复制条目或执行构建器。
## [br]
## @api framework_internal
## [br]
## @param data: 目标双栈。
## [br]
## @schema data: Dictionary containing undo and redo arrays.
## [br]
## @param capacity: 每个栈允许精确恢复的条目数，零表示无限制。
## [br]
## @param builder: 将要接收各条目的构建器。
## [br]
## @return 预检结果和首个无效条目的位置。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, stack and index.
func validate(
	data: Dictionary,
	capacity: int,
	builder: Callable
) -> Dictionary:
	_check_builder(builder)
	if not report["ok"]:
		return report
	# 全局恢复须逐字段回读，内置格式只能再现 undo 和 redo。独立导入保留原有行为。
	var stacks: Array[Array] = unpack(data, true)
	if data.size() != 2:
		reject("invalid_stacks")
		return report
	for stack: int in stacks.size():
		if capacity > 0 and stacks[stack].size() > capacity:
			_locate(stack, capacity)
			reject("history_capacity_exceeded")
			return report
		for index: int in stacks[stack].size():
			var row: Variant = stacks[stack][index]
			if not _check_entry(
				row,
				stack,
				index
			):
				return report
			if not _ACCESS.accepts_dictionary(row, _dictionary_types):
				_locate(stack, index)
				reject("builder_invalid")
				return report
			var checked: Dictionary = _DATA.check_storage(row, _ENTRY_LIMITS)
			if not checked["ok"]:
				_locate(stack, index)
				report.merge(checked, true)
				return report
	return report


## 只在所有前置条件满足后保留输入引用。
## [br]
## @api framework_internal
## [br]
## @param inputs: 单栈或双栈。
## [br]
## @schema inputs: Ordered arrays of commands or serialized entries.
## [br]
## @param current: 校验生命周期与版本。
## [br]
## @param builder: 恢复时使用的构建器。
## [br]
## @param inject: 注入依赖的历史服务方法。
func begin(
	inputs: Array[Array],
	current: Callable,
	builder: Callable = Callable(),
	inject: Callable = Callable()
) -> void:
	_inputs = inputs
	_current = current
	_builder = builder
	_inject = inject
	restoring = inject.is_valid()
	if restoring:
		_check_builder(builder)


## 返回条目内路径。
## [br]
## @api framework_internal
## [br]
## @return 当前路径。
func location() -> String:
	return _entry.location() if _entry != null else "$"


## 每次至多启动一项、推进一次图复制或构建一个命令。
## [br]
## @api framework_internal
## [br]
## @param available: 当前可用的工作量。
## [br]
## @return 额外比较次数。
func advance(available: int) -> int:
	assert(available > 0)
	if not is_current():
		return 0
	if stage == &"entry" or stage == &"build":
		# 这两个阶段必须转移或失败。动态调用中断当前函数时，不能重试同一条目。
		var previous: StringName = stage
		if previous == &"entry":
			_start_entry()
		else:
			_build_entry()
		if stage == previous:
			reject("callback_failed")
		return 0
	var extra: int = _entry.advance(available)
	if not _entry.report["ok"]:
		report.merge(_entry.report, true)
		push_error(
			"[GFCommandHistoryUtility][command_history_utility.history_entry_invalid] History entry capture failed: %s at %s."
			% [report["error_kind"], report["error_path"]]
		)
	elif _entry.stage != &"commit":
		stage = _entry.stage
	elif restoring:
		stage = &"build"
	else:
		var target: Array[Dictionary] = _saved_undo if _stack == 0 else _saved_redo
		target.append(_entry.result)
		_next_entry()
	return extra


## 检查项目回调前后和最终提交时的版本。
## [br]
## @api framework_internal
## [br]
## @return 每次失效均终止当前传输。
func is_current() -> bool:
	if not _current.is_valid() or not _current.call():
		reject("source_changed")
	return report["ok"]


## 在最终裁决通过后一次性交付已隔离的数据。
## [br]
## @api framework_internal
## [br]
## @return 已读取的全部命令仍指向同一快照时为 true。
func deliver() -> bool:
	var slot: int = 0
	for stack: int in _inputs.size():
		var commands: Array = _inputs[stack]
		if restoring:
			commands = undo if stack == 0 else redo
		for index: int in commands.size():
			var entry: Entry = commands[index]
			var cmd: GFUndoableCommand = entry.command
			if restoring and not _check_ready(
				cmd,
				stack,
				index
			):
				return false
			if _versions[slot] != GFUndoableCommand.snapshot_revision_for_framework(cmd):
				_locate(stack, index)
				reject("source_changed")
				return false
			slot += 1
	if not restoring:
		if _inputs.size() == 1:
			report["data"] = _saved_undo
		else:
			report["data"] = { "undo": _saved_undo, "redo": _saved_redo }
	report["stack"] = ""
	report["index"] = -1
	return true


## 不向失败结果写入候选数据。
## [br]
## @api framework_internal
## [br]
## @param kind: 稳定错误代码。
func reject(kind: String) -> void:
	if not report["ok"]:
		return
	report["ok"] = false
	report["error_kind"] = kind
	report["error_path"] = location()


# --- 私有/辅助方法 ---

## 首次读取和提交前复核共用同一条目定位。
## [br]
## @api private
func _locate(stack: int, index: int) -> void:
	report["stack"] = "undo" if stack == 0 else "redo"
	report["index"] = index


## 结构预检与实际传输必须接受相同的条目类型。
## [br]
## @api private
func _check_entry(
	row: Variant,
	stack: int,
	index: int
) -> bool:
	if row is Dictionary:
		return true
	_locate(stack, index)
	reject("entry_type_invalid")
	return false


## 依赖注入后和最终提交前都要检查候选命令。
## [br]
## @api private
func _check_ready(
	cmd: GFUndoableCommand,
	stack: int,
	index: int
) -> bool:
	if GFUndoableCommand.snapshot_ready_for_framework(cmd):
		return true
	_locate(stack, index)
	reject("undo_not_ready")
	push_error("[GFCommandHistoryUtility][command_history_utility.history_undo_not_ready] Cannot restore history before undo data is ready.")
	return false


## 预检与执行使用同一构建器协议，只有存储服务解释条目的编码。
## [br]
## @api private
func _check_builder(builder: Callable) -> void:
	var signature: Dictionary = _ACCESS.check_call(
		builder,
		[TYPE_DICTIONARY]
	)
	if not signature["ok"]:
		reject("builder_invalid")
	else:
		_dictionary_types = signature.get(
			"dictionary_types",
			PackedStringArray()
		)


## 先收集一条命令的数据，序列化器和构建器由项目保证单次调用开销可控。
## [br]
## @api private
func _start_entry() -> void:
	while _stack < _inputs.size() and _index >= _inputs[_stack].size():
		_stack += 1
		_index = 0
	if _stack == _inputs.size():
		stage = &"commit"
		return
	_locate(_stack, _index)
	var row: Variant = _inputs[_stack][_index]
	if not restoring:
		var entry: Entry = row
		var cmd: GFUndoableCommand = entry.command
		var _added: bool = _versions.append(GFUndoableCommand.snapshot_revision_for_framework(cmd))
		if not cmd.has_method("serialize"):
			_entry = entry.capture()
			stage = _entry.stage
			return
		var serializer: Callable = Callable(cmd, "serialize").bind(entry.context())
		var signature: Dictionary = _ACCESS.check_call(serializer, [])
		if not signature["ok"]:
			reject("serializer_invalid")
			return
		row = serializer.call()
		if not is_current():
			return
	if not _check_entry(
		row,
		_stack,
		_index
	):
		if restoring:
			push_error("[GFCommandHistoryUtility][command_history_utility.history_entry_type_invalid] %s failed: history entries must be Dictionary values." % _method())
		else:
			push_error("[GFCommandHistoryUtility][command_history_utility.serialization_type_invalid] A serialized command must return a Dictionary.")
		return
	if not _dictionary_types.is_empty() and not _ACCESS.accepts_dictionary(row, _dictionary_types):
		reject("builder_invalid")
		return
	_entry = _ENTRY_CAPTURE.new(row, _ENTRY_LIMITS)
	stage = _entry.stage


## 构建器只接触副本。构建及注入之后都要重新验证操作身份。
## [br]
## @api private
func _build_entry() -> void:
	if not _builder.is_valid():
		reject("builder_invalid")
		return
	var built: Variant = _builder.call(_entry.result)
	if not is_current():
		return
	if not built is GFUndoableCommand:
		push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] %s failed: builder did not return a GFUndoableCommand." % _method())
		reject("builder_result_invalid")
		return
	var cmd: GFUndoableCommand = built
	var pending: Entry = Entry.reserve(cmd)
	if pending == null:
		reject("command_running" if GFCommand.is_running_for_framework(cmd) else "instance_in_history")
		return
	# 注入也可能重入取消，必须先让清理逻辑能看到这次预留。
	var target: Array[Entry] = undo if _stack == 0 else redo
	target.append(pending)
	_inject.call(cmd)
	if not is_current():
		return
	if not _check_ready(
		cmd,
		_stack,
		_index
	):
		return
	pending.bind_snapshot()
	var _added: bool = _versions.append(GFUndoableCommand.snapshot_revision_for_framework(cmd))
	_next_entry()


## 完成当前条目并释放图索引。
## [br]
## @api private
func _next_entry() -> void:
	_index += 1
	_entry = null
	stage = &"entry"


## 保持原单栈、双栈错误消息中的方法名。
## [br]
## @api private
func _method() -> String:
	return "deserialize_history" if _inputs.size() == 1 else "deserialize_full_history"


# --- 内部类 ---

## 把已应用的那一次执行与当时的快照绑定。后续准备失败不能借用其他执行的数据。
## [br]
## @api framework_internal
class Entry extends GFUndoableCommand.HistoryOwnership:


	# --- 公共变量 ---

	## 当前条目保存的命令。
	## [br]
	## @api framework_internal
	var command: GFUndoableCommand


	# --- 私有变量 ---

	## 本条目独立保管已提交的撤销依据。
	## [br]
	## @api private
	var _payload: GFUndoableCommand.SnapshotData


	# --- Godot 生命周期方法 ---

	## 仅由 reserve() 创建，准入成功后才交付。
	## [br]
	## @api framework_internal
	## [br]
	## @param cmd: 本次提交独占的命令。
	func _init(cmd: GFUndoableCommand) -> void:
		command = cmd


	# --- 框架内部方法 ---

	## 在通知、注入和业务执行前预留。未入栈的条目销毁时自动解除占用。
	## [br]
	## @api framework_internal
	## [br]
	## @param cmd: 准备提交的命令。
	## [br]
	## @return 仅未被其他历史持有时创建候选条目。
	static func reserve(cmd: GFUndoableCommand) -> Entry:
		var entry: Entry = Entry.new(cmd)
		return entry if GFUndoableCommand.admit_for_framework(cmd, entry) else null


	## 手动记录或单条构建完成时绑定一次，空载荷也是已交付的状态。
	## [br]
	## @api framework_internal
	func bind_snapshot() -> void:
		_payload = command._snapshot


	## 为本次业务回调选择条目自己的已提交数据。
	## [br]
	## @api framework_internal
	## [br]
	## @return 可随异步操作持有的只读上下文。
	func context() -> GFUndoableCommand.HistoryContext:
		return GFUndoableCommand.HistoryContext.new(_payload)


	## 内置序列化直接从条目分步复制，避免同步复制整个快照。
	## [br]
	## @api framework_internal
	## [br]
	## @return 使用条目预算的捕获。
	func capture() -> _ENTRY_CAPTURE:
		return _ENTRY_CAPTURE.new(
			{ "snapshot": _payload.data if _payload != null else null },
			_ENTRY_LIMITS
		)


	## 只有撤销已执行条目时才能沿用当时仍有效的快照。重做必须具备下一次执行的方案。
	## [br]
	## @api framework_internal
	## [br]
	## @param undoing: 当前操作是否撤销已执行条目。
	## [br]
	## @return 是否可以进入业务回调。
	func ready(undoing: bool) -> bool:
		if undoing and _payload != null:
			return true
		return GFUndoableCommand.snapshot_ready_for_framework(command)


## 由调用方持有到结果钩子返回。版本留在框架侧，不交给业务回调。
## [br]
## @api framework_internal
class Invocation extends RefCounted:


	# --- 公共变量 ---

	## 本次调用的接收者。
	## [br]
	## @api framework_internal
	var command: GFUndoableCommand

	## 首次记录读取终态捕获。重做执行和结果钩子共用原条目的上下文。
	## [br]
	## @api framework_internal
	var context: GFUndoableCommand.HistoryContext


	# --- 私有变量 ---

	## 首次执行直接取终态，重做未重新捕获时沿用条目。
	## [br]
	## @api private
	var _revision: int

	## 公开通知前固定已隔离的数据句柄。
	## [br]
	## @api private
	var _payload: GFUndoableCommand.SnapshotData

	## 不允许后续捕获补救本次失败。
	## [br]
	## @api private
	var _ready: bool = false


	# --- Godot 生命周期方法 ---

	## 以注入完成后的版本为起点，执行期间没有新捕获则沿用原条目。
	## [br]
	## @api framework_internal
	## [br]
	## @param entry: 当前栈顶条目。
	## [br]
	## @param first_execution: 首次提交还没有已存条目。
	func _init(entry: Entry, first_execution: bool = false) -> void:
		command = entry.command
		context = null if first_execution else entry.context()
		_payload = entry._payload
		_revision = -1 if first_execution else GFUndoableCommand.snapshot_revision_for_framework(command)


	# --- 框架内部方法 ---

	## 在同步返回或完成凭证交付时固定撤销依据，不等下一帧。
	## [br]
	## @api framework_internal
	func capture_completion() -> void:
		_ready = GFUndoableCommand.snapshot_ready_for_framework(command)
		if _revision != GFUndoableCommand.snapshot_revision_for_framework(command):
			_payload = command._snapshot
		if _revision < 0:
			context = GFUndoableCommand.HistoryContext.new(_payload)


	## 仅钩子自身明确切换到自定义撤销时允许替换已固定的方案。
	## [br]
	## @api framework_internal
	## [br]
	## @param result: 本次执行的终态结果。
	## [br]
	## @schema result: Variant returned synchronously or normalized from the completion signal payload.
	## [br]
	## @return 钩子通过且本次撤销依据已就绪。
	func accepts(result: Variant) -> bool:
		var before: int = GFUndoableCommand.snapshot_revision_for_framework(command)
		var accepted: bool = command.should_record(result, context) if _revision < 0 else command.is_redo_successful(result, context)
		if before != GFUndoableCommand.snapshot_revision_for_framework(command) and command._snapshot == null:
			_payload = null
			_ready = true
		return accepted and _ready


	## 在操作和栈顶复核通过后提交已固定的方案。
	## [br]
	## @api framework_internal
	## [br]
	## @param entry: 该命令独占的历史条目。
	func commit(entry: Entry) -> void:
		entry._payload = _payload
