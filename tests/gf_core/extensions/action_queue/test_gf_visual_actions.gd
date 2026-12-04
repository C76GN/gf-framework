## 测试 GFMoveTweenAction、GFFlashAction、GFShaderParameterAction、GFAudioAction 与 GFTweenActionStep 的基础行为。
extends GutTest


class AudioUtilityProbe:
	extends GFAudioUtility

	var played_paths: Array[String] = []
	var played_clip_ids: Array[StringName] = []

	func init() -> void:
		pass


	func dispose() -> void:
		pass


	func play_sfx_handle(path: String) -> GFAudioEmitterHandle:
		played_paths.append(path)
		return GFAudioEmitterHandle.new()


	func play_sfx_from_bank_handle(_bank: GFAudioBank, clip_id: StringName) -> GFAudioEmitterHandle:
		played_clip_ids.append(clip_id)
		return GFAudioEmitterHandle.new()


class AdmissionBackend extends GFAudioBackend:
	var plays: int = 0
	var rejection: GFAudioPlaybackRegionResult

	func can_handle_clip(
		_clip: GFAudioClip,
		channel: StringName,
		_context: Dictionary = {}
	) -> bool:
		return channel == &"sfx"


	func evaluate_playback_region(
		_clip: GFAudioClip,
		_channel: StringName,
		_region: GFAudioPlaybackRegion,
		_context: Dictionary = {}
	) -> GFAudioPlaybackRegionResult:
		rejection = GFAudioPlaybackRegionResult.new()
		rejection.status = GFAudioPlaybackRegionResult.Status.INVALID
		rejection.reason = &"backend_region_rejected"
		return rejection


	func play_sfx_clip(_clip: GFAudioClip, _options: Dictionary = {}) -> GFAudioEmitterHandle:
		plays += 1
		var handle: GFAudioEmitterHandle = GFAudioEmitterHandle.new()
		handle.stop()
		return handle


class ControlledAudioAssets extends GFAssetUtility:
	var pending: Callable
	var immediate: bool = false

	func _load_resource_async(
		_path: String,
		on_loaded: Callable,
		_type_hint: String = "",
		_options: Dictionary = {}
	) -> void:
		if immediate:
			on_loaded.call(null, ERR_CANT_OPEN)
		else:
			pending = on_loaded


class ManualTweenTarget extends Object:
	var other: float = 0.0
	var on_read: Callable
	var value: float = 0.0:
		get:
			if on_read.is_valid():
				var callback: Callable = on_read
				on_read = Callable()
				callback.call()
			return value


class RestartingActionTarget extends Node2D:
	var on_write: Callable
	var tint: Color = Color.WHITE:
		set(value):
			tint = value
			_notify_write()
	var effect_material: ShaderMaterial:
		set(value):
			effect_material = value
			_notify_write()

	func _notify_write() -> void:
		if on_write.is_valid():
			var callback: Callable = on_write
			on_write = Callable()
			callback.call()


class ManualSignalAction:
	extends GFVisualAction

	var executed: bool = false
	var cancelled: bool = false
	var paused: bool = false
	var resumed: bool = false

	func execute() -> GFActionExecution:
		executed = true
		return _begin_execution()


	func cancel() -> void:
		cancelled = true
		_confirm_cancelled()


	func pause() -> void:
		paused = true


	func resume() -> void:
		resumed = true


	func complete() -> void:
		_confirm_success()


class ProbeAction:
	extends GFVisualAction

	var executed: bool = false
	var cancel_count: int = 0
	var pause_count: int = 0
	var resume_count: int = 0
	var finish_count: int = 0

	func execute() -> GFActionExecution:
		executed = true
		return GFActionExecution.success()


	func cancel() -> void:
		cancel_count += 1
		_confirm_cancelled()


	func pause() -> void:
		pause_count += 1


	func resume() -> void:
		resume_count += 1


	func finish() -> void:
		finish_count += 1
		_confirm_success()


class CallbackProbeAction:
	extends GFVisualAction

	var execute_callback: Callable
	var execute_count: int = 0

	func _init(p_execute_callback: Callable = Callable()) -> void:
		execute_callback = p_execute_callback


	func execute() -> GFActionExecution:
		execute_count += 1
		if execute_callback.is_valid():
			execute_callback.call()
		return GFActionExecution.success()


## 控制 hook 同步反调所属 composite；只反调一次，避免旧实现耗尽调用栈。
class ReentrantCompositeControlAction:
	extends GFVisualAction

	var control_owner: Object
	var cancel_count: int = 0
	var pause_count: int = 0
	var resume_count: int = 0
	var finish_count: int = 0
	var reenter_cancel: bool = false
	var reenter_pause: bool = false
	var reenter_resume: bool = false
	var reenter_finish: bool = false

	func execute() -> GFActionExecution:
		return _begin_execution()


	func cancel() -> void:
		cancel_count += 1
		if (
			reenter_cancel
			and cancel_count == 1
			and is_instance_valid(control_owner)
		):
			control_owner.call(&"cancel")
		_confirm_cancelled()


	func pause() -> void:
		pause_count += 1
		if (
			reenter_pause
			and pause_count == 1
			and is_instance_valid(control_owner)
		):
			control_owner.call(&"pause")


	func resume() -> void:
		resume_count += 1
		if (
			reenter_resume
			and resume_count == 1
			and is_instance_valid(control_owner)
		):
			control_owner.call(&"resume")


	func finish() -> void:
		finish_count += 1
		if (
			reenter_finish
			and finish_count == 1
			and is_instance_valid(control_owner)
		):
			control_owner.call(&"finish")
		_confirm_success()


func after_each() -> void:
	if Gf.has_architecture():
		var arch: GFArchitecture = Gf.get_architecture()
		if arch != null:
			arch.dispose()

	await Gf.set_architecture(GFArchitecture.new())
	await get_tree().process_frame


func _configured_tween_action(action: GFVisualAction) -> GFConfiguredTweenAction:
	if action is GFConfiguredTweenAction:
		return action
	return null


func _get_created_tween(previous_tweens: Array[Tween]) -> Tween:
	var created_tweens: Array[Tween] = []
	for tween: Tween in get_tree().get_processed_tweens():
		if not previous_tweens.has(tween):
			created_tweens.append(tween)
	assert_eq(
		created_tweens.size(),
		1,
		"同步执行动作应创建唯一可推进的 Tween。"
	)
	return created_tweens[0] if created_tweens.size() == 1 else null


func _make_easing_curve(midpoint_y: float = 0.25) -> Curve:
	var curve: Curve = Curve.new()
	curve.min_value = minf(0.0, midpoint_y)
	curve.max_value = maxf(1.0, midpoint_y)
	var _first_point: int = curve.add_point(Vector2.ZERO)
	var _middle_point: int = curve.add_point(Vector2(0.5, midpoint_y))
	var _last_point: int = curve.add_point(Vector2.ONE)
	return curve


func _make_many_point_easing_curve(point_count: int, resolution: int) -> Curve:
	var curve: Curve = Curve.new()
	curve.bake_resolution = resolution
	for index: int in range(point_count):
		var progress: float = float(index) / float(point_count - 1)
		var _point: int = curve.add_point(Vector2(progress, progress))
	return curve


func _make_shader_material(initial_strength: float = 0.0) -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = ("shader_type canvas_item;\n" + "uniform float strength = 0.0;\n" + "uniform float alternate_strength = 0.0;\n" + "uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);\n" + "void fragment() {\n" + "\tCOLOR = tint;\n" + "}\n")
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter(&"strength", initial_strength)
	return material


func _get_shader_strength(material: Material) -> float:
	return _get_shader_float_parameter(material, &"strength")


func _get_shader_float_parameter(material: Material, parameter_name: StringName) -> float:
	if material is ShaderMaterial:
		var shader_material: ShaderMaterial = material
		return GFVariantData.to_float(shader_material.get_shader_parameter(parameter_name))
	return 0.0


func test_flash_restoration_setter_preserves_restarted_execution_and_its_baseline() -> void:
	var target: RestartingActionTarget = add_child_autofree(RestartingActionTarget.new())
	var action: GFFlashAction = GFFlashAction.new(
		target,
		Color.RED,
		2.0,
		^"tint"
	)
	var first: GFActionExecution = action.execute()
	var started: Array[GFActionExecution] = []
	target.on_write = func() -> void:
		target.tint = Color.BLUE
		started.append(action.execute())
	first.request_finish()
	assert_eq(
		started.size(),
		1
	)
	if not started.is_empty():
		assert_true(first.is_cancelled())
		assert_true(started[0].is_pending())
		target.tint = Color.GREEN
		started[0].request_cancel()
		assert_eq(target.tint, Color.BLUE)
		action.cancel()


func test_shader_material_setter_can_restart_without_orphaning_a_tween() -> void:
	var target: RestartingActionTarget = add_child_autofree(RestartingActionTarget.new())
	target.effect_material = _make_shader_material()
	var action: GFShaderParameterAction = GFShaderParameterAction.new(
		target,
		&"strength",
		3.0,
		1.0
	)
	action.material_property = ^"effect_material"
	action.duplicate_material_on_execute = true
	var started: Array[GFActionExecution] = []
	target.on_write = func() -> void:
		action.target_value = 7.0
		started.append(action.execute())
	var count_before: int = get_tree().get_processed_tweens().size()
	var first: GFActionExecution = action.execute()
	assert_eq(
		started.size(),
		1
	)
	assert_true(first.is_cancelled())
	if not started.is_empty():
		assert_true(started[0].is_pending())
		assert_eq(
			get_tree().get_processed_tweens().size(),
			count_before + 1
		)
		started[0].request_finish()
		assert_eq(
			_get_shader_strength(target.effect_material),
			7.0
		)
		assert_true(started[0].is_successful())


func test_move_tween_action_sets_position_immediately_when_duration_zero() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		Vector2(24.0, 32.0),
		0.0
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"零时长移动动作应立即完成。"
	)
	assert_eq(
		node.position,
		Vector2(24.0, 32.0),
		"零时长移动动作应立即写入目标位置。"
	)


func test_move_tween_action_waits_for_tween() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		Vector2(10.0, 0.0),
		0.01
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_pending(),
		"非零时长移动动作应返回 Tween 完成信号。"
	)
	var completion: Signal = result.completed
	assert_eq(
		String(completion.get_name()),
		"completed",
		"Tween 动作应返回自身完成信号，而不是手动发射引擎 Tween.finished。"
	)
	await result.wait()

	assert_almost_eq(
		node.position.x,
		10.0,
		0.01,
		"移动 Tween 完成后应到达目标 x。"
	)
	assert_almost_eq(
		node.position.y,
		0.0,
		0.01,
		"移动 Tween 完成后应到达目标 y。"
	)


func test_move_tween_action_finish_sets_final_position_and_releases_waiters() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		Vector2(20.0, 0.0),
		1.0
	)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.finish()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"finish 应释放移动 Tween 等待者。"
	)
	assert_eq(
		node.position,
		Vector2(20.0, 0.0),
		"finish 应直接写入最终位置。"
	)


func test_move_tween_action_rejects_detached_target_for_timed_tween() -> void:
	var node: Node2D = Node2D.new()
	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		Vector2(20.0, 0.0),
		1.0
	)

	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_failed(),
		"离树目标不应创建移动 Tween。"
	)
	assert_eq(
		node.position,
		Vector2.ZERO,
		"离树目标不应被定时移动动作改写。"
	)
	assert_push_warning("[GFMoveTweenAction][move_tween_action.target_outside_tree] Cannot create a Tween: the target node is outside the scene tree.")
	node.free()


func test_move_tween_action_wait_ends_when_target_exits_tree() -> void:
	var node: Node2D = Node2D.new()
	add_child(node)

	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		Vector2(100.0, 0.0),
		1.0
	)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	node.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(
		completed[0],
		"Tween 目标节点退出树时，等待应立即结束。"
	)


func test_move_tween_action_rejects_incompatible_target_value() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		"bad_target",
		0.0
	)
	var result: GFActionExecution = action.execute()
	assert_push_warning("[GFMoveTweenAction][move_tween_action.incompatible_property_value] Target property and value types are incompatible: position.")

	assert_true(
		result.is_failed(),
		"类型不兼容的移动动作不应创建 Tween。"
	)
	assert_eq(
		node.position,
		Vector2.ZERO,
		"类型不兼容时不应写入目标属性。"
	)


func test_move_tween_action_rejects_missing_property() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var action: GFVisualAction = GFMoveTweenAction.new(
		node,
		Vector2.ONE,
		0.0,
		^"missing_position"
	)
	var result: GFActionExecution = action.execute()
	assert_push_warning("[GFMoveTweenAction][move_tween_action.missing_property] Target property does not exist: missing_position.")

	assert_true(
		result.is_failed(),
		"缺失属性不应创建移动 Tween。"
	)


func test_configured_tween_action_applies_zero_duration_steps_immediately() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _add_property_step_result_138: Variant = config.add_property_step(
		^"position",
		Vector2(8.0, 12.0),
		0.0
	)
	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"零时长配置化 Tween 应立即完成。"
	)
	assert_eq(
		node.position,
		Vector2(8.0, 12.0),
		"零时长配置化 Tween 应写入目标属性。"
	)


func test_tween_easing_curve_is_frozen_for_each_created_property_tweener() -> void:
	var curve: Curve = _make_easing_curve(0.25)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"position:x"
	step.target_value = 8.0
	step.duration = 1.0
	step.transition_type = Tween.TRANS_CUBIC
	step.ease_type = Tween.EASE_IN
	step.easing_curve = curve
	var first_target: Node2D = Node2D.new()
	var second_target: Node2D = Node2D.new()
	add_child_autofree(first_target)
	add_child_autofree(second_target)
	var first_tween: Tween = first_target.create_tween()
	first_tween.pause()
	var first_result: Variant = step.append_to_tween(first_tween, first_target)
	assert_true(first_result is PropertyTweener)
	var original_midpoint: float = curve.sample_baked(0.5)
	curve.set_point_value(1, 0.75)
	var second_tween: Tween = second_target.create_tween()
	second_tween.pause()
	var second_result: Variant = step.append_to_tween(second_tween, second_target)
	assert_true(second_result is PropertyTweener)
	var _first_running: bool = first_tween.custom_step(0.5)
	var _second_running: bool = second_tween.custom_step(0.5)
	assert_almost_eq(
		first_target.position.x,
		8.0 * original_midpoint,
		0.001
	)
	assert_almost_eq(
		second_target.position.x,
		8.0 * curve.sample_baked(0.5),
		0.001
	)
	assert_gt(second_target.position.x, first_target.position.x)
	first_tween.kill()
	second_tween.kill()


func test_tween_easing_curve_null_keeps_existing_transition_and_ease() -> void:
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"position:x"
	step.target_value = 8.0
	step.duration = 1.0
	step.transition_type = Tween.TRANS_CUBIC
	step.ease_type = Tween.EASE_IN
	var tween: Tween = target.create_tween()
	tween.pause()
	var result: Variant = step.append_to_tween(tween, target)
	assert_true(result is PropertyTweener)
	var _running: bool = tween.custom_step(0.5)
	assert_almost_eq(
		target.position.x,
		1.0,
		0.001
	)
	tween.kill()


func test_tween_easing_curve_invalid_timed_step_is_reported_and_skipped() -> void:
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var bad_step: GFTweenActionStep = config.add_property_step(
		^"position:x",
		8.0,
		1.0
	)
	bad_step.easing_curve = Curve.new()
	var good_step: GFTweenActionStep = config.add_property_step(
		^"position:y",
		6.0,
		1.0
	)
	good_step.transition_type = Tween.TRANS_LINEAR
	var error_text: String = bad_step.get_validation_error(target)
	assert_true(error_text.begins_with("Invalid easing_curve: "))
	assert_false(bad_step.can_apply_to(target))
	var report: GFValidationReport = config.get_validation_report(target)
	assert_false(report.is_ok())
	var tween: Tween = target.create_tween()
	tween.pause()
	var bad_result: Variant = bad_step.append_to_tween(tween, target)
	var bad_step_was_skipped: bool = bad_result == null
	assert_true(bad_step_was_skipped)
	assert_push_warning("[GFTweenActionStep][tween_action_step.invalid_easing_curve] Skipped an invalid Tween step: %s." % error_text)
	var good_result: Variant = good_step.append_to_tween(tween, target)
	assert_true(good_result is PropertyTweener)
	var _running: bool = tween.custom_step(1.0)
	assert_eq(
		target.position,
		Vector2(0.0, 6.0)
	)
	tween.kill()


func test_tween_easing_curve_point_resolution_and_domain_limits_are_validated() -> void:
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.target_value = Vector2.ONE
	for point_count: int in [2, 256]:
		for resolution: int in [2, 1000]:
			step.easing_curve = _make_many_point_easing_curve(point_count, resolution)
			assert_eq(
				step.get_validation_error(target),
				""
			)
	var invalid_curves: Array[Curve] = [_make_many_point_easing_curve(257, 2), _make_many_point_easing_curve(2, 1),]
	var non_unit_domain: Curve = _make_easing_curve(0.25)
	non_unit_domain.min_domain = -1.0
	invalid_curves.append(non_unit_domain)
	var wrong_endpoint: Curve = _make_easing_curve(0.25)
	wrong_endpoint.set_point_value(2, 0.9)
	invalid_curves.append(wrong_endpoint)
	var repeated_x: Curve = _make_easing_curve(0.25)
	var _duplicate_point: int = repeated_x.add_point(Vector2(0.5, 0.75))
	assert_eq(
		repeated_x.get_point_count(),
		4
	)
	invalid_curves.append(repeated_x)
	for curve: Curve in invalid_curves:
		step.easing_curve = curve
		assert_true(step.get_validation_error(target).begins_with("Invalid easing_curve: "))


func test_tween_easing_curve_invalid_data_does_not_change_instant_or_finish_endpoints() -> void:
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	target.position = Vector2(2.0, 4.0)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var step: GFTweenActionStep = config.add_property_step(
		^"position:x",
		8.0,
		0.0
	)
	step.easing_curve = Curve.new()
	assert_true(step.apply_instant(target))
	assert_eq(
		target.position,
		Vector2(8.0, 4.0),
		"Instant application only needs the endpoint."
	)
	target.position.x = 2.0
	step.as_relative = true
	config.apply_instant(target)
	assert_eq(
		target.position,
		Vector2(10.0, 4.0)
	)
	target.position.x = 2.0
	step.as_relative = false
	step.duration = 1.0
	step.easing_curve = _make_easing_curve(0.25)
	var action: GFVisualAction = config.create_action(target)
	var result: GFActionExecution = action.execute()
	assert_true(result.is_pending())
	var completed: Array[bool] = [false]
	var wait_for_finish: Callable = func() -> void:
		await result.wait()
		completed[0] = true
	wait_for_finish.call()
	action.pause()
	step.easing_curve = Curve.new()
	action.finish()
	assert_eq(
		target.position,
		Vector2(8.0, 4.0),
		"Finish must not read a replacement easing curve."
	)
	await get_tree().process_frame
	assert_true(
		completed[0],
		"Finish must release a waiter registered before completion."
	)


func test_invalid_curve_instant_action_still_captures_finish_restore_baseline() -> void:
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	target.position = Vector2(2.0, 4.0)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	config.restore_initial_values_on_finish = true
	var step: GFTweenActionStep = config.add_property_step(
		^"position:x",
		8.0,
		0.0
	)
	step.easing_curve = Curve.new()
	var action: GFVisualAction = config.create_action(target)
	var result: GFActionExecution = action.execute()
	var is_instant: bool = result.is_successful()
	assert_true(is_instant)
	assert_eq(
		target.position,
		Vector2(2.0, 4.0),
		"Invalid easing must not prevent endpoint baseline capture."
	)


func test_tween_easing_curve_duplicate_step_and_config_have_independent_curves() -> void:
	var curve: Curve = _make_easing_curve(0.25)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var step: GFTweenActionStep = config.add_property_step(
		^"position:x",
		8.0,
		1.0
	)
	step.easing_curve = curve
	var copied_step: GFTweenActionStep = step.duplicate_step()
	var copied_config: GFTweenActionConfig = config.duplicate_config()
	assert_not_null(copied_step)
	assert_not_null(copied_config)
	if copied_step == null or copied_config == null:
		return
	assert_not_null(copied_step.easing_curve)
	assert_eq(
		copied_config.steps.size(),
		1
	)
	if copied_step.easing_curve == null or copied_config.steps.size() != 1:
		return
	var config_curve: Curve = copied_config.steps[0].easing_curve
	assert_not_null(config_curve)
	if config_curve == null:
		return
	assert_ne(copied_step.easing_curve, curve)
	assert_ne(config_curve, curve)
	assert_ne(config_curve, copied_step.easing_curve)
	var copied_step_is_native: bool = copied_step.easing_curve.get_script() == null
	assert_true(copied_step_is_native)
	var original_midpoint: float = curve.sample_baked(0.5)
	curve.set_point_value(1, 0.75)
	assert_almost_eq(
		copied_step.easing_curve.sample_baked(0.5),
		original_midpoint,
		0.00001
	)
	assert_almost_eq(
		config_curve.sample_baked(0.5),
		original_midpoint,
		0.00001
	)
	copied_step.easing_curve.set_point_value(1, 0.5)
	assert_almost_eq(
		config_curve.sample_baked(0.5),
		original_midpoint,
		0.00001
	)


func test_tween_easing_curve_invalid_copy_fails_without_partial_config() -> void:
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var good_step: GFTweenActionStep = config.add_property_step(
		^"position:x",
		4.0,
		1.0
	)
	good_step.easing_curve = _make_easing_curve(0.25)
	var bad_step: GFTweenActionStep = config.add_property_step(
		^"position:y",
		8.0,
		1.0
	)
	bad_step.easing_curve = Curve.new()
	var copied_step: GFTweenActionStep = bad_step.duplicate_step()
	var step_copy_failed: bool = copied_step == null
	assert_true(step_copy_failed)
	assert_push_warning("[GFTweenActionStep][tween_action_step.invalid_easing_curve_copy] Cannot duplicate an invalid easing_curve; validate the step first.")
	var copied_config: GFTweenActionConfig = config.duplicate_config()
	var config_copy_failed: bool = copied_config == null
	assert_true(config_copy_failed)
	assert_push_warning("[GFTweenActionStep][tween_action_step.invalid_easing_curve_copy] Cannot duplicate an invalid easing_curve; validate the step first.")
	assert_eq(
		config.steps.size(),
		2
	)
	assert_eq(
		good_step.easing_curve.get_point_count(),
		3
	)
	assert_eq(
		bad_step.easing_curve.get_point_count(),
		0
	)


func test_tween_easing_curve_resource_roundtrip_preserves_shape() -> void:
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var step: GFTweenActionStep = config.add_property_step(
		^"position:x",
		8.0,
		1.0
	)
	step.easing_curve = _make_easing_curve(0.25)
	var saved_path: String = "user://gf_tween_easing_roundtrip.tres"
	var save_error: Error = ResourceSaver.save(config, saved_path)
	assert_eq(save_error, OK)
	if save_error != OK:
		return
	var reloaded: Resource = ResourceLoader.load(
		saved_path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	var remove_error: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(saved_path))
	assert_eq(remove_error, OK)
	assert_true(reloaded is GFTweenActionConfig)
	if not (reloaded is GFTweenActionConfig):
		return
	var loaded_config: GFTweenActionConfig = reloaded
	assert_eq(
		loaded_config.steps.size(),
		1
	)
	if loaded_config.steps.size() != 1:
		return
	var loaded_curve: Curve = loaded_config.steps[0].easing_curve
	assert_not_null(loaded_curve)
	if loaded_curve == null:
		return
	assert_ne(loaded_curve, step.easing_curve)
	assert_eq(
		loaded_curve.get_point_count(),
		3
	)
	assert_eq(loaded_curve.bake_resolution, step.easing_curve.bake_resolution)
	for progress: float in [
		0.0,
		0.25,
		0.5,
		0.75,
		1.0,
	]:
		assert_almost_eq(
			loaded_curve.sample_baked(progress),
			step.easing_curve.sample_baked(progress),
			0.00001
		)
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	var tween: Tween = target.create_tween()
	tween.pause()
	var result: Variant = loaded_config.steps[0].append_to_tween(tween, target)
	assert_true(result is PropertyTweener)
	var _running: bool = tween.custom_step(0.5)
	assert_almost_eq(
		target.position.x,
		8.0 * loaded_curve.sample_baked(0.5),
		0.001
	)
	tween.kill()


func test_configured_curve_action_keeps_marker_parallel_topology() -> void:
	var target: Node2D = Node2D.new()
	add_child_autofree(target)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var first: GFTweenActionStep = config.add_property_step(
		^"position:x",
		8.0,
		0.15
	)
	first.easing_curve = _make_easing_curve(0.25)
	first.marker_id = &"curve_done"
	var parallel_step: GFTweenActionStep = config.add_property_step(
		^"rotation",
		1.0,
		0.15
	)
	parallel_step.parallel = true
	parallel_step.easing_curve = _make_easing_curve(0.75)
	var action: GFConfiguredTweenAction = _configured_tween_action(config.create_action(target))
	var markers: Array[StringName] = []
	var _connected: Error = (
		action.marker_reached.connect(
			func(
				marker_id: StringName,
				_index: int,
				_target: Object
			) -> void:
				markers.append(marker_id),
		) as Error
	)
	var previous_tweens: Array[Tween] = get_tree().get_processed_tweens()
	var result: GFActionExecution = action.execute()
	var tween: Tween = _get_created_tween(previous_tweens)
	if tween == null:
		action.cancel()
		return
	action.pause()
	var completed: Array[bool] = [false]
	var wait_for_completion: Callable = func() -> void:
		await result.wait()
		completed[0] = true
	wait_for_completion.call()
	var first_running: bool = tween.custom_step(0.05)
	assert_true(first_running)
	assert_gt(target.position.x, 0.0)
	assert_lt(target.position.x, 8.0)
	assert_gt(target.rotation, 0.0)
	assert_lt(target.rotation, 1.0)
	assert_true(
		markers.is_empty(),
		"中间进度不得提前发出完成标记。"
	)
	assert_false(completed[0])
	var _second_step: bool = tween.custom_step(0.2)
	await get_tree().process_frame
	assert_true(
		completed[0],
		"Natural completion must release the already registered waiter."
	)
	if not completed[0]:
		action.cancel()
		await get_tree().process_frame
		return
	assert_eq(
		markers,
		[&"curve_done"]
	)
	assert_almost_eq(
		target.position.x,
		8.0,
		0.001
	)
	assert_almost_eq(
		target.rotation,
		1.0,
		0.001
	)
	config.restore_initial_values_on_cancel = true
	var cancel_result: GFActionExecution = action.execute()
	var cancelled: Array[bool] = [false]
	var wait_for_cancel: Callable = func() -> void:
		await cancel_result.wait()
		cancelled[0] = true
	wait_for_cancel.call()
	action.cancel()
	await get_tree().process_frame
	assert_true(
		cancelled[0],
		"Cancel must release a waiter registered before cancellation."
	)
	assert_almost_eq(
		target.position.x,
		8.0,
		0.001
	)
	assert_eq(
		markers,
		[&"curve_done"],
		"Cancelling the new playback must not synthesize a marker."
	)


func test_configured_tween_action_waits_for_timed_steps() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _add_property_step_result_151: Variant = config.add_property_step(
		^"position",
		Vector2(16.0, 4.0),
		0.01
	)
	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_pending(),
		"带时长的配置化 Tween 应返回完成 Signal。"
	)
	var completion: Signal = result.completed
	assert_eq(
		String(completion.get_name()),
		"completed",
		"配置化 Tween 应通过动作自身完成信号释放等待者。"
	)
	await result.wait()
	assert_almost_eq(
		node.position.x,
		16.0,
		0.01,
		"配置化 Tween 完成后应写入 x。"
	)
	assert_almost_eq(
		node.position.y,
		4.0,
		0.01,
		"配置化 Tween 完成后应写入 y。"
	)


func test_configured_tween_freed_object_cancels_natural_and_forced_completion() -> void:
	var host: Node = add_child_autofree(Node.new())
	for controlled: bool in [false, true]:
		for force_finish: bool in [false, true]:
			var target: ManualTweenTarget = ManualTweenTarget.new()
			var config: GFTweenActionConfig = GFTweenActionConfig.new()
			config.enable_playback_control = controlled
			var _step: GFTweenActionStep = config.add_property_step(
				^"value",
				5.0,
				0.03
			)
			var action: GFVisualAction = config.create_action(target, host)
			var execution: GFActionExecution = action.execute()
			assert_true(execution.is_pending())
			if force_finish:
				execution.request_pause()
			target.free()
			if force_finish:
				execution.request_finish()
			else:
				await get_tree().create_timer(0.12).timeout
			assert_true(execution.is_cancelled())
			assert_eq(
				execution.get_cancel_reason(),
				&"target_exited"
			)


func test_native_tween_getter_restarting_on_last_invalid_step_preserves_new_run() -> void:
	var target: ManualTweenTarget = ManualTweenTarget.new()
	var host: Node = add_child_autofree(Node.new())
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _first: GFTweenActionStep = config.add_property_step(
		^"other",
		2.0,
		1.0
	)
	var _invalid: GFTweenActionStep = config.add_property_step(
		^"value",
		"invalid",
		1.0
	)
	var action: GFConfiguredTweenAction = _configured_tween_action(config.create_action(target, host))
	var replacement: GFTweenActionConfig = GFTweenActionConfig.new()
	var _new_step: GFTweenActionStep = replacement.add_property_step(
		^"other",
		9.0,
		0.0
	)
	target.on_read = func() -> void:
		action.config = replacement
		assert_true(action.execute().is_successful())
	var previous: GFActionExecution = action.execute()
	assert_eq(
		previous.get_cancel_reason(),
		&"replaced"
	)
	assert_eq(target.other, 9.0)
	target.free()


func test_instant_tween_getter_restarting_execution_prevents_old_endpoint_write() -> void:
	var target: ManualTweenTarget = ManualTweenTarget.new()
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _old_step: GFTweenActionStep = config.add_property_step(
		^"value",
		2.0,
		0.0
	)
	var action: GFConfiguredTweenAction = _configured_tween_action(config.create_action(target))
	var replacement: GFTweenActionConfig = GFTweenActionConfig.new()
	var _new_step: GFTweenActionStep = replacement.add_property_step(
		^"value",
		9.0,
		0.0
	)
	target.on_read = func() -> void:
		action.config = replacement
		assert_true(action.execute().is_successful())
	var previous: GFActionExecution = action.execute()
	assert_eq(
		previous.get_cancel_reason(),
		&"replaced"
	)
	assert_eq(target.value, 9.0)
	target.free()


func test_instant_tween_requires_at_least_one_applied_step() -> void:
	var target: Node2D = add_child_autofree(Node2D.new())
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _invalid: GFTweenActionStep = config.add_property_step(
		^"missing",
		5.0,
		0.0
	)
	var result: GFActionExecution = config.create_action(target).execute()
	assert_push_warning("[GFTweenActionStep][tween_action_step.invalid_immediate_step] Skipped an invalid immediate step: Property not found: missing.")
	assert_eq(
		result.get_error(),
		"invalid_playback"
	)
	var _valid: GFTweenActionStep = config.add_property_step(
		^"position:x",
		7.0,
		0.0
	)
	result = config.create_action(target).execute()
	assert_push_warning("[GFTweenActionStep][tween_action_step.invalid_immediate_step] Skipped an invalid immediate step: Property not found: missing.")
	assert_true(result.is_successful())
	assert_eq(target.position.x, 7.0)


func test_configured_tween_action_finish_applies_final_values_and_releases_waiters() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _add_property_step_result: Variant = config.add_property_step(
		^"position",
		Vector2(18.0, 6.0),
		1.0
	)
	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.finish()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"finish 应释放配置化 Tween 等待者。"
	)
	assert_eq(
		node.position,
		Vector2(18.0, 6.0),
		"finish 应直接应用配置化 Tween 最终值。"
	)


func test_configured_tween_action_rejects_detached_target_for_timed_steps() -> void:
	var node: Node2D = Node2D.new()
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _add_property_step_result: Variant = config.add_property_step(
		^"position",
		Vector2(18.0, 6.0),
		1.0
	)
	var action: GFVisualAction = config.create_action(node)

	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_failed(),
		"离树目标不应创建配置化 Tween。"
	)
	assert_eq(
		node.position,
		Vector2.ZERO,
		"离树目标不应被定时配置化 Tween 改写。"
	)
	assert_push_warning("[GFConfiguredTweenAction][configured_tween_action.missing_host] Cannot start playback: a valid host node is required.")
	node.free()


func test_configured_tween_action_finish_handles_infinite_loop() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	config.loop_count = 0
	var _add_property_step_result_169: Variant = config.add_property_step(
		^"position",
		Vector2(16.0, 4.0),
		0.1
	)
	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.finish()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"无限循环 Tween 的 finish 不应卡住等待。"
	)


func test_configured_tween_action_cancel_releases_waiters() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _add_property_step_result_190: Variant = config.add_property_step(
		^"position",
		Vector2(32.0, 0.0),
		1.0
	)
	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.cancel()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"取消配置化 Tween 时等待者应被释放。"
	)


func test_configured_tween_action_emits_step_markers() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var step: GFTweenActionStep = config.add_property_step(
		^"position",
		Vector2(4.0, 0.0),
		0.01
	)
	step.marker_id = &"arrived"
	var action: GFConfiguredTweenAction = _configured_tween_action(config.create_action(node))
	var markers: Array[StringName] = []
	var _connect_result_215: Variant = action.marker_reached.connect(
		func(
			marker_id: StringName,
			_step_index: int,
			_target: Object
		) -> void:
			markers.append(marker_id)
	)
	var result: GFActionExecution = action.execute()
	await result.wait()

	assert_eq(
		markers,
		[&"arrived"],
		"带 marker_id 的步骤完成后应发出 marker_reached。"
	)


func test_configured_tween_marker_does_not_serialize_following_parallel_step() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	node.position = Vector2.ZERO
	node.rotation = 0.0

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var position_step: GFTweenActionStep = config.add_property_step(
		^"position",
		Vector2(10.0, 0.0),
		0.15
	)
	position_step.transition_type = Tween.TRANS_LINEAR
	position_step.ease_type = Tween.EASE_IN_OUT
	position_step.marker_id = &"position_done"
	var rotation_step: GFTweenActionStep = config.add_property_step(
		^"rotation",
		1.0,
		0.15
	)
	rotation_step.transition_type = Tween.TRANS_LINEAR
	rotation_step.ease_type = Tween.EASE_IN_OUT
	rotation_step.parallel = true

	var action: GFConfiguredTweenAction = _configured_tween_action(config.create_action(node))
	var markers: Array[StringName] = []
	var _connect_result: Error = (
		action.marker_reached.connect(
			func(
				marker_id: StringName,
				_step_index: int,
				_target: Object
			) -> void:
				markers.append(marker_id),
		) as Error
	)
	var previous_tweens: Array[Tween] = get_tree().get_processed_tweens()
	var result: GFActionExecution = action.execute()
	var tween: Tween = _get_created_tween(previous_tweens)
	if tween == null:
		action.cancel()
		return
	action.pause()
	var completed: Array[bool] = [false]
	var wait_for_completion: Callable = func() -> void:
		await result.wait()
		completed[0] = true
	wait_for_completion.call()
	var first_running: bool = tween.custom_step(0.05)

	assert_true(first_running)
	assert_gt(
		node.position.x,
		0.0,
		"第一步应已开始推进。"
	)
	assert_lt(node.position.x, 10.0)
	assert_gt(
		node.rotation,
		0.0,
		"marker callback 不得把声明 parallel 的第二步推迟到第一步之后。"
	)
	assert_lt(node.rotation, 1.0)
	assert_true(
		markers.is_empty(),
		"中间进度不得提前发出完成标记。"
	)
	assert_false(completed[0])

	var _second_step: bool = tween.custom_step(0.2)
	await get_tree().process_frame
	assert_true(
		completed[0],
		"自然完成必须释放提前注册的等待者。"
	)
	if not completed[0]:
		action.cancel()
		await get_tree().process_frame
		return
	assert_eq(
		markers,
		[&"position_done"],
		"并行拓扑修复后 marker 仍应恰好发出一次。"
	)


func test_configured_tween_action_can_restore_initial_values_on_cancel() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	node.position = Vector2(2.0, 3.0)

	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	config.restore_initial_values_on_cancel = true
	var _add_property_step_result_231: Variant = config.add_property_step(
		^"position",
		Vector2(40.0, 0.0),
		1.0
	)
	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()
	await get_tree().process_frame
	action.cancel()
	await get_tree().process_frame

	assert_true(
		result.is_cancelled(),
		"取消已开始的动画应发布取消终态。"
	)
	assert_eq(
		node.position,
		Vector2(2.0, 3.0),
		"取消时应恢复播放前捕获的属性值。"
	)


func test_tween_action_config_reports_invalid_steps() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _add_property_step_result_246: Variant = config.add_property_step(
		^"missing_property",
		Vector2.ONE,
		0.0
	)

	var report: GFValidationReport = config.get_validation_report(node)

	assert_false(
		report.is_ok(),
		"配置校验应复用 GFValidationReport 表达无效步骤。"
	)
	assert_eq(
		report.get_error_count(),
		1,
		"缺失属性应产生一个错误。"
	)


func test_tween_action_config_rejects_absolute_type_mismatch_before_property_tweener_append() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var _step: GFTweenActionStep = config.add_property_step(
		^"position",
		"not-a-vector",
		0.1
	)

	var report: GFValidationReport = config.get_validation_report(node)
	assert_false(
		report.is_ok(),
		"absolute Tween 的目标类型不兼容时必须在追加 PropertyTweener 前失败。"
	)
	if report.is_ok():
		return

	var action: GFVisualAction = config.create_action(node)
	var result: GFActionExecution = action.execute()
	assert_true(
		result.is_failed(),
		"无效 absolute step 不应创建可等待 Tween。"
	)
	assert_eq(
		node.position,
		Vector2.ZERO,
		"无效 absolute step 不得修改目标。"
	)
	assert_push_warning("[GFTweenActionStep][tween_action_step.invalid_tween_step] Skipped an invalid Tween step: Tween value type mismatch for property: position.")


func test_gf_action_factories_create_common_actions() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	node.position = Vector2(3.0, 4.0)
	node.modulate = Color(
		1.0,
		1.0,
		1.0,
		0.5
	)
	node.material = _make_shader_material()

	var move_action: GFVisualAction = GFAction.move_by(
		node,
		Vector2(2.0, 5.0),
		0.0
	)
	assert_true(
		move_action is GFConfiguredTweenAction,
		"move_by 应创建配置化相对 Tween。"
	)
	assert_true(move_action.execute().is_successful())
	assert_eq(
		node.position,
		Vector2(5.0, 9.0),
		"零时长 move_by 应立即应用相对偏移。"
	)

	var fade_action: GFVisualAction = GFAction.fade_by(
		node,
		0.25,
		0.0
	)
	var _fade_action_run: GFActionExecution = fade_action.execute()
	assert_almost_eq(
		node.modulate.a,
		0.75,
		0.001,
		"fade_by 应创建相对透明度 Tween。"
	)

	var hide_action: GFVisualAction = GFAction.hide(node)
	var _hide_action_run: GFActionExecution = hide_action.execute()
	assert_false(node.visible, "hide 工厂应创建可见性动作。")

	var show_action: GFVisualAction = GFAction.show(node)
	var _show_action_run: GFActionExecution = show_action.execute()
	assert_true(node.visible, "show 工厂应创建可见性动作。")

	var shader_action: GFVisualAction = GFAction.shader_parameter(
		node,
		&"strength",
		0.6,
		0.0
	)
	var _shader_action_run: GFActionExecution = shader_action.execute()
	assert_almost_eq(
		_get_shader_strength(node.material),
		0.6,
		0.001,
		"shader_parameter 工厂应创建 Shader 参数动作。"
	)

	var call_state: Dictionary = { "count": 0 }
	var call_action: GFVisualAction = GFAction.callback(
		func(amount: int) -> void:
			call_state["count"] = GFVariantData.get_option_int(call_state, "count") + amount,
		[3]
	)
	var _call_action_run: GFActionExecution = call_action.execute()
	assert_eq(
		GFVariantData.get_option_int(call_state, "count"),
		3,
		"callback 动作应执行回调并传递参数。"
	)

	var group: GFVisualActionGroup = GFAction.sequence([call_action])
	assert_false(group.is_parallel, "sequence 工厂应创建顺序动作组。")
	assert_true(
		GFAction.parallel([call_action]).is_parallel,
		"parallel 工厂应创建并行动作组。"
	)
	var remaining_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
	var race_group: GFVisualActionGroup = GFAction.race(
		[call_action],
		remaining_owner
	)
	assert_eq(
		race_group.parallel_completion_policy,
		GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED,
		"race 工厂应创建任一子动作完成即结束的并行动作组。"
	)
	assert_same(
		race_group.remaining_owner,
		remaining_owner,
		"race 工厂应透传剩余动作取消策略。"
	)


func test_property_action_reports_setter_rejecting_the_requested_value() -> void:
	var meter: ProgressBar = ProgressBar.new()
	add_child_autofree(meter)
	meter.max_value = 10.0
	var action: GFCallableAction = GFAction.set_property(
		meter,
		^"value",
		20.0
	)
	var result: GFActionExecution = action.execute()
	assert_true(result.is_failed())
	assert_eq(meter.value, 10.0)


func test_gf_action_remove_node_queues_target_for_free() -> void:
	var node: Node = Node.new()
	add_child(node)

	var action: GFVisualAction = GFAction.remove_node(node)
	var _action_run: GFActionExecution = action.execute()

	assert_true(
		node.is_queued_for_deletion(),
		"remove_node 应把目标节点加入释放队列。"
	)


func test_wait_action_can_finish_early() -> void:
	var action: GFWaitAction = GFAction.wait(1.0, self)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.finish()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"finish 应提前完成等待动作。"
	)


func test_wait_action_cancel_settles_only_its_execution_once() -> void:
	var action: GFWaitAction = GFAction.wait(1.0, self)
	var result: GFActionExecution = action.execute()
	watch_signals(result)
	action.cancel()
	action.finish()
	assert_true(result.is_cancelled())
	assert_signal_emit_count(
		result,
		"completed",
		1
	)
	assert_signal_not_emitted(result, "succeeded")


func test_wait_action_reentry_keeps_each_completion_on_its_execution() -> void:
	var action: GFWaitAction = GFAction.wait(1.0, self)
	var first: GFActionExecution = action.execute()
	var next: Array[GFActionExecution] = []
	var _connection: int = first.completed.connect(
		func(_execution: GFAsyncCompletion) -> void:
			next.append(action.execute())
	)
	action.finish()
	assert_true(first.is_successful())
	assert_eq(
		next.size(),
		1
	)
	var second: GFActionExecution = next[0]
	watch_signals(second)
	assert_true(second.is_pending())
	action.finish()
	action.finish()
	assert_true(second.is_successful())
	assert_signal_emit_count(
		second,
		"completed",
		1
	)


func test_action_group_cancel_releases_sequence_waiters() -> void:
	var group: GFVisualAction = GFAction.sequence([GFAction.wait(1.0, self)])
	var result: GFActionExecution = group.execute()
	var completed: Array[bool] = [false]
	var wait_for_group: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_group.call()
	await get_tree().process_frame
	group.cancel()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"取消顺序动作组时等待者应被释放。"
	)


func test_action_group_pause_resume_hooks_are_non_reentrant() -> void:
	var action: ReentrantCompositeControlAction = ReentrantCompositeControlAction.new()
	var group: GFVisualActionGroup = GFAction.sequence([action])
	action.control_owner = group
	var _result: GFActionExecution = group.execute()
	await get_tree().process_frame

	action.reenter_pause = true
	group.pause()
	assert_eq(
		action.pause_count,
		1,
		"group pause hook 反调 pause 时不得递归委托。"
	)

	action.reenter_resume = true
	group.resume()
	assert_eq(
		action.resume_count,
		1,
		"group resume hook 反调 resume 时不得递归委托。"
	)

	group.cancel()
	await get_tree().process_frame
	action.control_owner = null


func test_parallel_group_stops_launching_after_child_cancels_generation() -> void:
	var group_holder: Array[GFVisualActionGroup] = []
	var first: CallbackProbeAction = CallbackProbeAction.new(
		func() -> void:
			group_holder[0].cancel()
	)
	var second: CallbackProbeAction = CallbackProbeAction.new()
	var group: GFVisualActionGroup = GFAction.parallel([first, second])
	group_holder.append(group)

	var _result: GFActionExecution = group.execute()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		first.execute_count,
		1,
		"首个子动作应执行一次。"
	)
	assert_eq(
		second.execute_count,
		0,
		"execution serial 失效后不得启动剩余并行兄弟。"
	)
	group_holder.clear()


func test_parallel_group_rejects_duplicate_action_instance_before_side_effects() -> void:
	var action: CallbackProbeAction = CallbackProbeAction.new()
	var group: GFVisualActionGroup = GFAction.parallel([action, action])

	var result: GFActionExecution = group.execute()
	assert_true(
		result.is_failed(),
		"同一动作实例无法隔离两次并行运行，应原子拒绝。"
	)
	assert_eq(
		action.execute_count,
		0,
		"重复实例拒绝必须发生在任何 execute 副作用前。"
	)
	assert_eq(
		result.get_error(),
		"duplicate_parallel_action"
	)


func test_sequence_group_freezes_action_plan_for_current_generation() -> void:
	var waiting: ManualSignalAction = ManualSignalAction.new()
	var original_next: ProbeAction = ProbeAction.new()
	var replacement_next: ProbeAction = ProbeAction.new()
	var group: GFVisualActionGroup = GFAction.sequence([waiting, original_next])
	var _result: GFActionExecution = group.execute()
	await get_tree().process_frame

	group.actions.clear()
	group.actions.append(replacement_next)
	waiting.complete()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(original_next.executed, "执行开始时冻结的原计划应完成本轮。")
	assert_false(replacement_next.executed, "运行期配置修改只能影响下一 generation。")


func test_sequence_group_cancel_does_not_touch_unstarted_children() -> void:
	var waiting_action: ManualSignalAction = ManualSignalAction.new()
	var pending_action: ProbeAction = ProbeAction.new()
	var group: GFVisualActionGroup = GFAction.sequence([waiting_action, pending_action])
	var result: GFActionExecution = group.execute()
	var completed: Array[bool] = [false]
	var wait_for_group: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_group.call()
	await get_tree().process_frame
	group.cancel()
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "取消顺序组应只取消当前运行子动作。")
	assert_false(pending_action.executed, "未启动子动作不应被执行。")
	assert_eq(
		pending_action.cancel_count,
		0,
		"未启动子动作不应收到 cancel。"
	)
	assert_true(
		completed[0],
		"取消顺序组时等待者应释放。"
	)


func test_sequence_group_pause_blocks_next_child_until_resume() -> void:
	var waiting_action: ManualSignalAction = ManualSignalAction.new()
	var pending_action: ProbeAction = ProbeAction.new()
	var group: GFVisualActionGroup = GFAction.sequence([waiting_action, pending_action])
	var _result: GFActionExecution = group.execute()

	await get_tree().process_frame
	group.pause()
	waiting_action.complete()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(waiting_action.paused, "暂停顺序组应暂停当前子动作。")
	assert_false(pending_action.executed, "顺序组暂停期间不应启动下一子动作。")

	group.resume()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_false(waiting_action.resumed, "暂停期间已经结算的子动作无需恢复。")
	assert_true(pending_action.executed, "恢复后应继续启动后续子动作。")


func test_action_group_cancel_releases_parallel_waiters() -> void:
	var group: GFVisualAction = GFAction.parallel([GFAction.wait(1.0, self), GFAction.wait(1.0, self),])
	var result: GFActionExecution = group.execute()
	var completed: Array[bool] = [false]
	var wait_for_group: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_group.call()
	await get_tree().process_frame
	group.cancel()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"取消并行动作组时等待者应被释放。"
	)


func test_parallel_action_group_waits_for_all_children_by_default() -> void:
	var first: ManualSignalAction = ManualSignalAction.new()
	var second: ManualSignalAction = ManualSignalAction.new()
	var group: GFVisualAction = GFAction.parallel([first, second])
	var result: GFActionExecution = group.execute()
	var completed: Array[bool] = [false]
	var wait_for_group: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_group.call()
	await get_tree().process_frame
	first.complete()
	await get_tree().process_frame

	assert_false(
		completed[0],
		"默认并行动作组应等待全部子动作。"
	)

	second.complete()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"全部子动作完成后，并行动作组才应释放等待者。"
	)


func test_action_race_completes_on_first_child_and_cancels_remaining() -> void:
	var slow: ManualSignalAction = ManualSignalAction.new()
	var fast: ManualSignalAction = ManualSignalAction.new()
	var group: GFVisualAction = GFAction.race([slow, fast])
	var result: GFActionExecution = group.execute()
	var completed: Array[bool] = [false]
	var wait_for_group: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_group.call()
	await get_tree().process_frame
	fast.complete()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"race 动作组应在首个子动作完成后释放等待者。"
	)
	assert_true(slow.cancelled, "默认 race 应取消仍在等待的子动作。")
	assert_false(fast.cancelled, "已完成的子动作不应被重复取消。")


func test_action_race_can_keep_remaining_children_running() -> void:
	var slow: ManualSignalAction = ManualSignalAction.new()
	var fast: ManualSignalAction = ManualSignalAction.new()
	var group: GFVisualAction = GFAction.race(
		[slow, fast],
		GFActionExecutionOwner.new()
	)
	var result: GFActionExecution = group.execute()
	var completed: Array[bool] = [false]
	var wait_for_group: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_group.call()
	await get_tree().process_frame
	fast.complete()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"race 动作组应仍在首个子动作完成后结束。"
	)
	assert_false(slow.cancelled, "关闭取消策略时，race 不应替调用方取消剩余动作。")

	slow.cancel()
	await get_tree().process_frame


func test_sequence_group_reexecute_cancels_previous_run_and_releases_waiter() -> void:
	var first: ManualSignalAction = ManualSignalAction.new()
	var second: ManualSignalAction = ManualSignalAction.new()
	var group: GFVisualActionGroup = GFAction.sequence([first, second])
	var first_result: GFActionExecution = group.execute()
	var first_completed: Array[bool] = [false]
	var wait_for_first: Callable = func() -> void:
		await first_result.wait()
		first_completed[0] = true

	wait_for_first.call()
	await get_tree().process_frame
	var second_result: GFActionExecution = group.execute()
	await get_tree().process_frame

	assert_true(first.cancelled, "运行中重复 execute 应取消上一轮正在等待的子动作。")
	assert_true(
		first_completed[0],
		"运行中重复 execute 应释放上一轮等待者。"
	)
	assert_true(
		second_result.is_pending(),
		"新一轮 execute 仍应返回可等待信号。"
	)

	group.cancel()
	await get_tree().process_frame


class RepeatFactory extends Node:
	var child_action: GFVisualAction

	func make_action() -> GFVisualAction:
		return child_action


func test_repeat_factory_lifetime_does_not_affect_later_races() -> void:
	for limit: int in [2, 0]:
		var factory: RepeatFactory = RepeatFactory.new()
		var wait_action: GFWaitAction = GFAction.wait(60.0, self)
		factory.child_action = wait_action
		var repeat: GFRepeatAction = GFAction.repeat(factory.make_action, limit)
		var result: GFActionExecution = repeat.execute()
		if limit == 0:
			await get_tree().process_frame
			await get_tree().process_frame
		factory.free()
		if limit == 0:
			wait_action.finish()
		for _frame: int in 3:
			await get_tree().process_frame
		assert_true(result.is_failed())
		assert_eq(
			result.get_error(),
			"invalid_action_factory"
		)
		var race: GFVisualActionGroup = GFAction.race([GFAction.wait(0.0)])
		var raced: GFActionExecution = race.execute()
		for _frame: int in 3:
			await get_tree().process_frame
		assert_true(raced.is_successful())


func test_repeat_action_creates_fresh_action_each_iteration() -> void:
	var order: Array[int] = []
	var repeat: GFRepeatAction = GFAction.repeat(
		func() -> GFVisualAction:
			return GFAction.callback(
				func() -> void:
					order.append(order.size())
			),
		3
	)
	var result: GFActionExecution = repeat.execute()
	await result.wait()

	assert_eq(
		order,
		[
			0,
			1,
			2,
		],
		"repeat 应按次数执行工厂创建的动作。"
	)


func test_repeat_action_reexecute_cancels_previous_active_action() -> void:
	var actions: Array[ManualSignalAction] = []
	var repeat: GFRepeatAction = GFAction.repeat(
		func() -> GFVisualAction:
			var action: ManualSignalAction = ManualSignalAction.new()
			actions.append(action)
			return action,
		2
	)
	var first_result: GFActionExecution = repeat.execute()
	var first_completed: Array[bool] = [false]
	var wait_for_first: Callable = func() -> void:
		await first_result.wait()
		first_completed[0] = true

	wait_for_first.call()
	await get_tree().process_frame
	var second_result: GFActionExecution = repeat.execute()
	await get_tree().process_frame

	assert_eq(
		actions.size(),
		2,
		"第二轮 repeat 应创建新的当前动作。"
	)
	assert_true(
		actions[0].cancelled,
		"运行中重复 execute 应取消上一轮当前动作。"
	)
	assert_true(
		first_completed[0],
		"运行中重复 execute 应释放上一轮等待者。"
	)
	assert_true(
		second_result.is_pending(),
		"第二轮 repeat 仍应返回完成信号。"
	)

	repeat.cancel()
	await get_tree().process_frame


func test_repeat_factory_cancel_prevents_old_generation_action_start() -> void:
	var returned_action: CallbackProbeAction = CallbackProbeAction.new()
	var repeat_holder: Array[GFRepeatAction] = []
	var repeat: GFRepeatAction = GFAction.repeat(
		func() -> GFVisualAction:
			repeat_holder[0].cancel()
			return returned_action,
		1
	)
	repeat_holder.append(repeat)

	var _result: GFActionExecution = repeat.execute()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		returned_action.execute_count,
		0,
		"factory 使 serial 失效后，返回动作不得再启动。"
	)
	repeat_holder.clear()


func test_repeat_control_hooks_are_non_reentrant() -> void:
	var action: ReentrantCompositeControlAction = ReentrantCompositeControlAction.new()
	var repeat_holder: Array[GFRepeatAction] = []
	var repeat: GFRepeatAction = GFAction.repeat(
		func() -> GFVisualAction:
			action.control_owner = repeat_holder[0]
			return action,
		1
	)
	repeat_holder.append(repeat)
	var _result: GFActionExecution = repeat.execute()
	await get_tree().process_frame

	action.reenter_pause = true
	repeat.pause()
	assert_eq(
		action.pause_count,
		1,
		"repeat pause hook 反调 pause 时不得递归委托。"
	)

	action.reenter_resume = true
	repeat.resume()
	assert_eq(
		action.resume_count,
		1,
		"repeat resume hook 反调 resume 时不得递归委托。"
	)

	action.reenter_cancel = true
	repeat.cancel()
	assert_eq(
		action.cancel_count,
		1,
		"repeat cancel hook 反调 cancel 时不得重复控制同一动作。"
	)
	action.control_owner = null
	repeat_holder.clear()


func test_repeat_finish_detaches_before_reentrant_finish_hook() -> void:
	var action: ReentrantCompositeControlAction = ReentrantCompositeControlAction.new()
	var repeat_holder: Array[GFRepeatAction] = []
	var repeat: GFRepeatAction = GFAction.repeat(
		func() -> GFVisualAction:
			action.control_owner = repeat_holder[0]
			return action,
		1
	)
	repeat_holder.append(repeat)
	var _result: GFActionExecution = repeat.execute()
	await get_tree().process_frame

	action.reenter_finish = true
	repeat.finish()
	assert_eq(
		action.finish_count,
		1,
		"repeat finish hook 反调 finish 时不得重复控制同一动作。"
	)
	action.control_owner = null
	repeat_holder.clear()


func test_tween_action_step_apply_instant_relative_vector2() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	node.position = Vector2(10.0, 20.0)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"position"
	step.target_value = Vector2(1.0, 2.0)
	step.as_relative = true
	assert_true(step.apply_instant(node))
	assert_eq(
		node.position,
		Vector2(11.0, 22.0),
		"相对 Vector2 应与当前位置相加。"
	)


func test_tween_action_step_apply_instant_relative_rotation_scalar() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	node.rotation = 1.0
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"rotation"
	step.target_value = 0.5
	step.as_relative = true
	assert_true(step.apply_instant(node))
	assert_almost_eq(
		node.rotation,
		1.5,
		0.0001,
		"相对浮点属性应与当前值相加。"
	)


func test_tween_action_step_duplicate_step_preserves_exported_fields() -> void:
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"modulate"
	step.target_value = Color.RED
	step.duration = 0.5
	step.delay = 0.1
	step.as_relative = true
	step.parallel = true
	step.transition_type = Tween.TRANS_LINEAR
	step.ease_type = Tween.EASE_IN_OUT
	var dup: GFTweenActionStep = step.duplicate_step()
	var duplicated_target: Variant = dup.target_value
	assert_ne(
		dup,
		step,
		"duplicate_step 应创建新 Resource。"
	)
	assert_eq(dup.property_name, step.property_name)
	assert_true(
		duplicated_target is Color,
		"duplicate_step 应保留目标值类型。"
	)
	if duplicated_target is Color:
		var target_color: Color = duplicated_target
		assert_eq(
			target_color,
			Color.RED,
			"duplicate_step 应保留目标值。"
		)
	assert_eq(dup.duration, 0.5)
	assert_eq(dup.delay, 0.1)
	assert_true(dup.as_relative)
	assert_true(dup.parallel)
	assert_eq(dup.transition_type, Tween.TRANS_LINEAR)
	assert_eq(dup.ease_type, Tween.EASE_IN_OUT)


func test_tween_action_step_duplicate_step_deep_copies_collection_target_value() -> void:
	var step: GFTweenActionStep = GFTweenActionStep.new()
	var target_payload: Dictionary = {
		"points": [Vector2.ONE],
	}
	step.target_value = target_payload

	var duplicate_step: GFTweenActionStep = step.duplicate_step()
	var duplicate_payload: Dictionary = GFVariantData.as_dictionary(duplicate_step.target_value)
	var duplicate_points: Array = GFVariantData.as_array(GFVariantData.get_option_value(duplicate_payload, "points"))
	var original_points: Array = GFVariantData.as_array(GFVariantData.get_option_value(target_payload, "points"))
	original_points.append(Vector2.ZERO)

	assert_eq(
		duplicate_points.size(),
		1,
		"duplicate_step 应深拷贝 Array/Dictionary target_value，避免配置污染。"
	)


func test_tween_action_step_rejects_relative_type_mismatch() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"position"
	step.target_value = 5
	step.as_relative = true
	assert_false(
		step.can_apply_to(node),
		"position 为 Vector2 时不应与标量 target 做相对相加。"
	)
	assert_true(
		step.get_validation_error(node).contains("Relative"),
		"校验错误应提示相对值类型不兼容。"
	)


func test_tween_action_step_append_to_tween_returns_null_for_null_tween() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"position"
	step.target_value = Vector2.ZERO
	assert_true(
		step.append_to_tween(null, node) == null,
		"Tween 为 null 时应安全返回 null。"
	)


func test_flash_action_restores_modulate() -> void:
	var item: ColorRect = ColorRect.new()
	item.modulate = Color(
		0.2,
		0.4,
		0.6
	)
	add_child_autofree(item)

	var action: GFVisualAction = GFFlashAction.new(
		item,
		Color.RED,
		0.01
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_pending(),
		"闪色动作应返回 Tween 完成信号。"
	)
	var completion: Signal = result.completed
	assert_eq(
		String(completion.get_name()),
		"completed",
		"闪色动作应通过动作自身完成信号释放等待者。"
	)
	await result.wait()

	assert_eq(
		item.modulate,
		Color(
			0.2,
			0.4,
			0.6
		),
		"闪色动作完成后应恢复原始颜色。"
	)


func test_flash_action_zero_duration_applies_flash_color_immediately() -> void:
	var item: ColorRect = ColorRect.new()
	item.modulate = Color(
		0.2,
		0.4,
		0.6
	)
	add_child_autofree(item)

	var action: GFVisualAction = GFFlashAction.new(
		item,
		Color.RED,
		0.0
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"零时长闪色动作应立即完成。"
	)
	assert_eq(
		item.modulate,
		Color.RED,
		"零时长闪色动作应立即写入闪色目标值。"
	)


func test_flash_action_rejects_detached_target_for_timed_tween() -> void:
	var item: ColorRect = ColorRect.new()
	item.modulate = Color(
		0.2,
		0.4,
		0.6
	)
	var action: GFFlashAction = GFFlashAction.new(
		item,
		Color.RED,
		1.0
	)

	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_failed(),
		"离树目标不应创建 Flash Tween。"
	)
	assert_eq(
		item.modulate,
		Color(
			0.2,
			0.4,
			0.6
		),
		"拒绝离树 Tween 时不应修改目标颜色。"
	)
	assert_push_warning("[GFFlashAction][flash_action.target_outside_tree] A timed action requires a target inside the scene tree.")
	item.free()


func test_action_time_fields_reject_non_finite_values() -> void:
	var item: ColorRect = ColorRect.new()
	add_child_autofree(item)
	var flash: GFFlashAction = GFFlashAction.new(
		item,
		Color.RED,
		INF
	)
	var wait_action: GFWaitAction = GFWaitAction.new(INF, self)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.duration = INF
	step.delay = NAN

	assert_eq(
		flash.duration,
		0.0,
		"非有限 Flash 时长应收敛为安全的瞬时动作。"
	)
	assert_eq(
		wait_action.seconds,
		0.0,
		"非有限等待时长不应创建永久等待。"
	)
	assert_eq(
		step.duration,
		0.0,
		"Tween step 不应保留无限 duration。"
	)
	assert_eq(
		step.delay,
		0.0,
		"Tween step 不应保留 NaN delay。"
	)


func test_step_requires_a_finite_positive_timeout() -> void:
	var step: GFActionStep = GFActionStep.new(GFAction.wait(0.0))
	var queue: GFActionQueueSystem = GFActionQueueSystem.new()
	queue.init()
	for seconds: float in [
		0.0,
		-1.0,
		INF,
		NAN,
	]:
		step.timeout_seconds = seconds
		queue.enqueue(step)
		assert_eq(
			queue.get_last_step_result().get_error(),
			"invalid_timeout"
		)
	queue.dispose()


func test_flash_action_rejects_non_color_property() -> void:
	var item: ColorRect = ColorRect.new()
	add_child_autofree(item)

	var action: GFVisualAction = GFFlashAction.new(
		item,
		Color.RED,
		0.01,
		^"visible"
	)
	var result: GFActionExecution = action.execute()
	assert_push_warning("[GFFlashAction][flash_action.invalid_color_property] Target property is not a Color: visible.")

	assert_true(
		result.is_failed(),
		"非 Color 属性不应创建闪色 Tween。"
	)
	assert_true(item.visible, "非 Color 属性不应被闪色动作改写。")


func test_flash_action_rejects_missing_property() -> void:
	var item: ColorRect = ColorRect.new()
	add_child_autofree(item)

	var action: GFVisualAction = GFFlashAction.new(
		item,
		Color.RED,
		0.01,
		^"missing_color"
	)
	var result: GFActionExecution = action.execute()
	assert_push_warning("[GFFlashAction][flash_action.missing_property] Target property does not exist: missing_color.")

	assert_true(
		result.is_failed(),
		"缺失属性不应创建闪色 Tween。"
	)


func test_flash_action_cancel_releases_waiters() -> void:
	var item: ColorRect = ColorRect.new()
	item.modulate = Color(
		0.2,
		0.4,
		0.6
	)
	add_child_autofree(item)

	var action: GFVisualAction = GFFlashAction.new(
		item,
		Color.RED,
		1.0
	)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.cancel()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"取消闪色动作时等待者应被释放。"
	)
	assert_eq(
		item.modulate,
		Color(
			0.2,
			0.4,
			0.6
		),
		"取消闪色动作时应恢复原始颜色。"
	)


func test_flash_action_pause_freezes_tween_until_resume() -> void:
	var item: ColorRect = ColorRect.new()
	item.modulate = Color(
		0.2,
		0.4,
		0.6
	)
	add_child_autofree(item)

	var action: GFFlashAction = GFFlashAction.new(
		item,
		Color.RED,
		0.2
	)
	var result: GFActionExecution = action.execute()
	await get_tree().process_frame

	action.pause()
	var paused_color: Color = item.modulate
	await get_tree().create_timer(0.05).timeout

	assert_eq(
		item.modulate,
		paused_color,
		"暂停期间闪色 Tween 不应继续推进。"
	)

	action.resume()
	await result.wait()

	assert_eq(
		item.modulate,
		Color(
			0.2,
			0.4,
			0.6
		),
		"恢复并完成后应恢复原始颜色。"
	)


func test_wait_action_subscribes_only_to_the_host_of_each_execution() -> void:
	var first_host: Node = add_child_autofree(Node.new())
	var second_host: Node = add_child_autofree(Node.new())
	var action: GFWaitAction = GFAction.wait(60.0, first_host)
	var first: GFActionExecution = action.execute()
	first.request_finish()
	assert_true(first.is_successful())
	assert_eq(
		first_host.tree_exiting.get_connections().size(),
		0
	)
	action.host_node = second_host
	var second: GFActionExecution = action.execute()
	action.host_node = first_host
	assert_same(
		action.get_wait_guard_node(),
		second_host
	)
	remove_child(first_host)
	await get_tree().process_frame
	assert_true(second.is_pending())
	assert_same(
		action.get_wait_guard_node(),
		second_host
	)
	remove_child(second_host)
	assert_true(second.is_cancelled())
	assert_eq(
		second.get_cancel_reason(),
		&"target_left_tree"
	)
	assert_eq(
		second_host.tree_exiting.get_connections().size(),
		0
	)
	await get_tree().process_frame
	action.host_node = null
	var without_host: GFActionExecution = action.execute()
	action.host_node = self
	assert_null(action.get_wait_guard_node())
	without_host.request_finish()
	assert_true(without_host.is_successful())
	await get_tree().process_frame


func test_wait_action_host_node_exit_publishes_cancellation() -> void:
	var host: Node = Node.new()
	add_child(host)
	var action: GFWaitAction = GFAction.wait(0.02, host)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = []
	var completion: Signal = result.completed
	var _connect_result: Variant = completion.connect(
		func(_execution: GFAsyncCompletion) -> void:
			completed.append(true)
	)

	host.queue_free()
	await get_tree().process_frame
	await get_tree().create_timer(0.05).timeout

	assert_eq(
		completed,
		[true],
		"节点离树只发布一次终态。"
	)
	assert_true(result.is_cancelled())


func test_shader_parameter_action_sets_value_immediately() -> void:
	var item: ColorRect = ColorRect.new()
	item.material = _make_shader_material()
	add_child_autofree(item)

	var action: GFVisualAction = GFShaderParameterAction.new(
		item,
		&"strength",
		0.75,
		0.0
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"零时长 Shader 参数动作应立即完成。"
	)
	assert_almost_eq(
		_get_shader_strength(item.material),
		0.75,
		0.001,
		"零时长 Shader 参数动作应写入参数。"
	)


func test_shader_parameter_action_waits_for_tween() -> void:
	var item: ColorRect = ColorRect.new()
	item.material = _make_shader_material()
	add_child_autofree(item)

	var action: GFVisualAction = GFShaderParameterAction.new(
		item,
		&"strength",
		1.0,
		0.01
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_pending(),
		"带时长 Shader 参数动作应返回完成 Signal。"
	)
	await result.wait()

	assert_almost_eq(
		_get_shader_strength(item.material),
		1.0,
		0.01,
		"Shader 参数 Tween 完成后应到达目标值。"
	)


func test_shader_parameter_action_finish_sets_final_value_and_releases_waiters() -> void:
	var item: ColorRect = ColorRect.new()
	item.material = _make_shader_material()
	add_child_autofree(item)

	var action: GFVisualAction = GFShaderParameterAction.new(
		item,
		&"strength",
		1.0,
		1.0
	)
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.finish()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"finish 应释放 Shader 参数 Tween 等待者。"
	)
	assert_almost_eq(
		_get_shader_strength(item.material),
		1.0,
		0.001,
		"finish 应直接写入 Shader 参数最终值。"
	)


func test_shader_parameter_action_seals_parameter_and_value_for_active_tween() -> void:
	var item: ColorRect = ColorRect.new()
	item.material = _make_shader_material()
	add_child_autofree(item)
	var action: GFShaderParameterAction = GFShaderParameterAction.new(
		item,
		&"strength",
		1.0,
		1.0
	)
	var result: GFActionExecution = action.execute()

	action.parameter_name = &"alternate_strength"
	action.target_value = 0.25
	action.finish()

	assert_true(
		result.is_successful(),
		"强制完成应结算已封存的终点。"
	)
	assert_almost_eq(
		_get_shader_strength(item.material),
		1.0,
		0.001,
		"执行后的公开字段变化不得改写已校验动作的目标值。"
	)
	assert_almost_eq(
		_get_shader_float_parameter(item.material, &"alternate_strength"),
		0.0,
		0.001,
		"执行后的参数名变化不得把 Tween 重定向到未校验 uniform。"
	)


func test_shader_parameter_action_rejects_detached_target_for_timed_tween() -> void:
	var item: ColorRect = ColorRect.new()
	item.material = _make_shader_material()
	var action: GFVisualAction = GFShaderParameterAction.new(
		item,
		&"strength",
		1.0,
		1.0
	)

	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_failed(),
		"离树目标不应创建 Shader 参数 Tween。"
	)
	assert_almost_eq(
		_get_shader_strength(item.material),
		0.0,
		0.001,
		"离树目标不应被定时 Shader 参数动作改写。"
	)
	assert_push_warning("[GFShaderParameterAction][shader_parameter_action.missing_host] Cannot start playback: a valid host node is required.")
	item.free()


func test_shader_parameter_action_can_tween_direct_material_with_host() -> void:
	var material: ShaderMaterial = _make_shader_material()
	var action: GFVisualAction = GFShaderParameterAction.new(
		material,
		&"strength",
		0.5,
		0.01,
		self
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_pending(),
		"直接操作 ShaderMaterial 时可通过 host_node 创建 Tween。"
	)
	await result.wait()

	assert_almost_eq(
		_get_shader_strength(material),
		0.5,
		0.01,
		"直接材质 Tween 应写入目标参数。"
	)


func test_shader_parameter_action_duplicates_owner_material_when_requested() -> void:
	var shared_material: ShaderMaterial = _make_shader_material()
	var item_a: ColorRect = ColorRect.new()
	var item_b: ColorRect = ColorRect.new()
	item_a.material = shared_material
	item_b.material = shared_material
	add_child_autofree(item_a)
	add_child_autofree(item_b)

	var action: GFVisualAction = GFAction.shader_parameter(
		item_a,
		&"strength",
		0.9,
		0.0,
		{ "duplicate_material_on_execute": true, }
	)
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"零时长 Shader 参数动作应立即完成。"
	)
	assert_ne(
		item_a.material,
		item_b.material,
		"复制材质后不应继续修改共享材质资源。"
	)
	assert_almost_eq(
		_get_shader_strength(item_a.material),
		0.9,
		0.001,
		"目标节点应使用复制后的材质参数。"
	)
	assert_almost_eq(
		_get_shader_strength(item_b.material),
		0.0,
		0.001,
		"共享材质的其他使用者不应被改写。"
	)


func test_shader_parameter_action_validates_before_duplicating_material() -> void:
	var shared_material: ShaderMaterial = _make_shader_material()
	var item: ColorRect = ColorRect.new()
	item.material = shared_material
	add_child_autofree(item)
	var action: GFShaderParameterAction = GFShaderParameterAction.new(
		item,
		&"missing",
		1.0,
		0.0
	)
	action.duplicate_material_on_execute = true

	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_failed(),
		"无效参数动作应同步拒绝。"
	)
	assert_same(
		item.material,
		shared_material,
		"校验失败前不得复制并写回材质。"
	)
	assert_push_warning("[GFShaderParameterAction][shader_parameter_action.missing_parameter] Shader parameter does not exist: missing.")


func test_shader_parameter_action_rejects_declared_type_mismatch_before_duplication() -> void:
	var shared_material: ShaderMaterial = _make_shader_material()
	var item: ColorRect = ColorRect.new()
	item.material = shared_material
	add_child_autofree(item)
	var action: GFShaderParameterAction = GFShaderParameterAction.new(
		item,
		&"strength",
		Vector2.ONE,
		0.0
	)
	action.duplicate_material_on_execute = true

	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_failed(),
		"错型 Shader 参数动作应同步拒绝。"
	)
	assert_same(
		item.material,
		shared_material,
		"类型校验失败前不得复制并写回材质。"
	)
	assert_almost_eq(
		_get_shader_strength(item.material),
		0.0,
		0.001,
		"类型校验失败不得修改原材质参数。"
	)
	assert_push_warning("[GFShaderParameterAction][shader_parameter_action.parameter_declaration_mismatch] Shader parameter value does not match its declared type: strength.")


func test_shader_parameter_action_cancel_releases_waiters_and_restores() -> void:
	var item: ColorRect = ColorRect.new()
	item.material = _make_shader_material(0.25)
	add_child_autofree(item)

	var action: GFShaderParameterAction = GFShaderParameterAction.new(
		item,
		&"strength",
		1.0,
		1.0
	)
	action.restore_initial_value_on_cancel = true
	var result: GFActionExecution = action.execute()
	var completed: Array[bool] = [false]
	var wait_for_action: Callable = func() -> void:
		await result.wait()
		completed[0] = true

	wait_for_action.call()
	await get_tree().process_frame
	action.cancel()
	await get_tree().process_frame

	assert_true(
		completed[0],
		"取消 Shader 参数动作时等待者应被释放。"
	)
	assert_almost_eq(
		_get_shader_strength(item.material),
		0.25,
		0.001,
		"取消时应按配置恢复初始参数值。"
	)


func test_audio_action_completes_on_admission() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	Gf._architecture = arch

	var audio: AudioUtilityProbe = AudioUtilityProbe.new()
	await Gf.register_utility(audio)
	await Gf.set_architecture(arch)
	await get_tree().process_frame

	var action: GFVisualAction = GFAudioAction.new("res://audio/hit.wav")
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"音效动作应立即完成。"
	)
	assert_eq(
		audio.played_paths,
		["res://audio/hit.wav"],
		"音效动作应委托给 GFAudioUtility。"
	)


func _init_audio_action_services(audio: GFAudioUtility, assets: GFAssetUtility = null) -> GFArchitecture:
	var arch: GFArchitecture = GFArchitecture.new()
	if assets != null:
		await arch.register_utility_instance(assets)
	await arch.register_utility_instance(audio)
	await arch.init()
	if AudioServer.get_bus_index(GFAudioUtility.BGM_BUS_NAME) < 0:
		assert_push_warning("[GFAudioUtility][audio_utility.bus_fallback] Audio bus not found: BGM; fell back to Master.")
	return arch


func test_audio_action_reports_its_own_backend_rejection_and_accepts_instant_playback() -> void:
	var audio: GFAudioUtility = GFAudioUtility.new()
	var arch: GFArchitecture = await _init_audio_action_services(audio)
	var backend: AdmissionBackend = AdmissionBackend.new()
	backend.capabilities.supports_playback_region_contract = true
	assert_true(audio.set_audio_backend(backend))
	var clip: GFAudioClip = GFAudioClip.new()
	clip.stream = AudioStreamGenerator.new()
	clip.playback_region = GFAudioPlaybackRegion.new()
	var nested: GFAudioClip = GFAudioClip.new()
	nested.stream = clip.stream
	nested.playback_region = GFAudioPlaybackRegion.new()
	nested.playback_region.start_seconds = -1.0
	var on_rejection: Callable = func(_channel: StringName, _reason: StringName) -> void:
		backend.rejection.reason = &"changed_by_listener"
		var _nested_handle: GFAudioEmitterHandle = audio.play_sfx_clip_handle(nested)
	var _connected: Error = audio.playback_region_rejected.connect(on_rejection, CONNECT_ONE_SHOT) as Error
	var action: GFAudioAction = GFAudioAction.new()
	action.bank = GFAudioBank.new()
	action.clip_id = &"click"
	action.bank.set_clip(action.clip_id, clip)
	action.inject_dependencies(arch)
	var rejected: GFActionExecution = action.execute()
	assert_true(rejected.is_failed())
	assert_eq(
		rejected.get_error(),
		"backend_region_rejected"
	)
	assert_eq(backend.plays, 0)
	assert_ne(
		GFVariantData.get_option_string(
			audio.get_last_playback_region_rejection(),
			"reason"
		),
		"backend_region_rejected"
	)
	clip.playback_region = null
	var accepted: GFActionExecution = action.execute()
	assert_true(accepted.is_successful())
	assert_eq(backend.plays, 1)
	arch.dispose()
	await get_tree().process_frame


func test_audio_action_distinguishes_inline_load_failure_from_pending_admission() -> void:
	var assets: ControlledAudioAssets = ControlledAudioAssets.new()
	var audio: GFAudioUtility = GFAudioUtility.new()
	var arch: GFArchitecture = await _init_audio_action_services(audio, assets)
	var action: GFAudioAction = GFAudioAction.new("res://audio/pending.wav")
	action.inject_dependencies(arch)
	var admitted: GFActionExecution = action.execute()
	assert_true(admitted.is_successful())
	assert_true(assets.pending.is_valid())
	if assets.pending.is_valid():
		assets.pending.call(null, ERR_CANT_OPEN)
	assets.pending = Callable()
	assert_true(admitted.is_successful())
	assets.immediate = true
	action.path = "res://audio/inline.wav"
	var refused: GFActionExecution = action.execute()
	assert_true(refused.is_failed())
	assert_eq(
		refused.get_error(),
		"stream_unavailable"
	)
	arch.dispose()
	await get_tree().process_frame


func test_audio_action_can_play_bank_clip() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	Gf._architecture = arch

	var audio: AudioUtilityProbe = AudioUtilityProbe.new()
	await Gf.register_utility(audio)
	await Gf.set_architecture(arch)
	await get_tree().process_frame

	var action: GFAudioAction = GFAudioAction.new()
	action.bank = GFAudioBank.new()
	action.clip_id = &"ui_accept"
	var result: GFActionExecution = action.execute()

	assert_true(
		result.is_successful(),
		"音频集合动作也应立即完成。"
	)
	assert_eq(
		audio.played_clip_ids,
		[&"ui_accept"],
		"音效动作应按 clip_id 委托给 GFAudioUtility。"
	)
