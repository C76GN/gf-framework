@tool
extends GFUIMotionEffect

var events: Array[String] = []
var current: RecordedAction
var config: GFTweenActionConfig
var properties: Array[NodePath] = []
var delayed_stop: bool = false
var async_pose_stop: bool = false
var on_start: Callable
var on_finish: Callable
var on_release: Callable
var on_bind: Callable
var on_check: Callable
var applicable: bool = true
var on_pose_stop: Callable
var auxiliary_input: bool = false
var releases: Array[int] = []


func input_types() -> Dictionary:
	return { &"auxiliary": Node } if auxiliary_input else {}


func written_properties() -> Array[NodePath]:
	return properties


func bind_target(target: Object, _inputs: Dictionary) -> GFUIMotionBinding:
	var binding: GFUIMotionBinding = GFUIMotionBinding.new()
	if on_bind.is_valid():
		on_bind.call()
	if config != null:
		binding.action = config.create_action(target)
		return binding
	if async_pose_stop:
		var pose_action: DelayedPoseAction = DelayedPoseAction.new()
		pose_action.on_pose_stop = on_pose_stop
		current = pose_action
	else:
		current = RecordedAction.new()
	current.events = events
	current.applicable = applicable
	current.on_check = on_check
	current.on_finish = on_finish
	if delayed_stop:
		current.target = target as Control
		current.on_start = on_start
	if delayed_stop or on_release.is_valid():
		binding.release = func(reason: GFUIMotionBinding.EndReason) -> void:
			releases.append(reason)
			if on_release.is_valid():
				on_release.call(reason)
	binding.action = current
	return binding


class RecordedAction extends GFVisualAction:
	var applicable: bool = true
	var on_check: Callable
	var result: GFActionExecution
	var target: Control
	var writer: Tween
	var on_finish: Callable
	var on_start: Callable
	var events: Array[String] = []


	func can_execute() -> bool:
		if on_check.is_valid():
			on_check.call()
		return applicable


	func execute() -> GFActionExecution:
		events.append("start")
		result = _begin_execution()
		if is_instance_valid(target):
			writer = target.create_tween()
			writer.pause()
			var _move: PropertyTweener = writer.tween_property(
				target,
				^"position:x",
				100.0,
				1.0
			)
		if on_start.is_valid():
			on_start.call()
		return result


	func pause() -> void:
		events.append("pause")


	func resume() -> void:
		events.append("resume")


	func finish() -> void:
		events.append("finish")
		if on_finish.is_valid():
			on_finish.call(result)
		elif writer == null:
			_confirm_success()


	func cancel() -> void:
		events.append("cancel")
		if writer == null:
			_confirm_cancelled()


	func complete() -> void:
		_confirm_success()


class DelayedPoseAction extends RecordedAction:
	var on_pose_stop: Callable

	func stop_at_current_pose() -> void:
		events.append("pose_stop")
		if on_pose_stop.is_valid():
			on_pose_stop.call()
