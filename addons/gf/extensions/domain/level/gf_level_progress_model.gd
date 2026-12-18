## GFLevelProgressModel: 通用关卡解锁与完成进度模型。
##
## 只记录关卡是否解锁、是否完成以及项目层自定义结果字典。
## [br]
## @api public
## [br]
## @category domain_model
## [br]
## @since 3.17.0
class_name GFLevelProgressModel
extends GFModel


# --- 信号 ---

## 关卡解锁时发出。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
signal level_unlocked(level_id: StringName)

## 关卡锁定时发出。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
signal level_locked(level_id: StringName)

## 关卡完成时发出。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
## [br]
## @param result: 完成结果。
## [br]
## @schema result: Dictionary，项目自定义关卡完成结果副本。
signal level_completed(level_id: StringName, result: Dictionary)

## 关卡结果更新时发出。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
## [br]
## @param result: 结果字典。
## [br]
## @schema result: Dictionary，项目自定义关卡结果副本。
signal level_result_updated(level_id: StringName, result: Dictionary)


# --- 私有变量 ---

## 记录已经解锁的关卡 ID。
## [br]
## @api private
var _unlocked_levels: Dictionary = {}

## 记录已经完成的关卡 ID。
## [br]
## @api private
var _completed_levels: Dictionary = {}

## 按关卡 ID 保存项目自定义结果字典。
## [br]
## @api private
var _level_results: Dictionary = {}

## 单调标记所有可持久化的写入，改回旧值也不复用旧版本。
## [br]
## @api private
var _snapshot_revision: int = 0


# --- 公共方法 ---

## 解锁关卡。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
func unlock_level(level_id: StringName) -> void:
	if level_id == &"" or _unlocked_levels.has(level_id):
		return

	_unlocked_levels[level_id] = true
	_snapshot_revision += 1
	level_unlocked.emit(level_id)


## 锁定关卡。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
func lock_level(level_id: StringName) -> void:
	if not _unlocked_levels.has(level_id):
		return

	var _erase_result_84: Variant = _unlocked_levels.erase(level_id)
	_snapshot_revision += 1
	level_locked.emit(level_id)


## 检查关卡是否解锁。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
## [br]
## @return: 已解锁时返回 true。
func is_level_unlocked(level_id: StringName) -> bool:
	return GFVariantData.get_option_bool(_unlocked_levels, level_id)


## 标记关卡完成。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param level_id: 关卡 ID。
## [br]
## @param result: 项目层结果数据。
## [br]
## @param merge_result: 是否合并已有结果。
## [br]
## @schema result: Dictionary，项目自定义关卡完成结果；merge_result 为 true 时会覆盖同名字段。
func complete_level(
	level_id: StringName,
	result: Dictionary = {},
	merge_result: bool = true
) -> void:
	if level_id == &"":
		return

	unlock_level(level_id)
	_completed_levels[level_id] = true
	_snapshot_revision += 1
	set_level_result(
		level_id,
		result,
		merge_result
	)
	level_completed.emit(
		level_id,
		get_level_result(level_id)
	)


## 检查关卡是否完成。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
## [br]
## @return: 已完成时返回 true。
func is_level_completed(level_id: StringName) -> bool:
	return GFVariantData.get_option_bool(_completed_levels, level_id)


## 设置关卡结果。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param level_id: 关卡 ID。
## [br]
## @param result: 结果字典。
## [br]
## @param merge_result: 是否合并已有结果。
## [br]
## @schema result: Dictionary，项目自定义关卡结果；merge_result 为 true 时会覆盖同名字段。
func set_level_result(
	level_id: StringName,
	result: Dictionary,
	merge_result: bool = true
) -> void:
	if level_id == &"":
		return

	var next_result: Dictionary = result.duplicate(true)
	if merge_result and _level_results.has(level_id):
		var copied_input: Dictionary = next_result
		next_result = GFVariantData.get_option_dictionary(_level_results, level_id)
		for key: Variant in copied_input.keys():
			next_result[key] = copied_input[key]

	_level_results[level_id] = next_result
	_snapshot_revision += 1
	level_result_updated.emit(
		level_id,
		next_result.duplicate(true)
	)


## 获取关卡结果。
## [br]
## @api public
## [br]
## @param level_id: 关卡 ID。
## [br]
## @return: 结果字典副本。
## [br]
## @schema return: Dictionary，项目自定义关卡结果副本；不存在时为空字典。
func get_level_result(level_id: StringName) -> Dictionary:
	return GFVariantData.get_option_dictionary(_level_results, level_id)


## 清空所有进度。
## [br]
## @api public
func clear_progress() -> void:
	_unlocked_levels.clear()
	_completed_levels.clear()
	_level_results.clear()
	_snapshot_revision += 1


## 供预算捕获借用的只读视图。调用方不得写入嵌套数据，普通读取请使用 to_dict()。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 现有持久化字段的视图和覆盖其全部写入的版本。
## [br]
## @schema return: Borrowed snapshot view and monotonic revision.
func get_snapshot_source() -> Dictionary:
	return {
		"revision": _snapshot_revision,
		"view": _level_state(false),
	}


## 同步保存仅在字段边界把键转为文本并隔离数据，分帧捕获借出原字典。
## [br]
## @api private
func _level_state(copy_fields: bool) -> Dictionary:
	return {
		"unlocked_levels": _stringify_key_dictionary(_unlocked_levels) if copy_fields else _unlocked_levels,
		"completed_levels": _stringify_key_dictionary(_completed_levels) if copy_fields else _completed_levels,
		"level_results": _stringify_key_dictionary(_level_results) if copy_fields else _level_results,
	}


## 序列化进度。
## [br]
## @api public
## [br]
## @return: 字典数据。
## [br]
## @schema return: Dictionary，包含 unlocked_levels、completed_levels 与 level_results 三个 String 键字典。
func to_dict() -> Dictionary:
	return _level_state(true)


## 反序列化进度。
## [br]
## @api public
## [br]
## @param data: 字典数据。
## [br]
## @schema data: Dictionary，包含 unlocked_levels、completed_levels 与 level_results 三个可选字典字段。
func from_dict(data: Dictionary) -> void:
	_snapshot_revision += 1
	_unlocked_levels = _string_name_key_dictionary(
		GFVariantData.get_option_value(
			data,
			"unlocked_levels",
			{}
		)
	)
	_completed_levels = _string_name_key_dictionary(
		GFVariantData.get_option_value(
			data,
			"completed_levels",
			{}
		)
	)
	_level_results = _string_name_key_dictionary(
		GFVariantData.get_option_value(
			data,
			"level_results",
			{}
		)
	)


# --- 私有/辅助方法 ---

## 将字典键转成文本，并深拷贝对应值以供序列化。
## [br]
## @api private
func _stringify_key_dictionary(data: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for key: Variant in data.keys():
		result[GFVariantData.to_text(key)] = GFVariantData.duplicate_graph(
			data[key],
			true
		)
	return result


## 将字典键转换为 StringName，并深拷贝对应值；非字典输入返回空字典。
## [br]
## @api private
func _string_name_key_dictionary(data_variant: Variant) -> Dictionary:
	var result: Dictionary = {}
	if not data_variant is Dictionary:
		return result

	var data: Dictionary = GFVariantData.as_dictionary(data_variant)
	for key: Variant in data.keys():
		var level_id: StringName = GFVariantData.to_string_name(key)
		var value: Variant = data[key]
		result[level_id] = GFVariantData.duplicate_graph(value, true)
	return result
