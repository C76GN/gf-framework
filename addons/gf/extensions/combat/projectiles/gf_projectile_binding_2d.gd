## GFProjectileBinding2D: 2D projectile 的 typed 拓扑快照。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since 11.0.0
class_name GFProjectileBinding2D
extends GFProjectileBinding


# --- 公共方法 ---

## 返回创建本快照的 2D definition。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: 2D definition；准入前失败时可能为 null。
func get_definition() -> GFProjectileDefinition2D:
	var value: GFProjectileDefinition = super.get_definition()
	if value is GFProjectileDefinition2D:
		var definition: GFProjectileDefinition2D = value
		return definition
	return null


## 返回绑定的完整 2D 实例根节点。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: live Node2D root；已释放时返回 null。
func get_instance_root() -> Node2D:
	var value: Node = super.get_instance_root()
	if value is Node2D:
		var root: Node2D = value
		return root
	return null


## 返回唯一 2D runtime 节点。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: live GFProjectile2D；已释放时返回 null。
func get_runtime() -> GFProjectile2D:
	var value: Node = super.get_runtime()
	if value is GFProjectile2D:
		var runtime: GFProjectile2D = value
		return runtime
	return null


## 返回冻结的 2D body adapter。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: 绑定准入时的 GFProjectileBodyAdapter2D。
func get_body_adapter() -> GFProjectileBodyAdapter2D:
	var value: Resource = super.get_body_adapter()
	if value is GFProjectileBodyAdapter2D:
		var adapter: GFProjectileBodyAdapter2D = value
		return adapter
	return null


# --- 框架内部方法 ---

## 仅接受能由类型化读取方法返回的定义。
## [br]
## @api framework_internal
## [br]
## @param definition_value: 待验证的声明或运行节点。
## [br]
## @return: 能否返回与此绑定类型匹配的定义。
func _accepts_definition_for_framework(definition_value: GFProjectileDefinition) -> bool:
	return definition_value is GFProjectileDefinition2D and definition_value.get_dimension_for_framework() == GFProjectileSession.Dimension.TWO_D


## 仅接受本维度的运行节点及其子类。
## [br]
## @api framework_internal
## [br]
## @param runtime_value: 待验证的声明或运行节点。
## [br]
## @return: 能否返回与此绑定类型匹配的运行节点。
func _accepts_runtime_for_framework(runtime_value: GFProjectileRuntime) -> bool:
	return runtime_value is GFProjectile2D
