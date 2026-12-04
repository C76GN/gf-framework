@tool

## GFTweenPreviewPlan: 编辑器预览使用的受限 Tween 数据快照。
##
## 只读取精确基类配置和步骤的字段，不调用来源资源的实例方法。
## 标记通知与运行时时钟选项不进入计划；调用方负责独立预览目标和播放生命周期。
## 原生与受控预览共享工具侧准入；受控插值由运行时计划采样，不降级为单向预览。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
class_name GFTweenPreviewPlan
extends RefCounted


# --- 常量 ---

## 用于严格识别 Tween 配置资源的脚本。
## [br]
## @api private
const _CONFIG_SCRIPT = preload("res://addons/gf/extensions/action_queue/tween/gf_tween_action_config.gd")

## 用于严格识别 Tween 步骤资源的脚本。
## [br]
## @api private
const _STEP_SCRIPT = preload("res://addons/gf/extensions/action_queue/tween/gf_tween_action_step.gd")

## 捕获原生 Curve 的独立纯值数据并提供采样计数。
## [br]
## @api private
const _EASING_CURVE_SCRIPT = preload("res://addons/gf/extensions/action_queue/tween/gf_tween_easing_curve.gd")

## 读取捕获字典中的可选字段。
## [br]
## @api private
const _VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 准入、初值与属性选择器共用的有限原生目录。
## [br]
## @api private
const _RECORDS_SCRIPT = preload("res://addons/gf/extensions/action_queue/tween/gf_tween_property_records.gd")

## 单份预览计划允许捕获的最多步骤数。
## [br]
## @api private
const _MAX_STEPS: int = 128

## 单份预览计划允许的最大有限循环次数。
## [br]
## @api private
const _MAX_LOOPS: int = 32

## 预览计划允许的最大总时长秒数。
## [br]
## @api private
const _MAX_SECONDS: float = 120.0

## 属性数值分量允许的最大绝对值。
## [br]
## @api private
const _MAX_VALUE_MAGNITUDE: float = 1000000.0

## 单份计划允许累计的最大曲线烘焙采样数。
## [br]
## @api private
const _MAX_CURVE_SAMPLES: int = 65536

## 单份计划允许累计的最大曲线控制点数。
## [br]
## @api private
const _MAX_CURVE_POINTS: int = 4096


# --- 公共变量 ---

## 整组拒绝原因；空字符串表示计划可执行，拒绝时 steps 为空。
## [br]
## @api framework_internal
var error: String = ""

## 同一拒绝链产生的作者位置；成功时为空，全局错误使用 step_index = -1。
## 显示文案不作为位置协议；步骤索引为来源数组的零基索引。
## [br]
## @api framework_internal
## [br]
## @schema diagnostic: Dictionary，空或 step_index: int、field: StringName、error_kind: StringName、message: String；field 为空时只定位步骤。
var diagnostic: Dictionary = {}

## 已通过校验并与来源资源脱离的属性步骤。
## [br]
## @api framework_internal
## [br]
## @schema steps: Array[Dictionary]，每项包含 property_name: NodePath、target_value: 有限数值或 Vector2/Vector3/Color、duration: float、delay: float、as_relative: bool、parallel: bool、transition_type: int、ease_type: int、easing_curve_data: Dictionary（空或独立的 positions/tangents/modes/bake_resolution/value_range 纯值曲线数据）；duration 与 delay 已完成缩放。
var steps: Array[Dictionary] = []

## 有限播放次数，成功计划取值为 1 至 32。
## [br]
## @api framework_internal
var loop_count: int = 1

## 正常完成时是否恢复预览基线；停止和复位由预览控制器单独处理。
## [br]
## @api framework_internal
var restore_on_finish: bool = false

## 实际时间轴总时长；每个并行组取最大延迟加时长，串行组求和后乘有限循环次数。
## 全零时长计划为 0，并沿用瞬时步骤只应用一轮的预览语义。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
var duration_seconds: float = 0.0

## 本会话是否需要运行时受控采样。
## [br]
## @api framework_internal
var controlled: bool = false

## 本会话是否沿完整周期返回初值。
## [br]
## @api framework_internal
var ping_pong: bool = false


# --- 框架内部方法 ---

## 捕获完整预览计划；任一步骤不支持时整组拒绝，不改写来源资源。
## [br]
## @api framework_internal
## [br]
## @param config: 精确使用 GFTweenActionConfig 脚本的资源；子类与其他脚本均拒绝。
## [br]
## @param target_kind: 0 为 2D，1 为 UI，2 为 3D。
## [br]
## @return: 始终返回计划，通过 error 判断成功；失败计划没有部分可执行步骤。
static func capture(config: Resource, target_kind: int) -> GFTweenPreviewPlan:
	return _capture_properties(
		config,
		get_properties(target_kind)
	)


## 从精确原生配置捕获受限数值步骤；属性来自已注册描述，不探测来源对象。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param config: 精确原生配置。
## [br]
## @param records: 已验证直接数值描述。
## [br]
## @schema records: Array[Dictionary]，同 GFTweenNumericTimeline.capture 的 properties。
## [br]
## @return: 独立快照，失败无部分步骤。
static func capture_numeric(config: Resource, records: Array[Dictionary]) -> GFTweenPreviewPlan:
	var properties: Dictionary = {}
	var record_error: String = _RECORDS_SCRIPT.validate_numeric(records)
	if not record_error.is_empty():
		return _reject(
			GFTweenPreviewPlan.new(),
			record_error
		)
	for record: Dictionary in records:
		properties[record["name"]] = record["initial"]
	var plan: GFTweenPreviewPlan = _capture_properties(config, properties)
	plan.controlled = true
	return plan


## 从冻结原生初值提取受控步骤实际需要的根属性，不读取样机或来源对象。
## rotation_degrees 从规范 rotation 弧度初值派生；只输出步骤所需的角度单位。
## 同计划混用两个 rotation 别名、缺失或非法纯值时整组返回空字典。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param captured_steps: 已通过预览捕获的有界纯值步骤。
## [br]
## @param initial_values: 工具侧冻结的原生完整根属性初值；rotation 使用弧度。
## [br]
## @schema captured_steps: Array[Dictionary]，字段同本类 steps；最多 128 项。
## [br]
## @schema initial_values: Dictionary，String 完整属性名映射到有限 int/float/Vector2/Vector3/Color。
## [br]
## @return: 完整受控基线；不能完整提取或存在角度别名冲突时为空。
## [br]
## @schema return: Dictionary，String 步骤根名映射到有限 int/float/Vector2/Vector3/Color；不同时包含 rotation 与 rotation_degrees。
static func build_controlled_baseline(captured_steps: Array[Dictionary], initial_values: Dictionary) -> Dictionary:
	var baseline: Dictionary = {}
	if captured_steps.is_empty() or captured_steps.size() > _MAX_STEPS:
		return baseline
	for step: Dictionary in captured_steps:
		var path_value: Variant = step.get("property_name")
		if not path_value is NodePath:
			return {}
		var property_path: NodePath = path_value
		var root_name: String = String(property_path).get_slice(":", 0)
		if baseline.has(root_name):
			continue
		if (
			(
				root_name == "rotation"
				and baseline.has("rotation_degrees")
			)
			or (
				root_name == "rotation_degrees"
				and baseline.has("rotation")
			)
		):
			return {}
		var value: Variant = initial_values.get(root_name)
		if root_name == "rotation_degrees":
			var rotation_value: Variant = initial_values.get("rotation")
			if rotation_value is float or rotation_value is int:
				value = rad_to_deg(_read_number(rotation_value))
			elif rotation_value is Vector3:
				var rotation: Vector3 = rotation_value
				value = Vector3(
					rad_to_deg(rotation.x),
					rad_to_deg(rotation.y),
					rad_to_deg(rotation.z)
				)
			else:
				return {}
		if not _validate_value(value, value).is_empty():
			return {}
		baseline[root_name] = value
	return baseline


## 从冻结字段创建公共数值 facade 的纯数据输入；不含 Resource、marker 或执行上下文。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return: 独立定义；拒绝计划为空。
## [br]
## @schema return: Dictionary，steps: Array[Dictionary]（同本类 steps）、loop_count: int、duration_scale: float=1.0、ping_pong: bool。
func get_numeric_definition() -> Dictionary:
	if not error.is_empty():
		return {}
	return {
		"steps": steps.duplicate(true),
		"loop_count": loop_count,
		"duration_scale": 1.0,
		"ping_pong": ping_pong,
	}


## 用已验证的纯值快照重建受控配置，不暴露来源资源或 marker。
## [br]
## @api framework_internal
## [br]
## @return: 全新配置与步骤，时长已缩放，供运行时计划编译。
func make_controlled_config() -> GFTweenActionConfig:
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	config.enable_playback_control = true
	config.ping_pong = ping_pong
	config.loop_count = loop_count
	for data: Dictionary in steps:
		var step: GFTweenActionStep = GFTweenActionStep.new()
		for field: StringName in [
			&"property_name",
			&"target_value",
			&"duration",
			&"delay",
			&"as_relative",
			&"parallel",
			&"transition_type",
			&"ease_type",
		]:
			step.set(
				field,
				data.get(String(field))
			)
		step.easing_curve = _EASING_CURVE_SCRIPT.create_curve(_VARIANT_ACCESS_SCRIPT.get_option_dictionary(data, "easing_curve_data"))
		config.steps.append(step)
	return config


## 返回预览目标的完整初值；每次返回独立字典，不含相互覆盖的角度别名。
## [br]
## @api framework_internal
## [br]
## @param kind: 0 为 2D，1 为 UI，2 为 3D。
## [br]
## @return: 目标初值字典；未知类型返回空字典。
## [br]
## @schema return: Dictionary，String 属性名映射到 float、Vector2、Vector3 或 Color 初值；2D 为 position/rotation/scale/modulate/self_modulate，UI 另有 size/pivot_offset，3D 为 position/rotation/scale。
static func get_initial_values(kind: int) -> Dictionary:
	return _RECORDS_SCRIPT.get_native_values(kind)


## 返回允许预览的顶层属性与其基线值，用于约束目标类型及合法分量路径。
## [br]
## @api framework_internal
## [br]
## @param kind: 0 为 2D，1 为 UI，2 为 3D。
## [br]
## @return: 属性白名单；未知类型返回空字典。
## [br]
## @schema return: Dictionary，字段同 get_initial_values()，另外包含 rotation_degrees 的 float 或 Vector3 基线值。
static func get_properties(kind: int) -> Dictionary:
	return _RECORDS_SCRIPT.get_native_values(kind, true)


## 校验完整属性初值，复用计划的类型、有限值与幅度约束。
## [br]
## @api framework_internal
## [br]
## @param property_name: get_initial_values() 中的完整属性名；不接受分量或角度别名。
## [br]
## @param value: 候选初值。
## [br]
## @param kind: 0 为 2D，1 为 UI，2 为 3D。
## [br]
## @return: 合法时为空字符串，否则为拒绝原因。
## [br]
## @schema value: Variant，须与基线同型或为兼容的 int/float，所有数值分量有限且绝对值不超过 1000000。
static func validate_initial_value(
	property_name: StringName,
	value: Variant,
	kind: int
) -> String:
	var initial_values: Dictionary = get_initial_values(kind)
	var property_text: String = String(property_name)
	if not initial_values.has(property_text):
		return GFEditorText.text("action_queue.this_property_is_unsupported_as_a_preview_default")
	return _validate_value(
		value,
		initial_values[property_text]
	)


# --- 私有/辅助方法 ---

## 捕获完整来源字段，原生与注册数值目录共用精确脚本、预算和类型约束。
## [br]
## @api private
static func _capture_properties(config: Resource, properties: Dictionary) -> GFTweenPreviewPlan:
	var plan: GFTweenPreviewPlan = GFTweenPreviewPlan.new()
	if properties.is_empty():
		return _reject(
			plan,
			GFEditorText.text("action_queue.unknown_preview_target_type"),
			-1,
			&"",
			&"unsupported_target"
		)
	if not _has_exact_script(config, _CONFIG_SCRIPT):
		return _reject(
			plan,
			GFEditorText.text("action_queue.config.original_script_required"),
			-1,
			&"",
			&"unsupported_config"
		)
	var ping_pong_value: Variant = config.get(&"ping_pong")
	var control_value: Variant = config.get(&"enable_playback_control")
	if not (ping_pong_value is bool) or not (control_value is bool):
		return _reject(
			plan,
			GFEditorText.text("action_queue.ping_pong_and_enable_playback_control_must_be")
		)
	var captured_ping_pong: bool = ping_pong_value
	var playback_control: bool = control_value
	plan.ping_pong = captured_ping_pong
	plan.controlled = captured_ping_pong or playback_control

	var steps_value: Variant = config.get(&"steps")
	if not (steps_value is Array):
		return _reject(
			plan,
			GFEditorText.text("action_queue.the_steps_property_must_be_an_array"),
			-1,
			&"steps",
			&"invalid_steps"
		)
	var source_steps: Array = steps_value
	if source_steps.is_empty() or source_steps.size() > _MAX_STEPS:
		return _reject(
			plan,
			GFEditorText.text("action_queue.a_preview_requires_1_to_steps") % _MAX_STEPS,
			-1,
			&"steps",
			&"step_budget"
		)

	var loop_value: Variant = config.get(&"loop_count")
	if not (loop_value is int):
		return _reject(
			plan,
			GFEditorText.text("action_queue.loop_count_must_be_an_integer"),
			-1,
			&"loop_count",
			&"invalid_loop_count"
		)
	var loops: int = loop_value
	if loops < 1 or loops > _MAX_LOOPS:
		return _reject(
			plan,
			GFEditorText.text("action_queue.a_preview_supports_1_to_finite_loops") % _MAX_LOOPS,
			-1,
			&"loop_count",
			&"invalid_loop_count"
		)
	plan.loop_count = loops

	var scale_value: Variant = config.get(&"duration_scale")
	var duration_scale: float = _read_number(scale_value)
	if not is_finite(duration_scale) or duration_scale < 0.0:
		return _reject(
			plan,
			GFEditorText.text("action_queue.duration_scale_must_be_a_finite_nonnegative_number"),
			-1,
			&"duration_scale",
			&"invalid_duration_scale"
		)
	var restore_value: Variant = config.get(&"restore_initial_values_on_finish")
	if not (restore_value is bool):
		return _reject(
			plan,
			GFEditorText.text("action_queue.restore_initial_values_on_finish_must_be_a")
		)
	var restore_finish: bool = restore_value
	plan.restore_on_finish = restore_finish

	var total_seconds: float = 0.0
	var completed_groups_seconds: float = 0.0
	var current_group_seconds: float = 0.0
	var curve_sample_count: int = 0
	var curve_point_count: int = 0
	for index: int in range(source_steps.size()):
		var step_value: Variant = source_steps[index]
		if not (step_value is Resource):
			return _reject(
				plan,
				GFEditorText.text("action_queue.step_must_contain_a_gftweenactionstep_resource") % (index + 1),
				index,
				&"",
				&"invalid_step"
			)
		var source_step: Resource = step_value
		var step_error: String = _capture_step(
			plan,
			source_step,
			properties,
			duration_scale,
			index
		)
		if not step_error.is_empty():
			return _reject(
				plan,
				GFEditorText.text("action_queue.step.summary")
				% [index + 1, step_error]
			)
		var captured_step: Dictionary = plan.steps[plan.steps.size() - 1]
		var curve_data: Dictionary = _VARIANT_ACCESS_SCRIPT.get_option_dictionary(captured_step, "easing_curve_data")
		curve_sample_count += _EASING_CURVE_SCRIPT.get_sample_count(curve_data)
		curve_point_count += _EASING_CURVE_SCRIPT.get_point_count(curve_data)
		if curve_sample_count > _MAX_CURVE_SAMPLES or curve_point_count > _MAX_CURVE_POINTS:
			return _reject(
				plan,
				GFEditorText.text("action_queue.preview_curves_may_contain_at_most_65_536"),
				index,
				&"easing_curve",
				&"curve_budget"
			)
		var duration_value: Variant = captured_step["duration"]
		var delay_value: Variant = captured_step["delay"]
		var effective_duration: float = _read_number(duration_value)
		var effective_delay: float = _read_number(delay_value)
		total_seconds += effective_duration + effective_delay
		if (not is_finite(total_seconds) or total_seconds * float(loops) * (2.0 if plan.ping_pong else 1.0) > _MAX_SECONDS):
			return _reject(
				plan,
				GFEditorText.text("action_queue.the_upper_bound_on_the_sum_of_all"),
				-1,
				&"duration_scale",
				&"duration_budget"
			)
		var parallel_value: Variant = captured_step["parallel"]
		var parallel: bool = false
		if parallel_value is bool:
			parallel = parallel_value
		if not parallel and index > 0:
			completed_groups_seconds += current_group_seconds
			current_group_seconds = 0.0
		current_group_seconds = maxf(
			current_group_seconds,
			effective_duration + effective_delay
		)
	plan.duration_seconds = ((completed_groups_seconds + current_group_seconds) * float(loops) * (2.0 if plan.ping_pong else 1.0))
	return plan


## 拒绝计划并清除所有已捕获步骤；外层步骤编号包装保留内层的首次字段位置。
## [br]
## @api private
static func _reject(
	plan: GFTweenPreviewPlan,
	message: String,
	step_index: int = -1,
	field: StringName = &"",
	error_kind: StringName = &"invalid_plan"
) -> GFTweenPreviewPlan:
	plan.steps.clear()
	plan.error = message
	if plan.diagnostic.is_empty():
		plan.diagnostic = {
			"step_index": step_index,
			"field": field,
			"error_kind": error_kind,
			"message": message,
		}
	else:
		plan.diagnostic["message"] = message
	return plan


## 记录单步原始位置，不解析已本地化的说明；整体捕获负责丢弃所有步骤。
## [br]
## @api private
static func _reject_step(
	plan: GFTweenPreviewPlan,
	step_index: int,
	field: StringName,
	error_kind: StringName,
	message: String
) -> String:
	plan.diagnostic = {
		"step_index": step_index,
		"field": field,
		"error_kind": error_kind,
		"message": message,
	}
	return message


## 检查资源实例是否直接使用指定脚本。
## [br]
## @api private
static func _has_exact_script(resource: Resource, expected_script: Script) -> bool:
	if not is_instance_valid(resource):
		return false
	var script_value: Variant = resource.get_script()
	if not (script_value is Script):
		return false
	var resource_script: Script = script_value
	return resource_script == expected_script


## 校验并将单个来源步骤复制为预览计划中的纯值步骤数据。
## [br]
## @api private
static func _capture_step(
	plan: GFTweenPreviewPlan,
	source: Resource,
	properties: Dictionary,
	duration_scale: float,
	step_index: int
) -> String:
	if not _has_exact_script(source, _STEP_SCRIPT):
		return _reject_step(
			plan,
			step_index,
			&"",
			&"unsupported_step",
			GFEditorText.text("action_queue.only_step_resources_that_use_the_original_gftweenactionstep")
		)
	var path_value: Variant = source.get(&"property_name")
	if not (path_value is NodePath):
		return _reject_step(
			plan,
			step_index,
			&"property_name",
			&"invalid_property_path",
			GFEditorText.text("action_queue.property_name_must_be_a_nodepath")
		)
	var property_path: NodePath = path_value
	var baseline: Variant = _get_property_baseline(property_path, properties)
	if baseline == null:
		return _reject_step(
			plan,
			step_index,
			&"property_name",
			&"unsupported_property",
			GFEditorText.text("action_queue.the_current_preview_target_does_not_support_select") % String(property_path)
		)
	var target_value: Variant = source.get(&"target_value")
	var value_error: String = _validate_value(target_value, baseline)
	if not value_error.is_empty():
		return _reject_step(
			plan,
			step_index,
			&"target_value",
			&"invalid_target_value",
			value_error
		)

	var duration: float = _read_number(source.get(&"duration"))
	var delay: float = _read_number(source.get(&"delay"))
	if (
		not is_finite(duration)
		or duration < 0.0
		or not is_finite(delay)
		or delay < 0.0
	):
		var time_field: StringName = &"duration" if not is_finite(duration) or duration < 0.0 else &"delay"
		return _reject_step(
			plan,
			step_index,
			time_field,
			&"invalid_step_time",
			GFEditorText.text("action_queue.duration_and_delay_must_be_finite_nonnegative_numbers")
		)
	var effective_duration: float = duration * duration_scale
	var effective_delay: float = delay * duration_scale
	if not is_finite(effective_duration) or not is_finite(effective_delay):
		return _reject_step(
			plan,
			step_index,
			&"duration",
			&"invalid_scaled_time",
			GFEditorText.text("action_queue.scaled_duration_and_delay_must_be_finite_numbers")
		)

	var relative_value: Variant = source.get(&"as_relative")
	var parallel_value: Variant = source.get(&"parallel")
	if not (relative_value is bool) or not (parallel_value is bool):
		var flag_field: StringName = &"as_relative" if not relative_value is bool else &"parallel"
		return _reject_step(
			plan,
			step_index,
			flag_field,
			&"invalid_step_flag",
			GFEditorText.text("action_queue.as_relative_and_parallel_must_be_booleans")
		)
	var relative: bool = relative_value
	var parallel: bool = parallel_value
	var transition_value: Variant = source.get(&"transition_type")
	var ease_value: Variant = source.get(&"ease_type")
	if not (transition_value is int) or not (ease_value is int):
		var enum_field: StringName = &"transition_type" if not transition_value is int else &"ease_type"
		return _reject_step(
			plan,
			step_index,
			enum_field,
			&"invalid_easing",
			GFEditorText.text("action_queue.transition_type_and_ease_type_must_be_valid")
		)
	var transition: int = transition_value
	var ease_kind: int = ease_value
	if transition < Tween.TRANS_LINEAR or transition > Tween.TRANS_SPRING:
		return _reject_step(
			plan,
			step_index,
			&"transition_type",
			&"invalid_transition",
			GFEditorText.text("action_queue.transition_type_is_outside_its_enum_range")
		)
	if ease_kind < Tween.EASE_IN or ease_kind > Tween.EASE_OUT_IN:
		return _reject_step(
			plan,
			step_index,
			&"ease_type",
			&"invalid_ease",
			GFEditorText.text("action_queue.ease_type_is_outside_its_enum_range")
		)
	var curve_value: Variant = source.get(&"easing_curve")
	if curve_value != null and not (curve_value is Curve):
		return _reject_step(
			plan,
			step_index,
			&"easing_curve",
			&"invalid_curve",
			GFEditorText.text("action_queue.easing_curve_must_be_a_native_curve_or")
		)
	var source_curve: Curve = null
	if curve_value is Curve:
		source_curve = curve_value
	var curve_capture: Dictionary = _EASING_CURVE_SCRIPT.capture(source_curve)
	var curve_error: String = _VARIANT_ACCESS_SCRIPT.get_option_string(curve_capture, "error")
	if not curve_error.is_empty():
		return _reject_step(
			plan,
			step_index,
			&"easing_curve",
			&"invalid_curve",
			GFEditorText.text("action_queue.invalid_easing_curve") % curve_error
		)
	var curve_data: Dictionary = _VARIANT_ACCESS_SCRIPT.get_option_dictionary(curve_capture, "data")

	plan.steps.append(
		{
			"property_name": property_path,
			"target_value": target_value,
			"duration": effective_duration,
			"delay": effective_delay,
			"as_relative": relative,
			"parallel": parallel,
			"transition_type": transition,
			"ease_type": ease_kind,
			"easing_curve_data": curve_data,
		}
	)
	return ""


## 解析属性白名单路径并返回对应类型的基线值或数值分量基线。
## [br]
## @api private
static func _get_property_baseline(property_path: NodePath, properties: Dictionary) -> Variant:
	var parts: PackedStringArray = String(property_path).split(":")
	if (
		parts.is_empty()
		or parts.size() > 2
		or not properties.has(parts[0])
	):
		return null
	var baseline: Variant = properties[parts[0]]
	if parts.size() == 1:
		return baseline
	var component: String = parts[1]
	if (
		baseline is Vector2
		and (
			component == "x"
			or component == "y"
		)
	):
		return 0.0
	if (
		baseline is Vector3
		and (
			component == "x"
			or component == "y"
			or component == "z"
		)
	):
		return 0.0
	if (
		baseline is Color
		and (
			component == "r"
			or component == "g"
			or component == "b"
			or component == "a"
		)
	):
		return 0.0
	return null


## 校验候选值是否与基线类型兼容且处于有限数值范围内。
## [br]
## @api private
static func _validate_value(value: Variant, baseline: Variant) -> String:
	if baseline is float or baseline is int:
		if not (value is int) and not (value is float):
			return GFEditorText.text("action_queue.the_target_value_must_be_numeric_and_compatible")
	elif typeof(value) != typeof(baseline):
		return GFEditorText.text("action_queue.the_target_value_must_have_the_same_type")
	if not _is_bounded_value(value):
		return GFEditorText.text("action_queue.the_target_value_must_be_finite_each_numeric")
	return ""


## 将整数或浮点 Variant 转为浮点数；其他类型返回 NAN。
## [br]
## @api private
static func _read_number(value: Variant) -> float:
	if value is float:
		var float_value: float = value
		return float_value
	if value is int:
		var int_value: int = value
		return float(int_value)
	return NAN


## 判断数值是否有限且绝对值未超过预览上限。
## [br]
## @api private
static func _is_bounded_number(value: float) -> bool:
	return is_finite(value) and absf(value) <= _MAX_VALUE_MAGNITUDE


## 检查数值或 Vector2、Vector3、Color 的全部分量是否在允许范围内。
## [br]
## @api private
static func _is_bounded_value(value: Variant) -> bool:
	if value is float or value is int:
		return _is_bounded_number(_read_number(value))
	if value is Vector2:
		var vector: Vector2 = value
		return _is_bounded_number(vector.x) and _is_bounded_number(vector.y)
	if value is Vector3:
		var vector: Vector3 = value
		return (
			_is_bounded_number(vector.x)
			and _is_bounded_number(vector.y)
			and _is_bounded_number(vector.z)
		)
	if value is Color:
		var color: Color = value
		return (
			_is_bounded_number(color.r)
			and _is_bounded_number(color.g)
			and _is_bounded_number(color.b)
			and _is_bounded_number(color.a)
		)
	return false
