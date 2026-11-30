## 投射物运行节点的抽象基类。GFProjectile2D 和 GFProjectile3D 使用共用的会话与预留所有权管理。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
@abstract
class_name GFProjectileRuntime
extends Node


# --- 私有变量 ---

## 当前由 runtime 驱动的 projectile session。
## [br]
## @api framework_internal
var _active_session: GFProjectileSession = null

## 当前占用 runtime 的 launch reservation；只有相同 identity 可释放该 claim。
## [br]
## @api framework_internal
var _launch_claim: GFProjectileLaunchReservation = null

## allocator 管理退休过程保留的 terminal session；claim 存在时拒绝新的 launch。
## [br]
## @api framework_internal
var _managed_retirement_session: GFProjectileSession = null

## 标记直接 launch 正在预检，阻止预检回调期间发生重复 launch 或 reservation。
## [br]
## @api framework_internal
var _direct_preparing: bool = false


# --- 公共方法 ---

## 判断 runtime 是否持有 ACTIVE session。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: 当前 session ACTIVE 时为 true。
func is_active() -> bool:
	return (
		_active_session != null
		and is_instance_valid(_active_session)
		and _active_session.is_active()
	)


# --- 框架内部方法 ---

## 查询 runtime 是否已被 reservation 占用。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @return: 是否存在 reservation、direct prepare 或尚未完成 terminal cleanup 的 session ownership。
func has_launch_claim_for_framework() -> bool:
	return (
		_launch_claim != null
		or _managed_retirement_session != null
		or _direct_preparing
		or (
			_active_session != null
			and is_instance_valid(_active_session)
		)
	)


## 校验 reservation identity。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param reservation: 待核对的 reservation identity。
## [br]
## @return: reservation 是否仍独占本 runtime 且 session 尚未 ACTIVE。
func owns_launch_claim_for_framework(reservation: GFProjectileLaunchReservation) -> bool:
	return (
		reservation != null
		and is_instance_valid(reservation)
		and _launch_claim == reservation
		and _active_session == null
	)


## 释放仍由该 reservation 持有的 claim。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param reservation: 只能释放 identity 相同的当前 reservation。
func release_launch_claim_for_framework(reservation: GFProjectileLaunchReservation) -> void:
	if _launch_claim == reservation:
		_launch_claim = null
		_clear_prepared_payload()


## 在 reservation 的无回调消费区激活 session。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param reservation: 当前 ARMED reservation。
## [br]
## @return: 仅通过原子状态转移激活的 session；identity 失效时返回 null。
func consume_launch_reservation_for_framework(reservation: GFProjectileLaunchReservation) -> GFProjectileSession:
	if not owns_launch_claim_for_framework(reservation):
		return null
	var session: GFProjectileSession = _activate_reserved_session()
	if session != null:
		var recorded: Error = reservation.record_activation_for_framework(self, session)
		if recorded != OK:
			var _invalidated: bool = session.finish(GFProjectileSession.EndReason.INTERNAL_FAILURE)
	release_launch_claim_for_framework(reservation)
	return session


## 使用此运行节点已冻结的绑定与输入激活会话。
## [br]
## @api framework_internal
## [br]
## @return: 本次成功激活的会话，失败时返回 null。
@abstract
func _activate_reserved_session() -> GFProjectileSession


## 释放此运行节点持有的预备发射数据。
## [br]
## @api framework_internal
@abstract
func _clear_prepared_payload() -> void
