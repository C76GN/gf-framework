@tool
extends RefCounted


# --- 私有/辅助方法 ---

## 将一个用例的实际显示环境、布局和回归结果组装为独立报告。
## [br]
## @api private
static func _capture_result(
	fixture: Node,
	root: Window,
	options: Dictionary,
	filename: String,
	review: Dictionary
) -> Dictionary:
	var controls: Array[Dictionary] = []
	_measure(
		fixture,
		fixture,
		controls
	)
	return {
		"case": options,
		"image": filename,
		"actual_locale": TranslationServer.get_locale(),
		"window_size": [root.size.x, root.size.y],
		"content_scale": root.content_scale_factor,
		"controls": controls,
		"regression": review,
	}


## 保存真实可见控件的布局、文本和输入属性，供窗口间复核。
## [br]
## @api private
static func _measure(
	node: Node,
	scene: Node,
	output: Array[Dictionary]
) -> void:
	if node is Control:
		var control: Control = node as Control
		if not control.is_visible_in_tree():
			return
		var rect: Rect2 = control.get_global_rect()
		var record: Dictionary = {
			"path": String(scene.get_path_to(control)),
			"rect": [
				rect.position.x,
				rect.position.y,
				rect.size.x,
				rect.size.y,
			],
			"focus": control.focus_mode,
			"has_focus": control.has_focus(),
			"mouse_filter": control.mouse_filter,
			"clips": control.clip_contents,
		}
		if control is Label:
			var label: Label = control as Label
			record.source_text = label.text
			record.text = label.atr(label.text)
			record.lines = label.get_line_count()
		output.append(record)
	for child: Node in node.get_children():
		_measure(
			child,
			scene,
			output
		)


## 每个进程只写自己的用例结果。
## [br]
## @api private
static func _write(path: String, value: Dictionary) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	return file != null and file.store_string(JSON.stringify(value, "\t"))
