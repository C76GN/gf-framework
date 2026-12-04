@tool

## GFUILayoutMotion: 在项目提供的两份实测矩形之间移动和缩放表现节点，适用于共享元素及列表重排。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since unreleased
class_name GFUILayoutMotion
extends GFUIMotionEffect


# --- 导出变量 ---

## 起始布局表的具名输入。
## [br]
## @api public
## [br]
## @since unreleased
@export var from_layout: StringName = &"from_rects"

## 目标布局表的具名输入。
## [br]
## @api public
## [br]
## @since unreleased
@export var to_layout: StringName = &"to_rects"


# --- 公共方法 ---

## 布局表以实际节点为键，矩形与表现节点使用同一父坐标系。
## [br]
## @api public
## [br]
## @return: 两份布局表的类型。
## [br]
## @schema return: Dictionary，输入名映射到 TYPE_DICTIONARY。
## [br]
## @since unreleased
func input_types() -> Dictionary:
	return { from_layout: TYPE_DICTIONARY, to_layout: TYPE_DICTIONARY }


## 占有布局表现节点的矩形。
## [br]
## @api public
## [br]
## @return: 位置和尺寸。
## [br]
## @since unreleased
func written_properties() -> Array[NodePath]:
	return [^"position", ^"size"]


## 确认两次布局均包含同一目标。
## [br]
## @api public
## [br]
## @param target: 位于同一父坐标空间的表现节点。
## [br]
## @param inputs: 捕获的前后布局。
## [br]
## @schema inputs: Dictionary，两个具名布局表分别从 Object 映射到 Rect2。
## [br]
## @return: 错误或空串。
## [br]
## @since unreleased
func binding_error(target: Object, inputs: Dictionary) -> String:
	var result: Dictionary = _binding_diagnostic(target, inputs)
	return str(result.get("message", ""))


## 取得本次绑定检查的可展示原因。项目扩展提供的自由文字按原文保存。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param target: 待校验的目标。
## [br]
## @param inputs: 本次播放的输入。
## [br]
## @schema inputs: Dictionary of project input values.
## [br]
## @return 成功时为空，失败时提供原文与可用的参数绑定。
## [br]
## @schema return: Empty Dictionary or GFDiagnosticMessage record.
func binding_diagnostic(target: Object, inputs: Dictionary) -> Dictionary:
	if _overrides_binding_error(GFUILayoutMotion):
		return super.binding_diagnostic(target, inputs)
	return _binding_diagnostic(target, inputs)


## 取得两个矩形后直接驱动专用表现节点。
## [br]
## @api public
## [br]
## @param target: 目标控件。
## [br]
## @param inputs: 起止布局。
## [br]
## @schema inputs: Dictionary，包含 from_layout 与 to_layout 所指的布局表。
## [br]
## @return: 基于实际布局的可定位操作。
## [br]
## @since unreleased
func bind_target(target: Object, inputs: Dictionary) -> GFUIMotionBinding:
	var node: Control = target as Control
	var first: Rect2 = inputs[from_layout][target]
	var last: Rect2 = inputs[to_layout][target]
	var baseline: Rect2 = node.get_rect()
	var sample: Callable = func(weight: float) -> void:
		node.position = first.position.lerp(last.position, weight)
		node.size = first.size.lerp(last.size, weight)
	var release: Callable = func(reason: int) -> void:
		if reason == GFUIMotionBinding.EndReason.CANCELLED and is_instance_valid(node):
			node.position = baseline.position
			node.size = baseline.size
	return GFUIMotionBinding.new(sample, release)


# --- 私有/辅助方法 ---

## 使用一次检查的原始参数同时生成编辑器和日志结果。
## [br]
## @api private
func _binding_diagnostic(target: Object, inputs: Dictionary) -> Dictionary:
	if not target is Control:
		return GFDiagnosticMessage.create("action_queue.layout_interpolation_requires_a_control", "布局插值需要 Control")
	for key: StringName in [from_layout, to_layout]:
		var rects: Dictionary = inputs[key]
		if not rects.get(target) is Rect2:
			return GFDiagnosticMessage.create(
				"action_queue.layout_has_no_rect2_for_this_target",
				"布局 %s 缺少该目标的 Rect2",
				[key]
			)
	return {}
