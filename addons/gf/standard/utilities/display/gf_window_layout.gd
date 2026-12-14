## GFWindowLayout: 在内容像素、窗口逻辑单位与 UI 布局单位之间换算。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFWindowLayout
extends RefCounted


# --- 公共方法 ---

## 离线预测 Canvas Items、Expand、分数缩放的窗口。其他模式请用 from_mapping。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param pixels: 正的客户区像素尺寸。
## [br]
## @param reference_size: 项目选定的正参考尺寸。
## [br]
## @param density: 要应用到 Window.content_scale_factor 的正数。
## [br]
## @return 与 from_mapping 一致的窗口映射。
## [br]
## @schema return: Dictionary，ok、content、logical、pixels_per_unit、to_pixels、to_logical。失败仅含 ok。
static func preview_expand(
	pixels: Vector2i,
	reference_size: Vector2i,
	density: float = 1.0
) -> Dictionary:
	if (
		pixels.x <= 0
		or pixels.y <= 0
		or reference_size.x <= 0
		or reference_size.y <= 0
		or not is_finite(density)
		or density <= 0.0
	):
		return { "ok": false }
	var aspect: float = Vector2(pixels).aspect()
	var design: float = Vector2(reference_size).aspect()
	var expanded: Vector2 = Vector2(reference_size)
	# Window 在应用倍率之前按单精度参考长宽比扩展并向下取整。
	if absf(aspect - design) >= 0.00001 * maxf(design, 1.0):
		if aspect > design:
			expanded.x = reference_size.y * aspect
		else:
			expanded.y = reference_size.x / aspect
	return from_mapping(
		Rect2(
			Vector2.ZERO,
			Vector2(pixels)
		),
		Rect2(
			Vector2.ZERO,
			expanded.floor() / density
		)
	)


## 给出同一帧、同一窗口内明确对应的两个矩形，保留黑边偏移和每轴密度。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param content: 窗口内的内容像素矩形。
## [br]
## @param logical: 逻辑可见矩形。
## [br]
## @return 成功时包含两个方向的坐标变换。退化或非有限输入失败。
## [br]
## @schema return: Dictionary，ok 为 bool，content、logical 为 Rect2，pixels_per_unit 为 Vector2，to_pixels、to_logical 为 Transform2D。
static func from_mapping(content: Rect2, logical: Rect2) -> Dictionary:
	if (
		not content.has_area()
		or not logical.has_area()
		or not content.is_finite()
		or not logical.is_finite()
		or not content.end.is_finite()
		or not logical.end.is_finite()
	):
		return { "ok": false }
	var scale: Vector2 = content.size / logical.size
	var forward: Transform2D = Transform2D.IDENTITY.scaled(scale)
	forward.origin = content.position - logical.position * scale
	if (
		not forward.is_finite()
		or not is_finite(forward.determinant())
		or forward.determinant() <= 0.0
	):
		return { "ok": false }
	var inverse: Transform2D = forward.affine_inverse()
	if not inverse.is_finite():
		return { "ok": false }
	return {
		"ok": true,
		"content": content,
		"logical": logical,
		"pixels_per_unit": scale,
		"to_pixels": forward,
		"to_logical": inverse,
	}


## 读取目标窗口自己的内容映射，不修改设置。嵌入窗口的像素相对于自身。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param window: 已入树的窗口。
## [br]
## @return 仅支持轴对齐的正向映射。
## [br]
## @schema return: Dictionary，与 from_mapping 相同，成功另含 pixels、reference、density、mode、aspect、stretch。
static func measure(window: Window) -> Dictionary:
	if (
		not is_instance_valid(window)
		or not window.is_inside_tree()
		or window.is_queued_for_deletion()
	):
		return { "ok": false }
	var transform: Transform2D = window.get_final_transform()
	if (
		window.size.x <= 0
		or window.size.y <= 0
		or transform.x.y != 0.0
		or transform.y.x != 0.0
		or transform.x.x <= 0.0
		or transform.y.y <= 0.0
	):
		return { "ok": false }
	var logical: Rect2 = window.get_visible_rect()
	var mapping: Dictionary = from_mapping(
		transform * logical,
		logical
	)
	if mapping.ok:
		mapping.pixels = window.size
		mapping.reference = window.content_scale_size
		mapping.density = window.content_scale_factor
		mapping.mode = window.content_scale_mode
		mapping.aspect = window.content_scale_aspect
		mapping.stretch = window.content_scale_stretch
	return mapping


## 将项目请求倍率限制在允许区间，计算均匀缩放时的可用 UI 区域。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param logical: 窗口或安全区的逻辑矩形。
## [br]
## @param requested: 已保存的正倍率。
## [br]
## @param minimum: 可应用的正下限。
## [br]
## @param maximum: 可应用的正上限。
## [br]
## @return 不会覆盖偏好。非法区间或退化矩形返回失败。
## [br]
## @schema return: Dictionary，ok 为 bool，成功含 requested、effective 和 Rect2 类型的 layout。
static func resolve_ui(
	logical: Rect2,
	requested: float,
	minimum: float,
	maximum: float
) -> Dictionary:
	if (
		not logical.is_finite()
		or not logical.has_area()
		or not logical.end.is_finite()
		or not is_finite(requested)
		or requested <= 0.0
		or not is_finite(minimum)
		or minimum <= 0.0
		or not is_finite(maximum)
		or maximum < minimum
	):
		return { "ok": false }
	var effective: float = clampf(
		requested,
		minimum,
		maximum
	)
	var layout: Rect2 = Rect2(
		logical.position / effective,
		logical.size / effective
	)
	if (
		not layout.is_finite()
		or not layout.end.is_finite()
		or not layout.has_area()
	):
		return { "ok": false }
	return {
		"ok": true,
		"requested": requested,
		"effective": effective,
		"layout": layout,
	}


## 将安全区与软键盘映射到窗口逻辑坐标，计算让焦点露出的最小纵向滚动量。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param mapping: from_mapping 或 measure 的成功结果。
## [br]
## @schema mapping: Dictionary，含 ok、content 和 to_logical。
## [br]
## @param safe_pixels: 窗口局部像素安全区，已扣除系统缩放时可直接传内容区。
## [br]
## @param keyboard_pixels: 窗口局部像素遮挡，无键盘传空矩形。
## [br]
## @param focus: 滚动前焦点控件的窗口逻辑矩形，可在可见区域外。
## [br]
## @return 无法通过纵向滚动完整显示时 ok 为 false。
## [br]
## @schema return: Dictionary，成功含 ok、visible、occlusion、scroll_delta。正值表示增加垂直滚动偏移。
static func resolve_keyboard(
	mapping: Dictionary,
	safe_pixels: Rect2,
	keyboard_pixels: Rect2,
	focus: Rect2
) -> Dictionary:
	return _resolve_keyboard(
		mapping,
		safe_pixels,
		keyboard_pixels,
		focus,
		null,
		1.0
	)


## 布局完成后将输入框滚入可见区域。只处理同一视口内、未旋转的单层纵向滚动。再次调用前等待下一次布局。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param scroller: 控件所属的滚动容器。
## [br]
## @param field: 需要完整显示的输入控件。
## [br]
## @param safe_pixels: 窗口局部像素安全区。
## [br]
## @param keyboard_pixels: 窗口局部像素键盘遮挡，收起时传空矩形。
## [br]
## @return 输入框已完整可见或已滚动到满足祖先裁剪和滚动步长的偏移时为 true。无可达位置时返回 false 并保持原偏移。
static func reveal_input(
	scroller: ScrollContainer,
	field: Control,
	safe_pixels: Rect2,
	keyboard_pixels: Rect2
) -> bool:
	if (
		not is_instance_valid(scroller)
		or not is_instance_valid(field)
		or not scroller.is_ancestor_of(field)
		or not field.is_visible_in_tree()
		or field.get_viewport() != scroller.get_window()
		or field.get_viewport() != scroller.get_viewport()
	):
		return false
	var mapping: Dictionary = measure(scroller.get_window())
	if not mapping.ok:
		return false
	var canvas: Transform2D = scroller.get_global_transform_with_canvas()
	var transform: Transform2D = field.get_global_transform_with_canvas()
	if not _axis_aligned(canvas) or not _axis_aligned(transform):
		return false
	var to_pixels: Transform2D = mapping.to_pixels
	var focused: Rect2 = transform * Rect2(Vector2.ZERO, field.size)
	var clip: Rect2 = _ancestor_clip(
		scroller,
		field,
		canvas * _scroll_content_rect(scroller),
		focused
	)
	if not clip.has_area():
		return false
	var result: Dictionary = _resolve_keyboard(
		mapping,
		safe_pixels.intersection(to_pixels * clip),
		keyboard_pixels,
		focused,
		scroller,
		canvas.y.y
	)
	if not result.ok:
		return false
	var offset: int = result.offset
	if offset == scroller.scroll_vertical:
		return true
	var bar: VScrollBar = scroller.get_v_scroll_bar()
	var original: float = bar.value
	bar.value = result.request
	if scroller.scroll_vertical == offset:
		return true
	bar.value = original
	return false


# --- 私有/辅助方法 ---

## 同一画布中只投影正向、轴对齐的矩形。
## [br]
## @api private
static func _axis_aligned(basis: Transform2D) -> bool:
	return (
		basis.is_finite()
		and basis.x.y == 0
		and basis.y.x == 0
		and basis.x.x > 0
		and basis.y.y > 0
	)


## 内层裁剪随内容一起移动，无法靠滚动修复。外层裁剪固定在窗口坐标中，限制候选区域。
## [br]
## @api private
static func _ancestor_clip(
	scroller: ScrollContainer,
	field: Control,
	clip: Rect2,
	focused: Rect2
) -> Rect2:
	var inside: bool = true
	var child: CanvasItem = field
	while not child.top_level:
		var parent: Node = child.get_parent()
		if not parent is CanvasItem:
			break
		if parent == scroller:
			if (
				not child is Control
				or child == scroller.get_h_scroll_bar()
				or child == scroller.get_v_scroll_bar()
			):
				return Rect2()
			inside = false
		elif parent is ScrollContainer:
			return Rect2()
		elif parent is Control:
			var control: Control = parent
			if control.clip_contents:
				var transform: Transform2D = control.get_global_transform_with_canvas()
				if not _axis_aligned(transform):
					return Rect2()
				var bounds: Rect2 = transform * Rect2(Vector2.ZERO, control.size)
				if inside:
					if not bounds.encloses(focused):
						return Rect2()
				else:
					clip = clip.intersection(bounds)
		child = parent
	return Rect2() if inside else clip


## 每个候选先检查实际滚动范围和整数位移后的完整可见性，再比较距离。
## [br]
## @api private
static func _resolve_keyboard(
	mapping: Dictionary,
	safe_pixels: Rect2,
	keyboard_pixels: Rect2,
	focus: Rect2,
	scroller: ScrollContainer,
	scale_y: float
) -> Dictionary:
	if (
		not mapping.get("ok", false)
		or not mapping.get("content") is Rect2
		or not mapping.get("to_logical") is Transform2D
	):
		return { "ok": false }
	var inverse: Transform2D = mapping.to_logical
	var content: Rect2 = mapping.content
	for rect: Rect2 in [
		content,
		safe_pixels,
		keyboard_pixels,
		focus,
	]:
		if (
			not rect.is_finite()
			or not rect.end.is_finite()
			or rect.size.x < 0
			or rect.size.y < 0
		):
			return { "ok": false }
	if not _axis_aligned(inverse):
		return { "ok": false }
	var usable: Rect2 = inverse * content.intersection(safe_pixels)
	if (
		not usable.has_area()
		or not usable.is_finite()
		or not focus.has_area()
	):
		return { "ok": false }
	if focus.position.x < usable.position.x or focus.end.x > usable.end.x:
		return { "ok": false }
	var blocked: Rect2 = usable.intersection(inverse * keyboard_pixels)
	var choices: Array[Rect2] = [usable]
	if (
		blocked.has_area()
		and focus.position.x < blocked.end.x
		and focus.end.x > blocked.position.x
	):
		var above: Rect2 = usable
		above.end.y = blocked.position.y
		var below: Rect2 = usable
		below.size.y = usable.end.y - blocked.end.y
		below.position.y = blocked.end.y
		choices = [above, below]
	var best: Dictionary = { "ok": false }
	var best_distance: float = INF
	for area: Rect2 in choices:
		if area.size.y < focus.size.y:
			continue
		var delta: float = focus.position.y - clampf(
			focus.position.y,
			area.position.y,
			area.end.y - focus.size.y
		)
		if not is_finite(delta):
			continue
		var candidate: Dictionary = {}
		if scroller != null:
			candidate = _scroll_candidate(
				scroller,
				focus,
				area,
				scale_y,
				delta
			)
			if candidate.is_empty():
				continue
			delta = candidate.scroll_delta
		if absf(delta) < best_distance:
			best_distance = absf(delta)
			best = {
				"ok": true,
				"visible": area,
				"occlusion": blocked,
				"scroll_delta": delta,
			}
			if scroller != null:
				best.offset = candidate.offset
				best.request = candidate.request
	return best


## 距离可见区最近的整数偏移可能落在两个刻度之间。检验相邻刻度、取整及页末钳制后的真实内容位置。
## [br]
## @api private
static func _scroll_candidate(
	scroller: ScrollContainer,
	focus: Rect2,
	area: Rect2,
	scale_y: float,
	delta: float
) -> Dictionary:
	var bar: VScrollBar = scroller.get_v_scroll_bar()
	var current: int = scroller.scroll_vertical
	if area.encloses(focus):
		return {
			"offset": current,
			"request": bar.value,
			"scroll_delta": 0.0,
		}
	var change: float = delta / scale_y
	if not is_finite(change) or absf(change) > bar.max_value:
		return {}
	var lower: float = bar.min_value
	var upper: float = maxf(
		lower,
		bar.max_value - bar.page
	)
	var target: float = current + (ceilf(change) if change > 0 else floorf(change))
	var step: float = bar.step
	var requests: Array[float] = [target]
	if step > 0.0:
		var nearest: float = lower + snappedf(
			target - lower,
			step
		)
		requests = [
			nearest,
			nearest - step,
			nearest + step,
		]
	var best: Dictionary = {}
	var distance: float = INF
	for request: float in requests:
		if not is_finite(request):
			continue
		# Range 先相对下界量化，再取整和钳制。每个候选独立量化，避免小数步长累积误差。
		var value: float = lower + snappedf(
			request - lower,
			step
		) if step > 0.0 else request
		if bar.rounded:
			value = roundf(value)
		if not bar.allow_lesser:
			value = maxf(value, lower)
		if not bar.allow_greater:
			value = minf(value, upper)
		if value < lower or value > upper:
			continue
		var offset: int = int(value)
		var movement: float = (offset - current) * scale_y
		if absf(movement) >= distance:
			continue
		var projected: Rect2 = focus
		projected.position.y -= movement
		if area.encloses(projected):
			distance = absf(movement)
			best = {
				"offset": offset,
				"request": request,
				"scroll_delta": movement,
			}
	return best


## 排除面板留白与实际可见的滚动条，兼容纵向滚动条在左侧的布局。
## [br]
## @api private
static func _scroll_content_rect(scroller: ScrollContainer) -> Rect2:
	var panel: StyleBox = scroller.get_theme_stylebox(&"panel")
	var area: Rect2 = Rect2(
		panel.get_offset(),
		scroller.size - panel.get_minimum_size()
	)
	var horizontal: HScrollBar = scroller.get_h_scroll_bar()
	if horizontal.is_visible_in_tree():
		area.end.y = minf(area.end.y, horizontal.position.y)
	var vertical: VScrollBar = scroller.get_v_scroll_bar()
	if vertical.is_visible_in_tree():
		if scroller.is_layout_rtl():
			var right: float = area.end.x
			area.position.x = maxf(
				area.position.x,
				vertical.position.x + vertical.size.x
			)
			area.end.x = right
		else:
			area.end.x = minf(area.end.x, vertical.position.x)
	return area
