## 测试 GFUIUtility 的层级管理与异步生命周期保护。
extends GutTest

const _GF_AUTOLOAD_SCRIPT = preload("res://addons/gf/kernel/core/gf_autoload.gd")
const _PANEL_SCENE_PATH: String = "res://tests/gf_core/fixtures/scene_signal_audit_valid.tscn"
var _ui_utility: GFUIUtility
var _arch: GFArchitecture = null


## 旧实现空栈循环时提供有界救援；正常路径不得调用到救援分支。
class BoundedPopUI extends GFUIUtility:
	var target: Node
	var pop_count: int = 0
	var rescued: bool = false

	func pop_panel(layer: int = Layer.POPUP, do_free: bool = true) -> void:
		pop_count += 1
		if pop_count > 3:
			rescued = true
			push_panel_instance(target, layer)
			return
		super.pop_panel(layer, do_free)


class ManualAssetUtility extends GFAssetUtility:
	var _callbacks: Dictionary = {}

	func _load_resource_async(
		path: String,
		on_loaded: Callable,
		_type_hint: String = "",
		_options: Dictionary = {}
	) -> void:
		if not _callbacks.has(path):
			var created_callbacks: Array[Callable] = []
			_callbacks[path] = created_callbacks
		var callbacks_value: Variant = _callbacks[path]
		if callbacks_value is Array:
			var list: Array = callbacks_value
			list.append(on_loaded)


	func resolve(path: String, resource: Resource) -> void:
		if not _callbacks.has(path):
			return

		var callbacks_value: Variant = _callbacks[path]
		var _erase_result_26: Variant = _callbacks.erase(path)
		if not callbacks_value is Array:
			return
		var callbacks: Array = callbacks_value
		for callback: Callable in callbacks:
			callback.call(
				resource,
				OK if resource != null else ERR_CANT_OPEN
			)


	func resolve_next(path: String, resource: Resource) -> void:
		if not _callbacks.has(path):
			return
		var callbacks_value: Variant = _callbacks[path]
		if not callbacks_value is Array:
			return
		var callbacks: Array = callbacks_value
		if callbacks.is_empty():
			var _empty_erase_result: bool = _callbacks.erase(path)
			return
		var callback_value: Variant = callbacks.pop_front()
		if callbacks.is_empty():
			var _erase_result: bool = _callbacks.erase(path)
		if callback_value is Callable:
			var callback: Callable = callback_value
			callback.call(
				resource,
				OK if resource != null else ERR_CANT_OPEN
			)


class LocalUIContext extends GFNodeContext:
	var ui: GFUIUtility = GFUIUtility.new()
	var assets: ManualAssetUtility = ManualAssetUtility.new()
	var mount: Node = null
	var host_configured: bool = false


	func install(architecture_instance: GFArchitecture, _scope: GFAsyncScope) -> void:
		host_configured = ui.configure_host(self, mount)
		var _assets_registered: bool = await architecture_instance.register_utility_instance(assets)
		var _ui_registered: bool = await architecture_instance.register_utility_instance(ui)


class ReenteringInstallUIContext extends LocalUIContext:
	signal release_first_install
	var install_count: int = 0


	func install(architecture_instance: GFArchitecture, scope: GFAsyncScope) -> void:
		install_count += 1
		if install_count == 1:
			var _registered: bool = scope.register_cleanup(_restart_context)
			await release_first_install
			return
		await super.install(architecture_instance, scope)


	func _restart_context() -> void:
		var previous_parent: Node = get_parent()
		previous_parent.remove_child(self)
		previous_parent.add_child(self)


class SelectableInheritedUIContext extends GFNodeContext:
	var selected_architecture: GFArchitecture = null


	func _init() -> void:
		scope_mode = ScopeMode.INHERITED


	func get_architecture() -> GFArchitecture:
		return selected_architecture


class SampleModalPanel extends Control:
	signal resolved(result: GFModalResult)
	var config: GFModalConfig = null
	var context: Dictionary = {}
	var did_resolve: bool = false

	func configure(modal_config: GFModalConfig, modal_context: Dictionary = {}) -> void:
		config = modal_config.duplicate_config() if modal_config != null else GFModalConfig.new()
		context = modal_context.duplicate(true)
		did_resolve = false


	func resolve_action(action_id: StringName) -> bool:
		if did_resolve:
			return false
		var action: GFModalAction = config.get_action(action_id) if config != null else null
		if action == null:
			return false
		did_resolve = true
		resolved.emit(action.make_result(context))
		return true


	func resolve_cancel() -> bool:
		if did_resolve:
			return false
		did_resolve = true
		resolved.emit(
			GFModalResult.create(
				GFModalResult.STATUS_CANCELLED,
				&"cancel",
				null,
				config.metadata if config != null else {},
				context
			)
		)
		return true


class ReadyFocusPanel extends Control:
	var focus_button: Button = Button.new()

	func _init() -> void:
		focus_button.focus_mode = Control.FOCUS_ALL
		add_child(focus_button)


	func _ready() -> void:
		focus_button.grab_focus()


class ModalCallbackState:
	var result: GFModalResult = null
	var status: StringName = &""


func before_each() -> void:
	_ui_utility = GFUIUtility.new()
	_ui_utility.init()
	await get_tree().process_frame


func after_each() -> void:
	GFAutoload.reset_tree_exit_state()
	if _ui_utility != null:
		_ui_utility.dispose()
		_ui_utility = null

	if _arch != null:
		_arch.dispose()
		_arch = null

	Gf._architecture = null
	await get_tree().process_frame


func test_retained_panel_runs_its_bound_tween_and_releases_itself() -> void:
	var panel: Control = Control.new()
	var layer: int = GFUIUtility.Layer.POPUP
	_ui_utility.push_panel_instance(panel, layer)
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	var tween: Tween = panel.create_tween()
	var _move: PropertyTweener = tween.tween_property(
		panel,
		^"position:x",
		100.0,
		0.04
	)
	var _done: CallbackTweener = tween.tween_callback(released.succeed)
	GFUIUtility.retain_panel_for_presentation(panel, released)
	_ui_utility.pop_panel(layer, false)
	assert_null(_ui_utility.get_top_panel(layer))
	assert_true(panel.is_inside_tree())
	assert_eq(
		panel.get_mouse_filter_with_override(),
		Control.MOUSE_FILTER_IGNORE
	)
	await wait_until(released.is_completed, 0.4)
	assert_true(released.is_successful())
	assert_eq(panel.position.x, 100.0)
	assert_false(panel.is_inside_tree())
	tween.kill()
	if released.is_pending():
		var _cleanup: bool = released.cancel()
	panel.free()


func test_retained_panel_blocks_existing_and_new_input_until_the_nodes_are_reused() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	var active: Control = Control.new()
	var outgoing: Control = Control.new()
	var raw: RetainedInputProbe = RetainedInputProbe.new()
	raw.process_mode = Node.PROCESS_MODE_ALWAYS
	var interposed: Node = Node.new()
	var button: Button = Button.new()
	button.focus_mode = Control.FOCUS_ALL
	interposed.add_child(button)
	outgoing.add_child(raw)
	outgoing.add_child(interposed)
	var pickable: Area2D = Area2D.new()
	outgoing.add_child(pickable)
	_ui_utility.push_panel_instance(active, layer)
	_ui_utility.push_panel_instance(outgoing, layer)
	raw.set_process_unhandled_input(false)
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	_ui_utility.pop_panel(layer, false)
	var newcomer: RetainedInputProbe = RetainedInputProbe.new()
	outgoing.add_child(newcomer)
	var receiver: RetainedInputProbe = RetainedInputProbe.new()
	active.add_child(receiver)
	var event: InputEventKey = InputEventKey.new()
	event.keycode = KEY_F9
	event.pressed = true
	active.get_viewport().push_input(event, true)
	assert_gt(receiver.seen, 0)
	assert_eq(raw.seen, 0)
	assert_eq(newcomer.seen, 0)
	assert_eq(raw.process_mode, Node.PROCESS_MODE_ALWAYS)
	assert_true(raw.can_process())
	assert_false(raw.is_processing_shortcut_input())
	assert_false(newcomer.is_processing_unhandled_key_input())
	assert_eq(
		button.get_mouse_filter_with_override(),
		Control.MOUSE_FILTER_IGNORE
	)
	assert_eq(
		button.get_focus_mode_with_override(),
		Control.FOCUS_NONE
	)
	assert_false(pickable.input_pickable)
	newcomer.reparent(active)
	active.get_viewport().push_input(event, true)
	assert_gt(newcomer.seen, 0)
	_ui_utility.push_panel_instance(outgoing, layer)
	assert_true(raw.is_processing_input())
	assert_true(raw.is_processing_shortcut_input())
	assert_false(raw.is_processing_unhandled_input())
	assert_true(raw.is_processing_unhandled_key_input())
	assert_eq(
		button.get_focus_mode_with_override(),
		Control.FOCUS_ALL
	)
	assert_true(pickable.input_pickable)
	assert_true(released.succeed())
	assert_true(outgoing.is_inside_tree())


func test_retained_menu_hands_enter_to_the_active_page_and_can_open_again() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	var active: Button = Button.new()
	var outgoing: Control = Control.new()
	var menu: MenuButton = MenuButton.new()
	outgoing.add_child(menu)
	var popup: PopupMenu = menu.get_popup()
	popup.add_item("Choose", 7)
	var selected: Array[int] = []
	var accepted: Array[bool] = []
	var _selected: int = popup.id_pressed.connect(selected.append)
	var _accepted: int = active.pressed.connect(accepted.append.bind(true))
	_ui_utility.push_panel_instance(active, layer)
	_ui_utility.push_panel_instance(outgoing, layer)
	menu.show_popup()
	popup.set_focused_item(0)
	await _press_enter()
	assert_eq(
		selected,
		[7]
	)
	menu.show_popup()
	popup.set_focused_item(0)
	assert_true(popup.visible)
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	_ui_utility.pop_panel(layer, false)
	active.grab_focus()
	assert_true(outgoing.is_inside_tree())
	assert_false(popup.visible)
	menu.show_popup()
	await _press_enter()
	assert_eq(
		selected,
		[7]
	)
	assert_eq(
		accepted,
		[true]
	)
	_ui_utility.push_panel_instance(outgoing, layer)
	assert_false(popup.visible)
	assert_true(released.succeed())
	menu.show_popup()
	popup.set_focused_item(0)
	await _press_enter()
	assert_eq(
		selected,
		[7, 7]
	)


func test_retained_page_closes_exclusive_and_new_windows_until_their_next_interaction() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	var active: Button = Button.new()
	var outgoing: Control = Control.new()
	var window: Window = Window.new()
	window.transient = true
	window.exclusive = true
	window.hide()
	outgoing.add_child(window)
	_ui_utility.push_panel_instance(active, layer)
	_ui_utility.push_panel_instance(outgoing, layer)
	window.popup(
		Rect2i(
			4,
			4,
			24,
			24
		)
	)
	assert_true(window.visible)
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	_ui_utility.pop_panel(layer, false)
	assert_false(window.visible)
	var late: Window = Window.new()
	outgoing.add_child(late)
	late.show()
	assert_false(late.visible)
	var accepts: Array[bool] = []
	var _connected: int = active.pressed.connect(accepts.append.bind(true))
	active.grab_focus()
	await _press_enter()
	assert_eq(
		accepts,
		[true]
	)
	late.reparent(active)
	late.show()
	assert_true(late.visible)
	late.hide()
	assert_true(released.succeed())
	_ui_utility.push_panel_instance(outgoing, layer)
	assert_false(window.visible)
	window.popup(
		Rect2i(
			4,
			4,
			24,
			24
		)
	)
	assert_true(window.visible)
	window.hide()


func test_navigation_releases_the_old_menu_without_reopening_it_behind_the_active_page() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	var old_page: MenuButton = MenuButton.new()
	var active: Button = Button.new()
	var popup: PopupMenu = old_page.get_popup()
	popup.add_item("Select")
	_ui_utility.push_panel_instance(old_page, layer)
	old_page.show_popup()
	assert_true(popup.visible)
	var releases: Array[Callable] = []
	var present: Callable = func(
		_old: Control,
		_active: Control,
		release: Callable
	) -> Error:
		releases.append(release)
		return OK
	var push: Callable = _ui_utility.push_panel_instance.bind(active, layer)
	assert_eq(
		_ui_utility.navigate_with_presentation(
			layer,
			push,
			present
		),
		OK
	)
	assert_false(popup.visible)
	assert_eq(
		releases.size(),
		1
	)
	if releases.size() == 1:
		releases[0].call()
	assert_false(popup.visible)
	var accepts: Array[bool] = []
	var _connected: int = active.pressed.connect(accepts.append.bind(true))
	active.grab_focus()
	await _press_enter()
	assert_eq(
		accepts,
		[true]
	)
	_ui_utility.pop_panel(layer)
	assert_false(popup.visible)
	old_page.show_popup()
	assert_true(popup.visible)
	popup.hide()
	await get_tree().process_frame


func test_retained_page_dismisses_reopened_native_window_after_popup_returns() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS):
		pass_test("当前显示后端仅支持嵌入子窗口；独立窗口路径在桌面显示后端执行。")
		return
	var outgoing: Control = Control.new()
	var active: Button = Button.new()
	var window: Window = Window.new()
	window.hide()
	window.force_native = true
	outgoing.add_child(window)
	var layer: int = GFUIUtility.Layer.POPUP
	_ui_utility.push_panel_instance(active, layer)
	_ui_utility.push_panel_instance(outgoing, layer)
	var area: Rect2i = Rect2i(
		get_window().position + Vector2i(8, 8),
		Vector2i(32, 32)
	)
	window.popup(area)
	assert_false(window.is_embedded())
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	_ui_utility.pop_panel(layer, false)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_false(window.visible)
	window.popup(area)
	assert_true(window.unfocusable)
	assert_true(window.mouse_passthrough)
	assert_true(window.gui_disable_input)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_false(window.visible)
	window.popup(area)
	_ui_utility.push_panel_instance(outgoing, layer)
	assert_true(released.succeed())
	window.show()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(window.visible)
	assert_false(window.unfocusable)
	assert_false(window.mouse_passthrough)
	assert_false(window.gui_disable_input)
	window.hide()
	var last_use: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, last_use)
	var pop_when_shown: Callable = func() -> void:
		if window.visible:
			_ui_utility.pop_panel(layer, false)
	var _popping: int = window.visibility_changed.connect(pop_when_shown, CONNECT_ONE_SHOT)
	window.popup(area)
	assert_same(
		_ui_utility.get_top_panel(layer),
		active
	)
	assert_true(window.unfocusable)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_false(window.visible)
	assert_true(last_use.succeed())
	outgoing.free()


func _press_enter() -> void:
	for pressed: bool in [true, false]:
		var event: InputEventKey = InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await get_tree().process_frame


func test_reopening_during_focus_exit_restores_the_retained_panels_input() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	var outgoing: Control = Control.new()
	var button: Button = Button.new()
	button.focus_mode = Control.FOCUS_ALL
	outgoing.add_child(button)
	var raw: RetainedInputProbe = RetainedInputProbe.new()
	outgoing.add_child(raw)
	_ui_utility.push_panel_instance(outgoing, layer)
	button.grab_focus()
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	var closes: Array[Node] = []
	var record_close: Callable = func(panel: Node, _layer: int) -> void:
		closes.append(panel)
	var _closed: int = _ui_utility.panel_closed.connect(record_close)
	var options: Dictionary = {
		"mode": GFUIUtility.PanelMode.MODAL,
		"metadata": { "revision": 2 },
	}
	var reopen: Callable = _ui_utility.push_panel_instance_with_options.bind(
		outgoing,
		layer,
		options
	)
	var _reopen: int = button.focus_exited.connect(reopen, CONNECT_ONE_SHOT)
	_ui_utility.pop_panel(layer, false)
	assert_same(
		_ui_utility.get_top_panel(layer),
		outgoing
	)
	assert_eq(
		button.get_focus_mode_with_override(),
		Control.FOCUS_ALL
	)
	assert_ne(
		button.get_mouse_filter_with_override(),
		Control.MOUSE_FILTER_IGNORE
	)
	assert_true(raw.is_processing_input())
	assert_same(
		outgoing.get_viewport().gui_get_focus_owner(),
		button
	)
	assert_true(_ui_utility.is_panel_modal(outgoing))
	var metadata: Dictionary = GFVariantData.get_option_dictionary(
		_ui_utility.get_panel_options(outgoing),
		"metadata"
	)
	assert_eq(
		GFVariantData.get_option_int(metadata, "revision"),
		2
	)
	assert_eq(closes, [])
	assert_true(released.succeed())
	assert_true(outgoing.is_inside_tree())


func test_reclosed_retained_page_hands_real_clicks_to_the_active_page_and_restores_its_baseline() -> void:
	# 让鼠标命中测试页面，GUT 的运行面板也在同一窗口中。
	_ui_utility.get_layer_root(GFUIUtility.Layer.POPUP).layer = 200
	for close_on_opened: bool in [false, true]:
		var layer: int = GFUIUtility.Layer.POPUP
		var active: Button = Button.new()
		var outgoing: Control = Control.new()
		var retired: Button = Button.new()
		active.size = Vector2(48, 36)
		outgoing.size = active.size
		retired.size = active.size
		outgoing.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_ENABLED
		outgoing.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_ENABLED
		outgoing.add_child(retired)
		var raw: RetainedInputProbe = RetainedInputProbe.new()
		outgoing.add_child(raw)
		retired.set_shortcut_context(outgoing)
		var clicks: Array[String] = []
		var _active: int = active.pressed.connect(clicks.append.bind("active"))
		var _retired: int = retired.pressed.connect(clicks.append.bind("retired"))
		_ui_utility.push_panel_instance(active, layer)
		await get_tree().process_frame
		_click_at_control(active)
		assert_eq(
			clicks,
			["active"]
		)
		clicks.clear()
		_ui_utility.push_panel_instance(outgoing, layer)
		raw.set_process_unhandled_key_input(false)
		retired.grab_focus()
		assert_true(retired.has_focus())
		var released: GFAsyncCompletion = GFAsyncCompletion.new()
		GFUIUtility.retain_panel_for_presentation(outgoing, released)
		var reopened: Array[bool] = []
		var late: RetainedInputProbe = RetainedInputProbe.new()
		if close_on_opened:
			active.add_child(late)
		var close_again: Callable = func(panel: Node, _layer: int) -> void:
			if panel == outgoing:
				reopened.append(true)
				if late.get_parent() == null:
					outgoing.add_child(late)
				else:
					late.reparent(outgoing)
				if close_on_opened:
					_ui_utility.pop_panel(layer, false)
		var _opened: int = _ui_utility.panel_opened.connect(close_again, CONNECT_ONE_SHOT)
		var on_focus_exit: Callable = func() -> void:
			_ui_utility.push_panel_instance(outgoing, layer)
			if not close_on_opened:
				_ui_utility.pop_panel(layer, false)
		var _lost: int = retired.focus_exited.connect(on_focus_exit, CONNECT_ONE_SHOT)
		_ui_utility.pop_panel(layer, false)
		await get_tree().process_frame
		assert_eq(
			reopened,
			[true]
		)
		assert_same(
			_ui_utility.get_top_panel(layer),
			active
		)
		assert_true(outgoing.is_inside_tree())
		assert_false(raw.is_processing_input())
		var key: InputEventKey = InputEventKey.new()
		key.keycode = KEY_F9
		key.pressed = true
		active.get_viewport().push_input(key, true)
		assert_eq(late.seen, 0)
		assert_same(
			retired.get_shortcut_context(),
			retired
		)
		assert_eq(
			retired.get_mouse_filter_with_override(),
			Control.MOUSE_FILTER_IGNORE
		)
		assert_eq(
			retired.get_focus_mode_with_override(),
			Control.FOCUS_NONE
		)
		retired.grab_focus()
		assert_engine_error("This control can't grab focus.")
		assert_false(retired.has_focus())
		_click_at_control(active)
		assert_eq(
			clicks,
			["active"]
		)
		if close_on_opened:
			assert_true(released.succeed())
			assert_false(outgoing.is_inside_tree())
		_ui_utility.push_panel_instance(outgoing, layer)
		if not close_on_opened:
			assert_true(released.succeed())
		assert_true(outgoing.is_inside_tree())
		assert_true(raw.is_processing_input())
		assert_false(raw.is_processing_unhandled_key_input())
		retired.get_viewport().push_input(key, true)
		assert_gt(late.seen, 0)
		assert_same(
			retired.get_shortcut_context(),
			outgoing
		)
		assert_eq(outgoing.mouse_behavior_recursive, Control.MOUSE_BEHAVIOR_ENABLED)
		assert_eq(outgoing.focus_behavior_recursive, Control.FOCUS_BEHAVIOR_ENABLED)
		retired.grab_focus()
		assert_true(retired.has_focus())
		_click_at_control(retired)
		assert_eq(
			clicks,
			["active", "retired"]
		)
		_ui_utility.pop_panel(layer)
		_ui_utility.pop_panel(layer)
		await get_tree().process_frame


func test_reclosed_retained_page_rescans_a_button_and_window_added_during_reopen() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	_ui_utility.get_layer_root(layer).layer = 200
	var active: Button = Button.new()
	var outgoing: Control = Control.new()
	var focused: Button = Button.new()
	focused.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_ENABLED
	var existing_window: Window = Window.new()
	existing_window.hide()
	existing_window.force_native = DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS)
	outgoing.add_child(existing_window)
	outgoing.add_child(focused)
	active.size = Vector2(48, 36)
	outgoing.size = active.size
	var late_button: Button = Button.new()
	late_button.size = active.size
	late_button.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_ENABLED
	var window: Window = Window.new()
	window.hide()
	window.force_native = DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS)
	var area: Rect2i = Rect2i(
		4,
		4,
		24,
		24
	)
	if window.force_native:
		area.position += get_window().position
	var clicks: Array[String] = []
	var _active: int = active.pressed.connect(clicks.append.bind("active"))
	var _late: int = late_button.pressed.connect(clicks.append.bind("late"))
	_ui_utility.push_panel_instance(active, layer)
	_ui_utility.push_panel_instance(outgoing, layer)
	focused.grab_focus()
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	var reopen: Callable = func() -> void:
		_ui_utility.push_panel_instance(outgoing, layer)
		if existing_window.force_native:
			assert_true(existing_window.mouse_passthrough)
			assert_true(existing_window.unfocusable)
			existing_window.unfocusable = false
		outgoing.add_child(late_button)
		outgoing.add_child(window)
		_ui_utility.pop_panel(layer, false)
	var _reopen: int = focused.focus_exited.connect(reopen, CONNECT_ONE_SHOT)
	_ui_utility.pop_panel(layer, false)
	assert_same(
		_ui_utility.get_top_panel(layer),
		active
	)
	window.popup(area)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_false(window.visible)
	_click_at_control(late_button)
	assert_eq(
		clicks,
		["active"]
	)
	_ui_utility.push_panel_instance(outgoing, layer)
	assert_true(released.succeed())
	if existing_window.force_native:
		assert_false(existing_window.unfocusable)
		assert_false(existing_window.mouse_passthrough)
	assert_eq(late_button.mouse_behavior_recursive, Control.MOUSE_BEHAVIOR_ENABLED)
	_click_at_control(late_button)
	assert_eq(
		clicks,
		["active", "late"]
	)
	window.popup(area)
	assert_true(window.visible)
	window.hide()


func _click_at_control(control: Control) -> void:
	var viewport: Viewport = control.get_viewport()
	var point: Vector2 = control.get_global_transform_with_canvas() * Vector2(12, 12)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	viewport.push_input(motion, true)
	for pressed: bool in [true, false]:
		var click: InputEventMouseButton = InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		click.position = point
		click.global_position = point
		click.pressed = pressed
		viewport.push_input(click, true)


func test_retained_buttons_keep_shortcuts_and_ready_focus_rules_on_reparent() -> void:
	var active: Control = Control.new()
	var outgoing: Control = Control.new()
	_ui_utility.push_panel_instance(active)
	_ui_utility.push_panel_instance(outgoing)
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(outgoing, released)
	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP, false)
	var button: ReadyInputButton = ReadyInputButton.new()
	outgoing.add_child(button)
	var disabled: ReadyInputButton = ReadyInputButton.new()
	disabled.enable_on_ready = false
	disabled.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_ENABLED
	disabled.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_ENABLED
	disabled.set_process_input(true)
	outgoing.add_child(disabled)
	disabled.reparent(active)
	assert_eq(disabled.focus_behavior_recursive, Control.FOCUS_BEHAVIOR_DISABLED)
	assert_eq(disabled.mouse_behavior_recursive, Control.MOUSE_BEHAVIOR_DISABLED)
	assert_false(disabled.is_processing_input())
	var press: InputEventKey = InputEventKey.new()
	press.keycode = KEY_F9
	press.pressed = true
	var release: InputEventKey = press.duplicate() as InputEventKey
	release.pressed = false
	var shortcut: Shortcut = Shortcut.new()
	shortcut.events = [press]
	button.shortcut = shortcut
	watch_signals(button)
	active.get_viewport().push_input(press, true)
	active.get_viewport().push_input(release, true)
	assert_signal_not_emitted(button, "pressed")
	assert_eq(
		button.get_focus_mode_with_override(),
		Control.FOCUS_NONE
	)
	active.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	active.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	button.reparent(active)
	assert_null(button.get_shortcut_context())
	assert_eq(button.focus_behavior_recursive, Control.FOCUS_BEHAVIOR_ENABLED)
	assert_eq(button.mouse_behavior_recursive, Control.MOUSE_BEHAVIOR_ENABLED)
	active.get_viewport().push_input(press, true)
	active.get_viewport().push_input(release, true)
	assert_signal_emit_count(
		button,
		"pressed",
		1
	)
	assert_true(released.succeed())
	outgoing.free()


class ReadyInputButton extends Button:
	var enable_on_ready: bool = true

	func _ready() -> void:
		focus_behavior_recursive = Control.FOCUS_BEHAVIOR_ENABLED if enable_on_ready else Control.FOCUS_BEHAVIOR_DISABLED
		mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_ENABLED if enable_on_ready else Control.MOUSE_BEHAVIOR_DISABLED
		set_process_input(enable_on_ready)


class RetainedInputProbe extends Node:
	var seen: int = 0

	func _input(event: InputEvent) -> void:
		if event is InputEventKey:
			seen += 1


	func _shortcut_input(_event: InputEvent) -> void:
		pass


	func _unhandled_input(_event: InputEvent) -> void:
		pass


	func _unhandled_key_input(_event: InputEvent) -> void:
		pass


func test_other_ui_cannot_detach_panel_before_its_binding_returns() -> void:
	var other: GFUIUtility = GFUIUtility.new()
	other.init()
	await get_tree().process_frame
	var layer: int = GFUIUtility.Layer.POPUP
	for do_free: bool in [false, true]:
		var panel: Control = Control.new()
		_ui_utility.push_panel_instance(panel, layer)
		var released: GFAsyncCompletion = GFAsyncCompletion.new()
		GFUIUtility.retain_panel_for_presentation(panel, released)
		_ui_utility.pop_panel(layer, do_free)
		other.push_panel_instance(panel, layer)
		assert_null(other.get_top_panel(layer))
		assert_eq(
			panel.get_parent(),
			_ui_utility.get_layer_root(layer)
		)
		assert_true(released.succeed())
		assert_eq(
			panel.is_queued_for_deletion(),
			do_free
		)
		if not do_free:
			other.push_panel_instance(panel, layer)
			assert_eq(
				other.get_top_panel(layer),
				panel
			)
			other.pop_panel(layer)
	other.dispose()
	await get_tree().process_frame


func test_one_binding_can_hold_two_pages_across_reopened_navigation() -> void:
	var layer: int = GFUIUtility.Layer.POPUP
	var first: Control = Control.new()
	var second: Control = Control.new()
	var released: GFAsyncCompletion = GFAsyncCompletion.new()
	for page: Control in [first, second]:
		_ui_utility.push_panel_instance(page, layer)
		GFUIUtility.retain_panel_for_presentation(page, released)
		_ui_utility.pop_panel(layer, false)
		_ui_utility.push_panel_instance(page, layer)
		_ui_utility.pop_panel(layer)
	assert_true(first.is_inside_tree())
	assert_true(second.is_inside_tree())
	assert_true(released.succeed())
	assert_true(first.is_queued_for_deletion())
	assert_true(second.is_queued_for_deletion())
	await get_tree().process_frame


func test_reopening_panel_preserves_its_bindings_until_the_last_user_returns() -> void:
	var panel: Control = Control.new()
	var layer: int = GFUIUtility.Layer.POPUP
	_ui_utility.push_panel_instance(panel, layer)
	var exits: Array[bool] = []
	var _connected: int = panel.tree_exited.connect(
		func() -> void:
			exits.append(true)
	)
	var first: GFAsyncCompletion = GFAsyncCompletion.new()
	var last: GFAsyncCompletion = GFAsyncCompletion.new()
	GFUIUtility.retain_panel_for_presentation(panel, first)
	GFUIUtility.retain_panel_for_presentation(panel, first)
	GFUIUtility.retain_panel_for_presentation(panel, last)
	_ui_utility.pop_panel(layer, false)
	_ui_utility.push_panel_instance(panel, layer)
	assert_eq(
		_ui_utility.get_top_panel(layer),
		panel
	)
	assert_true(panel.is_inside_tree())
	assert_true(first.succeed())
	assert_eq(
		exits.size(),
		0
	)
	_ui_utility.pop_panel(layer)
	assert_false(panel.is_queued_for_deletion())
	assert_true(last.succeed())
	assert_eq(
		exits.size(),
		1
	)
	assert_true(panel.is_queued_for_deletion())
	await get_tree().process_frame
	assert_false(is_instance_valid(panel))


func test_layer_creation() -> void:
	var hud_layer: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.HUD)
	var popup_layer: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)

	assert_not_null(hud_layer, "HUD 层应正确创建。")
	assert_not_null(popup_layer, "POPUP 层应正确创建。")
	assert_eq(
		hud_layer.get_parent().get_parent(),
		get_tree().root,
		"全局显示 host 应挂载到 SceneTree.root，CanvasLayer 由该 host 拥有。"
	)
	assert_eq(
		hud_layer.layer,
		50,
		"HUD 层的基础 layer 应为 50。"
	)
	assert_eq(
		popup_layer.layer,
		60,
		"POPUP 层的基础 layer 应为 60。"
	)


func test_local_ui_host_keeps_panel_controller_in_source_context() -> void:
	var context: LocalUIContext = LocalUIContext.new()
	add_child(context)
	var architecture: GFArchitecture = await context.wait_until_ready()
	var panel: Control = Control.new()
	var controller: GFController = GFController.new()
	panel.add_child(controller)
	context.ui.push_panel_instance(panel)
	assert_same(
		controller.get_architecture(),
		architecture
	)
	assert_true(context.is_ancestor_of(context.ui.get_layer_root(GFUIUtility.Layer.POPUP)))
	var result: GFContextCloseResult = await context.close_async()
	assert_true(result.is_closed())
	assert_null(context.ui.get_layer_root(GFUIUtility.Layer.POPUP))
	context.queue_free()
	await get_tree().process_frame


func test_local_architecture_rejects_ui_without_source_context_configuration() -> void:
	var local_architecture: GFArchitecture = GFArchitecture.new()
	var local_ui: GFUIUtility = GFUIUtility.new()
	assert_true(await local_architecture.register_utility_instance(local_ui))
	assert_false(await local_architecture.init())
	assert_push_error("A local GFUIUtility requires configure_host(source_context) before initialization.")
	assert_null(local_ui.get_layer_root(GFUIUtility.Layer.POPUP))
	local_architecture.dispose()
	await get_tree().process_frame


func test_host_configuration_rejects_detached_mount() -> void:
	var context: GFNodeContext = GFNodeContext.new()
	add_child(context)
	var detached_mount: Node = Node.new()
	var ui: GFUIUtility = GFUIUtility.new()
	assert_false(ui.configure_host(context, detached_mount))
	ui.dispose()
	detached_mount.free()
	context.free()


func test_dispose_during_host_tree_entry_cancels_initialization_and_allows_reinit() -> void:
	await _assert_ui_creation_dispose_stays_stopped(false)


func test_dispose_during_first_layer_tree_entry_cannot_publish_stale_layer() -> void:
	await _assert_ui_creation_dispose_stays_stopped(true)


func _assert_ui_creation_dispose_stays_stopped(dispose_on_canvas: bool) -> void:
	var mount: Node = Node.new()
	add_child(mount)
	var context: GFNodeContext = GFNodeContext.new()
	add_child(context)
	var _source_architecture: GFArchitecture = await context.wait_until_ready()
	var ui: GFUIUtility = GFUIUtility.new()
	assert_true(ui.configure_host(context, mount))
	var disposals: Array[int] = [0]
	var on_layer_entered: Callable = func(child: Node) -> void:
		if child is CanvasLayer and disposals[0] == 0:
			disposals[0] += 1
			ui.dispose()
	var on_host_entered: Callable = func(child: Node) -> void:
		if child.name != &"GFUIHost":
			return
		if dispose_on_canvas:
			var _layer_connected: Error = child.child_entered_tree.connect(on_layer_entered) as Error
		elif disposals[0] == 0:
			disposals[0] += 1
			ui.dispose()
	var _host_connected: Error = mount.child_entered_tree.connect(on_host_entered) as Error

	ui.init()
	mount.child_entered_tree.disconnect(on_host_entered)
	assert_eq(
		disposals[0],
		1
	)
	assert_null(ui.get_layer_root(GFUIUtility.Layer.HUD))
	assert_null(ui.get_layer_root(GFUIUtility.Layer.POPUP))
	var panel: Control = Control.new()
	ui.push_panel_instance(panel)
	assert_push_warning("[GFUIUtility][ui_utility.push_after_destruction] The current UI manager was destroyed; panel push ignored.")
	assert_eq(
		ui.get_stack_count(),
		0
	)
	assert_null(panel.get_parent())
	panel.free()
	await get_tree().process_frame
	assert_eq(
		mount.get_child_count(),
		0,
		"取消的 host 不得留在显示树中。"
	)

	ui.init()
	assert_not_null(ui.get_layer_root(GFUIUtility.Layer.HUD))
	assert_not_null(ui.get_layer_root(GFUIUtility.Layer.POPUP))
	ui.dispose()
	context.queue_free()
	mount.queue_free()
	await get_tree().process_frame


func test_mount_exit_before_ui_initialization_fails_context() -> void:
	await _assert_invalidated_mount_fails_initialization(false)


func test_mount_free_before_ui_initialization_fails_context() -> void:
	await _assert_invalidated_mount_fails_initialization(true)


func _assert_invalidated_mount_fails_initialization(free_mount: bool) -> void:
	var mount: Node = Node.new()
	add_child(mount)
	var context: LocalUIContext = LocalUIContext.new()
	context.auto_init = false
	context.mount = mount
	add_child(context)
	assert_true(context.host_configured)
	var architecture: GFArchitecture = context.get_architecture()
	if free_mount:
		mount.free()
	else:
		remove_child(mount)
	var initialized: GFArchitecture = await context.initialize_context()
	assert_null(initialized)
	assert_false(architecture.is_inited())
	assert_true(context.is_context_failed())
	assert_null(context.ui.get_layer_root(GFUIUtility.Layer.POPUP))
	assert_push_error("The configured UI mount parent is unavailable.")
	assert_push_warning("[GFNodeContext][node_context.failed] Context failed.\nThe configured UI mount parent is unavailable.")
	context.free()
	if not free_mount:
		mount.free()
	await get_tree().process_frame


func test_install_cleanup_reentry_does_not_close_new_ui_generation() -> void:
	var context: ReenteringInstallUIContext = ReenteringInstallUIContext.new()
	var closed_architectures: Array[GFArchitecture] = []
	var _connected: Error = context.context_closing.connect(
		func() -> void:
			closed_architectures.append(context.get_architecture())
	) as Error
	add_child(context)
	var old_architecture: GFArchitecture = context.get_architecture()
	var result: GFContextCloseResult = await context.close_async()
	assert_true(result.is_closed())
	assert_false(result.is_drained())
	assert_eq(context.install_count, 2)
	assert_true(context.is_context_ready())
	assert_not_same(
		context.get_architecture(),
		old_architecture
	)
	assert_eq(
		closed_architectures,
		[old_architecture]
	)
	var panel: Control = Control.new()
	context.ui.push_panel_instance(panel)
	assert_same(
		context.ui.get_top_panel(),
		panel
	)
	context.release_first_install.emit()
	if panel.get_parent() == null:
		panel.free()
	context.free()
	await get_tree().process_frame


func test_portal_ui_in_another_viewport_preserves_scope_and_cancels_pending_panel_on_close() -> void:
	var viewport: SubViewport = SubViewport.new()
	add_child(viewport)
	var context: LocalUIContext = LocalUIContext.new()
	context.mount = viewport
	add_child(context)
	var architecture: GFArchitecture = await context.wait_until_ready()
	var panel: Control = Control.new()
	var controller: GFController = GFController.new()
	panel.add_child(controller)
	context.ui.push_panel_instance(panel)
	assert_same(
		controller.get_architecture(),
		architecture
	)
	assert_same(
		panel.get_viewport(),
		viewport
	)
	var path: String = "res://tests/context_pending_panel.tscn"
	var operation: GFUIPanelAsyncOperation = context.ui.push_panel_async(path)
	assert_true(operation.is_pending())
	var result: GFContextCloseResult = await context.close_async()
	assert_true(result.is_closed())
	var panel_result: GFUIPanelAsyncOperation = await operation.wait_result_async()
	assert_eq(
		panel_result.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	context.assets.resolve(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame
	assert_eq(
		viewport.get_child_count(),
		0
	)
	context.queue_free()
	viewport.queue_free()
	await get_tree().process_frame


func test_inherited_source_failure_cancels_pending_ui_without_disposing_shared_architecture() -> void:
	_arch = GFArchitecture.new()
	var assets: ManualAssetUtility = ManualAssetUtility.new()
	assert_true(await _arch.register_utility_instance(assets))
	await Gf.set_architecture(_arch)
	var replacement: GFArchitecture = GFArchitecture.new()
	assert_true(await replacement.init())
	var parent: SelectableInheritedUIContext = SelectableInheritedUIContext.new()
	parent.selected_architecture = _arch
	add_child(parent)
	var source: GFNodeContext = GFNodeContext.new()
	source.scope_mode = GFNodeContext.ScopeMode.INHERITED
	parent.add_child(source)
	var _source_ready: GFArchitecture = await source.wait_until_ready()
	_ui_utility.dispose()
	_ui_utility = GFUIUtility.new()
	assert_true(
		_ui_utility.configure_host(
			source,
			get_tree().root
		)
	)
	_ui_utility.init()
	var operation: GFUIPanelAsyncOperation = _ui_utility.push_panel_async("res://tests/source_failed_panel.tscn")
	assert_true(operation.is_pending())
	parent.selected_architecture = replacement
	assert_true(source.is_context_failed())
	var result: GFUIPanelAsyncOperation = await operation.wait_result_async()
	assert_eq(
		result.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	assert_false(_arch.is_disposed())
	assert_push_warning("[GFNodeContext][node_context.failed] Context failed.\nInherited architecture identity changed.")
	assert_push_warning("[GFNodeContext][node_context.failed] Context failed.\nSource context failed: Inherited architecture identity changed.")
	parent.queue_free()
	replacement.dispose()
	await get_tree().process_frame


func test_repeated_init_does_not_duplicate_layer_roots() -> void:
	assert_eq(
		GFUIUtility.DEFAULT_LAYER_ID,
		GFUIUtility.Layer.POPUP,
		"公开默认层 ID 应与 POPUP 预置保持一致。"
	)
	var original_root: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)

	_ui_utility.init()

	assert_same(
		_ui_utility.get_layer_root(GFUIUtility.Layer.POPUP),
		original_root,
		"重复 init 不应遗留旧 CanvasLayer 或替换层根。"
	)


func test_custom_layer_definition_creates_independent_overlay_stack() -> void:
	var definition: GFUILayerDefinition = GFUILayerDefinition.new()
	definition.layer_id = 100
	definition.display_name = &"SIDEBAR"
	definition.canvas_layer = 60
	definition.auto_hide_under = false

	assert_true(
		_ui_utility.register_layer(definition),
		"运行时应能注册项目自定义逻辑层。"
	)
	var sidebar_root: CanvasLayer = _ui_utility.get_layer_root(100)
	var chat_panel: Control = Control.new()
	var inventory_panel: Control = Control.new()
	_ui_utility.push_panel_instance(chat_panel, 100)
	_ui_utility.push_panel_instance(inventory_panel, 100)

	assert_not_null(sidebar_root, "自定义层应创建 CanvasLayer 根节点。")
	assert_eq(
		sidebar_root.layer,
		60,
		"逻辑层 ID 不应与 Godot CanvasLayer 排序值耦合。"
	)
	assert_eq(
		sidebar_root.name,
		&"GFUILayer_SIDEBAR",
		"自定义层应使用稳定显示名。"
	)
	assert_eq(
		_ui_utility.get_panel_stack(100),
		[chat_panel, inventory_panel],
		"自定义层应维护独立栈。"
	)
	assert_true(chat_panel.visible, "overlay 层中的下方窗口应保持可见。")
	assert_true(inventory_panel.visible, "overlay 层中的顶部窗口应保持可见。")


func test_panel_hide_under_override_recomputes_complete_stack_visibility() -> void:
	var resident_panel: Control = Control.new()
	var widget_panel: Control = Control.new()
	var modal_panel: Control = Control.new()
	_ui_utility.push_panel_instance(resident_panel, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance_with_options(
		widget_panel,
		GFUIUtility.Layer.POPUP,
		{ "hide_under": false, }
	)

	assert_true(resident_panel.visible, "非遮挡窗口不应隐藏常驻页面。")
	assert_true(widget_panel.visible, "非遮挡窗口自身应保持可见。")

	_ui_utility.push_panel_instance(modal_panel, GFUIUtility.Layer.POPUP)
	assert_false(resident_panel.visible, "默认遮挡面板应隐藏其下所有页面。")
	assert_false(widget_panel.visible, "默认遮挡面板应隐藏其下所有窗口。")
	assert_true(modal_panel.visible, "栈顶遮挡面板应保持可见。")

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)
	assert_true(resident_panel.visible, "弹出遮挡面板后应恢复完整可见性链。")
	assert_true(widget_panel.visible, "弹出遮挡面板后非遮挡窗口应恢复可见。")


func test_layer_operations_preserve_resident_panels_in_other_layers() -> void:
	var resident_panel: Control = Control.new()
	var top_base_panel: Control = Control.new()
	var top_cover_panel: Control = Control.new()
	var top_replacement: Control = Control.new()
	_ui_utility.push_panel_instance(resident_panel, GFUIUtility.Layer.POPUP)
	var resident_parent: Node = resident_panel.get_parent()

	_ui_utility.push_panel_instance(top_base_panel, GFUIUtility.Layer.TOP)
	_ui_utility.push_panel_instance_with_options(
		top_cover_panel,
		GFUIUtility.Layer.TOP,
		{ "hide_under": true, }
	)

	assert_eq(
		resident_panel.get_parent(),
		resident_parent,
		"其他层的 hide_under 不应迁移常驻面板。"
	)
	assert_true(resident_panel.visible, "其他层的 hide_under 不应隐藏常驻面板。")
	assert_eq(
		_ui_utility.get_panel_stack(GFUIUtility.Layer.POPUP),
		[resident_panel],
		"其他层入栈不应改写常驻层栈。"
	)

	_ui_utility.replace_layer_instance(top_replacement, GFUIUtility.Layer.TOP)

	assert_eq(
		resident_panel.get_parent(),
		resident_parent,
		"其他层 replace 不应移除常驻面板。"
	)
	assert_true(resident_panel.visible, "其他层 replace 不应改变常驻面板可见性。")
	assert_eq(
		_ui_utility.get_panel_stack(GFUIUtility.Layer.POPUP),
		[resident_panel],
		"其他层 replace 不应改写常驻层栈。"
	)

	_ui_utility.clear_layer(GFUIUtility.Layer.TOP)

	assert_eq(
		resident_panel.get_parent(),
		resident_parent,
		"其他层 clear 不应移除常驻面板。"
	)
	assert_true(resident_panel.visible, "其他层 clear 不应改变常驻面板可见性。")
	assert_eq(
		_ui_utility.get_panel_stack(GFUIUtility.Layer.POPUP),
		[resident_panel],
		"其他层 clear 不应改写常驻层栈。"
	)


func test_dispose_detaches_layer_roots_immediately() -> void:
	var popup_layer: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)

	_ui_utility.dispose()
	_ui_utility = null

	assert_null(
		popup_layer.get_parent(),
		"dispose 应立即从 SceneTree.root 移除 UI 层级。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(popup_layer),
		"下一帧 UI 层级应完成释放。"
	)


func test_dispose_leaves_layer_roots_attached_during_autoload_tree_exit() -> void:
	var popup_layer: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)
	_GF_AUTOLOAD_SCRIPT.begin_tree_exit_scope()

	_ui_utility.dispose()
	_ui_utility = null

	assert_not_null(
		popup_layer.get_parent(),
		"AutoLoad 退出时不应重入修改 UI 层级的父节点。"
	)

	_GF_AUTOLOAD_SCRIPT.end_tree_exit_scope()
	await get_tree().process_frame
	assert_false(
		is_instance_valid(popup_layer),
		"退出阶段登记 queue_free 后仍应完成释放。"
	)


func test_push_and_pop_panel_instance() -> void:
	var panel1: Control = Control.new()
	var panel2: Control = Control.new()

	_ui_utility.push_panel_instance(panel1, GFUIUtility.Layer.POPUP)
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel1,
		"压入 panel1 后栈顶应为 panel1。"
	)
	assert_eq(
		panel1.get_parent(),
		_ui_utility.get_layer_root(GFUIUtility.Layer.POPUP),
		"panel1 应添加到对应的 CanvasLayer 下。"
	)

	_ui_utility.push_panel_instance(panel2, GFUIUtility.Layer.POPUP)
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel2,
		"压入 panel2 后栈顶应为 panel2。"
	)
	assert_false(panel1.visible, "auto_hide_under 开启时，下层面板应自动隐藏。")
	assert_true(panel2.visible, "新压入的面板应保持可见。")

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP, true)
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel1,
		"弹出 panel2 后栈顶应恢复为 panel1。"
	)
	assert_true(panel1.visible, "弹出顶层后，下层面板应重新可见。")


func test_pop_panel_detaches_freed_panel_immediately() -> void:
	var panel: Control = Control.new()
	var popup_layer: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel, GFUIUtility.Layer.POPUP)

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)

	assert_null(
		panel.get_parent(),
		"弹出并释放面板时，应立即从 UI 层级移除。"
	)
	assert_eq(
		popup_layer.get_child_count(),
		0,
		"弹出后 POPUP CanvasLayer 不应继续持有旧面板。"
	)
	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"弹出后栈顶应为空。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(panel),
		"弹出并释放面板后，下一帧实例应被释放。"
	)


func test_pop_panel_without_free_detaches_and_keeps_instance() -> void:
	var panel: Control = Control.new()
	var popup_layer: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel, GFUIUtility.Layer.POPUP)

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP, false)

	assert_null(
		panel.get_parent(),
		"弹出但不释放时，也应立即从 UI 层级移除。"
	)
	assert_eq(
		popup_layer.get_child_count(),
		0,
		"弹出但不释放后 POPUP CanvasLayer 不应继续持有旧面板。"
	)
	assert_true(
		is_instance_valid(panel),
		"do_free 为 false 时，面板实例应交还给调用方复用。"
	)

	panel.free()


func test_panel_signals_and_stack_snapshot() -> void:
	var panel1: Control = Control.new()
	panel1.name = "PanelOne"
	var panel2: Control = Control.new()
	panel2.name = "PanelTwo"
	var opened: Array = []
	var closed: Array = []
	var navigation_tops: Array = []
	var _connect_result_172: Variant = _ui_utility.panel_opened.connect(
		func(panel: Node, _layer: int) -> void:
			opened.append(panel)
	)
	var _connect_result_175: Variant = _ui_utility.panel_closed.connect(
		func(panel: Node, _layer: int) -> void:
			closed.append(panel)
	)
	var _connect_result_178: Variant = _ui_utility.navigation_changed.connect(
		func(_layer: int, top_panel: Node) -> void:
			navigation_tops.append(top_panel)
	)

	_ui_utility.push_panel_instance(panel1, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel2, GFUIUtility.Layer.POPUP)
	var stack: Array[Node] = _ui_utility.get_panel_stack(GFUIUtility.Layer.POPUP)

	assert_eq(
		opened,
		[panel1, panel2],
		"面板入栈应按顺序发出打开信号。"
	)
	assert_eq(
		stack,
		[panel1, panel2],
		"get_panel_stack 应按从底到顶返回副本。"
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		2,
		"栈数量应可查询。"
	)
	assert_true(
		_ui_utility.is_panel_open(panel1),
		"已入栈面板应报告为打开。"
	)

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)

	assert_eq(
		closed,
		[panel2],
		"弹出面板应发出关闭信号。"
	)
	assert_eq(
		_array_node(
			navigation_tops,
			navigation_tops.size() - 1
		),
		panel1,
		"弹出后导航信号应报告新的栈顶。"
	)


func test_modal_panel_options_and_cancel_dismiss() -> void:
	var panel: Control = Control.new()
	var dismissed: Array = []
	var _connect_result_200: Variant = _ui_utility.panel_dismiss_requested.connect(
		func(
			requested_panel: Node,
			layer: int,
			reason: String
		) -> void:
			dismissed.append(
				[
					requested_panel,
					layer,
					reason,
				]
			)
	)

	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{
			"mode": GFUIUtility.PanelMode.MODAL,
			"metadata": { "kind": "settings", },
		}
	)
	assert_true(
		_ui_utility.has_modal_open(GFUIUtility.Layer.POPUP),
		"modal 面板入栈后应可查询。"
	)

	var handled: bool = _ui_utility.request_dismiss_top(GFUIUtility.Layer.POPUP, "cancel")

	assert_true(handled, "modal 面板默认策略应允许取消关闭。")
	assert_eq(
		dismissed,
		[
			[
				panel,
				GFUIUtility.Layer.POPUP,
				"cancel",
			],
		],
		"取消请求应发出信号。"
	)
	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"取消关闭后栈顶应为空。"
	)


func test_panel_options_accept_string_name_keys_and_copy_metadata() -> void:
	var panel: Control = Control.new()
	var source_metadata: Dictionary = {
		"nested": { "value": 1, },
	}

	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{
			&"mode": GFUIUtility.PanelMode.MODAL,
			&"dismiss_on_cancel": "off",
			&"metadata": source_metadata,
		}
	)
	var options: Dictionary = _ui_utility.get_panel_options(panel)
	var options_metadata: Dictionary = GFVariantData.as_dictionary(options["metadata"])
	var options_nested: Dictionary = GFVariantData.as_dictionary(options_metadata["nested"])
	var source_nested: Dictionary = GFVariantData.as_dictionary(source_metadata["nested"])
	options_nested["value"] = 2

	assert_true(
		_ui_utility.is_panel_modal(panel),
		"StringName 选项键应被识别。"
	)
	assert_false(
		GFVariantData.get_option_bool(options, "dismiss_on_cancel"),
		"字符串 off 应按 false 读取。"
	)
	assert_eq(
		GFVariantData.get_option_int(source_nested, "value"),
		1,
		"面板选项 metadata 应复制保存。"
	)


func test_modal_can_refuse_cancel_dismiss() -> void:
	var panel: Control = Control.new()

	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{ "mode": GFUIUtility.PanelMode.MODAL, "dismiss_on_cancel": false, }
	)
	var handled: bool = _ui_utility.request_dismiss_top(GFUIUtility.Layer.POPUP, "cancel")

	assert_false(handled, "禁止取消关闭的 modal 不应被 request_dismiss_top 弹出。")
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel,
		"拒绝取消后面板应仍在栈顶。"
	)


func test_modal_config_has_no_implicit_default_action() -> void:
	var config: GFModalConfig = GFModalConfig.new()
	var action: GFModalAction = GFModalAction.new()

	assert_eq(
		config.get_actions().size(),
		0,
		"空配置不应隐式生成 OK 动作。"
	)
	assert_null(
		config.get_action(&"ok"),
		"未声明的动作不应可解析。"
	)
	assert_eq(
		action.action_id,
		&"",
		"动作 ID 默认应为空。"
	)
	assert_eq(
		action.label,
		"",
		"动作显示文本默认应为空。"
	)
	assert_eq(
		action.result_status,
		GFModalResult.STATUS_DISMISSED,
		"动作默认结果应为 dismissed。"
	)

	config.actions = [action]
	assert_eq(
		config.get_actions().size(),
		0,
		"未显式设置 action_id 的动作不应被面板渲染。"
	)


func test_custom_modal_protocol_returns_result_and_project_closes_panel() -> void:
	var confirm: GFModalAction = GFModalAction.new()
	confirm.action_id = &"confirm"
	confirm.label = "Confirm"
	confirm.result_status = GFModalResult.STATUS_CONFIRMED
	confirm.payload = { "value": 3 }

	var config: GFModalConfig = GFModalConfig.new()
	config.title = "Title"
	config.message = "Message"
	config.actions = [confirm]

	var received: ModalCallbackState = ModalCallbackState.new()
	var panel: SampleModalPanel = SampleModalPanel.new()
	panel.configure(
		config,
		{ "source": "test" }
	)
	var _connect_result_285: Variant = panel.resolved.connect(
		func(callback_result: GFModalResult) -> void:
			received.result = callback_result
			_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)
	)
	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{
			"mode": GFUIUtility.PanelMode.MODAL,
			"dismiss_on_cancel": config.dismiss_on_cancel,
			"focus_on_open": config.auto_focus,
			"restore_focus_on_close": config.restore_focus_on_close,
			"metadata": config.metadata,
		}
	)

	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel,
		"项目 modal 面板应通过 UI 栈打开。"
	)
	assert_true(
		panel.resolve_action(&"confirm"),
		"按动作解析应成功。"
	)

	var received_result: GFModalResult = received.result
	var received_payload: Dictionary = GFVariantData.as_dictionary(received_result.payload)
	var received_context: Dictionary = GFVariantData.as_dictionary(received_result.context)
	assert_not_null(received_result, "结果回调应收到 GFModalResult。")
	assert_eq(
		received_result.status,
		GFModalResult.STATUS_CONFIRMED,
		"结果状态应来自动作配置。"
	)
	assert_eq(
		received_result.action_id,
		&"confirm",
		"结果应记录动作 ID。"
	)
	assert_eq(
		GFVariantData.get_option_int(received_payload, "value"),
		3,
		"结果应保留动作载荷。"
	)
	assert_eq(
		GFVariantData.get_option_string(received_context, "source"),
		"test",
		"结果应保留打开时上下文。"
	)
	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"modal 解析后应从栈中关闭。"
	)


func test_request_dismiss_top_resolves_modal_cancel() -> void:
	var config: GFModalConfig = GFModalConfig.new()
	config.dismiss_on_cancel = true
	var received: ModalCallbackState = ModalCallbackState.new()
	var panel: SampleModalPanel = SampleModalPanel.new()
	panel.configure(config)
	var _connect_result_317: Variant = panel.resolved.connect(
		func(result: GFModalResult) -> void:
			received.status = result.status
			_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)
	)
	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{ "mode": GFUIUtility.PanelMode.MODAL, "dismiss_on_cancel": config.dismiss_on_cancel, }
	)

	var handled: bool = _ui_utility.request_dismiss_top(GFUIUtility.Layer.POPUP, "cancel")

	assert_true(handled, "可取消 modal 应响应 request_dismiss_top。")
	assert_eq(
		received.status,
		GFModalResult.STATUS_CANCELLED,
		"取消请求应产生 cancelled 结果。"
	)
	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"取消后 modal 应关闭。"
	)


func test_keep_focus_inside_top_modal() -> void:
	var outside: Button = Button.new()
	var panel: Control = Control.new()
	var inside: Button = Button.new()
	outside.focus_mode = Control.FOCUS_ALL
	inside.focus_mode = Control.FOCUS_ALL
	add_child(outside)
	panel.add_child(inside)

	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{ "mode": GFUIUtility.PanelMode.MODAL, "focus_on_open": false, }
	)
	outside.grab_focus()
	var corrected: bool = _ui_utility.keep_focus_inside_top_modal(GFUIUtility.Layer.POPUP)

	assert_true(corrected, "焦点落在 modal 外部时应能被拉回 modal 内部。")
	assert_eq(
		get_viewport().gui_get_focus_owner(),
		inside,
		"焦点应移动到 modal 内第一个可聚焦控件。"
	)

	outside.queue_free()


func test_cancelled_panel_mount_does_not_retain_focus_records() -> void:
	_arch = GFArchitecture.new()
	var assets: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(assets)
	await Gf.set_architecture(_arch)
	var outside: Button = Button.new()
	add_child(outside)
	outside.grab_focus()
	assert_same(
		get_viewport().gui_get_focus_owner(),
		outside
	)
	var baseline_count: int = _ui_utility._previous_focus_by_panel_id.size()
	var canvas: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)
	var cancel_mount: Callable = func(_panel: Node) -> void:
		_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)
	var _connected: int = canvas.child_entered_tree.connect(cancel_mount)
	for index: int in range(3):
		var path: String = "res://tests/cancelled_focus_%d.tscn" % index
		var operation: GFUIPanelAsyncOperation = _ui_utility.replace_layer_async_with_options(
			path,
			GFUIUtility.Layer.POPUP,
			{ "restore_focus_on_close": true, "focus_on_open": false }
		)
		assets.resolve(
			path,
			_make_control_scene()
		)
		await get_tree().process_frame
		assert_eq(
			operation.get_status(),
			GFUIUtility.AsyncPanelLoadStatus.CANCELLED
		)
		assert_eq(
			_ui_utility._previous_focus_by_panel_id.size(),
			baseline_count
		)
	canvas.child_entered_tree.disconnect(cancel_mount)
	outside.free()


func test_re_adopted_panel_keeps_new_open_focus_record() -> void:
	_arch = GFArchitecture.new()
	var assets: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(assets)
	await Gf.set_architecture(_arch)
	var old_focus: Button = Button.new()
	var new_focus: Button = Button.new()
	add_child(old_focus)
	add_child(new_focus)
	old_focus.grab_focus()
	var canvas: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)
	var readopt: Callable = func(panel: Node) -> void:
		_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)
		new_focus.grab_focus()
		_ui_utility.push_panel_instance_with_options(
			panel,
			GFUIUtility.Layer.POPUP,
			{ "restore_focus_on_close": true, "focus_on_open": false }
		)
	var _connected: int = canvas.child_entered_tree.connect(readopt, CONNECT_ONE_SHOT)
	var path: String = "res://tests/re_adopted_focus.tscn"
	var operation: GFUIPanelAsyncOperation = _ui_utility.replace_layer_async_with_options(
		path,
		GFUIUtility.Layer.POPUP,
		{ "restore_focus_on_close": true, "focus_on_open": false }
	)
	assets.resolve(
		path,
		_make_control_scene()
	)
	assert_eq(
		operation.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1
	)
	old_focus.grab_focus()
	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)
	assert_same(
		get_viewport().gui_get_focus_owner(),
		new_focus
	)
	assert_eq(
		_ui_utility._previous_focus_by_panel_id.size(),
		0
	)
	old_focus.free()
	new_focus.free()


func test_modal_restores_focus_captured_before_panel_ready() -> void:
	var outside: Button = Button.new()
	outside.focus_mode = Control.FOCUS_ALL
	add_child(outside)
	outside.grab_focus()
	assert_same(
		get_viewport().gui_get_focus_owner(),
		outside
	)

	var panel: ReadyFocusPanel = ReadyFocusPanel.new()
	_ui_utility.push_panel_instance_with_options(
		panel,
		GFUIUtility.Layer.POPUP,
		{
			"mode": GFUIUtility.PanelMode.MODAL,
			"focus_on_open": false,
			"restore_focus_on_close": true,
		}
	)
	assert_same(
		get_viewport().gui_get_focus_owner(),
		panel.focus_button,
		"面板 _ready() 应能同步取得焦点。"
	)

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP, false)
	assert_same(
		get_viewport().gui_get_focus_owner(),
		outside,
		"关闭面板时应恢复其入树前的外部焦点。"
	)
	panel.queue_free()
	outside.queue_free()


func test_pop_modal_restores_focus_after_revealing_hidden_panel() -> void:
	var base_panel: Control = Control.new()
	var base_button: Button = Button.new()
	base_button.focus_mode = Control.FOCUS_ALL
	base_panel.add_child(base_button)
	var modal_panel: Control = Control.new()
	var modal_button: Button = Button.new()
	modal_button.focus_mode = Control.FOCUS_ALL
	modal_panel.add_child(modal_button)

	_ui_utility.push_panel_instance_with_options(
		base_panel,
		GFUIUtility.Layer.POPUP,
		{ "hide_under": false, }
	)
	base_button.grab_focus()
	await get_tree().process_frame
	assert_eq(
		get_viewport().gui_get_focus_owner(),
		base_button,
		"测试前置条件：基础按钮应获得焦点。"
	)

	_ui_utility.push_panel_instance_with_options(
		modal_panel,
		GFUIUtility.Layer.POPUP,
		{
			"mode": GFUIUtility.PanelMode.MODAL,
			"hide_under": true,
			"focus_on_open": true,
			"restore_focus_on_close": true,
		}
	)
	assert_false(base_panel.visible, "modal 打开后基础面板应被隐藏。")
	assert_eq(
		get_viewport().gui_get_focus_owner(),
		modal_button,
		"modal 打开后焦点应进入 modal。"
	)

	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)
	await get_tree().process_frame

	assert_true(base_panel.visible, "modal 关闭后基础面板应恢复可见。")
	assert_eq(
		get_viewport().gui_get_focus_owner(),
		base_button,
		"焦点恢复必须发生在基础面板重新可见之后。"
	)


func test_external_modal_exit_restores_focus_after_revealing_hidden_panel() -> void:
	var base_panel: Control = Control.new()
	var base_button: Button = Button.new()
	base_button.focus_mode = Control.FOCUS_ALL
	base_panel.add_child(base_button)
	var modal_panel: Control = Control.new()
	var modal_button: Button = Button.new()
	modal_button.focus_mode = Control.FOCUS_ALL
	modal_panel.add_child(modal_button)

	_ui_utility.push_panel_instance_with_options(
		base_panel,
		GFUIUtility.Layer.POPUP,
		{ "hide_under": false, }
	)
	base_button.grab_focus()
	await get_tree().process_frame
	_ui_utility.push_panel_instance_with_options(
		modal_panel,
		GFUIUtility.Layer.POPUP,
		{
			"mode": GFUIUtility.PanelMode.MODAL,
			"hide_under": true,
			"focus_on_open": true,
			"restore_focus_on_close": true,
		}
	)
	assert_false(base_panel.visible, "modal 打开后基础面板应被隐藏。")
	assert_eq(
		get_viewport().gui_get_focus_owner(),
		modal_button,
		"modal 打开后焦点应进入 modal。"
	)

	modal_panel.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(base_panel.visible, "外部释放 modal 后基础面板应恢复可见。")
	assert_eq(
		get_viewport().gui_get_focus_owner(),
		base_button,
		"外部 tree exit 后也应恢复基础面板焦点。"
	)


func test_replace_layer_instance_clears_old_stack() -> void:
	var panel1: Control = Control.new()
	var panel2: Control = Control.new()
	var replacement: Control = Control.new()

	_ui_utility.push_panel_instance(panel1, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel2, GFUIUtility.Layer.POPUP)
	_ui_utility.replace_layer_instance(replacement, GFUIUtility.Layer.POPUP)

	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1,
		"替换层级后应只保留新面板。"
	)
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		replacement,
		"替换层级后栈顶应为新面板。"
	)
	assert_null(
		panel1.get_parent(),
		"替换层级后旧底层面板应立即脱离 UI 层级。"
	)
	assert_null(
		panel2.get_parent(),
		"替换层级后旧顶层面板应立即脱离 UI 层级。"
	)
	assert_eq(
		replacement.get_parent(),
		_ui_utility.get_layer_root(GFUIUtility.Layer.POPUP),
		"替换后层级下应只挂载新面板。"
	)


## 回调移除回退目标时必须结束；测试救援限制旧实现的无进展循环。
func test_pop_to_panel_stops_when_close_callback_removes_target() -> void:
	_ui_utility.dispose()
	var bounded: BoundedPopUI = BoundedPopUI.new()
	_ui_utility = bounded
	bounded.init()
	var target: Control = Control.new()
	var top: Control = Control.new()
	bounded.target = target
	bounded.push_panel_instance(target, GFUIUtility.Layer.POPUP)
	bounded.push_panel_instance(top, GFUIUtility.Layer.POPUP)
	var _connected: int = bounded.panel_closed.connect(
		func(panel: Node, layer: int) -> void:
			if panel == top:
				bounded.pop_panel(layer, false)
	)
	var did_pop: bool = bounded.pop_to_panel(
		target,
		GFUIUtility.Layer.POPUP,
		false
	)
	assert_false(did_pop)
	assert_false(bounded.rescued)
	assert_eq(
		bounded.get_stack_count(GFUIUtility.Layer.POPUP),
		0
	)
	if target.get_parent() == null:
		target.free()
	top.free()
	bounded.target = null
	for connection: Dictionary in bounded.panel_closed.get_connections():
		var callback: Callable = connection["callable"]
		bounded.panel_closed.disconnect(callback)


## 加载结束后的关闭回调仍可取消请求；旧候选不得越过该取消挂载。
func test_async_replace_close_callback_cancels_loaded_request() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)
	var old_panel: Control = Control.new()
	_ui_utility.push_panel_instance(old_panel, GFUIUtility.Layer.POPUP)
	var _connected: int = _ui_utility.panel_closed.connect(
		func(panel: Node, layer: int) -> void:
			if panel == old_panel:
				_ui_utility.clear_layer(layer)
	)
	var path: String = "res://tests/reentrant_replace.tscn"
	var operation: GFUIPanelAsyncOperation = _ui_utility.replace_layer_async(path, GFUIUtility.Layer.POPUP)
	asset_util.resolve(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame
	assert_eq(
		operation.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		0
	)


## 从配置回调指定的父节点移出候选时，也允许旧请求被同步取消。
func test_async_replace_tree_exit_cancellation_does_not_mount_candidate() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)
	var external_parent: Node = Node.new()
	add_child(external_parent)
	var _exiting_connected: int = external_parent.child_exiting_tree.connect(
		func(_panel: Node) -> void:
			_ui_utility.clear_layer(GFUIUtility.Layer.POPUP),
		CONNECT_ONE_SHOT
	)
	var candidates: Array[WeakRef] = []
	var configure: Callable = func(panel: Node) -> void:
		candidates.append(weakref(panel))
		external_parent.add_child(panel)
	watch_signals(_ui_utility)
	var path: String = "res://tests/tree_exit_cancelled_panel.tscn"
	var operation: GFUIPanelAsyncOperation = _ui_utility.replace_layer_async(
		path,
		GFUIUtility.Layer.POPUP,
		configure
	)
	asset_util.resolve(
		path,
		_make_control_scene()
	)
	assert_eq(
		operation.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		0
	)
	assert_signal_not_emitted(_ui_utility, "panel_opened")
	await get_tree().process_frame
	assert_true(candidates[0].get_ref() == null)
	external_parent.free()


func test_async_replace_loaded_tree_entry_cancel() -> void:
	await _assert_async_panel_tree_entry_transition(
		true,
		true,
		&"cancel"
	)


func test_async_replace_loaded_tree_entry_readopt() -> void:
	await _assert_async_panel_tree_entry_transition(
		true,
		true,
		&"readopt"
	)


func test_async_replace_loaded_tree_entry_new_request() -> void:
	await _assert_async_panel_tree_entry_transition(
		true,
		true,
		&"new_request"
	)


func test_async_push_loaded_tree_entry_cancel() -> void:
	await _assert_async_panel_tree_entry_transition(
		true,
		false,
		&"cancel"
	)


func test_async_push_loaded_tree_entry_readopt() -> void:
	await _assert_async_panel_tree_entry_transition(
		true,
		false,
		&"readopt"
	)


func test_async_push_loaded_tree_entry_new_request() -> void:
	await _assert_async_panel_tree_entry_transition(
		true,
		false,
		&"new_request"
	)


func test_async_replace_fallback_tree_entry_cancel() -> void:
	await _assert_async_panel_tree_entry_transition(
		false,
		true,
		&"cancel"
	)


func test_async_replace_fallback_tree_entry_readopt() -> void:
	await _assert_async_panel_tree_entry_transition(
		false,
		true,
		&"readopt"
	)


func test_async_replace_fallback_tree_entry_new_request() -> void:
	await _assert_async_panel_tree_entry_transition(
		false,
		true,
		&"new_request"
	)


func test_async_push_fallback_tree_entry_cancel() -> void:
	await _assert_async_panel_tree_entry_transition(
		false,
		false,
		&"cancel"
	)


func test_async_push_fallback_tree_entry_readopt() -> void:
	await _assert_async_panel_tree_entry_transition(
		false,
		false,
		&"readopt"
	)


func test_async_push_fallback_tree_entry_new_request() -> void:
	await _assert_async_panel_tree_entry_transition(
		false,
		false,
		&"new_request"
	)


## 相同挂载边界覆盖加载路径、导航类型和取消回调后的新身份。
func _assert_async_panel_tree_entry_transition(
	use_asset: bool,
	replace: bool,
	outcome: StringName
) -> void:
	var asset_util: ManualAssetUtility = null
	if use_asset:
		_arch = GFArchitecture.new()
		asset_util = ManualAssetUtility.new()
		await _arch.register_utility_instance(asset_util)
		await Gf.set_architecture(_arch)
	var candidates: Array[WeakRef] = []
	var replacements: Array[GFUIPanelAsyncOperation] = []
	var canvas: CanvasLayer = _ui_utility.get_layer_root(GFUIUtility.Layer.POPUP)
	var changed: Array[bool] = [false]
	var entered_callback: Callable = func(panel: Node) -> void:
		if changed[0]:
			return
		changed[0] = true
		candidates.append(weakref(panel))
		_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)
		if outcome == &"readopt":
			_ui_utility.push_panel_instance(panel, GFUIUtility.Layer.POPUP)
		elif outcome == &"new_request":
			replacements.append(_start_tree_entry_operation(replace))
	var _entered_connected: int = canvas.child_entered_tree.connect(entered_callback)
	watch_signals(_ui_utility)
	var operation: GFUIPanelAsyncOperation = _start_tree_entry_operation(replace)
	if use_asset:
		asset_util.resolve(
			_PANEL_SCENE_PATH,
			_make_control_scene()
		)
	else:
		assert_push_warning("[GFUIUtility][ui_utility.asset_utility_missing] GFAssetUtility is not registered; falling back to synchronous loading.")
		if outcome == &"new_request":
			assert_push_warning("[GFUIUtility][ui_utility.asset_utility_missing] GFAssetUtility is not registered; falling back to synchronous loading.")
	canvas.child_entered_tree.disconnect(entered_callback)
	assert_eq(
		operation.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	if outcome == &"new_request" and use_asset:
		assert_eq(
			_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
			0
		)
		assert_true(replacements[0].is_pending())
		asset_util.resolve(
			_PANEL_SCENE_PATH,
			_make_control_scene()
		)
	await get_tree().process_frame
	assert_eq(
		candidates.size(),
		1
	)
	if outcome == &"cancel":
		assert_eq(
			_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
			0
		)
		assert_signal_not_emitted(_ui_utility, "panel_opened")
		assert_true(candidates[0].get_ref() == null)
	else:
		assert_eq(
			_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
			1
		)
		assert_signal_emit_count(
			_ui_utility,
			"panel_opened",
			1
		)
		if outcome == &"readopt":
			var readopted: Variant = candidates[0].get_ref()
			assert_true(readopted is Node)
			if readopted is Node:
				var readopted_panel: Node = readopted
				assert_same(
					_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
					readopted_panel
				)
		else:
			assert_eq(
				replacements[0].get_status(),
				GFUIUtility.AsyncPanelLoadStatus.OPENED
			)
			assert_true(candidates[0].get_ref() == null)


func _start_tree_entry_operation(replace: bool) -> GFUIPanelAsyncOperation:
	if replace:
		return _ui_utility.replace_layer_async(_PANEL_SCENE_PATH, GFUIUtility.Layer.POPUP)
	return _ui_utility.push_panel_async(_PANEL_SCENE_PATH, GFUIUtility.Layer.POPUP)


func test_pop_to_panel_returns_to_existing_panel() -> void:
	var panel1: Control = Control.new()
	var panel2: Control = Control.new()
	var panel3: Control = Control.new()

	_ui_utility.push_panel_instance(panel1, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel2, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel3, GFUIUtility.Layer.POPUP)

	var did_pop: bool = _ui_utility.pop_to_panel(panel1, GFUIUtility.Layer.POPUP)

	assert_true(did_pop, "目标面板存在时应成功回退。")
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel1,
		"回退后目标面板应成为栈顶。"
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1,
		"目标面板上方的面板都应被弹出。"
	)


func test_config_callback_reentrant_push_does_not_register_panel_twice() -> void:
	var panel: Control = Control.new()
	watch_signals(_ui_utility)
	_ui_utility.push_panel_instance(
		panel,
		GFUIUtility.Layer.POPUP,
		func(instance: Node) -> void:
			_ui_utility.push_panel_instance(instance, GFUIUtility.Layer.POPUP)
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1
	)
	assert_signal_emit_count(
		_ui_utility,
		"panel_opened",
		1
	)


func test_push_panel_instance_rejects_duplicate_instance() -> void:
	var panel: Control = Control.new()

	_ui_utility.push_panel_instance(panel, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel, GFUIUtility.Layer.POPUP)

	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel,
		"重复压入后栈顶仍应是原面板。"
	)
	assert_eq(
		_panel_stack(GFUIUtility.Layer.POPUP).size(),
		1,
		"同一面板实例不应重复进入栈。"
	)
	assert_push_warning("[GFUIUtility][ui_utility.panel_already_stacked] The panel instance is already in the UI stack; duplicate push ignored.")


func test_push_panel_instance_reparents_external_node() -> void:
	var external_parent: Node = Node.new()
	add_child(external_parent)
	var panel: Control = Control.new()
	external_parent.add_child(panel)
	watch_signals(_ui_utility)

	_ui_utility.push_panel_instance(panel, GFUIUtility.Layer.POPUP)

	assert_eq(
		panel.get_parent(),
		_ui_utility.get_layer_root(GFUIUtility.Layer.POPUP),
		"已挂载面板应迁移到目标 CanvasLayer。"
	)
	assert_false(
		external_parent.get_children().has(panel),
		"迁移后原父节点不应继续持有面板。"
	)
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel,
		"迁移入栈后面板仍应是栈顶。"
	)
	assert_true(
		_ui_utility.is_panel_open(panel, GFUIUtility.Layer.POPUP),
		"迁移入栈不应被 tree_exited 误判为关闭。"
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1,
		"迁移入栈后 UI 栈应保留面板。"
	)
	assert_signal_not_emitted(
		_ui_utility,
		"panel_closed",
		"迁移父节点不应发出关闭信号。"
	)

	external_parent.queue_free()


func test_push_panel_instance_applies_config_callback() -> void:
	var panel: Control = Control.new()

	_ui_utility.push_panel_instance(
		panel,
		GFUIUtility.Layer.POPUP,
		func(instance: Node) -> void:
			instance.name = "ConfiguredPanel"
	)

	assert_eq(
		panel.name,
		"ConfiguredPanel",
		"已实例化面板入栈前应执行配置回调。"
	)
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel,
		"配置后的面板应正常入栈。"
	)


func test_external_free_of_top_panel_prunes_stack_and_reveals_under_panel() -> void:
	var panel1: Control = Control.new()
	var panel2: Control = Control.new()

	_ui_utility.push_panel_instance(panel1, GFUIUtility.Layer.POPUP)
	_ui_utility.push_panel_instance(panel2, GFUIUtility.Layer.POPUP)
	assert_false(panel1.visible, "顶层面板存在时，下层面板应隐藏。")

	panel2.queue_free()
	await get_tree().process_frame

	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel1,
		"外部释放顶层面板后，栈顶应回到下层面板。"
	)
	assert_true(panel1.visible, "外部释放顶层面板后，下层面板应重新可见。")


func test_stale_freed_panel_reference_is_pruned_without_cast_error() -> void:
	var stale_panel: Control = Control.new()
	var stack: Array = _panel_stack(GFUIUtility.Layer.POPUP)
	stack.append(stale_panel)
	stale_panel.free()

	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"已释放面板引用应被清出 UI 栈。"
	)
	assert_eq(
		stack.size(),
		0,
		"清理后 UI 栈不应保留已释放面板引用。"
	)


func test_config_callback_destroying_panel_restores_hidden_panel() -> void:
	var panel1: Control = Control.new()
	var panel2: Control = Control.new()

	_ui_utility.push_panel_instance(panel1, GFUIUtility.Layer.POPUP)
	var added: bool = _ui_utility._add_panel_instance(
		panel2,
		GFUIUtility.Layer.POPUP,
		func(panel: Node) -> void:
			panel.free()
	)

	assert_false(added, "config_callback 销毁面板时，本次入栈应取消。")
	assert_push_warning("[GFUIUtility][ui_utility.panel_destroyed_by_callback] config_callback destroyed the panel instance; this push was cancelled.")
	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		panel1,
		"取消入栈后栈顶应保持原面板。"
	)
	assert_true(panel1.visible, "取消入栈后原本被隐藏的面板应恢复可见。")


func test_panel_opened_queue_free_rolls_back_options_and_emits_closed_once() -> void:
	var under_panel: Control = Control.new()
	_ui_utility.push_panel_instance(under_panel, GFUIUtility.Layer.POPUP)
	var panel: Control = Control.new()
	var panel_id: int = panel.get_instance_id()
	var closed_panel_ids: Array[int] = []
	var navigation_tops: Array[Node] = []
	var _opened_connection: Error = (
		_ui_utility.panel_opened.connect(
			func(opened_panel: Node, _layer: int) -> void:
				opened_panel.queue_free(),
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
	)
	var _closed_connection: Error = (
		_ui_utility.panel_closed.connect(
			func(closed_panel: Node, _layer: int) -> void:
				closed_panel_ids.append(closed_panel.get_instance_id()),
		) as Error
	)
	var _navigation_connection: Error = (
		_ui_utility.navigation_changed.connect(
			func(_layer: int, top_panel: Node) -> void:
				navigation_tops.append(top_panel),
		) as Error
	)

	var added: bool = _ui_utility._add_panel_instance(
		panel,
		GFUIUtility.Layer.POPUP,
		Callable(),
		{
			"metadata": { "source": "review_regression" },
		}
	)

	assert_false(added, "观察者已排队释放的面板不得提交为成功入栈。")
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1
	)
	assert_same(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		under_panel
	)
	assert_false(
		_ui_utility.is_panel_open(panel),
		"已排队释放的面板不得被报告为 open。"
	)
	assert_false(
		_ui_utility._panel_options.has(panel_id),
		"结构回滚必须清理面板策略快照。"
	)
	assert_eq(
		closed_panel_ids,
		[panel_id],
		"已发出 opened 的面板必须获得唯一配对 closed。"
	)
	assert_eq(
		navigation_tops,
		[under_panel],
		"回滚后应只报告一次最终有效栈顶。"
	)
	await get_tree().process_frame
	assert_eq(
		closed_panel_ids.size(),
		1,
		"后到 tree_exited 不得重复发出 closed。"
	)
	assert_eq(
		navigation_tops.size(),
		1,
		"后到 tree_exited 不得重复发出导航变更。"
	)


func test_clear_layer() -> void:
	var p1: Control = Control.new()
	var p2: Control = Control.new()

	_ui_utility.push_panel_instance(p1, GFUIUtility.Layer.TOP)
	_ui_utility.push_panel_instance(p2, GFUIUtility.Layer.TOP)

	_ui_utility.clear_layer(GFUIUtility.Layer.TOP)
	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.TOP),
		"清空层后不应再有顶部面板。"
	)
	assert_null(
		p1.get_parent(),
		"清空层级应立即移除旧面板。"
	)
	assert_null(
		p2.get_parent(),
		"清空层级应立即移除所有旧面板。"
	)
	assert_eq(
		_ui_utility.get_layer_root(GFUIUtility.Layer.TOP).get_child_count(),
		0,
		"清空层级后 CanvasLayer 不应继续持有旧面板。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(p1),
		"clear_layer 后原面板应被 queue_free。"
	)
	assert_false(
		is_instance_valid(p2),
		"clear_layer 后所有面板都应被释放。"
	)


func test_push_panel_async_ignores_late_callback_after_dispose() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var scene: PackedScene = _make_control_scene()
	var _disposed_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async("res://tests/pending_async_panel.tscn", GFUIUtility.Layer.POPUP)
	_ui_utility.dispose()

	asset_util.resolve("res://tests/pending_async_panel.tscn", scene)
	await get_tree().process_frame

	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"销毁后的异步回调不应再把面板压入栈。"
	)


func test_asset_scope_release_panel_free_finishes_request() -> void:
	await _assert_panel_scope_release_reentry(&"free", GFUIUtility.AsyncPanelLoadStatus.FAILED)


func test_asset_scope_release_layer_clear_cancels_request() -> void:
	await _assert_panel_scope_release_reentry(&"clear", GFUIUtility.AsyncPanelLoadStatus.CANCELLED)


func test_asset_scope_release_ui_dispose_cancels_request() -> void:
	await _assert_panel_scope_release_reentry(&"dispose", GFUIUtility.AsyncPanelLoadStatus.CANCELLED)


func _assert_panel_scope_release_reentry(action: StringName, expected_status: int) -> void:
	_arch = GFArchitecture.new()
	var assets: ManualAssetUtility = ManualAssetUtility.new()
	assert_true(await _arch.register_utility_instance(assets))
	await Gf.set_architecture(_arch)
	var path: String = "res://tests/scope_release_panel.tscn"
	var completed: Array[GFUIPanelAsyncOperation] = []
	var telemetry: Array[int] = []
	var on_release: Callable = func(_path: String, _remaining: int) -> void:
		match action:
			&"free":
				_ui_utility.get_top_panel().free()
			&"clear":
				_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)
			&"dispose":
				_ui_utility.dispose()
	var _release_connected: Error = assets.asset_handle_released.connect(on_release, CONNECT_ONE_SHOT) as Error
	var _telemetry_connected: Error = _ui_utility.panel_async_load_finished.connect(
		func(
			_path: String,
			_layer: int,
			_operation: StringName,
			status: int,
			_panel: Node
		) -> void:
			telemetry.append(status)
	) as Error
	var operation: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(
		path,
		GFUIUtility.Layer.POPUP,
		Callable(),
		func(result: GFUIPanelAsyncOperation) -> void:
			completed.append(result)
	)
	assets.resolve(
		path,
		_make_control_scene()
	)
	assert_true(operation.is_completed())
	assert_eq(
		completed,
		[operation]
	)
	assert_eq(
		operation.get_status(),
		expected_status
	)
	assert_eq(
		telemetry,
		[expected_status]
	)
	assert_null(operation.get_panel())
	assert_false(_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, path))
	assert_eq(
		assets.get_asset_reference_count(path),
		0
	)
	if operation.is_completed():
		assert_same(
			await operation.wait_result_async(),
			operation
		)
	await get_tree().process_frame


func test_panel_async_operation_rejects_invalid_terminal_payloads() -> void:
	var operation: GFUIPanelAsyncOperation = GFUIPanelAsyncOperation.new()
	assert_true(
		operation.configure_for_framework(
			1,
			"res://tests/panel.tscn",
			3,
			&"push"
		)
	)
	assert_false(
		operation.complete_for_framework(99, null),
		"未知终态不得完成句柄。"
	)
	assert_false(
		operation.complete_for_framework(GFUIUtility.AsyncPanelLoadStatus.OPENED, null),
		"OPENED 必须携带有效面板。"
	)
	assert_true(
		operation.is_pending(),
		"非法终态输入不得污染 pending 句柄。"
	)

	var ignored_panel: Node = Node.new()
	assert_true(
		operation.complete_for_framework(GFUIUtility.AsyncPanelLoadStatus.FAILED, ignored_panel),
		"合法失败终态应完成句柄。"
	)
	assert_null(
		operation.get_panel(),
		"失败与取消终态不得保留面板引用。"
	)
	ignored_panel.free()


func test_push_panel_async_reports_pending_load_lifecycle() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/pending_async_panel.tscn"
	var started: Array = []
	var finished: Array = []
	var _connect_result_509: Variant = _ui_utility.panel_async_load_started.connect(
		func(
			load_path: String,
			layer: int,
			operation: StringName
		) -> void:
			started.append(
				[
					load_path,
					layer,
					operation,
				]
			)
	)
	var _connect_result_512: Variant = _ui_utility.panel_async_load_finished.connect(
		func(
			load_path: String,
			layer: int,
			operation: StringName,
			status: int,
			panel: Node
		) -> void:
			finished.append(
				[
					load_path,
					layer,
					operation,
					status,
					panel,
				]
			)
	)

	var operation_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(path, GFUIUtility.Layer.POPUP)

	assert_not_null(operation_handle, "有效异步请求应返回类型化句柄。")
	assert_true(
		operation_handle.is_pending(),
		"资源返回前句柄应保持 pending。"
	)
	assert_false(
		operation_handle.is_completed(),
		"pending 句柄不应已有终态。"
	)
	assert_eq(
		operation_handle.get_serial(),
		1,
		"句柄应冻结 UI 分配的请求序号。"
	)
	assert_eq(
		operation_handle.get_path(),
		path,
		"句柄应冻结场景路径。"
	)
	assert_eq(
		operation_handle.get_layer(),
		GFUIUtility.Layer.POPUP,
		"句柄应冻结目标层级。"
	)
	assert_eq(
		operation_handle.get_operation(),
		GFUIPanelAsyncOperation.OPERATION_PUSH
	)
	assert_eq(
		operation_handle.get_status(),
		GFUIPanelAsyncOperation.STATUS_PENDING
	)
	assert_true(
		_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, path),
		"异步加载期间应暴露 pending 状态。"
	)
	var pending_requests: Array[Dictionary] = _ui_utility.get_pending_async_panel_requests(GFUIUtility.Layer.POPUP)
	assert_eq(
		pending_requests.size(),
		1,
		"pending 快照应包含当前请求。"
	)
	assert_same(
		_ui_panel_async_operation(pending_requests[0].get("operation_handle")),
		operation_handle,
		"pending 快照应保留同一类型化请求身份。"
	)
	assert_eq(
		started,
		[
			[
				path,
				GFUIUtility.Layer.POPUP,
				&"push",
			],
		],
		"异步请求开始时应发出开始信号。"
	)

	asset_util.resolve(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame

	assert_false(
		_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, path),
		"资源返回后 pending 状态应清理。"
	)
	assert_eq(
		finished.size(),
		1,
		"异步请求结束时应发出结束信号。"
	)
	var opened_event: Array = _array_item_as_array(finished, 0)
	assert_eq(
		_array_int(opened_event, 3),
		GFUIUtility.AsyncPanelLoadStatus.OPENED,
		"成功入栈应报告 OPENED。"
	)
	assert_not_null(
		_array_node(opened_event, 4),
		"成功状态应携带已打开面板。"
	)
	assert_true(
		operation_handle.is_completed(),
		"资源返回后句柄应进入终态。"
	)
	assert_eq(
		operation_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.OPENED
	)
	assert_same(
		operation_handle.get_panel(),
		_array_node(opened_event, 4)
	)

	_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)
	await get_tree().process_frame
	assert_null(
		operation_handle.get_panel(),
		"句柄弱引用不应延长已关闭面板的生命周期。"
	)


func test_push_panel_async_fails_when_panel_opened_listener_frees_panel() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/freed_during_panel_opened.tscn"
	var finished: Array = []
	var completed_handles: Array[GFUIPanelAsyncOperation] = []
	var navigation_tops: Array = []
	var _opened_connection: Error = (
		_ui_utility.panel_opened.connect(
			func(panel: Node, _layer: int) -> void:
				panel.free(),
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
	)
	var _finished_connection: Error = (
		_ui_utility.panel_async_load_finished.connect(
			func(
				load_path: String,
				layer: int,
				operation: StringName,
				status: int,
				panel: Node
			) -> void:
				finished.append(
					[
						load_path,
						layer,
						operation,
						status,
						panel,
					]
				),
		) as Error
	)
	var _navigation_connection: Error = (
		_ui_utility.navigation_changed.connect(
			func(_layer: int, top_panel: Node) -> void:
				navigation_tops.append(top_panel),
		) as Error
	)

	var operation_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(
		path,
		GFUIUtility.Layer.POPUP,
		Callable(),
		func(completed_handle: GFUIPanelAsyncOperation) -> void:
			completed_handles.append(completed_handle)
	)
	asset_util.resolve(
		path,
		_make_control_scene()
	)

	assert_true(
		operation_handle.is_completed(),
		"监听器释放面板后句柄仍必须进入终态。"
	)
	assert_eq(
		operation_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.FAILED,
		"已被同步释放的面板不能作为 OPENED 结果。"
	)
	assert_null(
		operation_handle.get_panel(),
		"失败终态不得保留已释放面板。"
	)
	assert_eq(
		completed_handles,
		[operation_handle],
		"句柄应且仅应发出一次失败终态。"
	)
	assert_false(_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, path))
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		0
	)
	assert_eq(
		finished.size(),
		1,
		"异步 telemetry 应收到唯一失败终态。"
	)
	var failed_event: Array = _array_item_as_array(finished, 0)
	assert_eq(
		_array_int(failed_event, 3),
		GFUIUtility.AsyncPanelLoadStatus.FAILED
	)
	assert_true(
		_array_value(failed_event, 4) == null,
		"失败 telemetry 不得携带无效面板。"
	)
	assert_eq(
		navigation_tops,
		[null],
		"同步释放路径应只报告一次最终空栈导航。"
	)


func test_loaded_sync_push_preserves_panel_reopened_during_focus() -> void:
	await _assert_loaded_panel_survives_focus_reopen(false, false)


func test_loaded_sync_replace_preserves_panel_reopened_during_focus() -> void:
	await _assert_loaded_panel_survives_focus_reopen(false, true)


func test_loaded_async_push_preserves_panel_reopened_during_focus() -> void:
	await _assert_loaded_panel_survives_focus_reopen(true, false)


func test_loaded_async_replace_preserves_panel_reopened_during_focus() -> void:
	await _assert_loaded_panel_survives_focus_reopen(true, true)


func test_push_panel_async_sync_fallback_prebinds_callback_before_telemetry() -> void:
	var events: Array[StringName] = []
	var state: Dictionary = {}
	var _finished_connection: Error = (
		_ui_utility.panel_async_load_finished.connect(
			func(
				_path: String,
				_layer: int,
				_operation: StringName,
				_status: int,
				_panel: Node
			) -> void:
				events.append(&"telemetry"),
		) as Error
	)

	var first_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(
		_PANEL_SCENE_PATH,
		GFUIUtility.Layer.POPUP,
		Callable(),
		func(completed_handle: GFUIPanelAsyncOperation) -> void:
			events.append(&"first_handle")
			state["first_callback_handle"] = completed_handle
			state["second_handle"] = _ui_utility.push_panel_async(
				_PANEL_SCENE_PATH,
				GFUIUtility.Layer.POPUP,
				Callable(),
				func(_second_completed_handle: GFUIPanelAsyncOperation) -> void:
					events.append(&"second_handle")
			)
	)
	assert_push_warning("[GFUIUtility][ui_utility.asset_utility_missing] GFAssetUtility is not registered; falling back to synchronous loading.")
	assert_push_warning("[GFUIUtility][ui_utility.asset_utility_missing] GFAssetUtility is not registered; falling back to synchronous loading.")

	var second_handle: GFUIPanelAsyncOperation = _ui_panel_async_operation(state.get("second_handle"))
	assert_not_null(first_handle, "同步 fallback 也应返回句柄。")
	assert_not_null(second_handle, "终态回调应能立即提交同键新请求。")
	assert_not_same(
		second_handle,
		first_handle,
		"同键重入必须得到独立的新句柄。"
	)
	assert_same(
		_ui_panel_async_operation(state.get("first_callback_handle")),
		first_handle,
		"预绑定回调应收到即将返回的同一句柄。"
	)
	assert_true(first_handle.is_completed())
	assert_true(second_handle.is_completed())
	assert_eq(
		first_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.OPENED
	)
	assert_eq(
		second_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.OPENED
	)
	assert_ne(
		first_handle.get_panel(),
		second_handle.get_panel(),
		"两个句柄不得串用成功面板。"
	)
	assert_eq(
		events,
		[
			&"first_handle",
			&"second_handle",
			&"telemetry",
			&"telemetry",
		],
		"句柄回调必须先于各自 telemetry，且嵌套请求应保持独立顺序。"
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		2
	)


func test_async_completion_callback_can_reenter_same_key_without_handle_crosstalk() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/reentrant_async_panel.tscn"
	var first_completions: Array[GFUIPanelAsyncOperation] = []
	var second_completions: Array[GFUIPanelAsyncOperation] = []
	var state: Dictionary = {}
	var first_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(
		path,
		GFUIUtility.Layer.POPUP,
		Callable(),
		func(completed_handle: GFUIPanelAsyncOperation) -> void:
			first_completions.append(completed_handle)
			state["second_handle"] = _ui_utility.push_panel_async(
				path,
				GFUIUtility.Layer.POPUP,
				Callable(),
				func(second_completed_handle: GFUIPanelAsyncOperation) -> void:
					second_completions.append(second_completed_handle)
			)
	)

	asset_util.resolve(
		path,
		_make_control_scene()
	)
	var second_handle: GFUIPanelAsyncOperation = _ui_panel_async_operation(state.get("second_handle"))
	assert_not_null(second_handle, "首个终态回调应能提交同键新请求。")
	assert_not_same(
		second_handle,
		first_handle,
		"新请求不能复用已完成句柄。"
	)
	assert_true(first_handle.is_completed())
	assert_true(
		second_handle.is_pending(),
		"新请求应独立等待第二次资源结果。"
	)
	assert_eq(
		first_completions,
		[first_handle]
	)
	assert_true(second_completions.is_empty())

	asset_util.resolve(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame

	assert_true(second_handle.is_completed())
	assert_eq(
		second_completions,
		[second_handle]
	)
	assert_eq(
		first_completions.size(),
		1,
		"第二个终态不得回流到首个句柄。"
	)
	assert_ne(
		first_handle.get_panel(),
		second_handle.get_panel(),
		"两个请求必须保留各自面板弱引用。"
	)
	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		2
	)


func test_request_serial_survives_dispose_reinit_and_rejects_old_callback_collision() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/reinitialized_async_panel.tscn"
	var old_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(path, GFUIUtility.Layer.POPUP)
	_ui_utility.dispose()
	assert_true(
		old_handle.is_completed(),
		"dispose 应立即终止旧请求。"
	)
	assert_eq(
		old_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)

	_ui_utility.init()
	var new_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(path, GFUIUtility.Layer.POPUP)
	assert_true(
		new_handle.get_serial() > old_handle.get_serial(),
		"重新初始化不得复用请求序号。"
	)

	asset_util.resolve_next(
		path,
		_make_control_scene()
	)
	assert_true(
		new_handle.is_pending(),
		"旧生命周期的迟到回调不得命中新请求身份。"
	)
	assert_null(_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP))

	asset_util.resolve_next(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame

	assert_true(new_handle.is_completed())
	assert_eq(
		new_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.OPENED
	)
	assert_same(
		new_handle.get_panel(),
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP)
	)
	assert_eq(
		old_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)


func test_replace_layer_async_returns_typed_operation_handle() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/pending_replace_panel.tscn"
	var operation_handle: GFUIPanelAsyncOperation = _ui_utility.replace_layer_async(path, GFUIUtility.Layer.TOP)
	assert_not_null(operation_handle)
	assert_true(operation_handle.is_pending())
	assert_eq(
		operation_handle.get_operation(),
		GFUIPanelAsyncOperation.OPERATION_REPLACE
	)
	assert_eq(
		operation_handle.get_path(),
		path
	)
	assert_eq(
		operation_handle.get_layer(),
		GFUIUtility.Layer.TOP
	)

	asset_util.resolve(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame

	assert_true(operation_handle.is_completed())
	assert_eq(
		operation_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.OPENED
	)
	assert_same(
		operation_handle.get_panel(),
		_ui_utility.get_top_panel(GFUIUtility.Layer.TOP)
	)


func test_pending_async_panel_cancel_clears_state_and_reports_finished() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/pending_async_panel.tscn"
	var finished: Array = []
	var completed_handles: Array[GFUIPanelAsyncOperation] = []
	var _connect_result_545: Variant = _ui_utility.panel_async_load_finished.connect(
		func(
			load_path: String,
			layer: int,
			operation: StringName,
			status: int,
			panel: Node
		) -> void:
			finished.append(
				[
					load_path,
					layer,
					operation,
					status,
					panel,
				]
			)
	)

	var operation_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(
		path,
		GFUIUtility.Layer.POPUP,
		Callable(),
		func(completed_handle: GFUIPanelAsyncOperation) -> void:
			completed_handles.append(completed_handle)
	)
	_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)

	assert_not_null(operation_handle)
	assert_true(
		operation_handle.is_completed(),
		"清层应同步完成对应句柄。"
	)
	assert_eq(
		operation_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	assert_null(
		operation_handle.get_panel(),
		"取消终态不应携带面板。"
	)
	assert_eq(
		completed_handles,
		[operation_handle],
		"句柄应只发出当前请求的取消终态。"
	)
	assert_false(
		_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, path),
		"清层应立即清理 pending 状态。"
	)
	assert_eq(
		finished.size(),
		1,
		"取消异步请求应发出结束信号。"
	)
	var cancelled_event: Array = _array_item_as_array(finished, 0)
	assert_eq(
		_array_int(cancelled_event, 3),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED,
		"清层取消应报告 CANCELLED。"
	)
	assert_true(
		_array_value(cancelled_event, 4) == null,
		"取消状态不应携带面板。"
	)

	asset_util.resolve(
		path,
		_make_control_scene()
	)
	await get_tree().process_frame

	assert_eq(
		finished.size(),
		1,
		"迟到资源回调不应重复发出结束信号。"
	)
	assert_eq(
		completed_handles.size(),
		1,
		"迟到资源回调不应重复完成句柄。"
	)
	assert_eq(
		operation_handle.get_status(),
		GFUIUtility.AsyncPanelLoadStatus.CANCELLED
	)
	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"取消后的迟到异步回调不应打开面板。"
	)


func test_push_panel_async_reports_failed_when_resource_is_not_scene() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var path: String = "res://tests/invalid_async_panel.tscn"
	var finished: Array = []
	var _connect_result_578: Variant = _ui_utility.panel_async_load_finished.connect(
		func(
			load_path: String,
			layer: int,
			operation: StringName,
			status: int,
			panel: Node
		) -> void:
			finished.append(
				[
					load_path,
					layer,
					operation,
					status,
					panel,
				]
			)
	)

	var _failed_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(path, GFUIUtility.Layer.POPUP)
	asset_util.resolve(
		path,
		Resource.new()
	)
	await get_tree().process_frame

	assert_false(
		_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, path),
		"加载失败后 pending 状态应清理。"
	)
	assert_eq(
		finished.size(),
		1,
		"加载失败也应发出结束信号。"
	)
	var failed_event: Array = _array_item_as_array(finished, 0)
	assert_eq(
		_array_int(failed_event, 3),
		GFUIUtility.AsyncPanelLoadStatus.FAILED,
		"非 PackedScene 资源应报告 FAILED。"
	)
	assert_true(
		_array_value(failed_event, 4) == null,
		"失败状态不应携带面板。"
	)
	assert_push_error("[GFUIUtility][ui_utility.panel_instantiation_failed] Cannot instantiate panel scene: %s." % path)
	assert_push_warning("[GFAssetUtility][asset_utility.handle_cached_type_mismatch] Cannot acquire_handle: cached resource type does not match type_hint: %s (PackedScene)." % path)


func test_push_panel_async_ignores_late_callback_after_layer_clear() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var scene: PackedScene = _make_control_scene()
	var _cleared_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async("res://tests/pending_async_panel.tscn", GFUIUtility.Layer.POPUP)
	_ui_utility.clear_layer(GFUIUtility.Layer.POPUP)

	asset_util.resolve("res://tests/pending_async_panel.tscn", scene)
	await get_tree().process_frame

	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"清空层级后的迟到异步回调不应重新压入旧面板。"
	)


func test_push_panel_async_ignores_late_callback_after_pop_cancel() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var scene: PackedScene = _make_control_scene()
	var _popped_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async("res://tests/pending_async_panel.tscn", GFUIUtility.Layer.POPUP)
	_ui_utility.pop_panel(GFUIUtility.Layer.POPUP)

	asset_util.resolve("res://tests/pending_async_panel.tscn", scene)
	await get_tree().process_frame

	assert_null(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		"pop 取消后的迟到异步回调不应重新压入旧面板。"
	)


func test_duplicate_pending_push_panel_async_is_coalesced() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var scene: PackedScene = _make_control_scene()
	var first_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async("res://tests/pending_async_panel.tscn", GFUIUtility.Layer.POPUP)
	var second_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async("res://tests/pending_async_panel.tscn", GFUIUtility.Layer.POPUP)
	assert_same(
		second_handle,
		first_handle,
		"合流请求应共享同一类型化句柄。"
	)

	asset_util.resolve("res://tests/pending_async_panel.tscn", scene)
	await get_tree().process_frame

	assert_eq(
		_ui_utility.get_stack_count(GFUIUtility.Layer.POPUP),
		1,
		"同层同路径的重复异步 push 应只创建一个面板。"
	)


func test_later_async_push_cancels_older_replace_intent() -> void:
	_arch = GFArchitecture.new()
	var asset_util: ManualAssetUtility = ManualAssetUtility.new()
	await _arch.register_utility_instance(asset_util)
	await Gf.set_architecture(_arch)

	var replace_path: String = "res://tests/older_replace_panel.tscn"
	var push_path: String = "res://tests/newer_push_panel.tscn"
	var _replace_handle: GFUIPanelAsyncOperation = _ui_utility.replace_layer_async(replace_path, GFUIUtility.Layer.POPUP)
	var _push_handle: GFUIPanelAsyncOperation = _ui_utility.push_panel_async(push_path, GFUIUtility.Layer.POPUP)

	assert_false(
		_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, replace_path),
		"后发 push 应立即终止同层旧 replace，避免迟到 replace 清空新状态。"
	)
	asset_util.resolve(
		push_path,
		_make_control_scene()
	)
	await get_tree().process_frame
	var pushed_panel: Node = _ui_utility.get_top_panel(GFUIUtility.Layer.POPUP)
	assert_not_null(pushed_panel, "后发 push 应正常打开。")

	asset_util.resolve(
		replace_path,
		_make_control_scene()
	)
	await get_tree().process_frame

	assert_eq(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		pushed_panel,
		"旧 replace 的迟到回调不得覆盖后发 push。"
	)


func _panel_stack(layer: int) -> Array:
	var stack_value: Variant = _ui_utility._panel_stacks[layer]
	if stack_value is Array:
		var stack: Array = stack_value
		return stack
	return []


func _array_value(values: Array, index: int) -> Variant:
	if index < 0 or index >= values.size():
		return null
	return values[index]


func _array_item_as_array(values: Array, index: int) -> Array:
	return GFVariantData.as_array(_array_value(values, index))


func _array_int(values: Array, index: int) -> int:
	return GFVariantData.to_int(_array_value(values, index))


func _array_node(values: Array, index: int) -> Node:
	var value: Variant = _array_value(values, index)
	if value is Node:
		return value
	return null


func _ui_panel_async_operation(value: Variant) -> GFUIPanelAsyncOperation:
	if value is GFUIPanelAsyncOperation:
		var operation_handle: GFUIPanelAsyncOperation = value
		return operation_handle
	return null


func _assert_loaded_panel_survives_focus_reopen(use_async: bool, replace: bool) -> void:
	var asset_util: ManualAssetUtility = null
	if use_async:
		_arch = GFArchitecture.new()
		asset_util = ManualAssetUtility.new()
		await _arch.register_utility_instance(asset_util)
		await Gf.set_architecture(_arch)
	var reopened_panels: Array[Node] = []
	var opened_panels: Array[Node] = []
	var record_opened: Callable = func(panel: Node, _layer: int) -> void:
		opened_panels.append(panel)
	var _opened_connected: int = _ui_utility.panel_opened.connect(record_opened)
	var configure: Callable = func(panel: Node) -> void:
		var button_node: Node = panel.get_node("Button")
		assert_true(
			button_node is Button,
			"复用加载 fixture 的原生 Button。"
		)
		if not button_node is Button:
			return
		var button: Button = button_node
		var reopen: Callable = func() -> void:
			_ui_utility.pop_panel(GFUIUtility.Layer.POPUP, false)
			_ui_utility.push_panel_instance_with_options(
				panel,
				GFUIUtility.Layer.POPUP,
				{ "mode": GFUIUtility.PanelMode.MODAL, "focus_on_open": false, }
			)
			reopened_panels.append(panel)
		var _focus_connected: int = button.focus_entered.connect(reopen, CONNECT_ONE_SHOT)
	var options: Dictionary = { "mode": GFUIUtility.PanelMode.MODAL, "focus_on_open": true }
	if use_async:
		var operation: GFUIPanelAsyncOperation
		if replace:
			operation = _ui_utility.replace_layer_async_with_options(
				_PANEL_SCENE_PATH,
				GFUIUtility.Layer.POPUP,
				options,
				configure
			)
		else:
			operation = _ui_utility.push_panel_async_with_options(
				_PANEL_SCENE_PATH,
				GFUIUtility.Layer.POPUP,
				options,
				configure
			)
		assert_true(operation.is_pending())
		asset_util.resolve(
			_PANEL_SCENE_PATH,
			load(_PANEL_SCENE_PATH)
		)
		assert_true(operation.is_completed())
		assert_eq(
			operation.get_status(),
			GFUIUtility.AsyncPanelLoadStatus.CANCELLED,
			"显式 pop 按原合同取消旧请求，重开不得把旧句柄改报 OPENED。"
		)
		assert_null(operation.get_panel())
		assert_false(_ui_utility.has_pending_async_panel(GFUIUtility.Layer.POPUP, _PANEL_SCENE_PATH))
	else:
		var result: Node
		if replace:
			result = _ui_utility.replace_layer_with_options(
				_PANEL_SCENE_PATH,
				GFUIUtility.Layer.POPUP,
				options,
				configure
			)
		else:
			result = _ui_utility.push_panel_with_options(
				_PANEL_SCENE_PATH,
				GFUIUtility.Layer.POPUP,
				options,
				configure
			)
		assert_null(result, "旧打开操作应失败，不得把重开后的生命周期作为旧结果返回。")
	assert_eq(
		reopened_panels.size(),
		1
	)
	assert_eq(
		opened_panels,
		reopened_panels,
		"焦点回调重开后，只应公布新生命周期的一次打开。"
	)
	if reopened_panels.size() != 1:
		_ui_utility.panel_opened.disconnect(record_opened)
		return
	var reopened: Node = reopened_panels[0]
	assert_true(is_instance_valid(reopened))
	assert_false(
		reopened.is_queued_for_deletion(),
		"旧加载入口不能释放回调已重新入栈的同一实例。"
	)
	assert_same(
		_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
		reopened
	)
	await get_tree().process_frame
	assert_true(
		is_instance_valid(reopened),
		"新生命周期的面板应跨帧存活。"
	)
	if is_instance_valid(reopened):
		assert_true(_ui_utility.is_panel_open(reopened))
		assert_same(
			_ui_utility.get_top_panel(GFUIUtility.Layer.POPUP),
			reopened
		)
	_ui_utility.panel_opened.disconnect(record_opened)


func _make_control_scene() -> PackedScene:
	var control: Control = Control.new()
	var scene: PackedScene = PackedScene.new()
	var _pack_result_658: Variant = scene.pack(control)
	control.free()
	return scene
