@tool

## GFStorageViewerDock: 开发期本地存档查看面板。
##
## 用 GFStorageCodec 解码本地存档字节，便于编辑器内排查存档内容与完整性状态。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 3.17.0
class_name GFStorageViewerDock
extends VBoxContainer


# --- 常量 ---

## GFStorageCodec 的 JSON 格式编号。
## [br]
## @api private
const _SAVE_VIEWER_FORMAT_JSON: int = 0

## GFStorageCodec 的二进制格式编号。
## [br]
## @api private
const _SAVE_VIEWER_FORMAT_BINARY: int = 1

## 标签行中固定显示宽度的最小值。
## [br]
## @api private
const _SAVE_VIEWER_LABEL_WIDTH: float = 72.0

## 提供存档查看面板所用编辑器布局控件的帮助脚本。
## [br]
## @api private
const _GFEditorWorkspaceUI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")


# --- 私有变量 ---

## 输入待读取存档文件路径的文本框。
## [br]
## @api private
var _path_edit: LineEdit

## 选择要交给 GFStorageCodec 解码的存档格式。
## [br]
## @api private
var _format_option: OptionButton

## 提供存档 XOR 混淆密钥的数值控件。
## [br]
## @api private
var _obfuscation_key_spin: SpinBox

## 指示解码时是否启用压缩处理。
## [br]
## @api private
var _compression_check: CheckBox

## 指示解码时是否校验完整性 checksum。
## [br]
## @api private
var _checksum_check: CheckBox

## 指示 checksum 不匹配时是否按严格完整性模式拒绝结果。
## [br]
## @api private
var _strict_check: CheckBox

## 显示当前加载或复制操作的状态消息。
## [br]
## @api private
var _status_label: Label

## 显示解码后格式化的 JSON 文本。
## [br]
## @api private
var _output: TextEdit

## 让用户从本机文件系统选择存档文件。
## [br]
## @api private
var _file_dialog: FileDialog


# --- Godot 生命周期方法 ---

func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name = "GFStorageViewer"
	set_meta("gf_workspace_title_key", "standard_storage.gf_storage_viewer")
	_GFEditorWorkspaceUI.apply_page_root(self)
	_build_ui()


# --- 私有/辅助方法 ---

## 创建面板控件，并把按钮和文件选择信号连接到本类的处理函数。
## [br]
## @api private
func _build_ui() -> void:
	var path_row: HBoxContainer = _GFEditorWorkspaceUI.make_toolbar()
	add_child(path_row)

	_path_edit = LineEdit.new()
	_path_edit.placeholder_text = GFEditorText.text("standard_storage.user_saves_slot_1_data_sav_or_an")
	_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path_row.add_child(_path_edit)

	path_row.add_child(
		_GFEditorWorkspaceUI.make_button(
			GFEditorText.text("standard_storage.select_file"),
			GFEditorText.text("standard_storage.select_a_save_file"),
			_on_browse_pressed
		)
	)

	_format_option = OptionButton.new()
	_format_option.add_item(
		GFEditorText.text("standard_storage.format.json"),
		_SAVE_VIEWER_FORMAT_JSON
	)
	_format_option.add_item(
		GFEditorText.text("standard_storage.binary"),
		_SAVE_VIEWER_FORMAT_BINARY
	)
	_format_option.selected = 0
	add_child(
		_make_labeled_row(
			GFEditorText.text("standard_storage.format"),
			_format_option
		)
	)
	var advanced: VBoxContainer = VBoxContainer.new()
	var advanced_toggle: CheckButton = _GFEditorWorkspaceUI.make_details_toggle(advanced)
	advanced_toggle.text = GFEditorText.text("standard_storage.decoding_options")
	advanced_toggle.tooltip_text = GFEditorText.text("standard_storage.if_reading_fails_check_the_key_compression_and")
	add_child(advanced_toggle)
	add_child(advanced)

	_obfuscation_key_spin = SpinBox.new()
	_obfuscation_key_spin.min_value = 0.0
	_obfuscation_key_spin.max_value = 255.0
	_obfuscation_key_spin.step = 1.0
	_obfuscation_key_spin.value = 42.0
	advanced.add_child(
		_make_labeled_row(
			GFEditorText.text("standard_storage.xor_key"),
			_obfuscation_key_spin
		)
	)

	_compression_check = CheckBox.new()
	_compression_check.text = GFEditorText.text("standard_storage.compression")
	advanced.add_child(_compression_check)

	_checksum_check = CheckBox.new()
	_checksum_check.text = GFEditorText.text("standard_storage.verify_checksum")
	advanced.add_child(_checksum_check)

	_strict_check = CheckBox.new()
	_strict_check.text = GFEditorText.text("standard_storage.strict_integrity")
	_strict_check.button_pressed = true
	advanced.add_child(_strict_check)

	var button_row: HBoxContainer = _GFEditorWorkspaceUI.make_toolbar()
	add_child(button_row)

	button_row.add_child(
		_GFEditorWorkspaceUI.make_button(
			GFEditorText.text("standard_storage.load"),
			GFEditorText.text("standard_storage.read_and_decode_the_current_save_file"),
			_on_load_pressed
		)
	)
	button_row.add_child(
		_GFEditorWorkspaceUI.make_button(
			GFEditorText.text("standard_storage.copy"),
			GFEditorText.text("standard_storage.copy_the_decoded_json"),
			_on_copy_pressed
		)
	)

	_status_label = _GFEditorWorkspaceUI.make_summary_label(GFEditorText.text("standard_storage.select_a_save_file_and_its_matching_codec"))
	add_child(_status_label)

	_output = _GFEditorWorkspaceUI.make_details_output()
	_output.placeholder_text = GFEditorText.text("standard_storage.select_a_save_file_check_the_format_and")
	_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_output)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	var _connect_result_100: Variant = _file_dialog.file_selected.connect(_on_file_selected)
	add_child(_file_dialog)


## 创建包含固定最小宽度标签和可扩展控件的水平行。
## [br]
## @api private
func _make_labeled_row(label_text: String, control: Control) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var label: Label = Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(_SAVE_VIEWER_LABEL_WIDTH, 0.0)
	row.add_child(label)

	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


## 创建用于本次存档查看的 GFStorageCodec。
## [br]
## @api private
func _create_codec() -> GFStorageCodec:
	return GFStorageCodec.new()


## 返回格式选项当前选中的项目 ID。
## [br]
## @api private
func _get_selected_format() -> int:
	return _format_option.get_selected_id()


## 更新有效状态标签的文本与颜色；错误状态还会通过 push_warning 输出诊断消息。
## [br]
## @api private
func _set_status(
	message: String,
	is_error: bool,
	diagnostic_message: String = ""
) -> void:
	if is_instance_valid(_status_label):
		_GFEditorWorkspaceUI.set_status(
			_status_label,
			message,
			_GFEditorWorkspaceUI.ERROR_TEXT_COLOR if is_error else _GFEditorWorkspaceUI.OK_TEXT_COLOR
		)
	if is_error:
		push_warning(diagnostic_message)


## 将载荷转成按制表符缩进、键排序的 JSON-compatible 文本，并把不支持的值编码为字符串。
## [br]
## @api private
func _format_decoded_data_for_display(data: Dictionary) -> String:
	return GFVariantJsonCodec.stringify_json_compatible(
		data,
		"\t",
		true,
		{ "unsupported": "string", }
	)


# --- 信号处理函数 ---

## 在文件对话框仍有效时弹出本机存档选择窗口。
## [br]
## @api private
func _on_browse_pressed() -> void:
	if is_instance_valid(_file_dialog):
		_file_dialog.popup_centered_ratio(0.6)


## 将文件对话框选出的路径写入有效的路径输入框。
## [br]
## @api private
func _on_file_selected(path: String) -> void:
	if is_instance_valid(_path_edit):
		_path_edit.text = path


## 读取输入文件并按界面选项解码；失败时清空旧输出并显示错误，成功时显示格式化载荷和完整性摘要。
## [br]
## @api private
func _on_load_pressed() -> void:
	var path: String = _path_edit.text.strip_edges()
	if path.is_empty():
		_set_status(
			GFEditorText.text("standard_storage.the_path_is_empty"),
			true,
			"[GFStorageViewerDock][storage_viewer_dock.path_empty] File path is empty."
		)
		return
	if not FileAccess.file_exists(path):
		_set_status(
			GFEditorText.text("standard_storage.file_does_not_exist") % path,
			true,
			"[GFStorageViewerDock][storage_viewer_dock.file_missing] File does not exist: %s." % path
		)
		return

	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		_set_status(
			GFEditorText.text("standard_storage.cannot_open_file") % error_string(FileAccess.get_open_error()),
			true,
			"[GFStorageViewerDock][storage_viewer_dock.file_open_failed] Cannot open file: %s." % error_string(FileAccess.get_open_error())
		)
		return

	var bytes: PackedByteArray = file.get_buffer(file.get_length())
	file.close()

	var codec: GFStorageCodec = _create_codec()
	if codec == null:
		_output.text = ""
		_set_status(
			GFEditorText.text("standard_storage.the_storage_codec_is_unavailable"),
			true,
			"[GFStorageViewerDock][storage_viewer_dock.codec_unavailable] Storage codec is unavailable."
		)
		return

	var result: GFStorageReadResult = codec.decode(
		bytes,
		{
			"format": _get_selected_format(),
			"obfuscation_key": int(_obfuscation_key_spin.value),
			"use_compression": _compression_check.button_pressed,
			"use_integrity_checksum": _checksum_check.button_pressed,
			"strict_integrity": _strict_check.button_pressed,
		}
	)

	if not result.ok:
		_output.text = ""
		_set_status(
			result.error if not result.error.is_empty() else GFEditorText.text("standard_storage.decoding_failed"),
			true,
			"[GFStorageViewerDock][storage_viewer_dock.decode_failed] Cannot decode storage data: %s." % result.error
		)
		return

	var data: Dictionary = result.payload.duplicate(true)
	_output.text = _format_decoded_data_for_display(data)
	_set_status(
		GFEditorText.text("standard_storage.loaded_bytes_top_level_keys_integrity")
		% [
			bytes.size(),
			data.size(),
			str(result.is_integrity_accepted()),
		],
		false
	)


## 输出框有效且非空时复制其 JSON 文本到剪贴板并更新状态。
## [br]
## @api private
func _on_copy_pressed() -> void:
	if _output == null or _output.text.is_empty():
		return
	DisplayServer.clipboard_set(_output.text)
	_set_status(
		GFEditorText.text("standard_storage.json_copied_to_the_clipboard"),
		false
	)
