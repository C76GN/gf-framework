## GFProjectileBodyAdapter3D: 3D 发射体宿主运动适配协议。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 11.0.0
class_name GFProjectileBodyAdapter3D
extends GFProjectileBodyAdapter


# --- 公共方法 ---

## 捕获运动计算所需的当前 body 快照。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param root: 已通过 `validate_root()` 的 root。
## [br]
## @return: 当前 transform 与零实际位移的 typed 结果。
func capture_body(root: Node) -> GFProjectileBodyResult3D:
	var result: Variant = _capture_body(root)
	if (
		typeof(result) == TYPE_OBJECT
		and is_instance_valid(result)
		and result is GFProjectileBodyResult3D
	):
		var typed_result: GFProjectileBodyResult3D = result
		return typed_result
	return GFProjectileBodyResult3D.failed(&"invalid_adapter_result")


## 将一次 typed intent 应用于 root。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param root: 已通过 `validate_root()` 的 root。
## [br]
## @param intent: 本帧 motion intent。
## [br]
## @return: 应用后的 transform 与实际 world displacement。
func apply_intent(root: Node, intent: GFProjectileMotionIntent3D) -> GFProjectileBodyResult3D:
	var result: Variant = _apply_intent(root, intent)
	if (
		typeof(result) == TYPE_OBJECT
		and is_instance_valid(result)
		and result is GFProjectileBodyResult3D
	):
		var typed_result: GFProjectileBodyResult3D = result
		return typed_result
	return GFProjectileBodyResult3D.failed(&"invalid_adapter_result")


## 停止 root 的运动 authority，不产生额外位移。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param root: 已通过 `validate_root()` 的 root。
## [br]
## @return: 停止后的 body 快照。
func stop(root: Node) -> GFProjectileBodyResult3D:
	var result: Variant = _stop(root)
	if (
		typeof(result) == TYPE_OBJECT
		and is_instance_valid(result)
		and result is GFProjectileBodyResult3D
	):
		var typed_result: GFProjectileBodyResult3D = result
		return typed_result
	return GFProjectileBodyResult3D.failed(&"invalid_adapter_result")


# --- 可重写钩子 / 虚方法 ---

## 捕获具体 body 快照。
## [br]
## @api protected
## [br]
## @since 11.0.0
## [br]
## @param _root: 已通过校验的 root。
## [br]
## @return: typed body 结果。
## [br]
## @schema return: Variant，必须为 live `GFProjectileBodyResult3D`。
func _capture_body(_root: Node) -> Variant:
	return GFProjectileBodyResult3D.failed(&"unsupported_body")


## 应用具体 body intent。
## [br]
## @api protected
## [br]
## @since 11.0.0
## [br]
## @param _root: 已通过校验的 root。
## [br]
## @param _intent: 本帧 intent。
## [br]
## @return: typed body 结果。
## [br]
## @schema return: Variant，必须为 live `GFProjectileBodyResult3D`。
func _apply_intent(_root: Node, _intent: GFProjectileMotionIntent3D) -> Variant:
	return GFProjectileBodyResult3D.failed(&"unsupported_body")


## 停止具体 body。
## [br]
## @api protected
## [br]
## @since 11.0.0
## [br]
## @param _root: 已通过校验的 root。
## [br]
## @return: typed body 结果。
## [br]
## @schema return: Variant，必须为 live `GFProjectileBodyResult3D`。
func _stop(_root: Node) -> Variant:
	return GFProjectileBodyResult3D.failed(&"unsupported_body")
