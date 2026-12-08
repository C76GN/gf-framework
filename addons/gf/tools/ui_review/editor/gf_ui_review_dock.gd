@tool

# 比较项目磁盘场景在多组窗口、语言和缩放下的实际画面。运行状态仅属于当前打开的工具实例。
extends VBoxContainer


# --- 常量 ---

## 原生工作区按钮、焦点和尺寸约定。
## [br]
## @api private
const _WORKSPACE_UI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")

## 独立批次进程入口。
## [br]
## @api private
const _COORDINATOR: String = "res://addons/gf/tools/ui_review/editor/gf_ui_review_coordinator.gd"

## 负责一组真实游戏窗口设置的工作进程。
## [br]
## @api private
const _WORKER: String = "res://addons/gf/tools/ui_review/editor/gf_ui_review_worker.gd"


# --- 私有变量 ---

## 项目显式提供的真实页面样例。
## [br]
## @api private
var _fixture: EditorResourcePicker

## 决定现有结果归属的场景路径。
## [br]
## @api private
var _target_path: String = ""

## 当前目标的保存确认，重新选择场景或关闭窗口时撤销。
## [br]
## @api private
var _save_confirmation: ConfirmationDialog = null

## 项目样例状态标识。
## [br]
## @api private
var _state: LineEdit

## 待运行的窗口尺寸。
## [br]
## @api private
var _sizes: LineEdit

## 待运行的语言。
## [br]
## @api private
var _locales: LineEdit

## 待运行的缩放百分比。
## [br]
## @api private
var _scales: LineEdit

## 统一采样时刻，以秒计。
## [br]
## @api private
var _time: SpinBox

## 本地文件与采样状态反馈。
## [br]
## @api private
var _status: Label

## 本次运行结果缩略图。
## [br]
## @api private
var _images: HFlowContainer

## 可垂直滚动的表单与结果区域。
## [br]
## @api private
var _body: VBoxContainer

## 打开此次采样的输出目录。
## [br]
## @api private
var _open_folder: Button

## 当前调度进程及唯一输出目录。
## [br]
## @api private
var _pid: int = -1

## 本次采样隔离目录。
## [br]
## @api private
var _folder: String = ""


# --- Godot 生命周期方法 ---

func _ready() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "ReviewScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	add_child(scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_body)
	var heading: Label = Label.new()
	heading.text = GFEditorText.text("ui_review.choose_a_saved_scene_each_combination_runs_in")
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(heading)
	_fixture = EditorResourcePicker.new()
	_fixture.base_type = "PackedScene"
	_fixture.tooltip_text = GFEditorText.text("ui_review.project_scene_with_sample_state")
	_body.add_child(_fixture)
	var _changed: Error = _fixture.resource_changed.connect(_on_target_changed) as Error
	var _visibility: Error = get_window().visibility_changed.connect(_on_window_visibility_changed) as Error
	_state = _field(
		GFEditorText.text("ui_review.sample_state"),
		""
	)
	_sizes = _field(
		GFEditorText.text("ui_review.window_size"),
		"1280x720,960x540,1470x630,540x810"
	)
	_locales = _field(
		GFEditorText.text("ui_review.language"),
		"zh,en"
	)
	_scales = _field(
		GFEditorText.text("ui_review.ui_scale"),
		"85,100,125"
	)
	var time_row: HBoxContainer = HBoxContainer.new()
	_body.add_child(time_row)
	var caption: Label = Label.new()
	caption.text = GFEditorText.text("ui_review.capture_time_seconds")
	time_row.add_child(caption)
	_time = SpinBox.new()
	_time.max_value = 60.0
	_time.step = 0.01
	time_row.add_child(_time)
	var commands: HFlowContainer = HFlowContainer.new()
	_body.add_child(commands)
	commands.add_child(
		_WORKSPACE_UI.make_button(
			GFEditorText.text("ui_review.run_comparison"),
			"",
			_compare
		)
	)
	commands.add_child(
		_WORKSPACE_UI.make_button(
			GFEditorText.text("ui_review.stop_capture"),
			"",
			_stop
		)
	)
	commands.add_child(
		_WORKSPACE_UI.make_button(
			GFEditorText.text("ui_review.preview_selected_scene_live"),
			"",
			_compare.bind(true)
		)
	)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(_status)
	_open_folder = _WORKSPACE_UI.make_button(
		GFEditorText.text("ui_review.open_folder"),
		"",
		_show_results
	)
	_open_folder.disabled = true
	commands.add_child(_open_folder)
	_images = HFlowContainer.new()
	_images.name = "ReviewResults"
	_body.add_child(_images)
	set_process(false)


func _process(_delta: float) -> void:
	var path: String = _folder.path_join("report.json")
	if not FileAccess.file_exists(path):
		if _pid > 0 and not OS.is_process_running(_pid):
			_status.text = GFEditorText.text("ui_review.the_comparison_process_exited_early_see_the_logs") + _folder
			_pid = -1
			_fixture.editable = true
			set_process(false)
		return
	set_process(false)
	_pid = -1
	if is_instance_valid(_fixture):
		_fixture.editable = true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		_status.text = GFEditorText.text("ui_review.could_not_read_comparison_result") + path
		return
	var report: Dictionary = parsed
	var results: Array = report.results
	var message: String = GFEditorText.report_field(
		"ui_review",
		report,
		"message"
	)
	for result: Dictionary in results:
		if result.has("error"):
			message = (
				"%s  %s"
				% [
					message,
					GFEditorText.report_field(
						"ui_review",
						result,
						"error"
					),
				]
			).strip_edges()
			break
	if report.get("interactive", false):
		_status.text = (
			"%s  %s"
			% [GFEditorText.text("ui_review.live_preview_ended") if message.is_empty() else message, _folder]
		)
		return
	var success: int = 0
	var solid: bool = true
	for result: Dictionary in results:
		if result.has("image"):
			var case_index: int = result.index
			var image_name: String = result.image
			var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(_folder.path_join("case_%03d.json" % case_index)))
			var image: Image = Image.load_from_file(_folder.path_join(image_name))
			if (
				image != null
				and not image.is_empty()
				and metadata is Dictionary
			):
				var tile: VBoxContainer = VBoxContainer.new()
				_images.add_child(tile)
				var title: Label = Label.new()
				title.text = (
					"%d×%d · %s · %d%%"
					% [
						metadata.case.width,
						metadata.case.height,
						metadata.case.locale,
						metadata.case.scale,
					]
				)
				tile.add_child(title)
				var preview: TextureButton = TextureButton.new()
				var factor: float = minf(
					200.0 / image.get_width(),
					140.0 / image.get_height()
				)
				image.resize(
					maxi(
						1,
						roundi(image.get_width() * factor)
					),
					maxi(
						1,
						roundi(image.get_height() * factor)
					),
					Image.INTERPOLATE_BILINEAR
				)
				if solid:
					var reference: Image = Image.create_empty(
						image.get_width(),
						image.get_height(),
						false,
						image.get_format()
					)
					reference.fill(image.get_pixel(0, 0))
					solid = reference.get_data() == image.get_data()
				preview.texture_normal = ImageTexture.create_from_image(image)
				preview.ignore_texture_size = true
				preview.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
				preview.custom_minimum_size = Vector2(200, 112)
				preview.focus_mode = Control.FOCUS_ALL
				preview.tooltip_text = GFEditorText.text("ui_review.open_original") % title.text
				var _pressed: Error = preview.pressed.connect(
					_open_original.bind(
						_folder.path_join(image_name),
						title.text
					)
				) as Error
				tile.add_child(preview)
				success += 1
	_status.text = (
		GFEditorText.text("ui_review.captured_combinations")
		% [
			success,
			results.size(),
			message,
			_folder,
		]
	)
	if solid and success > 0:
		_status.text += "\n" + GFEditorText.text("ui_review.solid")


func _exit_tree() -> void:
	_cancel_save_confirmation()
	_stop()


# --- 框架内部方法 ---

## 从用户右键的场景打开对照参数；确认前不会启动采样。
## [br]
## @api framework_internal
## [br]
## @layer tools/ui_review
## [br]
## @param action_id: compare 对照选中的场景。
## [br]
## @param paths: 单个已保存的场景资源路径。
## [br]
## @return: 目标是否已被窗口接受。
## [br]
## @schema return: Dictionary，含 ok 和 message。
func receive_workspace_resources(action_id: String, paths: PackedStringArray) -> Dictionary:
	if (
		action_id == "compare"
		and paths.size() == 1
		and is_instance_valid(_fixture)
		and _pid <= 0
	):
		var scene: PackedScene = ResourceLoader.load(
			paths[0],
			"PackedScene"
		) as PackedScene
		if scene != null:
			_on_target_changed(scene)
			_fixture.edited_resource = scene
			return { "ok": true, "message": paths[0] }
	return { "ok": false, "message": GFEditorText.text("ui_review.ui_comparison_is_not_ready") }


## 从工作区任务进入场景选择，采样由用户启动。
## [br]
## @api framework_internal
## [br]
## @param action_id: 页面任务名。
## [br]
## @return: 任务入口状态。
## [br]
## @schema return: Dictionary，包含 ok、status 和 message。
func run_workspace_task(action_id: String) -> Dictionary:
	if action_id != "compare" or not is_node_ready():
		return {
			"ok": false,
			"status": "unavailable",
			"message": GFEditorText.text("ui_review.ui_comparison_is_not_ready"),
		}
	_state.grab_focus()
	return {
		"ok": true,
		"status": "opened",
		"message": GFEditorText.text("ui_review.scene_ui_comparison_opened"),
	}


# --- 私有/辅助方法 ---

## 用操作系统文件管理器显示已生成的原始 PNG 和采样元数据。
## [br]
## @api private
func _show_results() -> void:
	if DirAccess.dir_exists_absolute(_folder):
		var error: Error = OS.shell_show_in_file_manager(_folder)
		if error != OK:
			_status.text = error_string(error)


## 从磁盘解码原始 PNG。窗口关闭后释放全分辨率纹理。
## [br]
## @api private
func _open_original(path: String, caption: String) -> void:
	var image: Image = Image.load_from_file(path)
	if image == null or image.is_empty():
		_status.text = GFEditorText.text("ui_review.could_not_read_comparison_result") + path
		return
	var dialog: AcceptDialog = AcceptDialog.new()
	dialog.name = "ReviewOriginal"
	dialog.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	dialog.title = caption
	dialog.exclusive = false
	var layout: VBoxContainer = VBoxContainer.new()
	dialog.add_child(layout)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var preview: TextureRect = TextureRect.new()
	preview.name = "OriginalPixels"
	preview.texture = ImageTexture.create_from_image(image)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var original_size: Vector2 = Vector2(image.get_size())
	var actual_size: CheckButton = CheckButton.new()
	actual_size.name = "OriginalSize"
	actual_size.text = GFEditorText.text("ui_review.actual_size")
	var _toggled: Error = actual_size.toggled.connect(
		func(enabled: bool) -> void:
			preview.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED if enabled else TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			preview.custom_minimum_size = original_size if enabled else Vector2.ZERO
	) as Error
	layout.add_child(actual_size)
	layout.add_child(scroll)
	scroll.add_child(preview)
	_images.add_child(dialog)
	var _closed: Error = dialog.visibility_changed.connect(
		func() -> void:
			if not dialog.visible:
				dialog.queue_free()
	) as Error
	dialog.popup_centered_clamped(
		Vector2i(960, 680),
		0.9
	)


## 为每种配置维度提供独立的可编辑输入。
## [br]
## @api private
func _field(title: String, value: String) -> LineEdit:
	var row: HBoxContainer = HBoxContainer.new()
	_body.add_child(row)
	var label: Label = Label.new()
	label.text = title
	row.add_child(label)
	var field: LineEdit = LineEdit.new()
	field.text = value
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	return field


## 将有效维度展开为有限、可重复的采样列表。
## [br]
## @api private
func _cases() -> Array[Dictionary]:
	var cases: Array[Dictionary] = []
	for item: String in _sizes.text.split(",", false):
		var dims: PackedStringArray = item.strip_edges().to_lower().replace("×", "x").split("x")
		if (
			dims.size() != 2
			or not dims[0].is_valid_int()
			or not dims[1].is_valid_int()
		):
			return []
		var width: int = dims[0].to_int()
		var height: int = dims[1].to_int()
		if (
			width < 32
			or width > 8192
			or height < 32
			or height > 8192
		):
			return []
		for locale: String in _locales.text.split(",", false):
			for percent: String in _scales.text.split(",", false):
				var value: String = percent.strip_edges()
				if (
					locale.strip_edges().is_empty()
					or not value.is_valid_int()
					or value.to_int() < 25
					or value.to_int() > 400
					or cases.size() >= 128
				):
					return []
				cases.append(
					{
						"width": width,
						"height": height,
						"locale": locale.strip_edges(),
						"scale": value.to_int(),
						"state": _state.text,
						"seconds": _time.value,
						"seed": 1,
					}
				)
	return cases


## 用独立目录启动无项目依赖的调度进程，保留追踪此次运行所需的 PID。
## [br]
## @api private
func _launch(
	scene: String,
	cases: Array[Dictionary],
	interactive: bool
) -> void:
	var cache: String = EditorInterface.get_editor_paths().get_cache_dir()
	_folder = cache.path_join("gf-ui-review").path_join(
		"%d-%d"
		% [OS.get_process_id(), Time.get_ticks_usec()]
	)
	var bootstrap: String = _folder.path_join("bootstrap")
	if DirAccess.make_dir_recursive_absolute(bootstrap) != OK:
		_status.text = GFEditorText.text("ui_review.could_not_create_the_comparison_directory")
		return
	var config: FileAccess = FileAccess.open(
		bootstrap.path_join("project.godot"),
		FileAccess.WRITE
	)
	if config == null:
		_status.text = GFEditorText.text("ui_review.could_not_create_the_isolated_project_file")
		return
	if not config.store_string("config_version=5\n"):
		_status.text = GFEditorText.text("ui_review.could_not_write_the_isolated_project_file")
		return
	config.close()
	var job: Dictionary = {
		"interactive": interactive,
		"cases": cases,
		"scene": scene,
		"project": ProjectSettings.globalize_path("res://"),
		"private_dir": _folder.path_join("private"),
		"worker": _WORKER,
	}
	var path: String = _folder.path_join("job.json")
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_status.text = GFEditorText.text("ui_review.could_not_open_the_capture_configuration_for_writing")
		return
	if not file.store_string(JSON.stringify(job)):
		_status.text = GFEditorText.text("ui_review.could_not_write_the_capture_configuration")
		return
	file.close()
	_open_folder.disabled = false
	_pid = OS.create_instance(
		PackedStringArray(
			[
				"--headless",
				"--path",
				bootstrap,
				"--log-file",
				_folder.path_join("coordinator.log"),
				"--script",
				ProjectSettings.globalize_path(_COORDINATOR),
				"--",
				path,
			]
		)
	)
	if _pid <= 0:
		_status.text = GFEditorText.text("ui_review.could_not_start_the_isolated_capture_process")
		return
	_fixture.editable = false
	_status.text = GFEditorText.text("ui_review.capturing_combinations") % cases.size()
	set_process(true)


## 仅对由用户选择且已保存的项目场景运行采样。
## [br]
## @api private
func _compare(interactive: bool = false) -> void:
	if _pid > 0:
		return
	var cases: Array[Dictionary] = _cases()
	if (
		_fixture.edited_resource == null
		or _fixture.edited_resource.resource_path.is_empty()
		or cases.is_empty()
	):
		_status.text = GFEditorText.text("ui_review.select_a_saved_scene_and_check_the_window")
		return
	var path: String = _fixture.edited_resource.resource_path
	if EditorInterface.get_unsaved_scenes().has(path):
		_confirm_save(
			path,
			cases,
			interactive
		)
	else:
		_start_capture(
			path,
			cases,
			interactive
		)


## 确认只保存被对照的场景；用户切换目标或关闭窗口时不启动采样。
## [br]
## @api private
func _confirm_save(
	path: String,
	cases: Array[Dictionary],
	interactive: bool
) -> void:
	_cancel_save_confirmation()
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	_save_confirmation = dialog
	dialog.dialog_hide_on_ok = false
	dialog.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	dialog.dialog_text = GFEditorText.text("ui_review.save_prompt") % path
	dialog.ok_button_text = GFEditorText.text("ui_review.save_compare")
	add_child(dialog)
	var _confirmed: Error = dialog.confirmed.connect(
		func() -> void:
			if dialog != _save_confirmation or not is_visible_in_tree():
				return
			_cancel_save_confirmation()
			if _fixture.edited_resource == null or _fixture.edited_resource.resource_path != path:
				return
			EditorInterface.open_scene_from_path(path)
			var root: Node = EditorInterface.get_edited_scene_root()
			if (
				root != null
				and root.scene_file_path == path
				and EditorInterface.save_scene() == OK
			):
				_start_capture(
					path,
					cases,
					interactive
				)
			else:
				_status.text = GFEditorText.text("ui_review.save_failed") % path
	) as Error
	var _closed: Error = dialog.visibility_changed.connect(
		func() -> void:
			if not dialog.visible and dialog == _save_confirmation:
				_cancel_save_confirmation()
	) as Error
	dialog.popup_centered()


## 先撤销确认回调，再释放弹窗；迟到的信号无法启动采样。
## [br]
## @api private
func _cancel_save_confirmation() -> void:
	var dialog: ConfirmationDialog = _save_confirmation
	_save_confirmation = null
	if is_instance_valid(dialog):
		dialog.hide()
		dialog.queue_free()


## 用确定的路径和参数快照启动批次。
## [br]
## @api private
func _start_capture(
	path: String,
	cases: Array[Dictionary],
	interactive: bool
) -> void:
	if _pid > 0:
		return
	_clear_results()
	if interactive:
		cases = [cases[0]]
	_launch(
		path,
		cases,
		interactive
	)


## 放弃上一次采样的展示，磁盘结果仍可由原路径访问。
## [br]
## @api private
func _clear_results() -> void:
	for child: Node in _images.get_children():
		if child is Window:
			var preview_window: Window = child
			preview_window.hide()
		_images.remove_child(child)
		child.queue_free()
	_open_folder.disabled = true
	_folder = ""
	_status.text = ""


## 调度进程读取标志后回收自己拥有的游戏进程。
## [br]
## @api private
func _stop() -> void:
	if _pid > 0 and not _folder.is_empty():
		var file: FileAccess = FileAccess.open(
			_folder.path_join("cancel"),
			FileAccess.WRITE
		)
		if file != null:
			file.close()


# --- 信号处理函数 ---

## 改换目标时撤下旧的图片、目录和待确认的保存操作。
## [br]
## @api private
func _on_target_changed(resource: Resource) -> void:
	var path: String = resource.resource_path if resource != null else ""
	if path != _target_path:
		_target_path = path
		_cancel_save_confirmation()
		_clear_results()


## 隐藏工具时撤销待确认操作。
## [br]
## @api private
func _on_window_visibility_changed() -> void:
	if not get_window().visible:
		_cancel_save_confirmation()
