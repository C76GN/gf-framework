@tool

# GF Audio Bank Inspector: 在 Inspector 中辅助检查音频集合。
extends EditorInspectorPlugin


# --- 常量 ---

## 音频库基类脚本，用于判断 Inspector 插件可处理的资源类型。
## [br]
## @api private
## [br]
const _GF_AUDIO_BANK_BASE = preload("res://addons/gf/standard/utilities/audio/gf_audio_bank.gd")

## 提供音频库校验与扫描导入操作的工具脚本。
## [br]
## @api private
## [br]
const _GF_AUDIO_BANK_TOOLS = preload("res://addons/gf/standard/utilities/audio/gf_audio_bank_tools.gd")

## 将验证报告适配为 Inspector tooltip 所需诊断条目的工具脚本。
## [br]
## @api private
## [br]
const _GF_VALIDATION_DIAGNOSTIC_ADAPTER = preload("res://addons/gf/standard/foundation/validation/gf_validation_diagnostic_adapter.gd")


# --- Godot 回调方法 ---

## 仅接收 GFAudioBank 资源的 Inspector 检查。
## [br]
## @api private
## [br]
func _can_handle(object: Object) -> bool:
	return object is _GF_AUDIO_BANK_BASE


## 为音频库 Inspector 构建验证与扫描导入控件，并连接按钮回调。
## [br]
## @api private
## [br]
func _parse_begin(object: Object) -> void:
	if not (object is GFAudioBank):
		return
	var bank: GFAudioBank = object

	var root: VBoxContainer = VBoxContainer.new()
	root.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	root.name = "GFAudioBankInspector"
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_custom_control(root)

	var header: Label = Label.new()
	header.text = GFEditorText.text("standard_audio.gf_audio_bank")
	header.modulate = Color(
		0.4,
		0.8,
		1.0
	)
	root.add_child(header)

	var validate_button: Button = Button.new()
	validate_button.name = "ValidatePlaybackSettings"
	validate_button.text = GFEditorText.text("standard_audio.validate_playback_settings")
	validate_button.tooltip_text = GFEditorText.text("standard_audio.check_audio_clips_resource_paths_and_audio_buses")
	root.add_child(validate_button)

	var scan_root_input: LineEdit = LineEdit.new()
	scan_root_input.text = "res://audio"
	scan_root_input.placeholder_text = GFEditorText.text("standard_audio.directory_to_scan_e_g_res_audio")
	root.add_child(scan_root_input)

	var import_options: HBoxContainer = HBoxContainer.new()
	root.add_child(import_options)

	var id_mode_option: OptionButton = OptionButton.new()
	id_mode_option.tooltip_text = GFEditorText.text("standard_audio.choose_how_to_generate_clip_id_during_import")
	id_mode_option.add_item(
		GFEditorText.text("standard_audio.file_name"),
		_GF_AUDIO_BANK_TOOLS.ClipIdMode.BASENAME
	)
	id_mode_option.add_item(
		GFEditorText.text("standard_audio.relative_path"),
		_GF_AUDIO_BANK_TOOLS.ClipIdMode.RELATIVE_PATH
	)
	id_mode_option.add_item(
		GFEditorText.text("standard_audio.full_path"),
		_GF_AUDIO_BANK_TOOLS.ClipIdMode.FULL_PATH
	)
	id_mode_option.select(1)
	import_options.add_child(id_mode_option)

	var overwrite_check: CheckBox = CheckBox.new()
	overwrite_check.text = GFEditorText.text("standard_audio.overwrite")
	overwrite_check.tooltip_text = GFEditorText.text("standard_audio.replace_existing_clips_whose_ids_match_the_scan")
	import_options.add_child(overwrite_check)

	var include_addons_check: CheckBox = CheckBox.new()
	include_addons_check.text = GFEditorText.text("standard_audio.include_addons")
	include_addons_check.tooltip_text = GFEditorText.text("standard_audio.the_scan_skips_addons_by_default_to_avoid")
	import_options.add_child(include_addons_check)

	var bus_input: LineEdit = LineEdit.new()
	bus_input.placeholder_text = GFEditorText.text("standard_audio.default_bus_optional")
	root.add_child(bus_input)

	var import_button: Button = Button.new()
	import_button.name = "ImportClips"
	import_button.text = GFEditorText.text("standard_audio.scan_and_import")
	import_button.tooltip_text = GFEditorText.text("standard_audio.add_the_audio_resources_in_the_directory_to")
	var bank_script: Script = bank.get_script()
	if not bank_script.is_tool():
		import_button.disabled = true
		import_button.tooltip_text = GFEditorText.text("standard_audio.editor_import_requires_tool")
	root.add_child(import_button)

	var report_label: Label = Label.new()
	report_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART as TextServer.AutowrapMode
	report_label.modulate = Color(
		0.8,
		0.8,
		0.8
	)
	root.add_child(report_label)
	var _validate_connected: int = validate_button.pressed.connect(
		_on_validate_pressed.bind(report_label, bank),
		CONNECT_DEFERRED as Object.ConnectFlags
	)
	var _import_connected: int = import_button.pressed.connect(
		_on_import_pressed.bind(
			report_label,
			bank,
			scan_root_input,
			id_mode_option,
			overwrite_check,
			include_addons_check,
			bus_input
		),
		CONNECT_DEFERRED as Object.ConnectFlags
	)


# --- 框架内部方法 ---

## 将校验报告压缩为 Inspector tooltip 文本。
## [br]
## @api framework_internal
## [br]
## @param report: GFValidationReport 实例。
## [br]
## @return: 适合 Inspector tooltip 展示的短文本。
static func format_report_tooltip(report: RefCounted) -> String:
	var lines: PackedStringArray = PackedStringArray()
	var diagnostics: Array = _GF_VALIDATION_DIAGNOSTIC_ADAPTER.report_to_diagnostics(report)
	for diagnostic: Dictionary in diagnostics:
		var kind: String = GFVariantData.get_option_string(
			diagnostic,
			"kind",
			"unknown"
		)
		var message: String = GFEditorText.report_field("", diagnostic)
		_append_packed_string(
			lines,
			"%s: %s"
			% [kind, message]
		)
		if lines.size() >= 8:
			_append_packed_string(lines, "...")
			break
	return "\n".join(lines)


# --- 私有/辅助方法 ---

## 校验音频库播放配置，并更新 Inspector 的摘要、诊断提示与状态颜色。
## [br]
## @api private
## [br]
func _update_validation_report(label: Label, bank: GFAudioBank) -> void:
	if label == null or bank == null:
		return

	var report: GFValidationReport = _GF_AUDIO_BANK_TOOLS.validate_bank_playback(
		bank,
		{ "check_resource_exists": true, "check_bus_exists": true, }
	)
	label.text = GFEditorText.present_diagnostic(
		GFValidationReport.summary_diagnostic(
			"GFAudioBank",
			report.get_error_count(),
			report.get_warning_count()
		)
	)
	label.tooltip_text = format_report_tooltip(report)
	if report.get_error_count() > 0:
		label.modulate = Color(
			1.0,
			0.45,
			0.35
		)
	elif report.get_warning_count() > 0:
		label.modulate = Color(
			1.0,
			0.78,
			0.35
		)
	else:
		label.modulate = Color(
			0.45,
			0.9,
			0.55
		)


## 按扫描控件选项导入音频资源，并更新 Inspector 的结果摘要和状态颜色。
## [br]
## @api private
## [br]
func _update_import_report(
	label: Label,
	bank: GFAudioBank,
	root_input: LineEdit,
	id_mode_option: OptionButton,
	overwrite_check: CheckBox,
	include_addons_check: CheckBox,
	bus_input: LineEdit
) -> void:
	if label == null or bank == null:
		return

	var root_path: String = root_input.text.strip_edges() if root_input != null else "res://audio"
	if root_path.is_empty():
		root_path = "res://audio"
	var options: Dictionary = {
		"id_mode": id_mode_option.get_selected_id() if id_mode_option != null else _GF_AUDIO_BANK_TOOLS.ClipIdMode.RELATIVE_PATH,
		"base_path": root_path,
		"overwrite": overwrite_check.button_pressed if overwrite_check != null else false,
		"include_addons": include_addons_check.button_pressed if include_addons_check != null else false,
		"bus_name": bus_input.text.strip_edges() if bus_input != null else "",
	}
	var report: GFValidationReport = _GF_AUDIO_BANK_TOOLS.sync_bank_from_scan(
		bank,
		root_path,
		options
	)
	bank.emit_changed()
	label.text = (
		GFEditorText.text("standard_audio.nscanned_added_or_replaced_skipped")
		% [
			GFEditorText.present_diagnostic(
				GFValidationReport.summary_diagnostic(
					GFEditorText.text("standard_audio.gfaudiobank_import"),
					report.get_error_count(),
					report.get_warning_count()
				)
			),
			GFVariantData.get_option_int(
				report.metadata,
				"scanned_count",
				0
			),
			GFVariantData.get_option_int(
				report.metadata,
				"added_count",
				0
			),
			GFVariantData.get_option_int(
				report.metadata,
				"skipped_count",
				0
			),
		]
	)
	label.tooltip_text = format_report_tooltip(report)
	if report.get_error_count() > 0:
		label.modulate = Color(
			1.0,
			0.45,
			0.35
		)
	elif report.get_warning_count() > 0:
		label.modulate = Color(
			1.0,
			0.78,
			0.35
		)
	else:
		label.modulate = Color(
			0.45,
			0.9,
			0.55
		)


## 向 PackedStringArray 追加一个字符串。
## [br]
## @api private
## [br]
static func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return


# --- 信号处理函数 ---

## 刷新当前音频库的播放配置验证报告。
## [br]
## @api private
## [br]
func _on_validate_pressed(label: Label, bank: GFAudioBank) -> void:
	_update_validation_report(label, bank)


## 按 Inspector 控件中的扫描选项导入音频资源到当前音频库。
## [br]
## @api private
## [br]
func _on_import_pressed(
	label: Label,
	bank: GFAudioBank,
	root_input: LineEdit,
	id_mode_option: OptionButton,
	overwrite_check: CheckBox,
	include_addons_check: CheckBox,
	bus_input: LineEdit
) -> void:
	_update_import_report(
		label,
		bank,
		root_input,
		id_mode_option,
		overwrite_check,
		include_addons_check,
		bus_input
	)
