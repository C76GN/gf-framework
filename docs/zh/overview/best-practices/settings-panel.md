# 设置与输入改键示例

## 面板接入

将下列脚本挂在空的 VBoxContainer 上。调用方先注册浮点设置 `audio/master` 并启用输入上下文，然后在面板入树后调用一次 `panel.setup(settings, inputs)`。面板打开时由项目暂停玩法输入，关闭时调用 `panel._cancel()` 丢弃本面板的暂存值。此示例一次编辑一个键盘绑定。项目若支持同时编辑多个绑定，可把候选配置保留到整页确认时再应用。

```gdscript
extends VBoxContainer

const VOLUME: StringName = &"audio/master"
var settings: GFSettingsUtility
var inputs: GFInputMappingUtility
var volume: HSlider = HSlider.new()
var status: Label = Label.new()
var waiting: Dictionary = {}
var pending: InputEventKey
var active_button: Button


func setup(store: GFSettingsUtility, mapping: GFInputMappingUtility) -> void:
	settings = store
	inputs = mapping
	volume.max_value = 1.0
	volume.step = 0.01
	volume.value = float(settings.get_value(VOLUME, 1.0))
	add_child(volume)
	volume.value_changed.connect(_stage)
	for item: Dictionary in inputs.get_remappable_items():
		var button: Button = Button.new()
		button.text = String(item.display_name)
		if item.event is InputEvent:
			button.text += "  " + item.event.as_text()
		button.pressed.connect(_capture.bind(item, button))
		add_child(button)
	var apply: Button = Button.new()
	apply.text = "应用"
	apply.pressed.connect(_apply)
	add_child(apply)
	var cancel: Button = Button.new()
	cancel.text = "取消"
	cancel.pressed.connect(_cancel)
	add_child(cancel)
	add_child(status)


func _stage(value: float) -> void:
	settings.stage_value(VOLUME, value)


func _capture(item: Dictionary, button: Button) -> void:
	active_button = button
	waiting = item
	pending = null
	status.text = "按新键，Esc 取消"


func _input(event: InputEvent) -> void:
	if waiting.is_empty() or pending != null or not is_visible_in_tree():
		return
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	get_viewport().set_input_as_handled()
	if event.keycode == KEY_ESCAPE:
		_cancel()
		return
	pending = event.duplicate() as InputEventKey
	status.text = "待应用 " + pending.as_text()


func _apply() -> void:
	var candidate: GFInputRemapConfig
	if not waiting.is_empty():
		if pending == null:
			return
		var found: bool = false
		for item: Dictionary in inputs.get_remappable_items():
			if (
				item.binding == waiting.binding
				and item.context == waiting.context
				and item.context_id == waiting.context_id
				and item.binding_index == waiting.binding_index
				and item.action_id == waiting.action_id
			):
				found = true
		if not found:
			status.text = "动作已变更，请重新打开面板"
			return
		candidate = inputs.get_remap_config(true).duplicate_config()
		candidate.set_binding(waiting.context_id, waiting.action_id, waiting.binding_index, pending)
		var report: Dictionary = GFInputConflictAnalyzer.build_rebind_report(
			inputs.get_enabled_contexts(), candidate, true, true
		)
		if not report.ok:
			status.text = "按键冲突，请重新输入"
			pending = null
			return
	var changes: Dictionary = settings.apply_staged_values({
		"scope": [VOLUME], "save_after_change": false,
	})
	if not changes.ok:
		status.text = "音量设置未能应用"
		return
	if candidate != null:
		inputs.set_remap_config(candidate)
		active_button.text = String(waiting.display_name) + "  " + pending.as_text()
	waiting = {}
	pending = null
	status.text = "已应用"


func _cancel() -> void:
	waiting = {}
	pending = null
	settings.discard_staged_value(VOLUME)
	volume.set_value_no_signal(float(settings.get_value(VOLUME, 1.0)))
	status.text = "已取消"
```

## 应用与回归

先在重映射副本上做跨上下文冲突检查。检查通过后仅提交音量设置与当前候选按键。面板不拥有磁盘保存策略，项目可在用户确认时保存设置和 `inputs.get_remap_config(true).to_dict()`，加载时使用 `GFInputRemapConfig.from_dict`。音量应用回调和音频总线由项目注册。

验证时可将两个动作分别绑定为空格和回车。修改滑条后，把第一个动作改成回车，应显示冲突且生效音量不变。改成未占用的 Z 并应用后，两项同时生效。再次拖动滑条后取消，应恢复上次应用的音量。
