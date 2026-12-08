@tool

## GFUIMotionRecipe: 描述同一宿主的双页与局部动效，引用目标由每次播放调用显式提供。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since unreleased
class_name GFUIMotionRecipe
extends Resource


# --- 导出变量 ---

## 新页开始进入前的等待秒数。
## [br]
## @api public
## [br]
## @since unreleased
@export_range(0, 60, 0.001, "or_greater") var enter_delay: float = 0.0

## 新页入场时长，独立于页内轨道和旧页。
## [br]
## @api public
## [br]
## @since unreleased
@export_range(0, 60, 0.001, "or_greater") var enter_seconds: float = 0.4

## 旧页开始退出前的等待秒数。
## [br]
## @api public
## [br]
## @since unreleased
@export_range(0, 60, 0.001, "or_greater") var exit_delay: float = 0.0

## 旧页退出时长，独立于新页。
## [br]
## @api public
## [br]
## @since unreleased
@export_range(0, 60, 0.001, "or_greater") var exit_seconds: float = 0.3

## 同一时刻按声明顺序触发，各目标的局部持续时间可超过页时钟。
## [br]
## @api public
## [br]
## @since unreleased
@export var tracks: Array[GFUIMotionTrack] = []


# --- 公共方法 ---

## 深复制配方内嵌的轨道和效果，对外部资源保留显式引用。
## [br]
## @api public
## [br]
## @return: 可独立调整的配方副本；资源复制失败时为空。
## [br]
## @since unreleased
func duplicate_recipe() -> GFUIMotionRecipe:
	return _RecipeCopy._duplicate(self)


# --- 内部类 ---

## 在配方脚本之外检查副本类型，避免 Godot 4.7 在退出时同时保留配方脚本和轨道的导出默认值。
## [br]
## @api private
class _RecipeCopy extends RefCounted:


	# --- 私有/辅助方法 ---

	## 复制内嵌资源，保留外部引用；复制失败或结果脚本不匹配时返回 null。
	## [br]
	## @api private
	static func _duplicate(source: Resource) -> GFUIMotionRecipe:
		var copy: Resource = source.duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL)
		if copy is GFUIMotionRecipe:
			return copy
		return null
