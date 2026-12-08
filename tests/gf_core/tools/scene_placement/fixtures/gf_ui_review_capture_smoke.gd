@tool
extends EditorPlugin

const _DOCK = preload("res://addons/gf/tools/ui_review/editor/gf_ui_review_dock.gd")
const _SCENE: PackedScene = preload("res://tests/gf_core/tools/scene_placement/fixtures/review_colors.tscn")
var _dock: _DOCK


func _enter_tree() -> void:
	_run.call_deferred()


func _exit_tree() -> void:
	if is_instance_valid(_dock):
		_dock.free()


func _run() -> void:
	_dock = _DOCK.new()
	EditorInterface.get_base_control().add_child(_dock)
	_dock._fixture.edited_resource = _SCENE
	_dock._sizes.text = "320x180"
	_dock._scales.text = "100"
	_dock._locales.text = "en"
	for node: Node in _dock.find_children(
		"*",
		"Button",
		true,
		false
	):
		var button: Button = node as Button
		if button.text == GFEditorText.text("ui_review.run_comparison"):
			button.pressed.emit()
			break
	var folder: String = _dock._folder
	if _dock._pid <= 0 or folder.is_empty():
		_finish("The compare button did not launch its coordinator.")
		return
	var deadline: int = Time.get_ticks_msec() + 100000
	while _dock._pid > 0 and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.1).timeout
	var report: Dictionary = _read(folder.path_join("report.json"))
	var results: Array = GFVariantData.get_option_array(report, "results")
	if results.size() != 1:
		_finish("Expected one completed case: " + JSON.stringify(report))
		return
	var first: Dictionary = GFVariantData.as_dictionary(results[0])
	if GFVariantData.get_option_string(first, "image") != "case_000.png":
		_finish("The coordinator did not collect the worker image: " + JSON.stringify(first))
		return
	var metadata: Dictionary = _read(folder.path_join("case_000.json"))
	var viewport: Array = GFVariantData.get_option_array(metadata, "window_size")
	if (
		viewport.size() != 2
		or viewport[0] != 320
		or viewport[1] != 180
		or metadata.get("actual_locale") != "en"
	):
		_finish("Worker viewport or language mismatch: " + JSON.stringify(metadata))
		return
	var controls: Array = GFVariantData.get_option_array(metadata, "controls")
	if not controls.any(
		func(row: Dictionary) -> bool:
			return row.get("path") == "Right"
	):
		_finish("The worker did not measure the selected scene.")
		return
	var image: Image = Image.load_from_file(folder.path_join("case_000.png"))
	if image == null or image.get_size() != Vector2i(320, 180):
		_finish("The worker PNG could not be decoded at the requested size.")
		return
	var left: Color = image.get_pixel(80, 90)
	var right: Color = image.get_pixel(240, 90)
	if not left.is_equal_approx(Color.BLUE) or not right.is_equal_approx(Color.RED):
		_finish("The PNG does not contain the selected scene's two color regions.")
		return
	if _dock._images.get_child_count() != 1:
		_finish("The dock did not collect the completed case into its gallery.")
		return
	var evidence: String = OS.get_environment("GF_UI_REVIEW_SMOKE_EVIDENCE_DIR")
	if not evidence.is_empty():
		var copied: Error = DirAccess.copy_absolute(
			folder.path_join("case_000.png"),
			evidence.path_join("ui_review_worker.png")
		)
		if copied != OK:
			_finish("Could not retain the verified worker PNG: " + error_string(copied))
			return
	_finish("")


func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	return GFVariantData.as_dictionary(JSON.parse_string(FileAccess.get_file_as_string(path)))


func _finish(error: String) -> void:
	if error.is_empty():
		print("GF_UI_REVIEW_CAPTURE_OK")
	else:
		printerr("GF_UI_REVIEW_CAPTURE_FAILED ", error)
	get_tree().quit(0 if error.is_empty() else 1)
