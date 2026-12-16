# GFHistoryTransfer: 单栈、双栈保存和恢复共用一个条目游标。提交资格由外层操作统一裁决。
# @api framework_internal
# @layer standard/utilities/history
extends "res://addons/gf/standard/command/gf_undo_capture_cursor.gd"


# --- 常量 ---

## 历史条目也需要保留容器身份，包含命令自己的外层字段。
## [br]
## @api private
const _ENTRY_CAPTURE = preload("res://addons/gf/standard/command/gf_undo_snapshot_capture.gd")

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

## 恢复成功前不对外暴露的撤销栈。
## [br]
## @api framework_internal
var undo: Array[GFUndoableCommand] = []

## 恢复成功前不对外暴露的重做栈。
## [br]
## @api framework_internal
var redo: Array[GFUndoableCommand] = []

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
	if not is_current():
		return 0
	if stage == &"entry":
		_start_entry()
		return 0
	if stage == &"build":
		_build_entry()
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
	if not restoring:
		var slot: int = 0
		for stack: int in _inputs.size():
			for index: int in _inputs[stack].size():
				var cmd: GFUndoableCommand = _inputs[stack][index]
				if _versions[slot] != GFUndoableCommand.snapshot_revision_for_framework(cmd):
					report["stack"] = "undo" if stack == 0 else "redo"
					report["index"] = index
					reject("source_changed")
					return false
				slot += 1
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


## 依赖注入后和最终提交前都要检查候选命令。
## [br]
## @api framework_internal
## [br]
## @param cmd: 尚未入栈的命令。
## [br]
## @return 是否有可用的撤销数据。
func ready(cmd: GFUndoableCommand) -> bool:
	if GFUndoableCommand.snapshot_ready_for_framework(cmd):
		return true
	reject("undo_not_ready")
	push_error("[GFCommandHistoryUtility][command_history_utility.history_undo_not_ready] Cannot restore history before undo data is ready.")
	return false


# --- 私有/辅助方法 ---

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
	report["stack"] = "undo" if _stack == 0 else "redo"
	report["index"] = _index
	var row: Variant = _inputs[_stack][_index]
	if not restoring:
		var cmd: GFUndoableCommand = row
		var _added: bool = _versions.append(GFUndoableCommand.snapshot_revision_for_framework(cmd))
		if not cmd.has_method("serialize"):
			_entry = cmd.capture_history_entry_for_framework(_ENTRY_LIMITS)
			stage = _entry.stage
			return
		row = cmd.call("serialize")
		if not is_current():
			return
	if not row is Dictionary:
		if restoring:
			push_error("[GFCommandHistoryUtility][command_history_utility.history_entry_type_invalid] %s failed: history entries must be Dictionary values." % _method())
		else:
			push_error("[GFCommandHistoryUtility][command_history_utility.serialization_type_invalid] A serialized command must return a Dictionary.")
		reject("entry_type_invalid")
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
	_inject.call(cmd)
	if not is_current():
		return
	if not ready(cmd):
		return
	var target: Array[GFUndoableCommand] = undo if _stack == 0 else redo
	target.append(cmd)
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
