@tool
extends GutTest

const _DOCK = preload("res://addons/gf/tools/ui_review/editor/gf_ui_review_dock.gd")
const _REPORT = preload("res://addons/gf/tools/ui_review/editor/gf_ui_review_report.gd")


func test_page_review_builds_reproducible_cases_without_an_animation_recipe() -> void:
	# 游戏测试进程中只使用原生输入控件，编辑器资源选择器由编辑器实播覆盖。
	var dock: _DOCK = _DOCK.new()
	autofree(dock)
	dock._sizes = LineEdit.new()
	dock._state = LineEdit.new()
	dock._locales = LineEdit.new()
	dock._scales = LineEdit.new()
	dock._time = SpinBox.new()
	for field: Control in [
		dock._sizes,
		dock._state,
		dock._locales,
		dock._scales,
		dock._time,
	]:
		dock.add_child(field)
	dock._sizes.text = "480x270,640×360"
	dock._locales.text = "zh,en"
	dock._scales.text = "100,125"
	dock._state.text = "archive"
	dock._time.value = 1
	var cases: Array[Dictionary] = dock._cases()
	assert_eq(
		cases.size(),
		8
	)
	var expected: Array[Dictionary] = []
	for size: Vector2i in [Vector2i(480, 270), Vector2i(640, 360)]:
		for locale: String in ["zh", "en"]:
			for percent: int in [100, 125]:
				expected.append(
					{
						"width": size.x,
						"height": size.y,
						"locale": locale,
						"scale": percent,
						"state": "archive",
						"seconds": 1.0,
						"seed": 1,
					}
				)
	assert_eq(cases, expected)
	dock._scales.text = "0"
	assert_true(dock._cases().is_empty())


func test_interactive_launch_failure_reaches_the_dock() -> void:
	var dock: _DOCK = autofree(_DOCK.new())
	dock._status = Label.new()
	dock.add_child(dock._status)
	dock._folder = "user://gf-review-%s" % Time.get_ticks_usec()
	assert_eq(
		DirAccess.make_dir_recursive_absolute(dock._folder),
		OK
	)
	var path: String = dock._folder.path_join("report.json")
	var report: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var failure: String = "实播在场景就绪前结束"
	var written: bool = report.store_string(
		JSON.stringify(
			{
				"interactive": true,
				"message": "",
				"results": [
					{ "index": 0, "error": failure },
				],
			}
		)
	)
	report.close()
	assert_true(written)
	dock._process(0.0)
	assert_string_contains(dock._status.text, failure)
	assert_false(dock._status.text.contains("实播已结束"))
	assert_eq(
		DirAccess.remove_absolute(path),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(dock._folder),
		OK
	)


func test_label_measurement_respects_automatic_translation() -> void:
	var translation: Translation = Translation.new()
	translation.locale = TranslationServer.get_locale()
	translation.add_message(&"GF_UI_REVIEW_LABEL", &"Translated sample")
	TranslationServer.add_translation(translation)
	var label: Label = add_child_autofree(Label.new())
	label.text = "GF_UI_REVIEW_LABEL"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_ALWAYS
	var rows: Array[Dictionary] = []
	_REPORT._measure(
		label,
		label,
		rows
	)
	assert_eq(
		str(rows[0].source_text),
		"GF_UI_REVIEW_LABEL"
	)
	assert_eq(
		str(rows[0].text),
		"Translated sample"
	)
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rows.clear()
	_REPORT._measure(
		label,
		label,
		rows
	)
	assert_eq(
		str(rows[0].text),
		"GF_UI_REVIEW_LABEL"
	)
	TranslationServer.remove_translation(translation)


func test_review_observes_edges_focus_and_missing_coverage() -> void:
	var sample: ReviewFixture = ReviewFixture.new()
	add_child_autofree(sample)
	var button: Button = Button.new()
	button.name = "Next"
	sample.add_child(button)
	var advance: Callable = func() -> void:
		sample.state = "done"
	var _connected: int = button.pressed.connect(advance)
	var plan: Dictionary = {
		"edges": {
			"select": {
				"from": "home",
				"to": "home",
				"action": "focus",
				"target": "Next",
			},
			"open": {
				"from": "home",
				"to": "done",
				"target": "Next",
				"focus": "Next",
			},
		},
		"route": ["select"],
	}
	var partial: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var partial_status: String = partial.status
	var missing: Array = partial.missing
	assert_eq(partial_status, "uncovered_edges")
	assert_eq(
		missing,
		["open"]
	)
	var route: Array = plan.route
	route.append("open")
	var complete: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var passed: bool = complete.ok
	var traces: Array = complete.trace
	var last_step: Dictionary = traces.back()
	var destination: String = last_step.after
	assert_true(passed)
	assert_eq(destination, "done")
	var wrong: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var wrong_status: String = wrong.status
	assert_eq(wrong_status, "wrong_source")
	sample.state = "home"
	plan.edges.open.focus = "../Next"
	var misplaced: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var misplaced_status: String = misplaced.status
	assert_eq(misplaced_status, "wrong_focus")
	plan.edges.open.wait_frames = 0
	var invalid: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var invalid_status: String = invalid.status
	assert_eq(invalid_status, "invalid_plan")


func test_review_compares_rgba_with_per_pixel_thresholds() -> void:
	var a: Image = Image.create_empty(
		2,
		2,
		false,
		Image.FORMAT_RGBA8
	)
	a.fill(Color.BLACK)
	var b: Image = a.duplicate() as Image
	b.set_pixel(
		1,
		0,
		Color8(
			3,
			2,
			1
		)
	)
	var result: Dictionary = GFUIReviewComparison.compare_images(
		a,
		{ "image": b }
	)
	var matches: bool = result.ok
	var changed: int = result.changed
	var peak: int = result.peak
	assert_false(matches)
	assert_eq(changed, 1)
	assert_eq(peak, 3)
	var within_tolerance: bool = GFUIReviewComparison.compare_images(
		a,
		{ "image": b, "tolerance": 3 }
	).ok
	var within_budget: bool = GFUIReviewComparison.compare_images(
		a,
		{ "image": b, "allowed_pixels": 1 }
	).ok
	var missing_image: bool = GFUIReviewComparison.compare_images(a, {}).ok
	assert_true(within_tolerance)
	assert_true(within_budget)
	assert_false(missing_image)


func test_replay_uses_native_pressed_override_and_releases_input() -> void:
	var sample: ReviewFixture = ReviewFixture.new()
	add_child_autofree(sample)
	var button: NativeButton = NativeButton.new()
	button.name = "Press"
	button.size = Vector2(40, 32)
	sample.add_child(button)
	await get_tree().process_frame
	var edge: Dictionary = {
		"from": "home",
		"to": "done",
		"target": "Press",
	}
	var plan: Dictionary = {
		"edges": { "open": edge },
		"route": ["open"],
	}
	var result: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var replayed: bool = result.ok
	assert_true(replayed)
	assert_eq(button.hits, 1)
	assert_false(button.button_pressed)
	sample.state = "home"
	edge.action = "signal"
	var only_signal: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var signal_replayed: bool = only_signal.ok
	assert_false(signal_replayed)
	assert_eq(button.hits, 1)


func test_pointer_replay_respects_control_occlusion() -> void:
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(80, 80)
	add_child_autofree(viewport)
	var sample: ReviewFixture = ReviewFixture.new()
	viewport.add_child(sample)
	var button: NativeButton = NativeButton.new()
	button.name = "Click"
	button.size = Vector2(40, 32)
	button.focus_mode = Control.FOCUS_NONE
	sample.add_child(button)
	var cover: Control = Control.new()
	cover.size = button.size
	sample.add_child(cover)
	await get_tree().process_frame
	var plan: Dictionary = {
		"edges": {
			"open": {
				"from": "home",
				"to": "done",
				"target": "Click",
				"action": "click",
			},
		},
		"route": ["open"],
	}
	var result: Dictionary = await GFUIReviewReplay.run(sample, plan)
	var status: String = result.status
	assert_eq(status, "not_hit")
	assert_eq(button.hits, 0)
	cover.hide()
	await get_tree().process_frame
	result = await GFUIReviewReplay.run(sample, plan)
	var replayed: bool = result.ok
	assert_true(replayed)
	assert_eq(button.hits, 1)


func test_intercepted_self_loop_requires_real_button_activation() -> void:
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(120, 80)
	add_child_autofree(viewport)
	var sample: ReviewFixture = ReviewFixture.new()
	viewport.add_child(sample)
	var button: Button = Button.new()
	button.name = "Save"
	button.size = Vector2(80, 40)
	sample.add_child(button)
	var activations: Array[int] = []
	var record: Callable = func() -> void:
		activations.append(1)
	assert_eq(
		button.pressed.connect(record),
		OK
	)
	await get_tree().process_frame
	var edge: Dictionary = {
		"from": "home",
		"to": "home",
		"target": "Save",
	}
	var plan: Dictionary = {
		"edges": { "save": edge },
		"route": ["save"],
	}
	for action: String in ["press", "click"]:
		edge.action = action
		for intercept: bool in [
			false,
			true,
			false,
		]:
			sample.intercept = intercept
			activations.clear()
			var result: Dictionary = await GFUIReviewReplay.run(sample, plan)
			assert_eq(
				activations.size(),
				0 if intercept else 1
			)
			var replayed: bool = result.ok
			var status: String = result.status
			var visited: Array = result.visited
			var missing: Array = result.missing
			assert_eq(replayed, not intercept)
			assert_eq(
				status,
				"not_activated" if intercept else "passed"
			)
			assert_eq(
				visited,
				[] if intercept else ["save"]
			)
			assert_eq(
				missing,
				["save"] if intercept else []
			)
			assert_eq(
				button.pressed.get_connections().size(),
				1
			)


class NativeButton:
	extends Button
	var hits: int = 0

	func _pressed() -> void:
		hits += 1
		var sample: ReviewFixture = get_parent() as ReviewFixture
		sample.state = "done"


class ReviewFixture:
	extends Control
	var state: String = "home"
	var intercept: bool = false

	func _input(event: InputEvent) -> void:
		var action: bool = event is InputEventAction or event is InputEventMouseButton
		if intercept and action:
			get_viewport().set_input_as_handled()


	func get_ui_review_state() -> String:
		return state
