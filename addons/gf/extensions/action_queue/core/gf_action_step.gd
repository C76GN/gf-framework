## 描述一次表现编排的等待条件、有限时限和恢复动作。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFActionStep
extends RefCounted


# --- 枚举 ---

## 允许编排进入下一步的条件。
## [br]
## @api public
## [br]
## @since unreleased
enum AdvancePolicy {
	## 动作成功完成后继续。
	WAIT_FOR_COMPLETION,
	## 启动成功后把仍在运行的执行交给指定所有者。
	CONTINUE_AFTER_START,
}


## 本步骤等待超时后的恢复方式。
## [br]
## @api public
## [br]
## @since unreleased
enum TimeoutPolicy {
	## 终止正常链路并报告超时。
	STOP,
	## 旧动作在恢复预算内交还写入权后，记录超时跳过并继续。
	SKIP_AND_CONTINUE,
	## 取得写入权后启动一次兜底动作。
	FALLBACK,
}


# --- 公共变量 ---

## 动作定义，每次启动必须返回 GFActionExecution。
## [br]
## @api public
## [br]
## @since unreleased
var action: Object

## 进入下一步的条件。
## [br]
## @api public
## [br]
## @since unreleased
var advance_policy: AdvancePolicy = AdvancePolicy.WAIT_FOR_COMPLETION

## 本次等待的有限超时秒数。
## [br]
## @api public
## [br]
## @since unreleased
var timeout_seconds: float = 30.0

## 启用时按实际时间计时，关闭时按游戏时间计时。
## [br]
## @api public
## [br]
## @since unreleased
var use_real_time: bool = false

## 超时后的恢复方式。
## [br]
## @api public
## [br]
## @since unreleased
var timeout_policy: TimeoutPolicy = TimeoutPolicy.STOP

## 超时后用来落实项目终点的一次兜底动作。
## [br]
## @api public
## [br]
## @since unreleased
var fallback_action: Object

## 普通等待步骤须使用有限正数，默认 30 秒。竞速锁定赢家后用于停写交接。主动作超时时，停写和执行兜底共用这份预算。
## [br]
## @api public
## [br]
## @since unreleased
var recovery_timeout_seconds: float = 30.0

## 接管启动后仍在运行的执行的项目作用域。
## [br]
## @api public
## [br]
## @since unreleased
var owner: GFActionExecutionOwner


# --- Godot 生命周期方法 ---

func _init(p_action: Object = null) -> void:
	action = p_action


# --- 公共方法 ---

## 创建由指定作用域接管的启动后继续步骤。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param p_action: 要启动的表现动作。
## [br]
## @param p_owner: 项目持有的执行作用域。
## [br]
## @return 已配置的步骤。
static func after_start(p_action: Object, p_owner: GFActionExecutionOwner) -> GFActionStep:
	var step: GFActionStep = GFActionStep.new(p_action)
	step.advance_policy = AdvancePolicy.CONTINUE_AFTER_START
	step.owner = p_owner
	return step
