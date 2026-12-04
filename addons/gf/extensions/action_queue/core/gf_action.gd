## GFAction: 动作队列常用工厂。
##
## 提供轻量、静态的动作创建入口，让项目用更少样板组合 ActionQueue。
## 它只创建通用动作，不隐含任何项目业务流程。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFAction
extends RefCounted


# --- 公共方法 ---

## 创建顺序动作组。
## [br]
## @api public
## [br]
## @param actions: 子动作列表。
## [br]
## @return 顺序动作组。
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
static func sequence(actions: Array) -> GFVisualActionGroup:
	return GFVisualActionGroup.new(actions, false)


## 创建并行动作组。
## [br]
## @api public
## [br]
## @param actions: 子动作列表。
## [br]
## @return 并行动作组。
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
static func parallel(actions: Array) -> GFVisualActionGroup:
	return GFVisualActionGroup.new(actions, true)


## 创建任一子动作完成即结束的并行动作组。
## [br]
## @api public
## [br]
## @since 4.2.0
## [br]
## @param actions: 子动作列表。
## [br]
## @param remaining_owner: 明确接管未完成分支的作用域。普通等待步骤须等其余落败分支交还写入权，才启动后继动作。
## [br]
## @param policy: 等首个有效终态或首个成功的组级规则。
## [br]
## @param no_eligible_branch_policy: 输入为空或所有分支都不适用时，默认跳过，可显式选择失败。
## [br]
## @return 并行动作组。
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
static func race(
	actions: Array,
	remaining_owner: GFActionExecutionOwner = null,
	policy: GFVisualActionGroup.ParallelCompletionPolicy = GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED,
	no_eligible_branch_policy: GFVisualActionGroup.NoEligibleBranchPolicy = GFVisualActionGroup.NoEligibleBranchPolicy.SKIP
) -> GFVisualActionGroup:
	var group: GFVisualActionGroup = GFVisualActionGroup.new(
		actions,
		true,
		policy
	)
	group.remaining_owner = remaining_owner
	group.no_eligible_branch_policy = no_eligible_branch_policy
	return group


## 创建等待动作。
## [br]
## @api public
## [br]
## @param seconds: 等待秒数。
## [br]
## @param host_node: 可选宿主节点。
## [br]
## @return 等待动作。
static func wait(seconds: float, host_node: Node = null) -> GFWaitAction:
	return GFWaitAction.new(seconds, host_node)


## 创建回调动作。
## [br]
## @api public
## [br]
## @param action_callback: 要执行的回调。
## [br]
## @param args: 回调参数。
## [br]
## @return 回调动作。
## [br]
## @schema args: Array，传给 action_callback.callv() 的参数列表。
static func callback(action_callback: Callable, args: Array = []) -> GFCallableAction:
	var arguments: Array = args.duplicate()
	return GFCallableAction.new(
		func() -> GFActionExecution:
			if not action_callback.is_valid():
				return GFActionExecution.failure("invalid_callback")
			var _value: Variant = action_callback.callv(arguments)
			return GFActionExecution.success()
	)


## 创建重复动作。
## [br]
## @api public
## [br]
## @param action_factory: 每轮创建动作的工厂。
## [br]
## @param count: 重复次数；0 表示无限重复。
## [br]
## @return 重复动作。
static func repeat(action_factory: Callable, count: int = 1) -> GFRepeatAction:
	return GFRepeatAction.new(action_factory, count)


## 创建无限重复动作。
## [br]
## @api public
## [br]
## @param action_factory: 每轮创建动作的工厂。
## [br]
## @return 无限重复动作。
static func repeat_forever(action_factory: Callable) -> GFRepeatAction:
	return GFRepeatAction.new(action_factory, 0)


## 创建通用属性 Tween 动作。
## [br]
## @api public
## [br]
## @since 3.6.0
## [br]
## @param target: 目标对象。
## [br]
## @param property_name: 属性路径。
## [br]
## @param target_value: 目标值。
## [br]
## @param duration: 持续时间。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作；replacement_scope 非 null 且类型错误时警告并返回 null。
## [br]
## @schema target_value: Variant，可被 Tween 写入 property_name 的目标值。
## [br]
## @schema options: Dictionary，支持 host_node、duration_scale、loop_count、ignore_time_scale、process_mode、pause_mode、delay、parallel、as_relative、transition_type、ease_type、enable_playback_control: bool = false、ping_pong: bool = false 和 replacement_scope: GFTweenReplacementScope|null = null。往返或替换作用域会自动启用受控播放。
static func tween(
	target: Object,
	property_name: NodePath,
	target_value: Variant,
	duration: float = 0.2,
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	var replacement_value: Variant = GFVariantData.get_option_value(options, "replacement_scope")
	if replacement_value != null and not replacement_value is GFTweenReplacementScope:
		push_warning("[GFAction][action.invalid_replacement_scope] tween failed: replacement_scope must be a GFTweenReplacementScope or null.")
		return null
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	var step: GFTweenActionStep = config.add_property_step(
		property_name,
		target_value,
		duration
	)
	_apply_tween_options(
		config,
		step,
		options
	)
	var action: GFConfiguredTweenAction = _get_configured_tween_action_value(
		config.create_action(
			target,
			_get_node_value(GFVariantData.get_option_value(options, "host_node"))
		)
	)
	if action != null and replacement_value is GFTweenReplacementScope:
		var replacement_scope: GFTweenReplacementScope = replacement_value
		action.replacement_scope = replacement_scope
	return action


## 创建通用相对属性 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param property_name: 属性路径。
## [br]
## @param offset: 相对偏移值。
## [br]
## @param duration: 持续时间。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema offset: Variant，会与当前属性值相加的相对偏移。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options，并强制启用 as_relative。
static func tween_by(
	target: Object,
	property_name: NodePath,
	offset: Variant,
	duration: float = 0.2,
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	var merged_options: Dictionary = options.duplicate(true)
	merged_options["as_relative"] = true
	return tween(
		target,
		property_name,
		offset,
		duration,
		merged_options
	)


## 创建移动到目标位置的 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标节点。
## [br]
## @param target_position: 目标位置。
## [br]
## @param duration: 持续时间。
## [br]
## @param property_name: 位置属性路径。
## [br]
## @return 移动动作。
## [br]
## @schema target_position: Variant，可写入 property_name 的目标位置，通常为 Vector2、Vector3 或 float。
static func move_to(
	target: Node,
	target_position: Variant,
	duration: float = 0.2,
	property_name: NodePath = ^"position"
) -> GFMoveTweenAction:
	return GFMoveTweenAction.new(
		target,
		target_position,
		duration,
		property_name
	)


## 创建相对移动 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param offset: 相对偏移。
## [br]
## @param duration: 持续时间。
## [br]
## @param property_name: 位置属性路径。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema offset: Variant，会与当前 property_name 值相加的相对偏移。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options，并强制启用 as_relative。
static func move_by(
	target: Object,
	offset: Variant,
	duration: float = 0.2,
	property_name: NodePath = ^"position",
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween_by(
		target,
		property_name,
		offset,
		duration,
		options
	)


## 创建缩放到目标值的 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param scale_value: 目标缩放。
## [br]
## @param duration: 持续时间。
## [br]
## @param property_name: 缩放属性路径。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema scale_value: Variant，可写入 property_name 的目标缩放值。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options。
static func scale_to(
	target: Object,
	scale_value: Variant,
	duration: float = 0.2,
	property_name: NodePath = ^"scale",
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween(
		target,
		property_name,
		scale_value,
		duration,
		options
	)


## 创建相对缩放 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param scale_delta: 相对缩放偏移。
## [br]
## @param duration: 持续时间。
## [br]
## @param property_name: 缩放属性路径。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema scale_delta: Variant，会与当前 property_name 值相加的相对缩放偏移。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options，并强制启用 as_relative。
static func scale_by(
	target: Object,
	scale_delta: Variant,
	duration: float = 0.2,
	property_name: NodePath = ^"scale",
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween_by(
		target,
		property_name,
		scale_delta,
		duration,
		options
	)


## 创建旋转到目标值的 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param rotation_value: 目标旋转值。
## [br]
## @param duration: 持续时间。
## [br]
## @param property_name: 旋转属性路径。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema rotation_value: Variant，可写入 property_name 的目标旋转值。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options。
static func rotate_to(
	target: Object,
	rotation_value: Variant,
	duration: float = 0.2,
	property_name: NodePath = ^"rotation",
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween(
		target,
		property_name,
		rotation_value,
		duration,
		options
	)


## 创建相对旋转 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param rotation_delta: 相对旋转偏移。
## [br]
## @param duration: 持续时间。
## [br]
## @param property_name: 旋转属性路径。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema rotation_delta: Variant，会与当前 property_name 值相加的相对旋转偏移。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options，并强制启用 as_relative。
static func rotate_by(
	target: Object,
	rotation_delta: Variant,
	duration: float = 0.2,
	property_name: NodePath = ^"rotation",
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween_by(
		target,
		property_name,
		rotation_delta,
		duration,
		options
	)


## 创建透明度 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象，通常为 CanvasItem。
## [br]
## @param alpha: 目标 alpha。
## [br]
## @param duration: 持续时间。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options。
static func fade_to(
	target: Object,
	alpha: float,
	duration: float = 0.2,
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween(
		target,
		^"modulate:a",
		alpha,
		duration,
		options
	)


## 创建相对透明度 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象，通常为 CanvasItem。
## [br]
## @param alpha_delta: 相对 alpha 偏移。
## [br]
## @param duration: 持续时间。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options，并强制启用 as_relative。
static func fade_by(
	target: Object,
	alpha_delta: float,
	duration: float = 0.2,
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween_by(
		target,
		^"modulate:a",
		alpha_delta,
		duration,
		options
	)


## 创建整体颜色 Tween 动作。
## [br]
## @api public
## [br]
## @param target: 目标对象，通常为 CanvasItem。
## [br]
## @param color: 目标颜色。
## [br]
## @param duration: 持续时间。
## [br]
## @param options: 可选 Tween 配置。
## [br]
## @return 配置化 Tween 动作。
## [br]
## @schema options: Dictionary，字段同 tween() 的 options。
static func colorize(
	target: Object,
	color: Color,
	duration: float = 0.2,
	options: Dictionary = {}
) -> GFConfiguredTweenAction:
	return tween(
		target,
		^"modulate",
		color,
		duration,
		options
	)


## 创建 ShaderMaterial 参数 Tween 动作。
## [br]
## @api public
## [br]
## @since 4.2.0
## [br]
## @param target: 目标对象。可以是 ShaderMaterial，也可以是持有材质属性的对象。
## [br]
## @param parameter_name: Shader uniform 参数名。
## [br]
## @param target_value: 目标参数值。
## [br]
## @param duration: 持续时间。
## [br]
## @param options: 可选动作配置。
## [br]
## @return Shader 参数动作。
## [br]
## @schema target_value: Variant，可被 Tween 插值并写入 parameter_name 的目标值。
## [br]
## @schema options: Dictionary，支持 host_node、material_property、transition_type、ease_type、duplicate_material_on_execute、restore_initial_value_on_cancel 和 restore_initial_value_on_finish。
static func shader_parameter(
	target: Object,
	parameter_name: StringName,
	target_value: Variant,
	duration: float = 0.2,
	options: Dictionary = {}
) -> GFShaderParameterAction:
	var action: GFShaderParameterAction = GFShaderParameterAction.new(
		target,
		parameter_name,
		target_value,
		duration,
		_get_node_value(GFVariantData.get_option_value(options, "host_node"))
	)
	if options.has("material_property"):
		action.material_property = _to_node_path(
			GFVariantData.get_option_value(options, "material_property"),
			action.material_property
		)
	if options.has("transition_type"):
		action.transition_type = _to_tween_transition_type(
			GFVariantData.get_option_value(options, "transition_type"),
			action.transition_type
		)
	if options.has("ease_type"):
		action.ease_type = _to_tween_ease_type(
			GFVariantData.get_option_value(options, "ease_type"),
			action.ease_type
		)
	if options.has("duplicate_material_on_execute"):
		action.duplicate_material_on_execute = GFVariantData.get_option_bool(options, "duplicate_material_on_execute")
	if options.has("restore_initial_value_on_cancel"):
		action.restore_initial_value_on_cancel = GFVariantData.get_option_bool(options, "restore_initial_value_on_cancel")
	if options.has("restore_initial_value_on_finish"):
		action.restore_initial_value_on_finish = GFVariantData.get_option_bool(options, "restore_initial_value_on_finish")
	return action


## 创建设置任意属性的瞬时动作。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param target: 目标对象。
## [br]
## @param property_name: 属性路径。
## [br]
## @param value: 要写入的值。
## [br]
## @return 回调动作。
## [br]
## @schema value: Variant，会通过 target.set_indexed(property_name, value) 写入的值。
static func set_property(
	target: Object,
	property_name: NodePath,
	value: Variant
) -> GFCallableAction:
	return GFCallableAction.new(
		func() -> GFActionExecution:
			var write: Dictionary = GFObjectPropertyTools.write_property(
				target,
				property_name,
				value
			)
			if not GFVariantData.get_option_bool(write, "ok"):
				return GFActionExecution.failure(GFVariantData.get_option_string(write, "error"))
			return GFActionExecution.success()
	)


## 创建设置 visible 属性的瞬时动作。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param target: 目标对象。
## [br]
## @param visible: 可见性。
## [br]
## @param property_name: 可见性属性路径。
## [br]
## @return 回调动作。
static func set_visible(
	target: Object,
	visible: bool,
	property_name: NodePath = ^"visible"
) -> GFCallableAction:
	return set_property(
		target,
		property_name,
		visible
	)


## 创建显示目标的瞬时动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param property_name: 可见性属性路径。
## [br]
## @return 回调动作。
static func show(target: Object, property_name: NodePath = ^"visible") -> GFCallableAction:
	return set_visible(
		target,
		true,
		property_name
	)


## 创建隐藏目标的瞬时动作。
## [br]
## @api public
## [br]
## @param target: 目标对象。
## [br]
## @param property_name: 可见性属性路径。
## [br]
## @return 回调动作。
static func hide(target: Object, property_name: NodePath = ^"visible") -> GFCallableAction:
	return set_visible(
		target,
		false,
		property_name
	)


## 创建释放节点的瞬时动作。
## [br]
## @api public
## [br]
## @param target: 要释放的节点。
## [br]
## @return 回调动作。
static func remove_node(target: Node) -> GFCallableAction:
	return GFCallableAction.new(
		func() -> GFActionExecution:
			if not is_instance_valid(target):
				return GFActionExecution.failure("missing_target")
			target.queue_free()
			return GFActionExecution.success()
	)


# --- 私有/辅助方法 ---

## 将选项字典中的时间、循环、播放控制和单步属性写入 Tween 配置。
## [br]
## @api private
static func _apply_tween_options(
	config: GFTweenActionConfig,
	step: GFTweenActionStep,
	options: Dictionary
) -> void:
	if options.has("duration_scale"):
		config.duration_scale = GFVariantData.get_option_float(options, "duration_scale")
	if options.has("loop_count"):
		config.loop_count = maxi(
			GFVariantData.get_option_int(options, "loop_count"),
			0
		)
	if options.has("enable_playback_control"):
		config.enable_playback_control = GFVariantData.get_option_bool(options, "enable_playback_control")
	if options.has("ping_pong"):
		config.ping_pong = GFVariantData.get_option_bool(options, "ping_pong")
	if options.has("ignore_time_scale"):
		config.ignore_time_scale = GFVariantData.get_option_bool(options, "ignore_time_scale")
	if options.has("process_mode"):
		config.process_mode = _to_tween_process_mode(
			GFVariantData.get_option_value(options, "process_mode"),
			config.process_mode
		)
	if options.has("pause_mode"):
		config.pause_mode = _to_tween_pause_mode(
			GFVariantData.get_option_value(options, "pause_mode"),
			config.pause_mode
		)

	if options.has("delay"):
		step.delay = maxf(
			GFVariantData.get_option_float(options, "delay"),
			0.0
		)
	if options.has("parallel"):
		step.parallel = GFVariantData.get_option_bool(options, "parallel")
	if options.has("as_relative"):
		step.as_relative = GFVariantData.get_option_bool(options, "as_relative")
	if options.has("transition_type"):
		step.transition_type = _to_tween_transition_type(
			GFVariantData.get_option_value(options, "transition_type"),
			step.transition_type
		)
	if options.has("ease_type"):
		step.ease_type = _to_tween_ease_type(
			GFVariantData.get_option_value(options, "ease_type"),
			step.ease_type
		)


## 将 Variant 收窄为 Node；类型不符时返回 null。
## [br]
## @api private
static func _get_node_value(value: Variant) -> Node:
	if value is Node:
		var node: Node = value
		return node
	return null


## 保留 NodePath 值；其他值转为文本路径，空文本时返回默认路径。
## [br]
## @api private
static func _to_node_path(value: Variant, default_value: NodePath) -> NodePath:
	if value is NodePath:
		var path: NodePath = value
		return path
	var text: String = GFVariantData.to_text(value, "")
	if text.is_empty():
		return default_value
	return NodePath(text)


## 将 Variant 收窄为 GFConfiguredTweenAction；类型不符时返回 null。
## [br]
## @api private
static func _get_configured_tween_action_value(value: Variant) -> GFConfiguredTweenAction:
	if value is GFConfiguredTweenAction:
		var action: GFConfiguredTweenAction = value
		return action
	return null


## 仅接受 idle 或 physics 处理模式，其余值回退到给定默认值。
## [br]
## @api private
static func _to_tween_process_mode(value: Variant, default_value: Tween.TweenProcessMode) -> Tween.TweenProcessMode:
	match GFVariantData.to_int(value, default_value):
		Tween.TWEEN_PROCESS_PHYSICS:
			return Tween.TWEEN_PROCESS_PHYSICS
		Tween.TWEEN_PROCESS_IDLE:
			return Tween.TWEEN_PROCESS_IDLE
		_:
			return default_value


## 仅接受 bound、stop 或 process 暂停模式，其余值回退到给定默认值。
## [br]
## @api private
static func _to_tween_pause_mode(value: Variant, default_value: Tween.TweenPauseMode) -> Tween.TweenPauseMode:
	match GFVariantData.to_int(value, default_value):
		Tween.TWEEN_PAUSE_BOUND:
			return Tween.TWEEN_PAUSE_BOUND
		Tween.TWEEN_PAUSE_STOP:
			return Tween.TWEEN_PAUSE_STOP
		Tween.TWEEN_PAUSE_PROCESS:
			return Tween.TWEEN_PAUSE_PROCESS
		_:
			return default_value


## 仅接受 Tween 支持的过渡类型常量，其余值回退到给定默认值。
## [br]
## @api private
static func _to_tween_transition_type(value: Variant, default_value: Tween.TransitionType) -> Tween.TransitionType:
	match GFVariantData.to_int(value, default_value):
		Tween.TRANS_LINEAR:
			return Tween.TRANS_LINEAR
		Tween.TRANS_SINE:
			return Tween.TRANS_SINE
		Tween.TRANS_QUINT:
			return Tween.TRANS_QUINT
		Tween.TRANS_QUART:
			return Tween.TRANS_QUART
		Tween.TRANS_QUAD:
			return Tween.TRANS_QUAD
		Tween.TRANS_EXPO:
			return Tween.TRANS_EXPO
		Tween.TRANS_ELASTIC:
			return Tween.TRANS_ELASTIC
		Tween.TRANS_CUBIC:
			return Tween.TRANS_CUBIC
		Tween.TRANS_CIRC:
			return Tween.TRANS_CIRC
		Tween.TRANS_BOUNCE:
			return Tween.TRANS_BOUNCE
		Tween.TRANS_BACK:
			return Tween.TRANS_BACK
		Tween.TRANS_SPRING:
			return Tween.TRANS_SPRING
		_:
			return default_value


## 仅接受四种 Tween 缓动类型常量，其余值回退到给定默认值。
## [br]
## @api private
static func _to_tween_ease_type(value: Variant, default_value: Tween.EaseType) -> Tween.EaseType:
	match GFVariantData.to_int(value, default_value):
		Tween.EASE_IN:
			return Tween.EASE_IN
		Tween.EASE_OUT:
			return Tween.EASE_OUT
		Tween.EASE_IN_OUT:
			return Tween.EASE_IN_OUT
		Tween.EASE_OUT_IN:
			return Tween.EASE_OUT_IN
		_:
			return default_value
