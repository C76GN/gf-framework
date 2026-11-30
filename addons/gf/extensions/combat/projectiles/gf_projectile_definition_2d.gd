## GFProjectileDefinition2D: 2D projectile typed 定义。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since 11.0.0
class_name GFProjectileDefinition2D
extends GFProjectileDefinition

## 每次发射使用的 2D 运动策略。
## [br]
## @api public
## [br]
## @since unreleased
@export var motion: GFProjectileMotion2D = null

## 驱动 2D root 的 body adapter。
## [br]
## @api public
## [br]
## @since 11.0.0
@export var body_adapter: GFProjectileBodyAdapter2D = null


## 校验并绑定一个已进入 SceneTree 的完整 2D 实例。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param root: definition.scene 对应的完整实例 root。
## [br]
## @return: 有效 topology snapshot 或带确定失败原因的 binding。
func bind_instance(root: Node) -> GFProjectileBinding2D:
	var binding: GFProjectileBinding2D = GFProjectileBinding2D.new()
	binding.initialize_for_framework(self, root)
	return binding


# --- 框架内部方法 ---

## 返回此定义的运动体适配器。
## [br]
## @api framework_internal
## [br]
## @return: 当前声明的运动体适配器。
func get_body_adapter_for_framework() -> GFProjectileBodyAdapter:
	return body_adapter


## 返回此定义处理的空间维度。
## [br]
## @api framework_internal
## [br]
## @return: 此定义要求的空间维度。
func get_dimension_for_framework() -> GFProjectileSession.Dimension:
	return GFProjectileSession.Dimension.TWO_D


## 判断节点是否为同维度的命中盒或射线检测器。
## [br]
## @api framework_internal
## [br]
## @param source: 需要验证的命中节点。
## [br]
## @return: 节点能否作为此定义的命中来源。
func accepts_impact_source_for_framework(source: Node) -> bool:
	return source is GFHitBox2D or source is GFHitScan2D


## 返回此维度的运动策略资源。
## [br]
## @api framework_internal
## [br]
## @return: 当前声明的运动策略。
func get_motion_for_framework() -> GFProjectileMotion:
	return motion
