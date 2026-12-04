@tool

## GFTweenPreviewViewport: 配置化 Tween 的独立编辑器样机与手动播放会话。
## 只创建原生节点与工具自有资源，不接收真实场景目标；时间由调用方显式推进。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
class_name GFTweenPreviewViewport
extends SubViewport


# --- 信号 ---

## 播放状态或错误信息更新后发出。
## [br]
## @api framework_internal
signal state_changed


# --- 常量 ---

## 预览子视口的固定尺寸。
## [br]
## @api private
const _PREVIEW_SIZE: Vector2i = Vector2i(480, 320)

## 二维和三维样机共用的显示颜色。
## [br]
## @api private
const _SAMPLE_COLOR: Color = Color(
	0.35,
	0.72,
	1.0
)

## 读取冻结步骤字典中的可选字段。
## [br]
## @api private
const _VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 描述准入、硬边界和初值共用校验。
## [br]
## @api private
const _RECORDS_SCRIPT = preload("res://addons/gf/extensions/action_queue/tween/gf_tween_property_records.gd")


# --- 私有变量 ---

## 当前配置资源；显式准备或尚未准备的新播放由计划对象捕获其快照。
## [br]
## @api private
var _config: Resource = null

## 当前样机类型：二维、UI 或三维。
## [br]
## @api private
var _target_kind: int = 0

## 当前独立样机场景的根节点。
## [br]
## @api private
var _sample_root: Node = null

## 接受 Tween 属性变化的样机目标节点。
## [br]
## @api private
var _target: Node = null

## 当前样机属性的可编辑初值。
## [br]
## @api private
var _initial_values: Dictionary = {}

## 当前手动推进的原生 Tween 实例。
## [br]
## @api private
var _tween: Tween = null

## 当前播放或定位会话使用的冻结预览计划。
## [br]
## @api private
var _plan: GFTweenPreviewPlan = null

## 受控路径的冻结运行时采样计划；只读写独立样机。
## [br]
## @api private
var _controlled_plan: GFTweenPlaybackPlan = null

## 受控时钟方向；原生路径固定正向。
## [br]
## @api private
var _direction: float = 1.0

## 当前会话已经播放或定位到的秒数。
## [br]
## @api private
var _elapsed_seconds: float = 0.0

## 当前计划正常完成后是否恢复到样机初值。
## [br]
## @api private
var _restore_on_finish: bool = false

## 当前播放状态标识。
## [br]
## @api private
var _state: StringName = &"idle"

## 最近一次操作失败时保存的错误说明。
## [br]
## @api private
var _error: String = ""

## 最近拒绝的结构位置；只转发同一计划的纯值，操作/生命周期错误不伪造步骤位置。
## [br]
## @api private
var _diagnostic: Dictionary = {}

## 当前显式适配器 ID；空名使用内置原生样机。
## [br]
## @api private
var _adapter_id: StringName = &""

## 本次配置捕获的注册租约，不允许复用重注册后的同名适配器。
## [br]
## @api private
var _adapter_lease: int = 0

## 本次配置实际采用的目录；所有租约复核均使用同一目录。
## [br]
## @api private
var _adapter_registry: GFTweenPreviewRegistry = null

## 受信任适配器；只收到工具自有样机与独立数值快照。
## [br]
## @api private
var _adapter: GFTweenPreviewAdapter = null

## 归 GF 子树所有的独立 Control 样机。
## [br]
## @api private
var _adapter_sample: Control = null

## 冻结描述中的数值记录；初值编辑仅修改本地副本。
## [br]
## @api private
var _numeric_records: Array[Dictionary] = []

## 不公开内部编译器的数值采样 facade。
## [br]
## @api private
var _numeric_timeline: GFTweenNumericTimeline = null

## 最近一次成功提交给样机的独立数值快照。
## [br]
## @api private
var _numeric_values: Dictionary = {}

## 来源切换、取消或释放时递增，跨适配器回调拒绝旧资格。
## [br]
## @api private
var _generation: int = 0


# --- Godot 生命周期方法 ---

func _init() -> void:
	size = _PREVIEW_SIZE
	transparent_bg = true
	world_2d = World2D.new()
	world_3d = World3D.new()
	render_target_update_mode = SubViewport.UPDATE_ONCE
	gui_disable_input = true
	var _size_changed_connected: int = size_changed.connect(_on_size_changed)


func _ready() -> void:
	_on_size_changed()


func _exit_tree() -> void:
	dispose_preview()


# --- 框架内部方法 ---

## 更换来源配置和样机类型，取消旧播放并重建默认初值。
## [br]
## @api framework_internal
## [br]
## @param config: 待预览资源；准备时由 GFTweenPreviewPlan 验证并冻结。
## [br]
## @param kind: 0 为二维图形，1 为 UI 色块，2 为三维方块。
func configure(config: Resource, kind: int = 0) -> void:
	_generation += 1
	_clear_adapter()
	_clear_session()
	_restore_initial_values()
	_release_sample()
	_config = config
	_target_kind = kind
	_initial_values = GFTweenPreviewPlan.get_initial_values(kind)
	_error = ""
	_restore_on_finish = false
	if _initial_values.is_empty():
		_fail(GFEditorText.text("action_queue.unsupported_preview_target_kind"))
		return
	_build_sample()
	_restore_initial_values()
	_set_state(&"idle")


## 显式配置已注册数值适配器，不自动替代内置样机。
## owner/租约失效后旧会话必须重新选择；样机创建与提交后复核代次和存活。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param config: 精确原生 Tween 配置，只在准备时捕获字段。
## [br]
## @param adapter_id: 指定目录中的明确 ID。
## [br]
## @param registry: 样机目录；null 使用共享目录，租约绑定此次实际目录。
## [br]
## @return: 成功建立隔离样机时为 true。
func configure_adapter(
	config: Resource,
	adapter_id: StringName,
	registry: GFTweenPreviewRegistry = null
) -> bool:
	_generation += 1
	var generation: int = _generation
	_clear_session()
	_clear_adapter()
	_release_sample()
	_initial_values.clear()
	_config = config
	_error = ""
	var selected_registry: GFTweenPreviewRegistry = (registry if registry != null else GFTweenPreviewRegistry.get_shared())
	var entry: Dictionary = selected_registry._get_entry(adapter_id)
	if generation != _generation:
		return false
	if entry.is_empty():
		_fail_custom(GFEditorText.text("action_queue.preview_adapter_is_not_registered"))
		return false
	var descriptor: Dictionary = entry["descriptor"]
	var properties: Array = descriptor["properties"]
	for value: Variant in properties:
		var record: Dictionary = value
		_numeric_records.append(record.duplicate(true))
		_initial_values[record["name"]] = record["initial"]
	_adapter_id = adapter_id
	_adapter_lease = entry["lease"]
	_adapter_registry = selected_registry
	_adapter = entry["adapter"]
	var created: Control = _adapter._create_sample()
	if not _has_adapter_lease(generation):
		if (
			is_instance_valid(created)
			and created.get_parent() == null
			and not created.is_inside_tree()
		):
			created.queue_free()
		return false
	if (
		not is_instance_valid(created)
		or created.get_parent() != null
		or created.is_inside_tree()
		or created.is_queued_for_deletion()
		or not _is_bounded_sample(created)
	):
		if (
			is_instance_valid(created)
			and created.get_parent() == null
			and not created.is_inside_tree()
		):
			created.queue_free()
		_fail_custom(GFEditorText.text("action_queue.adapters_must_return_a_new_unparented_control_with"))
		return false
	var root: Control = Control.new()
	root.position = -Vector2(size) * 0.5
	root.size = Vector2(size)
	_sample_root = root
	_adapter_sample = created
	add_child(root)
	if (
		not _has_adapter_lease(generation)
		or not is_instance_valid(root)
		or root.is_queued_for_deletion()
	):
		return false
	root.add_child(created)
	if not _apply_numeric_values(_initial_values, generation):
		return false
	_set_state(&"idle")
	return generation == _generation


## 冻结有界配置与当前初值，静态定位到时间 0 并建立会话，不推进时钟。
## 受控和数值计划采样时间 0，包含前置瞬时步骤；原生计划遵循 Tween 零增量姿态。
## 原生零增量只启动 Tween，不提交前置瞬时值；正增量才开始执行，成功准备后为 ready。
## 完全零时长的原生计划仅显示初态，seek(0) 才检查瞬时终值。
## 受控或数值时间轴仍要求有限正总时长；适配器回调或状态通知失权时返回 false。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return: 本次完整准备仍持有当前样机和快照时返回 true。
func prepare() -> bool:
	if _adapter_id != &"":
		return _prepare_numeric()
	if not _is_sample_available():
		_fail(GFEditorText.text("action_queue.preview_must_be_inside_the_scene_tree_with"))
		return false
	_generation += 1
	var generation: int = _generation
	_clear_session()
	var captured: GFTweenPreviewPlan = GFTweenPreviewPlan.capture(_config, _target_kind)
	if not captured.error.is_empty():
		_fail(captured.error, captured.diagnostic)
		return false
	var controlled: GFTweenPlaybackPlan = null
	if captured.controlled:
		var baseline: Dictionary = GFTweenPreviewPlan.build_controlled_baseline(captured.steps, _initial_values)
		controlled = GFTweenPlaybackPlan.capture_data(
			captured.steps,
			baseline,
			captured.loop_count,
			1.0,
			captured.ping_pong
		)
		if not controlled.error.is_empty():
			_fail(controlled.error)
			return false
	_plan = captured
	_controlled_plan = controlled
	_restore_on_finish = captured.restore_on_finish
	_error = ""
	_restore_initial_values()
	if generation != _generation:
		return false
	if not _is_sample_available():
		_fail(GFEditorText.text("action_queue.preview_sample_is_no_longer_available_after_restoring"))
		return false
	if controlled != null:
		_apply_controlled_sample(0.0)
	elif captured.duration_seconds > 0.0:
		if not _build_session_tween():
			return false
		var _still_playing: bool = _tween.custom_step(0.0)
	if (
		generation != _generation
		or _plan != captured
		or not _is_sample_available()
	):
		return false
	_set_state(&"ready")
	return (
		generation == _generation
		and _plan == captured
		and _state == &"ready"
		and _is_sample_available()
	)


## 从准备或暂停继续同一冻结会话；定位到末端后继续会执行完成恢复策略。
## 其他状态先准备最新配置，再播放；准备态不会因来源修改而重新捕获。
## 独立编辑器时钟不采用来源配置的 process、pause 或 time scale 设置。
## [br]
## @api framework_internal
## [br]
## @return: 配置与目标有效且本次播放或恢复被接受时返回 true。
func play() -> bool:
	if _adapter_id != &"":
		return _play_numeric()
	if not _is_sample_available():
		_fail(GFEditorText.text("action_queue.preview_must_be_inside_the_scene_tree_with"))
		return false
	if _state == &"paused" and _plan != null:
		_generation += 1
		var paused_generation: int = _generation
		_error = ""
		if (
			(
				_direction > 0.0
				and _elapsed_seconds >= _plan.duration_seconds
			)
			or (
				_direction < 0.0
				and _elapsed_seconds <= 0.0
			)
		):
			_finish_playback()
			return paused_generation == _generation
		if _controlled_plan == null and not is_instance_valid(_tween):
			_fail(GFEditorText.text("action_queue.paused_playback_is_no_longer_available"))
			return false
		_set_state(&"playing")
		return paused_generation == _generation
	if _state != &"ready" or _plan == null:
		if not prepare():
			return false
	_generation += 1
	var generation: int = _generation
	var captured: GFTweenPreviewPlan = _plan
	if _controlled_plan != null:
		_apply_controlled_sample(0.0)
		if generation != _generation or not _is_sample_available():
			return false
		_set_state(&"playing")
		return generation == _generation and _plan == captured
	if captured.duration_seconds == 0.0:
		for step: Dictionary in captured.steps:
			_apply_instant_step(step)
			if generation != _generation or not _is_sample_available():
				return false
		_finish_playback()
		return generation == _generation and _plan == captured
	if not is_instance_valid(_tween):
		_fail(GFEditorText.text("action_queue.prepared_playback_is_no_longer_available"))
		return false
	_set_state(&"playing")
	return generation == _generation and _plan == captured


## 暂停显式推进；下一次 play 从当前位置继续。
## [br]
## @api framework_internal
func pause() -> void:
	if _state == &"playing":
		_set_state(&"paused")


## 停止播放并保留当前样机画面与定位快照；下次播放从初值捕获最新配置。
## [br]
## @api framework_internal
func stop() -> void:
	_generation += 1
	_clear_tween()
	_error = ""
	_set_state(&"idle")


## 停止会话、丢弃定位快照并强制恢复当前初值。
## [br]
## @api framework_internal
func reset_preview() -> void:
	_generation += 1
	if _adapter_id != &"":
		var generation: int = _generation
		_clear_session()
		if _apply_numeric_values(_initial_values, generation):
			_error = ""
			_set_state(&"idle")
		return
	_clear_session()
	_restore_initial_values()
	_error = ""
	_set_state(&"idle")


## 手动推进正在播放的原生 Tween；暂停及终态不推进。
## [br]
## @api framework_internal
## [br]
## @param delta: 有限且非负的独立编辑器时间增量，单位为秒。
func advance(delta: float) -> void:
	if _adapter_id != &"":
		_advance_numeric(delta)
		return
	if _state != &"playing":
		return
	if not is_finite(delta) or delta < 0.0:
		_fail(GFEditorText.text("action_queue.preview_time_delta_must_be_finite_and_non"))
		return
	if (
		not _is_sample_available()
		or (
			_controlled_plan == null
			and not is_instance_valid(_tween)
		)
	):
		_fail(GFEditorText.text("action_queue.preview_sample_or_playback_session_is_no_longer"))
		return
	var generation: int = _generation
	if _controlled_plan != null:
		_elapsed_seconds = clampf(
			_elapsed_seconds + delta * _direction,
			0.0,
			get_duration_seconds()
		)
		_apply_controlled_sample(_elapsed_seconds)
		if generation != _generation:
			return
		if (
			(
				_direction > 0.0
				and _elapsed_seconds >= get_duration_seconds()
			)
			or (
				_direction < 0.0
				and _elapsed_seconds <= 0.0
			)
		):
			_finish_playback()
		return
	var tween: Tween = _tween
	var still_playing: bool = tween.custom_step(delta)
	if generation != _generation or _tween != tween:
		return
	_elapsed_seconds = minf(
		_elapsed_seconds + delta,
		get_duration_seconds()
	)
	_request_render()
	if not still_playing or tween.get_loops_left() == 0:
		_finish_playback()


## 设置完整属性的工具侧初值，成功时取消播放并恢复全部初值。
## [br]
## @api framework_internal
## [br]
## @param property_name: 当前样机允许的完整属性名，不接受分量路径。
## [br]
## @param value: 与该属性匹配的有限纯值。
## [br]
## @schema value: int、float、Vector2、Vector3 或 Color，具体类型由样机属性白名单确定。
## [br]
## @return: 初值通过验证且已应用时返回 true；拒绝时保留原初值。
func set_initial_value(property_name: StringName, value: Variant) -> bool:
	if _adapter_id != &"":
		return _set_numeric_initial(property_name, value)
	var validation_error: String = GFTweenPreviewPlan.validate_initial_value(
		property_name,
		value,
		_target_kind
	)
	if not validation_error.is_empty():
		_fail(validation_error)
		return false
	if not is_instance_valid(_target):
		_fail(GFEditorText.text("action_queue.preview_sample_is_not_configured"))
		return false
	_generation += 1
	var generation: int = _generation
	_clear_session()
	_initial_values[String(property_name)] = value
	_restore_initial_values()
	if generation != _generation:
		return false
	_error = ""
	_set_state(&"idle")
	return generation == _generation


## 返回不共享容器的初值快照。
## [br]
## @api framework_internal
## [br]
## @return: 当前样机完整属性名到纯值的映射；已释放时为空。
## [br]
## @schema return: Dictionary，String 属性名映射到 int、float、Vector2、Vector3 或 Color。
func get_initial_values() -> Dictionary:
	return _initial_values.duplicate()


## 返回当前样机的完整属性值，不暴露目标节点或内部 Tween。
## [br]
## @api framework_internal
## [br]
## @return: 当前值快照；样机失效或已释放时为空。
## [br]
## @schema return: Dictionary，String 属性名映射到 int、float、Vector2、Vector3 或 Color。
func get_current_values() -> Dictionary:
	if _adapter_id != &"":
		return _numeric_values.duplicate() if _is_numeric_available(_generation) else {}
	var result: Dictionary = {}
	if not is_instance_valid(_target):
		return result
	for key: Variant in _initial_values:
		if key is String:
			var property_name: String = key
			result[property_name] = _target.get(property_name)
	return result


## 返回当前播放状态。
## [br]
## @api framework_internal
## [br]
## @return: idle、ready、playing、paused、finished 或 error。
func get_state() -> StringName:
	return _state


## 返回最近一次操作错误；成功操作后为空。
## [br]
## @api framework_internal
## [br]
## @return: 可供编辑器呈现的错误说明。
func get_error() -> String:
	return _error


## 返回最近拒绝的独立作者位置；成功或无具体准入错误时为空。
## [br]
## @api framework_internal
## [br]
## @return: 与显示文字分离的计划诊断副本。
## [br]
## @schema return: Dictionary，空或 step_index: int、field: StringName、error_kind: StringName、message: String。
func get_diagnostic() -> Dictionary:
	return _diagnostic.duplicate(true)


## 在已捕获的会话内定位并暂停，不读取来源配置；精确终点保留动画终值。
## 无会话或时间无效时拒绝并保留当前画面；从终点继续才执行正常完成恢复策略。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param time_seconds: 有限时间，范围为 0 至 get_duration_seconds()，单位为秒。
## [br]
## @return: 当前会话接受定位时返回 true。
func seek(time_seconds: float) -> bool:
	if _adapter_id != &"":
		var initial_generation: int = _generation
		if not _is_numeric_available(initial_generation):
			if initial_generation == _generation:
				_invalidate_numeric(GFEditorText.text("action_queue.numeric_preview_is_no_longer_configured_with_an"))
			return false
		if _numeric_timeline == null:
			return _reject_seek(GFEditorText.text("action_queue.preview.prepare_session"))
		if (
			not is_finite(time_seconds)
			or time_seconds < 0.0
			or time_seconds > get_duration_seconds()
		):
			return _reject_seek(GFEditorText.text("action_queue.inspection_time_must_be_finite_and_within_the"))
		_generation += 1
		var numeric_generation: int = _generation
		if not _apply_numeric_values(
			_numeric_timeline.sample(time_seconds),
			numeric_generation
		):
			return false
		_elapsed_seconds = time_seconds
		_error = ""
		_set_state(&"paused")
		return _accept_numeric_notification(numeric_generation)
	if _plan == null or not _is_sample_available():
		return _reject_seek(GFEditorText.text("action_queue.prepare_preview_before_inspecting_a_time_in_its"))
	if (
		not is_finite(time_seconds)
		or time_seconds < 0.0
		or time_seconds > _plan.duration_seconds
	):
		return _reject_seek(GFEditorText.text("action_queue.inspection_time_must_be_finite_and_within_the"))
	_generation += 1
	var generation: int = _generation
	if _controlled_plan != null:
		_elapsed_seconds = time_seconds
		_error = ""
		_apply_controlled_sample(time_seconds)
		if generation != _generation or not _is_sample_available():
			return false
		_set_state(&"paused")
		return generation == _generation
	_clear_tween()
	_restore_initial_values()
	if generation != _generation or not _is_sample_available():
		return false
	if _plan.duration_seconds == 0.0:
		for step: Dictionary in _plan.steps:
			_apply_instant_step(step)
			if generation != _generation or not _is_sample_available():
				return false
	else:
		if not _build_session_tween():
			return false
		# 原生推进最多遍历已验证的 128 步 × 32 次循环，不按显示帧数循环重放。
		var _still_playing: bool = _tween.custom_step(time_seconds)
		if generation != _generation or not _is_sample_available():
			return false
	_elapsed_seconds = time_seconds
	_error = ""
	_request_render()
	_set_state(&"paused")
	return generation == _generation


## 获取当前会话是否仍有可供定位的冻结计划。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return: 成功准备后为 true；复位、换源、初值改变或释放后为 false。
func has_session() -> bool:
	return _plan != null


## 对当前受控快照切换播放方向；不重新捕获来源配置。
## [br]
## @api framework_internal
## [br]
## @param backward: true 向完整时间轴起点，false 向末端。
## [br]
## @return: 当前有效受控会话是否接受方向变更。
func play_direction(backward: bool) -> bool:
	if _adapter_id != &"":
		var initial_generation: int = _generation
		if not _is_numeric_available(initial_generation):
			if initial_generation == _generation:
				_invalidate_numeric(GFEditorText.text("action_queue.numeric_preview_is_no_longer_configured_with_an"))
			return false
		if _numeric_timeline == null:
			return _reject_seek(GFEditorText.text("action_queue.prepare_numeric_preview_before_changing_direction"))
		_generation += 1
		var numeric_generation: int = _generation
		_direction = -1.0 if backward else 1.0
		_error = ""
		_set_state(&"playing")
		return _accept_numeric_notification(numeric_generation)
	if _controlled_plan == null or not _is_sample_available():
		return _reject_seek(GFEditorText.text("action_queue.to_inspect_reverse_playback_first_prepare_a_configuration"))
	_generation += 1
	var generation: int = _generation
	_direction = -1.0 if backward else 1.0
	_error = ""
	_set_state(&"playing")
	return generation == _generation


## 当前会话是否可以改变方向。
## [br]
## @api framework_internal
## [br]
## @return: 当前持有受控采样计划时为 true。
func is_controlled_session() -> bool:
	return _controlled_plan != null or _numeric_timeline != null


## 返回当前冻结的工具侧计划，只供时间条读取。
## [br]
## @api framework_internal
## [br]
## @return: 当前计划；尚未准备或已释放时为 null，调用方不得修改。
func get_preview_plan() -> GFTweenPreviewPlan:
	return _plan


## 获取当前会话实际总时长，包含串并行组、延迟和有限循环。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return: 单位为秒；没有会话或全零时长时为 0。
func get_duration_seconds() -> float:
	return _plan.duration_seconds if _plan != null else 0.0


## 获取当前会话已播放或定位的时间。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return: 单位为秒；没有会话时为 0，完成后保持总时长。
func get_time_seconds() -> float:
	return _elapsed_seconds


## 取消会话、恢复并释放样机和来源引用；允许重复调用。
## [br]
## @api framework_internal
func dispose_preview() -> void:
	_generation += 1
	_clear_adapter()
	_clear_session()
	_restore_initial_values()
	_release_sample()
	_config = null
	_initial_values.clear()
	_restore_on_finish = false
	_error = ""
	_set_state(&"idle")


# --- 私有/辅助方法 ---

## 清除适配器身份与私有数值快照；释放样机由共同的样机生命周期负责。
## [br]
## @api private
func _clear_adapter() -> void:
	_adapter_id = &""
	_adapter_lease = 0
	_adapter_registry = null
	_adapter = null
	_adapter_sample = null
	_numeric_records.clear()
	_numeric_timeline = null
	_numeric_values.clear()


## 在可能发出目录变更信号后再次复核代次，拒绝 owner/租约切换后的旧资格。
## [br]
## @api private
func _has_adapter_lease(generation: int) -> bool:
	if (
		generation != _generation
		or _adapter_id == &""
		or _adapter == null
		or _adapter_registry == null
	):
		return false
	var valid: bool = _adapter_registry._has_lease(_adapter_id, _adapter_lease)
	return (
		valid
		and generation == _generation
		and _adapter != null
	)


## 数值提交要求视口和样机仍处于当前工具子树，且均未排队释放。
## [br]
## @api private
func _is_numeric_available(generation: int) -> bool:
	return (
		_has_adapter_lease(generation)
		and is_inside_tree()
		and not is_queued_for_deletion()
		and is_instance_valid(_adapter_sample)
		and _adapter_sample.is_inside_tree()
		and not _adapter_sample.is_queued_for_deletion()
		and _adapter_sample.get_parent() == _sample_root
	)


## 状态通知可同步撤销租约或样机；只清理仍属于旧代次的会话，重绑定的新会话保持不变。
## [br]
## @api private
func _accept_numeric_notification(generation: int) -> bool:
	if generation != _generation:
		return false
	if not _is_numeric_available(generation):
		if generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.preview_adapter_owner_lease_or_sample_expired_during"))
		return false
	return true


## 只遍历适配器返回的新样机子树，以有限节点数和深度接纳所有权。
## [br]
## @api private
func _is_bounded_sample(sample: Control) -> bool:
	var pending: Array[Node] = [sample]
	var depths: Array[int] = [1]
	var count: int = 0
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		var depth: int = depths.pop_back()
		count += 1
		if (
			count > 128
			or depth > 8
			or not is_instance_valid(node)
			or node.is_queued_for_deletion()
		):
			return false
		if node.get_child_count() > 128 - count - pending.size():
			return false
		for child: Node in node.get_children():
			pending.append(child)
			depths.append(depth + 1)
	return true


## 先存独立数值，再调用受信任绘制钩子；钩子可清理、重绑定或释放样机。
## 调用后不跨代次发布状态，不把旧快照提交给较新的目标。
## [br]
## @api private
func _apply_numeric_values(values: Dictionary, generation: int) -> bool:
	if not _is_numeric_available(generation):
		if generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.preview_adapter_owner_lease_or_sample_is_no"))
		return false
	if values.is_empty():
		_fail_custom(GFEditorText.text("action_queue.numeric_sampling_returned_no_complete_bounded_values"))
		return false
	var sample: Control = _adapter_sample
	var adapter: GFTweenPreviewAdapter = _adapter
	_numeric_values = values.duplicate()
	adapter._apply_sample(
		sample,
		values.duplicate()
	)
	if generation != _generation:
		return false
	if not _is_numeric_available(generation) or _adapter_sample != sample:
		if generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.preview.sample_invalidated"))
		return false
	_request_render()
	return true


## 准备完整数值时间轴并静态采样时间 0；所有绘制钩子后复核同一租约与代次。
## [br]
## @api private
func _prepare_numeric() -> bool:
	var start_generation: int = _generation
	if not _is_numeric_available(start_generation):
		if start_generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.numeric_preview_is_no_longer_configured_with_an"))
		return false
	_generation += 1
	var generation: int = _generation
	_clear_session()
	var captured: GFTweenPreviewPlan = GFTweenPreviewPlan.capture_numeric(_config, _numeric_records)
	if not captured.error.is_empty():
		_fail_custom(captured.error, captured.diagnostic)
		return false
	var timeline: GFTweenNumericTimeline = GFTweenNumericTimeline.capture(
		captured.get_numeric_definition(),
		_numeric_records
	)
	if not timeline.get_error().is_empty():
		_fail_custom(timeline.get_error())
		return false
	_plan = captured
	_numeric_timeline = timeline
	_restore_on_finish = captured.restore_on_finish
	_error = ""
	if not _apply_numeric_values(
		timeline.sample(0.0),
		generation
	):
		return false
	_set_state(&"ready")
	if (
		generation != _generation
		or _plan != captured
		or _state != &"ready"
	):
		return false
	if not _is_numeric_available(generation):
		if generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.preview.lease_expired"))
		return false
	return true


## 从准备或暂停继续冻结数值时间轴；旧 configure+play 入口先准备再播放。
## [br]
## @api private
func _play_numeric() -> bool:
	var start_generation: int = _generation
	if not _is_numeric_available(start_generation):
		if start_generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.numeric_preview_is_no_longer_configured_with_an"))
		return false
	if _state == &"paused" and _numeric_timeline != null:
		_generation += 1
		var paused_generation: int = _generation
		_error = ""
		if (
			(
				_direction > 0.0
				and _elapsed_seconds >= get_duration_seconds()
			)
			or (
				_direction < 0.0
				and _elapsed_seconds <= 0.0
			)
		):
			return _finish_numeric(paused_generation)
		_set_state(&"playing")
		return _accept_numeric_notification(paused_generation)
	if _state != &"ready" or _numeric_timeline == null:
		if not _prepare_numeric():
			return false
	_generation += 1
	var generation: int = _generation
	var captured: GFTweenPreviewPlan = _plan
	if not _apply_numeric_values(
		_numeric_timeline.sample(0.0),
		generation
	):
		return false
	_set_state(&"playing")
	return _accept_numeric_notification(generation) and _plan == captured


## 用显式有限时钟推进数值会话，空闲时也及时撤销失效 owner。
## [br]
## @api private
func _advance_numeric(delta: float) -> void:
	var generation: int = _generation
	if not _is_numeric_available(generation):
		if generation == _generation:
			_invalidate_numeric(GFEditorText.text("action_queue.preview_adapter_owner_lease_or_sample_expired"))
		return
	if _state != &"playing":
		return
	if (
		not is_finite(delta)
		or delta < 0.0
		or _numeric_timeline == null
	):
		_fail_custom(GFEditorText.text("action_queue.numeric_preview_requires_finite_nonnegative_time_and_a"))
		return
	var next_time: float = clampf(
		_elapsed_seconds + delta * _direction,
		0.0,
		get_duration_seconds()
	)
	if not _apply_numeric_values(
		_numeric_timeline.sample(next_time),
		generation
	):
		return
	_elapsed_seconds = next_time
	if (
		(
			_direction > 0.0
			and next_time >= get_duration_seconds()
		)
		or (
			_direction < 0.0
			and next_time <= 0.0
		)
	):
		var _finished: bool = _finish_numeric(generation)


## 完成仅更新工具状态；定位不会调用此路径，更不会发出来源 marker/业务完成通知。
## [br]
## @api private
func _finish_numeric(generation: int) -> bool:
	if _restore_on_finish and not _apply_numeric_values(_initial_values, generation):
		return false
	if generation != _generation:
		return false
	_set_state(&"finished")
	return _accept_numeric_notification(generation)


## 校验本地初值完整描述再取消旧会话，拒绝不改变原初值。
## [br]
## @api private
func _set_numeric_initial(property_name: StringName, value: Variant) -> bool:
	var next_records: Array[Dictionary] = _numeric_records.duplicate(true)
	var found: bool = false
	for record: Dictionary in next_records:
		if record["name"] == String(property_name):
			record["initial"] = value
			found = true
	var validation: String = _RECORDS_SCRIPT.validate_numeric(next_records)
	if not found or not validation.is_empty():
		return _reject_seek(GFEditorText.text("action_queue.numeric_initial_value_does_not_match_its_declared"))
	_generation += 1
	var generation: int = _generation
	_clear_session()
	_numeric_records = next_records
	_initial_values[String(property_name)] = value
	if not _apply_numeric_values(_initial_values, generation):
		return false
	_error = ""
	_set_state(&"idle")
	return generation == _generation


## 拒绝当前纯数值计划，不调用恢复钩子或业务回调；可在修正配置后重新播放。
## [br]
## @api private
func _fail_custom(message: String, diagnostic: Dictionary = {}) -> void:
	_generation += 1
	_clear_session()
	_error = message
	_diagnostic = diagnostic.duplicate(true)
	_set_state(&"error")


## 失效 owner/样机彻底撤销配置与所有权，不将旧值提交到重注册条目。
## [br]
## @api private
func _invalidate_numeric(message: String) -> void:
	_generation += 1
	_clear_session()
	_clear_adapter()
	_release_sample()
	_initial_values.clear()
	_config = null
	_error = message
	_set_state(&"error")


## 按当前目标类型创建隔离的二维、UI 或三维样机。
## [br]
## @api private
func _build_sample() -> void:
	_sample_root = Node.new()
	_sample_root.name = "PreviewSample"
	add_child(_sample_root)
	if _target_kind == 0:
		var polygon: Polygon2D = Polygon2D.new()
		polygon.polygon = PackedVector2Array(
			[
				Vector2(-24.0, -20.0),
				Vector2(32.0, 0.0),
				Vector2(-24.0, 20.0),
			]
		)
		polygon.color = _SAMPLE_COLOR
		_target = polygon
	elif _target_kind == 1:
		var rectangle: ColorRect = ColorRect.new()
		rectangle.color = _SAMPLE_COLOR
		rectangle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_target = rectangle
	else:
		var spatial: Node3D = Node3D.new()
		_target = spatial
		var mesh_instance: MeshInstance3D = MeshInstance3D.new()
		mesh_instance.mesh = BoxMesh.new()
		var material: StandardMaterial3D = StandardMaterial3D.new()
		material.albedo_color = _SAMPLE_COLOR
		material.roughness = 0.8
		mesh_instance.material_override = material
		spatial.add_child(mesh_instance)
		var camera: Camera3D = Camera3D.new()
		var camera_position: Vector3 = Vector3(
			3.5,
			2.5,
			5.0
		)
		camera.transform = Transform3D(
			Basis.looking_at(-camera_position),
			camera_position
		)
		camera.current = true
		_sample_root.add_child(camera)
		var light: DirectionalLight3D = DirectionalLight3D.new()
		light.rotation_degrees = Vector3(
			-35.0,
			-30.0,
			0.0
		)
		_sample_root.add_child(light)
	_target.name = "PreviewTarget"
	_sample_root.add_child(_target)


## 安排样机根节点释放并清除目标引用。
## [br]
## @api private
func _release_sample() -> void:
	if is_instance_valid(_sample_root):
		_sample_root.queue_free()
	_sample_root = null
	_target = null


## 终止当前有效 Tween 并清除实例引用。
## [br]
## @api private
func _clear_tween() -> void:
	if is_instance_valid(_tween):
		_tween.kill()
	_tween = null


## 清除当前 Tween、冻结计划和已播放时间。
## [br]
## @api private
func _clear_session() -> void:
	_clear_tween()
	_plan = null
	_controlled_plan = null
	_numeric_timeline = null
	_diagnostic.clear()
	_direction = 1.0
	_elapsed_seconds = 0.0


## 检查视口和目标是否仍在场景树中且未排队释放。
## [br]
## @api private
func _is_sample_available() -> bool:
	return (
		is_inside_tree()
		and not is_queued_for_deletion()
		and is_instance_valid(_target)
		and _target.is_inside_tree()
		and not _target.is_queued_for_deletion()
	)


## 按冻结计划创建暂停状态的原生 Tween 和所有属性步骤。
## [br]
## @api private
func _build_session_tween() -> bool:
	_tween = create_tween()
	_tween.pause()
	var _ignore_time_scale_result: Tween = _tween.set_ignore_time_scale(true)
	var _loop_result: Tween = _tween.set_loops(_plan.loop_count)
	for step: Dictionary in _plan.steps:
		var tweener: PropertyTweener = GFTweenActionStep.append_property_tweener(
			_tween,
			_target,
			_step_path(step),
			step.get("target_value"),
			_step_float(step, "duration"),
			_step_float(step, "delay"),
			_step_bool(step, "as_relative"),
			_step_bool(step, "parallel"),
			_step_int(step, "transition_type") as Tween.TransitionType,
			_step_int(step, "ease_type") as Tween.EaseType,
			_VARIANT_ACCESS_SCRIPT.get_option_dictionary(step, "easing_curve_data")
		)
		if tweener == null:
			_fail(GFEditorText.text("action_queue.unable_to_construct_the_validated_preview_step"))
			return false
	return true


## 保存定位拒绝原因、发出状态变更信号并返回 false。
## [br]
## @api private
func _reject_seek(message: String) -> bool:
	_error = message
	_diagnostic.clear()
	state_changed.emit()
	return false


## 将样机完整属性恢复为当前初值并请求渲染。
## [br]
## @api private
func _restore_initial_values() -> void:
	if not is_instance_valid(_target):
		return
	var generation: int = _generation
	var target: Node = _target
	var initial_values: Dictionary = _initial_values.duplicate()
	for key: Variant in initial_values:
		if key is String:
			var property_name: String = key
			target.set(
				property_name,
				initial_values[property_name]
			)
			if (
				generation != _generation
				or not is_instance_valid(target)
				or target != _target
			):
				return
	_request_render()


## 立即应用单个步骤目标值，并按步骤设置处理相对值。
## [br]
## @api private
func _apply_instant_step(step: Dictionary) -> void:
	var property_path: NodePath = _step_path(step)
	var value: Variant = step.get("target_value")
	if _step_bool(step, "as_relative"):
		value = _relative_value(
			_target.get_indexed(property_path),
			value
		)
	_target.set_indexed(property_path, value)


## 为数值、向量或颜色叠加相对值；不兼容时返回目标值本身。
## [br]
## @api private
func _relative_value(current: Variant, next: Variant) -> Variant:
	if (
		(
			current is int
			or current is float
		)
		and (
			next is int
			or next is float
		)
	):
		return _number_value(current) + _number_value(next)
	if current is Vector2 and next is Vector2:
		var current_vector: Vector2 = current
		var next_vector: Vector2 = next
		return current_vector + next_vector
	if current is Vector3 and next is Vector3:
		var current_vector: Vector3 = current
		var next_vector: Vector3 = next
		return current_vector + next_vector
	if current is Color and next is Color:
		var current_color: Color = current
		var next_color: Color = next
		return current_color + next_color
	return next


## 完成播放、记录总时长，并按计划策略恢复初值和更新状态。
## [br]
## @api private
func _finish_playback() -> void:
	var generation: int = _generation
	_clear_tween()
	_elapsed_seconds = 0.0 if _controlled_plan != null and _direction < 0.0 else get_duration_seconds()
	if _restore_on_finish:
		_restore_initial_values()
		if generation != _generation:
			return
	_request_render()
	_set_state(&"finished")


## 应用纯采样值；目标为工具自行构建的原生节点，不包含项目脚本。
## [br]
## @api private
func _apply_controlled_sample(time_seconds: float) -> void:
	var generation: int = _generation
	var target: Node = _target
	var values: Dictionary = _controlled_plan.sample(time_seconds)
	for key: Variant in values:
		if key is String:
			var property_name: String = key
			target.set(
				property_name,
				values[key]
			)
			if (
				generation != _generation
				or not is_instance_valid(target)
				or target != _target
			):
				return
	_request_render()


## 终止会话、恢复初值并进入错误状态。
## [br]
## @api private
func _fail(message: String, diagnostic: Dictionary = {}) -> void:
	_clear_session()
	_restore_initial_values()
	_error = message
	_diagnostic = diagnostic.duplicate(true)
	_set_state(&"error")


## 保存播放状态并发出状态变更信号。
## [br]
## @api private
func _set_state(state: StringName) -> void:
	_state = state
	if _error.is_empty():
		_diagnostic.clear()
	state_changed.emit()


## 请求子视口在下一次更新时渲染一帧。
## [br]
## @api private
func _request_render() -> void:
	render_target_update_mode = SubViewport.UPDATE_ONCE


## 从冻结步骤读取属性路径；字段类型不匹配时返回空路径。
## [br]
## @api private
func _step_path(step: Dictionary) -> NodePath:
	var value: Variant = step.get("property_name")
	if value is NodePath:
		var result: NodePath = value
		return result
	return NodePath()


## 读取冻结步骤中的浮点字段；类型不匹配时返回零。
## [br]
## @api private
func _step_float(step: Dictionary, key: String) -> float:
	var value: Variant = step.get(key)
	if value is float:
		var result: float = value
		return result
	return 0.0


## 读取冻结步骤中的整数枚举字段；类型不匹配时返回零。
## [br]
## @api private
func _step_int(step: Dictionary, key: String) -> int:
	var value: Variant = step.get(key)
	if value is int:
		var result: int = value
		return result
	return 0


## 读取冻结步骤中的布尔字段；类型不匹配时返回 false。
## [br]
## @api private
func _step_bool(step: Dictionary, key: String) -> bool:
	var value: Variant = step.get(key)
	if value is bool:
		var result: bool = value
		return result
	return false


## 将整数或浮点 Variant 转为浮点数；其他类型返回零。
## [br]
## @api private
func _number_value(value: Variant) -> float:
	if value is float:
		var float_value: float = value
		return float_value
	if value is int:
		var int_value: int = value
		return float(int_value)
	return 0.0


# --- 信号处理函数 ---

## 尺寸变化时将样机画布原点移到子视口中心并请求渲染。
## [br]
## @api private
func _on_size_changed() -> void:
	if not is_inside_tree():
		return
	canvas_transform = Transform2D(
		0.0,
		Vector2(size) * 0.5
	)
	if _adapter_id != &"" and _sample_root is Control:
		var root: Control = _sample_root
		root.position = -Vector2(size) * 0.5
		root.size = Vector2(size)
	_request_render()
