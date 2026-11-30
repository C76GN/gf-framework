## 投射物运动体的抽象基类。GFProjectileBodyAdapter2D 和 GFProjectileBodyAdapter3D 提供对应维度的运动结果。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since unreleased
@abstract
class_name GFProjectileBodyAdapter
extends Resource


# --- 公共方法 ---

## 校验完整实例 root 是否由本 adapter 支持。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param root: 待驱动的完整 projectile root。
## [br]
## @return: `OK` 表示支持，否则返回确定错误码。
func validate_root(root: Node) -> Error:
	var result: Variant = _validate_root(root)
	if not result is int:
		return ERR_INVALID_DATA
	var error_code: int = result
	return error_code as Error


## 停止根节点的运动并返回本维度的结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param root: 要停止的实例根节点。
## [br]
## @return: 运动体停止后的结果。
@abstract
func stop(root: Node) -> RefCounted


# --- 可重写钩子 / 虚方法 ---

## 实现具体 root 准入规则。
## [br]
## @api protected
## [br]
## @since 11.0.0
## [br]
## @param _root: 待校验 root。
## [br]
## @return: `OK` 或确定错误码。
## [br]
## @schema return: Variant，必须为 `Error` 整数值；其他值由公开入口收窄为 `ERR_INVALID_DATA`。
func _validate_root(_root: Node) -> Variant:
	return ERR_UNAVAILABLE
