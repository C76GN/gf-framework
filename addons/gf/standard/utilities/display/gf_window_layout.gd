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
