## GFSnapshotHistoryUtility: 通用快照历史与回滚工具。
##
## 管理一组有序快照，支持捕获、前后跳转、按 ID 恢复和调试快照。
## 默认会解包注入架构的显式捕获 Result，并仅在捕获成功时记录
## `get_global_snapshot()` 的 snapshot；恢复则仅在
## `restore_global_snapshot()` 的事务 Result 成功时移动历史位置。
## 也可以通过回调接入任意项目自定义状态。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFSnapshotHistoryUtility
extends GFUtility


# --- 信号 ---

## 捕获或推入快照后发出。
## [br]
## @api public
## [br]
## @param snapshot_id: 快照 ID。
## [br]
## @param metadata: 快照元数据副本。
## [br]
## @schema metadata: Dictionary[String, Variant] snapshot metadata copied from capture() or push_snapshot().
signal snapshot_recorded(snapshot_id: int, metadata: Dictionary)

## 恢复快照后发出。
## [br]
## @api public
## [br]
## @param snapshot_id: 快照 ID。
## [br]
## @param index: 恢复后的当前位置。
signal snapshot_restored(snapshot_id: int, index: int)

## 历史内容或当前位置变化后发出。
## [br]
## @api public
## [br]
## @param snapshot: 调试快照。
## [br]
## @schema snapshot: Dictionary produced by get_debug_snapshot().
signal history_changed(snapshot: Dictionary)


# --- 常量 ---

## 已验证快照的容器复制工具。
## [br]
## @api private
const _ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 公共变量 ---

## 最多保留的快照数量；为 0 时不限制。裁剪当前快照时会恢复到新的当前快照。
## [br]
## @api public
## [br]
## @since 3.17.0
var max_history_size: int:
	get:
		return _max_history_size
	set(value):
		_set_max_history_size(value)

## 当前快照索引；没有快照时为 -1。
## [br]
## @api public
var current_index: int:
	get:
		return _current_index

## 当前快照数量。
## [br]
## @api public
var snapshot_count: int:
	get:
		return _snapshots.size()


# --- 私有变量 ---

## max_history_size 公共属性的内部存储；零表示不限制历史长度。
## [br]
## @api private
## [br]
var _max_history_size: int = 64

## 按时间顺序保存带 ID、时间戳、元数据和数据的快照记录。
## [br]
## @api private
## [br]
var _snapshots: Array[Dictionary] = []

## 当前记录在快照数组中的索引；数组为空时为 -1。
## [br]
## @api private
## [br]
var _current_index: int = -1

## 下一次 push_snapshot() 分配的 ID；clear() 不重置此计数。
## [br]
## @api private
## [br]
var _next_snapshot_id: int = 1

## 可选的自定义状态捕获回调；无效时尝试从架构捕获。
## [br]
## @api private
## [br]
var _capture_callback: Callable = Callable()

## 可选的自定义状态恢复回调；无效时尝试通过架构恢复。
## [br]
## @api private
## [br]
var _restore_callback: Callable = Callable()

## 传给架构全局快照恢复流程的命令构造器。
## [br]
## @api private
## [br]
var _restore_command_builder: Callable = Callable()

## 仅在框架恢复不含命令历史的快照时显式请求切换本级时间线。
## [br]
## @api private
var _start_new_timeline: bool = false


# --- GF 生命周期方法 ---

## 释放快照历史并清理捕获、恢复回调。
## [br]
## @api public
func dispose() -> void:
	clear()
	_capture_callback = Callable()
	_restore_callback = Callable()
	_restore_command_builder = Callable()
	_start_new_timeline = false


# --- 公共方法 ---

## 配置快照捕获与恢复回调。
## [br]
## @api public
## [br]
## @param capture_callback: 可选捕获回调，签名为 func() -> Variant。
## [br]
## @param restore_callback: 可选恢复回调，签名为 func(data: Variant) -> void。
## [br]
## @param options: 可选设置，支持 max_history_size、restore_command_builder 和 start_new_timeline。后者为 true 时，无历史字段的快照随本级 Model 提交清空本级命令历史。
## [br]
## @schema options: Dictionary with max_history_size: int, restore_command_builder: Callable and start_new_timeline: bool.
func configure(
	capture_callback: Callable = Callable(),
	restore_callback: Callable = Callable(),
	options: Dictionary = {}
) -> void:
	_capture_callback = capture_callback
	_restore_callback = restore_callback
	_restore_command_builder = _get_callable_option(options, "restore_command_builder")
	_start_new_timeline = is_same(
		options.get("start_new_timeline", false),
		true
	)
	if options.has("max_history_size"):
		max_history_size = GFVariantData.to_int(options["max_history_size"])


## 捕获当前状态并写入历史。
## 默认架构捕获保留单个 Model 或命令条目内的共享容器。自定义捕获回调沿用 push_snapshot 的值树语义。
## [br]
## @api public
## [br]
## @since 2.2.0
## [br]
## @param metadata: 快照元数据。
## [br]
## @schema metadata: Dictionary[String, Variant] copied into the snapshot record.
## [br]
## @return 快照 ID；捕获失败时返回 0。
func capture(metadata: Dictionary = {}) -> int:
	var from_architecture: bool = not _capture_callback.is_valid()
	var data: Variant = _capture_architecture_snapshot() if from_architecture else _capture_callback.call()
	if data == null:
		return 0
	return _push_snapshot(
		data,
		metadata,
		from_architecture
	)


## 推入一份外部快照数据。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param data: 快照数据。
## [br]
## @schema data: Pure value tree, bounded by GFVariantData.copy_value defaults; aliases expand and cycles or object references are rejected.
## [br]
## @param metadata: 快照元数据。
## [br]
## @schema metadata: Dictionary[String, Variant] copied into the snapshot record.
## [br]
## @return 快照 ID。
func push_snapshot(data: Variant, metadata: Dictionary = {}) -> int:
	return _push_snapshot(
		data,
		metadata,
		false
	)


## 按相对偏移恢复快照。
## [br]
## @api public
## [br]
## @param offset: 相对当前位置的偏移，负数向旧快照移动，正数向新快照移动。
## [br]
## @return 成功恢复时返回 true。
func step(offset: int) -> bool:
	if offset == 0:
		return false
	return restore_index(_current_index + offset)


## 恢复到上一份快照。
## [br]
## @api public
## [br]
## @return 成功恢复时返回 true。
func step_back() -> bool:
	return step(-1)


## 恢复到下一份快照。
## [br]
## @api public
## [br]
## @return 成功恢复时返回 true。
func step_forward() -> bool:
	return step(1)


## 按索引恢复快照。
## [br]
## @api public
## [br]
## @param index: 快照索引。
## [br]
## @return 成功恢复时返回 true。
func restore_index(index: int) -> bool:
	if index < 0 or index >= _snapshots.size():
		return false

	var record: Dictionary = _snapshots[index]
	if not _restore_record(record):
		return false
	if index >= _snapshots.size() or not is_same(
		_snapshots[index],
		record
	):
		return false

	_current_index = index
	snapshot_restored.emit(
		_get_record_id(record),
		_current_index
	)
	_emit_history_changed()
	return true


## 按快照 ID 恢复快照。
## [br]
## @api public
## [br]
## @param snapshot_id: 快照 ID。
## [br]
## @return 成功恢复时返回 true。
func restore_snapshot_id(snapshot_id: int) -> bool:
	var index: int = _find_snapshot_index(snapshot_id)
	if index < 0:
		return false
	return restore_index(index)


## 是否可以恢复到上一份快照。
## [br]
## @api public
## [br]
## @return 可以后退时返回 true。
func can_step_back() -> bool:
	return _current_index > 0


## 是否可以恢复到下一份快照。
## [br]
## @api public
## [br]
## @return 可以前进时返回 true。
func can_step_forward() -> bool:
	return _current_index >= 0 and _current_index < _snapshots.size() - 1


## 获取当前快照副本。
## [br]
## @api public
## [br]
## @return 当前快照记录；没有快照时返回空字典。
## [br]
## @schema return: Dictionary with id, created_at_unix, metadata, and data.
func get_current_snapshot() -> Dictionary:
	if _current_index < 0 or _current_index >= _snapshots.size():
		return {}
	return _duplicate_record(_snapshots[_current_index])


## 获取全部历史副本。
## [br]
## @api public
## [br]
## @return 快照记录数组。
## [br]
## @schema return: Array[Dictionary] of snapshot records with id, created_at_unix, metadata, and data.
func get_history() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for record: Dictionary in _snapshots:
		result.append(_duplicate_record(record))
	return result


## 清空历史。
## [br]
## @api public
func clear() -> void:
	_snapshots.clear()
	_current_index = -1
	_emit_history_changed()


## 获取调试快照。
## [br]
## @api public
## [br]
## @return 工具状态字典。
## [br]
## @schema return: Dictionary with snapshot_count, current_index, current_snapshot_id, max_history_size, can_step_back, can_step_forward, and ids.
func get_debug_snapshot() -> Dictionary:
	return {
		"snapshot_count": _snapshots.size(),
		"current_index": _current_index,
		"current_snapshot_id": _get_current_snapshot_id(),
		"max_history_size": max_history_size,
		"can_step_back": can_step_back(),
		"can_step_forward": can_step_forward(),
		"ids": _get_snapshot_ids(),
	}


# --- 私有/辅助方法 ---

## 所有入口按同一值树预算准入。架构已交付独立快照，保留其容器共享关系。
## [br]
## @api private
func _push_snapshot(
	data: Variant,
	metadata: Dictionary,
	from_architecture: bool
) -> int:
	var captured_data: Dictionary = GFVariantData.copy_value(data)
	if not captured_data["ok"]:
		push_error("[GFSnapshotHistoryUtility][snapshot_history_utility.snapshot_references_unsupported] Cannot push_snapshot: snapshot data must be a bounded pure value tree.")
		return 0
	var captured_metadata: Dictionary = GFVariantData.copy_value(metadata)
	if not captured_metadata["ok"]:
		push_error("[GFSnapshotHistoryUtility][snapshot_history_utility.metadata_references_unsupported] Cannot push_snapshot: snapshot metadata must be a bounded pure value tree.")
		return 0

	if _current_index < _snapshots.size() - 1:
		_snapshots = _snapshots.slice(
			0,
			_current_index + 1
		)

	var snapshot_id: int = _next_snapshot_id
	_next_snapshot_id += 1
	var owned_metadata: Dictionary = captured_metadata["value"]
	var record: Dictionary = _make_record(
		snapshot_id,
		data if from_architecture else captured_data["value"],
		owned_metadata,
		from_architecture
	)
	_snapshots.append(record)
	_current_index = _snapshots.size() - 1
	var _trim_history_result_162: Variant = _trim_history()
	snapshot_recorded.emit(
		snapshot_id,
		GFVariantData.as_dictionary(GFVariantData.duplicate_variant(owned_metadata))
	)
	_emit_history_changed()
	return snapshot_id


## 更新非负容量；裁剪改变当前快照身份时尝试恢复新的当前位置。
## [br]
## @api private
## [br]
func _set_max_history_size(value: int) -> void:
	_max_history_size = maxi(value, 0)
	var previous_snapshot_id: int = _get_current_snapshot_id()
	if _trim_history():
		if previous_snapshot_id != 0 and _get_current_snapshot_id() != previous_snapshot_id:
			_restore_current_snapshot_after_trim()
		_emit_history_changed()


## 读取架构成功 Result 中已隔离的 snapshot。
## [br]
## @api private
## [br]
func _capture_architecture_snapshot() -> Variant:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture != null and architecture.has_method("get_global_snapshot"):
		var capture_result: Dictionary = architecture.get_global_snapshot()
		if GFVariantData.get_option_bool(capture_result, "ok"):
			return capture_result.get("snapshot")
		push_warning(
			"[GFSnapshotHistoryUtility][snapshot_history_utility.capture_failed] capture() failed: %s."
			% (
				GFVariantData.get_option_string(
					capture_result,
					"error",
					"Architecture snapshot capture failed."
				)
			)
		)
		return null

	push_warning("[GFSnapshotHistoryUtility][snapshot_history_utility.capture_source_missing] capture() failed: no capture callback is configured and no architecture snapshot is available.")
	return null


## 读取 Callable 选项；值类型不符时返回空 Callable。
## [br]
## @api private
## [br]
func _get_callable_option(options: Dictionary, key: String) -> Callable:
	var value: Variant = GFVariantData.get_option_value(
		options,
		key,
		Callable()
	)
	if value is Callable:
		return value
	return Callable()


## 优先将数据副本交给自定义恢复回调，否则调用架构并按 Result 的 ok 返回。
## [br]
## @api private
## [br]
func _restore_record(record: Dictionary) -> bool:
	if _restore_callback.is_valid():
		var result: Variant = _restore_callback.call(_duplicate_snapshot_payload(record))
		return result != false

	var data: Variant = _get_record_data(record)
	var architecture: GFArchitecture = _get_architecture_or_null()
	if (
		architecture != null
		and architecture.has_method("restore_global_snapshot")
		and data is Dictionary
	):
		var snapshot_data: Dictionary = GFVariantData.as_dictionary(data)
		var restore_result: Dictionary = architecture.restore_global_snapshot(
			snapshot_data,
			_restore_command_builder,
			{ "start_new_timeline": _start_new_timeline }
		)
		if GFVariantData.get_option_bool(restore_result, "ok"):
			return true
		push_warning(
			"[GFSnapshotHistoryUtility][snapshot_history_utility.restore_failed] restore failed: %s."
			% (
				GFVariantData.get_option_string(
					restore_result,
					"error",
					"Architecture snapshot restore failed."
				)
			)
		)
		return false

	push_warning("[GFSnapshotHistoryUtility][snapshot_history_utility.restore_target_missing] restore failed: no restore callback is configured and no architecture snapshot is available.")
	return false


## 接收已隔离的元数据和数据，创建带 ID、Unix 时间戳的快照记录。
## [br]
## @api private
## [br]
func _make_record(
	snapshot_id: int,
	data: Variant,
	metadata: Dictionary,
	from_architecture: bool
) -> Dictionary:
	return {
		"id": snapshot_id,
		"created_at_unix": int(Time.get_unix_time_from_system()),
		"metadata": metadata,
		"data": data,
		"from_architecture": from_architecture,
	}


## 通过记录字段读取器重建记录，并分别复制元数据与快照数据。
## [br]
## @api private
## [br]
func _duplicate_record(record: Dictionary) -> Dictionary:
	return {
		"id": _get_record_id(record),
		"created_at_unix": _get_record_created_at_unix(record),
		"metadata": GFVariantData.duplicate_variant(_get_record_metadata(record)),
		"data": _duplicate_snapshot_payload(record),
	}


## 按写入时的契约复制数据。手工和回调快照已展开为值树，换回调不改变历史记录的复制方式。
## [br]
## @api private
## [br]
func _duplicate_snapshot_payload(record: Dictionary) -> Variant:
	var value: Variant = _get_record_data(record)
	if record["from_architecture"]:
		var payload: Dictionary = value
		return _ACCESS.copy_snapshot(payload)
	return GFVariantData.duplicate_variant(value)


## 超出正容量时从最早项裁剪，并校正当前位置；返回内容或索引是否变化。
## [br]
## @api private
## [br]
func _trim_history() -> bool:
	if max_history_size <= 0:
		return false

	var changed: bool = false
	while _snapshots.size() > max_history_size:
		_snapshots.pop_front()
		_current_index -= 1
		changed = true

	var previous_index: int = _current_index
	if _snapshots.is_empty():
		_current_index = -1
	else:
		_current_index = clampi(
			_current_index,
			0,
			_snapshots.size() - 1
		)
	return changed or previous_index != _current_index


## 尝试恢复裁剪后新的当前快照；目标恢复失败时将当前位置设为 -1。
## [br]
## @api private
## [br]
func _restore_current_snapshot_after_trim() -> void:
	if _current_index < 0 or _current_index >= _snapshots.size():
		return

	var expected_index: int = _current_index
	var record: Dictionary = _snapshots[expected_index]
	var data: Variant = _get_record_data(record)
	if not _has_restore_target(data):
		return
	var restored: bool = _restore_record(record)
	if (
		_current_index != expected_index
		or expected_index >= _snapshots.size()
		or not is_same(
			_snapshots[expected_index],
			record
		)
	):
		return
	if not restored:
		_current_index = -1
		return
	snapshot_restored.emit(
		_get_record_id(record),
		_current_index
	)


## 检查自定义恢复回调或可接收 Dictionary 的架构恢复入口是否可用。
## [br]
## @api private
## [br]
func _has_restore_target(data: Variant) -> bool:
	if _restore_callback.is_valid():
		return true
	var architecture: GFArchitecture = _get_architecture_or_null()
	return (
		architecture != null
		and architecture.has_method("restore_global_snapshot")
		and data is Dictionary
	)


## 查找指定快照 ID 的数组索引，未找到时返回 -1。
## [br]
## @api private
## [br]
func _find_snapshot_index(snapshot_id: int) -> int:
	for index: int in range(_snapshots.size()):
		if _get_record_id(_snapshots[index]) == snapshot_id:
			return index
	return -1


## 按当前历史顺序收集每条记录的 ID。
## [br]
## @api private
## [br]
func _get_snapshot_ids() -> PackedInt32Array:
	var ids: PackedInt32Array = PackedInt32Array()
	for record: Dictionary in _snapshots:
		var _appended: bool = ids.append(_get_record_id(record))
	return ids


## 返回当前位置快照 ID；当前位置无效时返回 0。
## [br]
## @api private
## [br]
func _get_current_snapshot_id() -> int:
	if _current_index < 0 or _current_index >= _snapshots.size():
		return 0
	return _get_record_id(_snapshots[_current_index])


## 从快照记录读取 id，缺失或类型不符时回退为 0。
## [br]
## @api private
## [br]
func _get_record_id(record: Dictionary) -> int:
	return GFVariantData.get_option_int(
		record,
		"id",
		0
	)


## 从快照记录读取 Unix 时间戳，缺失或类型不符时回退为 0。
## [br]
## @api private
## [br]
func _get_record_created_at_unix(record: Dictionary) -> int:
	return GFVariantData.get_option_int(
		record,
		"created_at_unix",
		0
	)


## 将记录 metadata 字段收窄为 Dictionary，缺失时使用空字典。
## [br]
## @api private
## [br]
func _get_record_metadata(record: Dictionary) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			record,
			"metadata",
			{}
		)
	)


## 读取记录 data 字段，缺失时返回 Variant 默认值。
## [br]
## @api private
## [br]
func _get_record_data(record: Dictionary) -> Variant:
	return GFVariantData.get_option_value(record, "data")


## 以当前调试快照作为 history_changed 信号载荷发出变更通知。
## [br]
## @api private
## [br]
func _emit_history_changed() -> void:
	history_changed.emit(get_debug_snapshot())
