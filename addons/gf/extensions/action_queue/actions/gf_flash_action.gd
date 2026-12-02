## GFFlashAction: 通用 CanvasItem 闪色动作。
##
## 将目标节点的颜色属性短暂切到指定颜色，再恢复为原始值。
## 默认等待 Tween 完成后队列才会继续。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFFlashAction
extends GFVisualAction


# --- 公共变量 ---

## 需要闪色的目标节点。
## [br]
## @api public
var target: CanvasItem

## 闪色时写入的颜色。
## [br]
## @api public
var flash_color: Color = Color.WHITE

## 闪色总时长。
## [br]
## @api public
## [br]
## @since 3.17.0
var duration: float:
	get:
		return _duration
	set(value):
		_duration = _ACTION_TIME_POLICY.sanitize_non_negative_seconds(value)

## 要缓动的颜色属性名。
## [br]
## @api public
var property_name: NodePath = ^"modulate"


# --- 私有变量 ---

## 当前驱动闪色与还原的 Tween。
## [br]
## @api private
var _active_tween: Tween = null

## 经时间策略归一化后的动作时长。
## [br]
## @api private
var _duration: float = 0.12

## 执行开始时从目标属性取得的颜色。
## [br]
## @api private
var _original_color: Color = Color.WHITE

## 标记当前是否保存了可恢复的原色。
## [br]
## @api private
var _has_original_color: bool = false


# --- Godot 生命周期方法 ---

func _init(
	p_target: CanvasItem = null,
	p_flash_color: Color = Color.WHITE,
	p_duration: float = 0.12,
	p_property_name: NodePath = ^"modulate"
) -> void:
	target = p_target
	flash_color = p_flash_color
	duration = p_duration
	property_name = p_property_name


# --- 公共方法 ---

## 执行闪色 Tween。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本次执行的独立句柄，启动失败时包含明确原因。
func execute() -> GFActionExecution:
	var execution: GFActionExecution = _begin_execution()
	if execution.is_completed():
		return execution
	if not is_instance_valid(target):
		var _failed: bool = execution.fail("invalid_target")
		return execution

	_clear_active_tween(true)
	var original_color_value: Variant = _get_color_property_value()
	if execution.is_completed():
		return execution
	if not (original_color_value is Color):
		var _failed: bool = execution.fail("invalid_target")
		return execution

	_original_color = _get_color_value(original_color_value)
	_has_original_color = true
	if duration <= 0.0:
		_clear_original_color()
		target.set_indexed(property_name, flash_color)
		var _completed: bool = execution.succeed()
		return execution
	if not target.is_inside_tree():
		push_warning("[GFFlashAction][flash_action.target_outside_tree] A timed action requires a target inside the scene tree.")
		_clear_original_color()
		var _failed: bool = execution.fail("invalid_target")
		return execution

	_active_tween = target.create_tween()
	var half_duration: float = duration * 0.5
	var _tween_property_result_83: Variant = _active_tween.tween_property(
		target,
		property_name,
		flash_color,
		half_duration
	)
	var _tween_property_result_84: Variant = _active_tween.tween_property(
		target,
		property_name,
		_original_color,
		half_duration
	)
	var _finished_connected: Error = _active_tween.finished.connect(
		_on_active_tween_finished,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	execution.cancel_on_tree_exit(get_wait_guard_node())
	return execution


## 取消当前 Tween 并释放等待者。
## [br]
## @api public
func cancel() -> void:
	var execution: GFActionExecution = _current_execution()
	_clear_active_tween(true)
	if execution == _current_execution():
		_confirm_cancelled()


## 暂停当前闪色 Tween。
## [br]
## @api public
## [br]
## @since 6.0.0
func pause() -> void:
	if is_instance_valid(_active_tween):
		_active_tween.pause()


## 恢复当前闪色 Tween。
## [br]
## @api public
## [br]
## @since 6.0.0
func resume() -> void:
	if is_instance_valid(_active_tween):
		_active_tween.play()


## 立即结束当前闪色动作并恢复原色。
## [br]
## @api public
## [br]
## @since 6.0.0
func finish() -> void:
	var execution: GFActionExecution = _current_execution()
	_clear_active_tween(true)
	if execution != null and execution.is_pending():
		var _finished: bool = execution.succeed()


## 获取用于保护等待生命周期的目标节点。
## [br]
## @api public
## [br]
## @return 有效目标节点；无效时返回 null。
func get_wait_guard_node() -> Node:
	return target if is_instance_valid(target) else null


# --- 私有/辅助方法 ---

## 断开并终止当前 Tween，可选恢复原色，然后清除原色有效标记。
## [br]
## @api private
func _clear_active_tween(restore_original: bool = false) -> void:
	if is_instance_valid(_active_tween):
		if _active_tween.finished.is_connected(_on_active_tween_finished):
			_active_tween.finished.disconnect(_on_active_tween_finished)
		_active_tween.kill()
	_active_tween = null
	var restore: bool = (
		restore_original
		and _has_original_color
		and is_instance_valid(target)
	)
	_clear_original_color()
	if restore:
		target.set_indexed(property_name, _original_color)


## 检查目标颜色属性路径并读取值；路径缺失或值不是 Color 时发出警告并返回 null。
## [br]
## @api private
func _get_color_property_value() -> Variant:
	if not _has_target_property_path():
		push_warning("[GFFlashAction][flash_action.missing_property] Target property does not exist: %s." % String(property_name))
		return null

	var value: Variant = target.get_indexed(property_name)
	if value is Color:
		return value

	push_warning("[GFFlashAction][flash_action.invalid_color_property] Target property is not a Color: %s." % String(property_name))
	return null


## 通过目标属性列表确认 NodePath 的根属性名称存在。
## [br]
## @api private
func _has_target_property_path() -> bool:
	var base_name: String = _get_property_base_name(property_name)
	if base_name.is_empty():
		return false

	for property: Dictionary in target.get_property_list():
		if GFVariantData.get_option_string(property, "name") == base_name:
			return true
	return false


## 优先取 NodePath 首个名称段；没有名称段时截取冒号前的属性文本。
## [br]
## @api private
func _get_property_base_name(path: NodePath) -> String:
	if path.get_name_count() > 0:
		return String(path.get_name(0))

	var text: String = String(path)
	var separator_index: int = text.find(":")
	if separator_index >= 0:
		text = text.substr(0, separator_index)
	return text


## 将 Variant 收窄为 Color；类型不符时使用白色。
## [br]
## @api private
func _get_color_value(value: Variant) -> Color:
	if value is Color:
		var color: Color = value
		return color
	return Color.WHITE


## 清除保存原色的有效标记。
## [br]
## @api private
func _clear_original_color() -> void:
	_has_original_color = false


# --- 信号处理函数 ---

## Tween 完成后清空句柄、丢弃原色记录并释放动作等待者。
## [br]
## @api private
func _on_active_tween_finished() -> void:
	_active_tween = null
	_clear_original_color()
	_confirm_success()
