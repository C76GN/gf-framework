@tool

## GFUIReviewReplay: 在指定样例所属视口回放操作并核对状态图。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since unreleased
class_name GFUIReviewReplay
extends RefCounted


# --- 公共方法 ---

## 逐步等待目标状态及焦点。可直接从项目 GUT 调用，使用 await 等待结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param fixture: 已入树且实现 get_ui_review_state 的样例根节点。
## [br]
## @param plan: 状态边与执行顺序。
## [br]
## @schema plan: Dictionary，edges 最多 256 项，每项含 from、to、target，可选 action、focus 和 1 至 120 的 wait_frames。route 最多 512 步。
## [br]
## @return 所有操作成功且每条声明的边均已访问时通过。
## [br]
## @schema return: Dictionary，含 ok、status、visited、missing、trace 和可选 step。
static func run(fixture: Node, plan: Dictionary) -> Dictionary:
	var visited: Array = []
	var missing: Array = []
	var traces: Array = []
	var report: Dictionary = {
		"ok": false,
		"status": "invalid_plan",
		"visited": visited,
		"missing": missing,
		"trace": traces,
	}
	if (
		not is_instance_valid(fixture)
		or not fixture.has_method(&"get_ui_review_state")
		or not plan.get("edges") is Dictionary
		or not plan.get("route") is Array
	):
		return report
	var edges: Dictionary = plan.edges
	var route: Array = plan.route
	if (
		edges.is_empty()
		or edges.size() > 256
		or route.is_empty()
		or route.size() > 512
	):
		return report
	for key: Variant in edges:
		if (
			not key is String
			or key == ""
			or not edges[key] is Dictionary
		):
			return report
		var edge: Dictionary = edges[key]
		for field: String in [
			"from",
			"to",
			"target",
		]:
			if not edge.get(field) is String or edge[field] == "":
				return report
		if edge.get("action", "press") not in [
			"press",
			"focus",
			"click",
			"signal",
		]:
			return report
		var frames: Variant = edge.get("wait_frames", 1)
		if (
			not frames is int
			or frames < 1
			or frames > 120
		):
			return report
		missing.append(key)
	for step: Variant in route:
		if not step is String or not edges.has(step):
			return report
	for step: String in route:
		report.step = step
		report.status = "fixture_lost"
		if not is_instance_valid(fixture) or not fixture.is_inside_tree():
			return report
		var edge: Dictionary = edges[step]
		var before: Variant = fixture.call(&"get_ui_review_state")
		var action: String = edge.get("action", "press")
		var trace: Dictionary = {
			"step": step,
			"action": action,
			"target": edge.target,
			"before": str(before),
		}
		traces.append(trace)
		var before_valid: bool = before is String or before is StringName
		if not before_valid or before != edge.from:
			report.status = "wrong_source"
			return report
		var target: Control = _control(fixture, edge.target)
		var disabled: bool = target is BaseButton and (target as BaseButton).disabled
		if target == null or disabled:
			report.status = "unavailable"
			return report
		var tree: SceneTree = fixture.get_tree()
		var focus_only: bool = action == "focus"
		var dispatched: String = _dispatch(target, action)
		if dispatched != "":
			report.status = dispatched
			return report
		var matched: bool = false
		var wait_frames: int = edge.get("wait_frames", 1)
		for frame: int in wait_frames:
			await tree.process_frame
			if not is_instance_valid(fixture) or not fixture.is_inside_tree():
				report.status = "fixture_lost"
				return report
			var after: Variant = fixture.call(&"get_ui_review_state")
			trace["after"] = str(after)
			trace["elapsed_frames"] = frame + 1
			var after_valid: bool = after is String or after is StringName
			if not after_valid or after != edge.to:
				report.status = "wrong_destination"
				continue
			if edge.has("focus") or focus_only:
				var expected: Control = _control(
					fixture,
					edge.get("focus", edge.target)
				)
				if expected == null or not expected.has_focus():
					report.status = "wrong_focus"
					continue
			matched = true
			break
		if not matched:
			return report
		missing.erase(step)
		visited.append(step)
	report.ok = missing.is_empty()
	report.status = "passed" if report.ok else "uncovered_edges"
	return report


# --- 私有/辅助方法 ---

## 只允许样例内部的明确相对控件路径。
## [br]
## @api private
static func _control(fixture: Node, value: Variant) -> Control:
	if not value is String:
		return null
	var path: String = value
	if (
		path.is_empty()
		or path.contains(":")
		or path.begins_with("/")
		or ".." in path.split("/")
	):
		return null
	var target: Control = fixture.get_node_or_null(NodePath(path)) as Control
	if (
		target == null
		or not fixture.is_ancestor_of(target)
		or not target.is_visible_in_tree()
	):
		return null
	return target


## 默认通过视口投递原生确认动作，不能获取焦点的按钮使用鼠标点击。信号模拟需显式指定。
## [br]
## @api private
static func _dispatch(target: Control, action: String) -> String:
	if action == "focus":
		if target.focus_mode == Control.FOCUS_NONE:
			return "not_focusable"
		target.grab_focus()
		return ""
	if not target is BaseButton:
		return "not_button"
	var button: BaseButton = target
	if action == "signal":
		button.pressed.emit()
		return ""
	var viewport: Viewport = button.get_viewport()
	if action == "click" or button.focus_mode == Control.FOCUS_NONE:
		return _click(viewport, button)
	button.grab_focus()
	if not is_instance_valid(button) or not button.has_focus():
		return "wrong_focus"
	return _push_activation(viewport, button)


## 先命中测试再投递同一位置的按下与释放，避免点到遮挡目标的其他控件。
## [br]
## @api private
static func _click(viewport: Viewport, target: BaseButton) -> String:
	var point: Vector2 = target.get_global_transform_with_canvas() * (target.size * 0.5)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	GFVirtualInputBridge.push_viewport_input(
		viewport,
		motion,
		true
	)
	if not is_instance_valid(viewport) or not is_instance_valid(target):
		return "fixture_lost"
	var hovered: Control = viewport.gui_get_hovered_control()
	if hovered == null:
		return "not_hit"
	if hovered != target and not target.is_ancestor_of(hovered):
		return "not_hit"
	return _push_activation(
		viewport,
		target,
		true,
		point
	)


## 仅在成对输入投递期间观察指定按钮，不能用终态相同推断按钮已激活。
## [br]
## @api private
static func _push_activation(
	viewport: Viewport,
	button: BaseButton,
	mouse: bool = false,
	point: Vector2 = Vector2.ZERO
) -> String:
	var evidence: Dictionary = { "activated": false }
	var observe: Callable = func() -> void:
		evidence.activated = true
	if button.pressed.connect(observe) != OK:
		return "not_activated"
	for pressed: bool in [true, false]:
		if not is_instance_valid(viewport):
			break
		if mouse:
			var click: InputEventMouseButton = InputEventMouseButton.new()
			click.position = point
			click.global_position = point
			click.button_index = MOUSE_BUTTON_LEFT
			click.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
			click.pressed = pressed
			GFVirtualInputBridge.push_viewport_input(
				viewport,
				click,
				true
			)
		else:
			var accept: InputEventAction = InputEventAction.new()
			accept.action = &"ui_accept"
			accept.pressed = pressed
			GFVirtualInputBridge.push_viewport_input(
				viewport,
				accept,
				true
			)
	if is_instance_valid(button) and button.pressed.is_connected(observe):
		button.pressed.disconnect(observe)
	if not is_instance_valid(viewport):
		return "fixture_lost"
	return "" if evidence.activated else "not_activated"
