## 投射物定义的抽象基类。以 GFProjectileDefinition2D 或 GFProjectileDefinition3D 创建对应维度的资源。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since 11.0.0
@abstract
class_name GFProjectileDefinition
extends Resource


# --- 导出变量 ---

## 可实例化的完整 projectile scene。
## [br]
## @api public
## [br]
## @since 11.0.0
@export var scene: PackedScene = null

## scene root 到唯一 runtime 的显式路径。
## [br]
## @api public
## [br]
## @since 11.0.0
@export var runtime_path: NodePath = NodePath("ProjectileRuntime")

## scene root 到 0..N impact source 的显式有序路径。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @schema impact_source_paths: Array[NodePath]，每项必须显式指向同维 GFHitBox2D/GFHitScan2D 或 GFHitBox3D/GFHitScan3D；不得重复、越过 root 或混用维度。
@export var impact_source_paths: Array[NodePath] = []

## 可选生命周期策略；null 表示不自动结束。
## [br]
## @api public
## [br]
## @since 11.0.0
@export var lifetime_policy: GFProjectileLifetimePolicy = null


# --- 框架内部方法 ---

## 读取当前声明的运动体，用于在用户回调后核对其身份。
## [br]
## @api framework_internal
## [br]
## @return: 当前声明的运动体适配器。
@abstract
func get_body_adapter_for_framework() -> GFProjectileBodyAdapter


## 返回此定义使用的空间维度。
## [br]
## @api framework_internal
## [br]
## @return: 此定义要求的空间维度。
@abstract
func get_dimension_for_framework() -> GFProjectileSession.Dimension


## 判断节点是否是此维度支持的命中来源。
## [br]
## @api framework_internal
## [br]
## @param source: 需要验证的命中节点。
## [br]
## @return: 节点能否作为此定义的命中来源。
@abstract
func accepts_impact_source_for_framework(source: Node) -> bool


## 读取定义的运动策略，用于核对绑定后的声明快照。
## [br]
## @api framework_internal
## [br]
## @return: 当前声明的运动策略。
@abstract
func get_motion_for_framework() -> GFProjectileMotion
