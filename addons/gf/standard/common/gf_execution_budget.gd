## GFExecutionBudget: 通用执行预算与取消检查器。
##
## 用于给生成器、导入器、批处理或受控规则循环提供统一的步数、深度、
## 输出长度、耗时和取消 token 检查。它不调度任务，也不执行调用方逻辑。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 7.0.0
class_name GFExecutionBudget
extends RefCounted


# --- 公共变量 ---

## 最大步数；小于等于 0 表示不限制。
## [br]
## @api public
## [br]
## @since 7.0.0
var max_steps: int = 0

## 最大嵌套深度；小于等于 0 表示不限制。
## [br]
## @api public
## [br]
## @since 7.0.0
var max_depth: int = 0

## 最大输出文本长度；小于等于 0 表示不限制。
## [br]
## @api public
## [br]
## @since 7.0.0
var max_output_length: int = 0

## 最大运行毫秒数；小于等于 0 表示不限制。
## [br]
## @api public
## [br]
## @since 7.0.0
var max_elapsed_msec: int = 0

## 在工作检查点轮询的取消视图。显式设置为 null 可解除绑定。
## 换绑只影响之后的取消。已登记的取消仍对正在使用预算的快照捕获生效。
## [br]
## @api public
## [br]
## @since 7.0.0
var cancel_token: GFCancellationView = null:
	set(value):
		if (
			cancel_token != null
			and cancel_token != value
			and GFCancellationView.registered_before_detach_for_framework(cancel_token)
		):
			_cancel_revision += 1
		cancel_token = value
		_invalid_cancel_token = false
		if _violation_reason == &"invalid_cancel_token":
			_clear_violation()

## 调用方附加元数据。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @schema metadata: Dictionary，包含调用方定义的预算上下文。
var metadata: Dictionary = {}


# --- 私有变量 ---

## 保留已解绑来源的取消证据。reset 只清空预算计数和违规，不倒退其他操作已观察的时间线。
## [br]
## @api private
var _cancel_revision: int = 0

## 最近一次 reset() 记录的单调时钟起点。
## [br]
## @api private
var _started_msec: int = 0

## 用于计算预算耗时的单调时钟。
## [br]
## @api private
var _clock: GFClock = null

## 已累计的执行步数。
## [br]
## @api private
var _steps: int = 0

## 联合预算检查期间暂借的步数。时钟与取消回调能看到预留，但游标没有推进前不产生正式扣费。
## [br]
## @api private
var _reserved_steps: int = 0

## 当前嵌套深度。
## [br]
## @api private
var _depth: int = 0

## 错误的非空配置必须显式替换，不能随计数重置或局部配置消失。
## [br]
## @api private
var _invalid_cancel_token: bool = false

## 记录首次违规，直到重置预算或修正无效的取消视图。
## [br]
## @api private
var _violated: bool = false

## 已发生的违规次数，供跨 reset 的操作识别回调中被清除的失败。
## [br]
## @api private
var _violation_revision: int = 0

## 首次预算违规的稳定原因代码。
## [br]
## @api private
var _violation_reason: StringName = &""

## 首次预算违规时记录的说明文本。
## [br]
## @api private
var _violation_message: String = ""

## 首次预算违规关联的源码位置值，供 make_report() 使用。
## [br]
## @api private
var _violation_span: Variant = null


# --- Godot 生命周期方法 ---

## 创建执行预算。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param options: 可选配置，支持 max_steps、max_depth、max_output_length、max_elapsed_msec、cancel_token 和 metadata。
## [br]
## @schema options: Dictionary，包含执行预算配置。cancel_token 接受 GFCancellationView 或 null，其他值在检查时报告 invalid_cancel_token。
## [br]
## @param clock: 可选单调时钟；为空时使用系统时钟。
func _init(options: Dictionary = {}, clock: GFClock = null) -> void:
	_clock = clock if clock != null else GFClock.new()
	var _configured_budget: GFExecutionBudget = configure(options)


# --- 公共方法 ---

## 配置执行预算并重置运行状态。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param options: 可选配置，支持 max_steps、max_depth、max_output_length、max_elapsed_msec、cancel_token 和 metadata。
## [br]
## @return 当前预算。
## [br]
## @schema options: Dictionary，省略 cancel_token 保留已有配置，传入 GFCancellationView 或 null 可替换配置。其他值使下次检查报告 invalid_cancel_token。
func configure(options: Dictionary = {}) -> GFExecutionBudget:
	max_steps = maxi(
		GFVariantData.get_option_int(
			options,
			"max_steps",
			max_steps
		),
		0
	)
	max_depth = maxi(
		GFVariantData.get_option_int(
			options,
			"max_depth",
			max_depth
		),
		0
	)
	max_output_length = maxi(
		GFVariantData.get_option_int(
			options,
			"max_output_length",
			max_output_length
		),
		0
	)
	max_elapsed_msec = maxi(
		GFVariantData.get_option_int(
			options,
			"max_elapsed_msec",
			max_elapsed_msec
		),
		0
	)
	metadata = GFVariantData.get_option_dictionary(
		options,
		"metadata",
		metadata
	)

	if options.has("cancel_token"):
		var token_value: Variant = options["cancel_token"]
		if token_value is GFCancellationView:
			cancel_token = token_value
		else:
			cancel_token = null
			_invalid_cancel_token = token_value != null
	reset()
	return self


## 替换预算耗时检查使用的单调时钟并重置计数状态。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param clock: 新单调时钟。
## [br]
## @return 时钟合法并完成替换时返回 true。
func set_clock(clock: GFClock) -> bool:
	if clock == null:
		return false
	_clock = clock
	reset()
	return true


## 获取预算耗时检查使用的时钟。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 当前时钟。
func get_clock() -> GFClock:
	return _clock


## 重置计数器和违规状态，保留取消视图配置。无效配置会在下次检查时再次报告。
## [br]
## @api public
## [br]
## @since 7.0.0
func reset() -> void:
	_started_msec = _clock.get_monotonic_msec()
	_steps = 0
	_depth = 0
	_clear_violation()


## 替换轮询视图，可修正 invalid_cancel_token。已发生的取消和超限仍需显式重置。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param token: 只读取消视图，传入 null 解除绑定。
## [br]
## @return 当前预算。
func bind_cancel_token(token: GFCancellationView) -> GFExecutionBudget:
	cancel_token = token
	return self


## 消耗执行步数并检查预算。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param amount: 消耗步数。
## [br]
## @param source_span: 可选源码定位。
## [br]
## @return 仍在预算内时返回 true。
## [br]
## @schema source_span: Variant，可传 GFSourceSpan 或兼容字典。
func consume_steps(amount: int = 1, source_span: Variant = null) -> bool:
	if not check(source_span):
		return false
	_steps += maxi(amount, 0)
	if max_steps > 0 and get_steps() > max_steps:
		_mark_violation(
			&"step_limit_exceeded",
			"Execution step limit exceeded.",
			source_span
		)
		return false
	return check(source_span)


## 进入一层嵌套并检查深度预算。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param source_span: 可选源码定位。
## [br]
## @return 仍在预算内时返回 true。
## [br]
## @schema source_span: Variant，可传 GFSourceSpan 或兼容字典。
func enter_depth(source_span: Variant = null) -> bool:
	if not check(source_span):
		return false
	_depth += 1
	if max_depth > 0 and _depth > max_depth:
		_mark_violation(
			&"depth_limit_exceeded",
			"Execution depth limit exceeded.",
			source_span
		)
		return false
	return true


## 退出一层嵌套。
## [br]
## @api public
## [br]
## @since 7.0.0
func exit_depth() -> void:
	_depth = maxi(
		_depth - 1,
		0
	)


## 检查输出长度预算。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param output_length: 当前或即将写入后的输出长度。
## [br]
## @param source_span: 可选源码定位。
## [br]
## @return 仍在预算内时返回 true。
## [br]
## @schema source_span: Variant，可传 GFSourceSpan 或兼容字典。
func check_output_length(output_length: int, source_span: Variant = null) -> bool:
	if not check(source_span):
		return false
	if max_output_length > 0 and output_length > max_output_length:
		_mark_violation(
			&"output_limit_exceeded",
			"Output length limit exceeded.",
			source_span
		)
		return false
	return true


## 检查取消、耗时和既有违规状态。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param source_span: 可选源码定位。
## [br]
## @return 仍可继续执行时返回 true。
## [br]
## @schema source_span: Variant，可传 GFSourceSpan 或兼容字典。
func check(source_span: Variant = null) -> bool:
	if not check_cancellation_for_framework(source_span):
		return false
	return check_time_for_framework(source_span)


## 只读取当前期限，避免在提交裁决前重新轮询项目取消视图。
## [br]
## @api framework_internal
## [br]
## @param source_span: 可选源码定位。
## [br]
## @schema source_span: Optional source location for a timeout.
## [br]
## @return 当前预算有效且未超时时为 true。
func check_time_for_framework(source_span: Variant = null) -> bool:
	if _violated:
		return false
	if max_elapsed_msec <= 0:
		return true
	return _check_elapsed(
		get_elapsed_msec(),
		max_elapsed_msec,
		source_span
	)


## 检查预算是否已经违规。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 已违规时返回 true。
func is_exceeded() -> bool:
	return _violated


## 获取已消耗步数。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 已消耗步数。
func get_steps() -> int:
	return _steps + _reserved_steps


## 获取当前嵌套深度。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 当前嵌套深度。
func get_depth() -> int:
	return _depth


## 获取已运行毫秒数。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 从最近一次 reset 起经过的毫秒数。
func get_elapsed_msec() -> int:
	return maxi(
		_clock.get_monotonic_msec() - _started_msec,
		0
	)


## 获取违规原因。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 稳定违规原因。
func get_violation_reason() -> StringName:
	return _violation_reason


## 获取违规说明。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 违规说明。
func get_violation_message() -> String:
	return _violation_message


## 创建预算违规报告。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param subject: 报告主题。
## [br]
## @return 校验报告。
func make_report(subject: String = "Execution budget") -> GFValidationReport:
	var report: GFValidationReport = GFValidationReport.new(
		subject,
		{ "budget": get_debug_snapshot(), }
	)
	if not _violated:
		return report
	if _is_source_span_like(_violation_span):
		var _source_issue: RefCounted = report.add_source_error(
			_violation_reason,
			_violation_message,
			_violation_span,
			null,
			"",
			metadata
		)
	else:
		var _issue: RefCounted = report.add_error(
			_violation_reason,
			_violation_message,
			null,
			"",
			metadata
		)
	return report


## 获取调试快照。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 预算状态字典。
## [br]
## @schema return: Dictionary，包含预算限制、计数器、取消状态和违规信息。
func get_debug_snapshot() -> Dictionary:
	return {
		"max_steps": max_steps,
		"max_depth": max_depth,
		"max_output_length": max_output_length,
		"max_elapsed_msec": max_elapsed_msec,
		"steps": get_steps(),
		"depth": _depth,
		"elapsed_msec": get_elapsed_msec(),
		"has_cancel_token": cancel_token != null,
		"cancelled": cancel_token != null and cancel_token.is_cancel_requested(),
		"exceeded": _violated,
		"violation_reason": _violation_reason,
		"violation_message": _violation_message,
		"metadata": metadata.duplicate(true),
	}


# --- 框架内部方法 ---

## 读取单线程预算的累计取消记录，供跨检查点的操作保存起点。无需订阅或持有旧令牌。
## [br]
## @api framework_internal
## [br]
## @param budget: 当前预算，可为空。
## [br]
## @return 未提供预算时返回零。
static func cancellation_revision_for_framework(budget: GFExecutionBudget) -> int:
	return budget._cancel_revision if budget != null else 0


## 保存本次操作开始时的违规记录。已经违规的预算不能通过重置恢复本次资格。
## [br]
## @api framework_internal
## [br]
## @param budget: 执行预算，可为空。
## [br]
## @return 供本次操作比较的起点。
static func violation_revision_for_framework(budget: GFExecutionBudget) -> int:
	if budget == null:
		return 0
	return budget._violation_revision - int(budget._violated)


## 裁决时复核当前步数上限，不再轮询取消令牌或时钟。
## [br]
## @api framework_internal
## [br]
## @param budget: 执行预算，可为空。
## [br]
## @param revision: 操作开始时保存的违规记录。
## [br]
## @param allowance: 本次执行累计的独立计费，防止预算被回调重置。
## [br]
## @return 空名称表示当前可继续，否则返回违规原因。
static func rejection_for_framework(
	budget: GFExecutionBudget,
	revision: int,
	allowance: OperationAllowance
) -> StringName:
	if budget == null:
		return &""
	if budget._violated:
		return budget._violation_reason
	if budget._invalid_cancel_token:
		return &"invalid_cancel_token"
	if budget._violation_revision != revision:
		return &"previous_violation"
	if allowance != null and not allowance.within_steps(budget):
		return &"step_limit_exceeded"
	return &""


## 在不可逆操作前复核取消和已发生的违规，不读时钟或增加步数。
## [br]
## @api framework_internal
## [br]
## @param source_span: 可选源码定位。
## [br]
## @schema source_span: Variant，可传 GFSourceSpan 或兼容字典。
## [br]
## @return 尚未取消且预算有效时返回 true。
func check_cancellation_for_framework(source_span: Variant = null) -> bool:
	if _violated:
		return false
	if _invalid_cancel_token:
		_mark_violation(
			&"invalid_cancel_token",
			"cancel_token must be a GFCancellationView or null.",
			source_span
		)
		return false
	if cancel_token != null and cancel_token.is_cancel_requested():
		mark_cancelled_for_framework(source_span)
		return false
	return true


## 同步裁决已确认取消时补记违规，不再回调取消视图。
## [br]
## @api framework_internal
## [br]
## @param source_span: 可选源码定位。
## [br]
## @schema source_span: Variant，可传 GFSourceSpan 或兼容字典。
func mark_cancelled_for_framework(source_span: Variant = null) -> void:
	_cancel_revision += 1
	_mark_violation(
		&"cancelled",
		"Execution was cancelled.",
		source_span
	)


# --- 私有/辅助方法 ---

## 最后一次回调可启用期限或更换时钟。缺少同源有效读数时本次不能发布，裁决阶段不再调用时钟。
## [br]
## @api private
func _accepts_sampled_deadline(
	clock: GFClock,
	start: int,
	duration: int,
	readings: Dictionary
) -> bool:
	if duration <= 0:
		return true
	var observed: Variant = readings.get(clock)
	if not observed is int or observed < start:
		_mark_violation(
			&"time_limit_exceeded",
			"No current clock sample for the execution deadline.",
			null
		)
		return false
	var now: int = observed
	return _check_elapsed(
		now - start,
		duration
	)


## 对观测到的耗时执行同一条严格大于规则。等于上限仍可提交。
## [br]
## @api private
func _check_elapsed(
	elapsed: int,
	limit: int,
	source_span: Variant = null
) -> bool:
	if limit > 0 and elapsed > limit:
		_mark_violation(
			&"time_limit_exceeded",
			"Execution time limit exceeded.",
			source_span
		)
		return false
	return true


## 首次违规时记录原因、说明和源码位置；已有违规状态不被覆盖。
## [br]
## @api private
func _mark_violation(
	reason: StringName,
	message: String,
	source_span: Variant
) -> void:
	if _violated:
		return
	_violation_revision += 1
	_violated = true
	_violation_reason = reason
	_violation_message = message
	_violation_span = GFVariantData.duplicate_graph(source_span)


## 清除上一条违规记录，保留计数、配置和时钟。
## [br]
## @api private
func _clear_violation() -> void:
	_violated = false
	_violation_reason = &""
	_violation_message = ""
	_violation_span = null


## 检查值是否可作为 GFSourceSpan 或兼容 Dictionary 源码位置。
## [br]
## @api private
static func _is_source_span_like(value: Variant) -> bool:
	return value is GFSourceSpan or value is Dictionary


# --- 内部类 ---

## 操作独立持有创建时的剩余额度和计时基准。预算对象仍负责当前限制及动态取消来源。
## [br]
## @api framework_internal
class OperationAllowance extends RefCounted:


	# --- 私有变量 ---

	## 原始步数有限时的剩余量，负数表示未限制。
	## [br]
	## @api private
	var _remaining: int = -1

	## 包括入口已消耗的步数，不受外部 reset 影响。
	## [br]
	## @api private
	var _charged: int = 0

	## 一次只预留本轮推进的第一步，任一预算拒绝时归还。
	## [br]
	## @api private
	var _reserved: bool = false

	## 原始时钟。
	## [br]
	## @api private
	var _clock: GFClock

	## 开始时沿用的计时起点。
	## [br]
	## @api private
	var _start: int

	## 原始时间上限。
	## [br]
	## @api private
	var _duration: int


	# --- Godot 生命周期方法 ---

	## 只保存固有额度，不持有取消令牌。
	## [br]
	## @api private
	func _init(budget: GFExecutionBudget) -> void:
		_charged = budget.get_steps()
		if budget.max_steps > 0:
			_remaining = maxi(
				0,
				budget.max_steps - _charged
			)
		_clock = budget._clock
		_start = budget._started_msec
		_duration = budget.max_elapsed_msec


	# --- 框架内部方法 ---

	## 同步入口必须在启动时就具有工作量或时间上限。
	## [br]
	## @api framework_internal
	## [br]
	## @return 初始额度至少包含一种上限时为 true。
	func is_bounded() -> bool:
		return _remaining >= 0 or _duration > 0


	## 最后一次项目回调也可以收紧额度。恰好等于上限的步骤仍可发布。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 对应的帧预算或整次预算。
	## [br]
	## @param needs_step: 暂停前需确认还能继续执行，不实际预留或计费。
	## [br]
	## @return 已计费步数及所需步骤仍在上限以内时返回 true。
	func within_steps(budget: GFExecutionBudget, needs_step: bool = false) -> bool:
		var proposed: int = _charged + int(_reserved)
		var needs_capacity: bool = _reserved or needs_step
		var exhausted: bool = needs_capacity and steps_exhausted()
		var used: int = maxi(
			proposed,
			budget.get_steps()
		)
		var allowed: bool = budget.max_steps <= 0 or used <= budget.max_steps - int(needs_step)
		if not exhausted and allowed:
			return true
		budget._mark_violation(
			&"step_limit_exceeded",
			"Execution step limit exceeded.",
			null
		)
		return false


	## 原始步数已经用完时，本帧在下一次预留前暂停。
	## [br]
	## @api framework_internal
	## [br]
	## @return 有限步数耗尽时返回 true。
	func steps_exhausted() -> bool:
		return _remaining == 0


	## 同时受进入时额度、随后收紧的额度与已用步数限制。调用前已联合核准第一步。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 当前预算。
	## [br]
	## @return 包含已付第一步的正批次。
	func available(budget: GFExecutionBudget) -> int:
		var count: int = 2147483647
		if _remaining >= 0:
			count = mini(
				count,
				_remaining + 1
			)
		if budget.max_steps > 0:
			count = mini(
				count,
				budget.max_steps - maxi(
					_charged,
					budget.get_steps()
				) + 1
			)
		return count


	## 用原时钟检查整次期限。相同配置可复用预算刚完成的时间检查。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 当前整次预算。
	## [br]
	## @return 未超出原始时间上限时返回 true。
	func within_time(budget: GFExecutionBudget) -> bool:
		if _duration <= 0:
			return true
		if (
			budget._clock == _clock
			and budget._started_msec == _start
			and budget.max_elapsed_msec == _duration
		):
			return true
		return budget._check_elapsed(
			_clock.get_monotonic_msec() - _start,
			_duration
		)


	## 在最终裁决前记录当前与原始时钟。不同时间域的读数不能互用。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 活动预算。
	## [br]
	## @param readings: 同一裁决内共用的时钟读数。
	## [br]
	## @schema readings: Dictionary mapping each GFClock instance to its latest monotonic millisecond reading.
	func sample_deadlines(budget: GFExecutionBudget, readings: Dictionary) -> void:
		var current: GFClock = budget._clock
		var sample_current: bool = budget.max_elapsed_msec > 0
		if sample_current:
			readings[current] = current.get_monotonic_msec()
		var sampled_original: bool = sample_current and current == _clock
		if _duration > 0 and not sampled_original:
			readings[_clock] = _clock.get_monotonic_msec()


	## 最后一次读钟之后用同源读数重新检查两个期限。此处不再调用时钟。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 活动预算。
	## [br]
	## @param readings: 本次裁决中已采集的所有读数。
	## [br]
	## @schema readings: Dictionary from GFClock to int milliseconds, scoped to this decision.
	## [br]
	## @return 活动预算与原始额度都未到期时返回 true。
	func accepts_deadlines(budget: GFExecutionBudget, readings: Dictionary) -> bool:
		return (
			budget._accepts_sampled_deadline(
				_clock,
				_start,
				_duration,
				readings
			)
			and budget._accepts_sampled_deadline(
				budget._clock,
				budget._started_msec,
				budget.max_elapsed_msec,
				readings
			)
		)


	## 预留第一步并执行外部检查。两份预算都完成回调后才能确定是否扣费。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 当前预算。
	## [br]
	## @param readings: 本轮检查两份预算的最后时钟读数。
	## [br]
	## @schema readings: Dictionary from GFClock to int milliseconds, scoped to this decision.
	## [br]
	## @return 本次检查是否通过。
	func reserve(budget: GFExecutionBudget, readings: Dictionary) -> bool:
		if not budget.check():
			return false
		_reserved = true
		budget._reserved_steps += 1
		if not within_steps(budget) or not budget.check_cancellation_for_framework():
			return false
		sample_deadlines(budget, readings)
		return true


	## 结算本轮预留。暂停时归还，取消时保留已发生的检查费用。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 当前预算。
	## [br]
	## @param amount: 实际扣费步数。零表示放弃预留。
	func settle(budget: GFExecutionBudget, amount: int) -> void:
		if not _reserved:
			return
		budget._reserved_steps -= 1
		_reserved = false
		if amount > 0:
			charge(budget, amount)


	## 记入已完成的工作。预算已联合确认，本阶段不调用外部代码。
	## [br]
	## @api framework_internal
	## [br]
	## @param budget: 当前预算。
	## [br]
	## @param amount: 实际工作步数。
	func charge(budget: GFExecutionBudget, amount: int) -> void:
		assert(amount > 0)
		assert(_remaining < 0 or amount <= _remaining)
		budget._steps += amount
		_charged += amount
		if _remaining >= 0:
			_remaining -= amount
