extends GutTest


# --- 常量 ---

const _IDENTITY = preload("res://addons/gf/kernel/editor/workspace/gf_resource_script_identity.gd")
const _HOST_SCRIPT = preload("res://addons/gf/kernel/editor/workspace/gf_workspace_task_host.gd")
const _RECORDS_SCRIPT = preload("res://addons/gf/kernel/extension/gf_workspace_contribution_records.gd")
const _EXTENSION_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_tool_contribution.gd")
const _READER_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_registry.gd")
const _CATALOG_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_catalog.gd")
const _PAGE_PATH: String = "res://tests/gf_core/kernel/editor/fixtures/gf_workspace_passive_page.gd"


# --- 内部类 ---

class TaskPage:
	extends Control
	var calls: Array[String] = []
	var response: Variant = { "ok": true, "message": "已打开创建对话框。" }
	var before_response: Callable = Callable()

	func run_workspace_task(action_id: String) -> Variant:
		calls.append(action_id)
		if before_response.is_valid():
			var _called: Variant = before_response.call(action_id)
		return response


	func receive_workspace_resources(action_id: String, _paths: PackedStringArray) -> Variant:
		return run_workspace_task(action_id)


class IndexedTypeHost:
	extends _HOST_SCRIPT
	var indexed_type: String = ""

	func _get_file_type(_path: String) -> String:
		return indexed_type


class Navigator:
	extends RefCounted
	var page: Control = null
	var paths: Array[String] = []

	func open_workspace_page(path: String) -> Control:
		paths.append(path)
		return page


# --- 测试用例 ---

func test_tool_can_contribute_scene_entries_without_a_workspace_page() -> void:
	var data: Dictionary = {
		"extension_id": "sample.tools",
		"schema_version": 5,
		"editor_window_paths": ["editor/review.gd"],
		"resource_action_records": [
			{
				"source_id": "compare",
				"title": "Compare",
				"page_path": "editor/review.gd",
				"action_id": "compare",
				"resource_types": ["PackedScene"],
				"placements": ["filesystem", "scene_tabs"],
			},
		],
	}
	assert_true(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))
	var actions: Array = data["resource_action_records"]
	var action: Dictionary = actions[0]
	data["editor_receiver_paths"] = ["res://third_party/sample/editor/review.gd"]
	assert_false(
		_ok(
			_EXTENSION_SCRIPT.parse_dictionary(
				data,
				"sample.tools",
				"res://third_party/sample"
			)
		)
	)
	var _removed: bool = data.erase("editor_receiver_paths")
	action["placements"] = []
	assert_false(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))
	action["placements"] = ["project_menu"]
	assert_false(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))
	action["placements"] = ["filesystem", "filesystem"]
	assert_false(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))
	action["placements"] = ["filesystem"]
	data["schema_version"] = 4
	assert_false(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))


func test_disabled_package_with_translated_name_has_readable_map_title() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var task: Dictionary = _normalized_task()
	task["owner_package_id"] = "fixture"
	task["extension_name"] = "@gf:fixture:name"
	task["title"] = "@gf:fixture:tool"
	host.configure(
		[task],
		[],
		[],
		navigator
	)
	var entry: Dictionary = host.get_tool_map()[0]
	var label: String = str(entry["title"])
	assert_eq(
		label,
		GFEditorText.text("editor.tool_map.extension_tools") % task["owner_package_id"]
	)
	host.clear()


func test_receiver_reports_preserve_status_data_and_registry_authority() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var page: TaskPage = TaskPage.new()
	add_child(page)
	navigator.page = page
	host.configure(
		[_normalized_task()],
		[],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	var context: GFEditorToolContext = GFEditorToolContext.new()
	context.bind_workspace_host(host)
	for succeeded: bool in [false, true]:
		var receiver: Dictionary = {
			"ok": succeeded,
			"status": "source_selected" if succeeded else "edited_scene_required",
			"reason": "请先打开场景。",
			"data": {
				"paths": ["fixture"],
			},
			"error_code": 777,
			"action_id": "receiver-action",
			"metadata": { "receiver": true },
			"registry_status": "receiver-cannot-overwrite",
		}
		page.response = receiver
		var report: Dictionary = context.request_workspace_task("fixture:create")
		assert_eq(
			_ok(report),
			succeeded
		)
		assert_eq(
			str(report.get("status")),
			str(receiver["status"])
		)
		assert_eq(
			str(report.get("registry_status")),
			"invoked" if succeeded else "failed"
		)
		assert_eq(
			GFVariantData.get_option_int(
				report,
				"error_code",
				-1
			),
			OK if succeeded else FAILED
		)
		assert_eq(
			str(report.get("action_id")),
			"fixture:create"
		)
		assert_eq(
			GFVariantData.get_option_dictionary(report, "metadata"),
			{}
		)
		assert_eq(
			str(report.get("message")),
			"请先打开场景。"
		)
		assert_eq(
			GFVariantData.get_option_dictionary(report, "receiver_report"),
			receiver
		)
		var copied: Dictionary = GFVariantData.as_dictionary(report.get("receiver_report"))
		var data: Dictionary = GFVariantData.as_dictionary(copied.get("data"))
		data["paths"] = ["changed"]
		assert_eq(
			GFVariantData.get_option_array(
				GFVariantData.as_dictionary(receiver.get("data")),
				"paths"
			),
			["fixture"]
		)
	page.response = { "ok": false, "status": "placement_plugin_unavailable" }
	assert_eq(
		str(context.request_workspace_task("fixture:create").get("message")),
		"placement_plugin_unavailable"
	)
	host.clear()
	page.free()


func test_nested_receiver_reports_do_not_leak_into_invalid_outer_response() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var outer: TaskPage = TaskPage.new()
	var inner: TaskPage = TaskPage.new()
	add_child(outer)
	add_child(inner)
	inner.response = {
		"ok": true,
		"status": "inner_done",
		"message": "inner-message",
		"data": { "inner": true },
	}
	navigator.page = outer
	host.configure(
		[_normalized_task()],
		[],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	var nested_reports: Array[Dictionary] = []
	outer.before_response = func(_action_id: String) -> void:
		navigator.page = inner
		nested_reports.append(host.request_workspace_task("fixture:create"))
		navigator.page = outer
	outer.response = null
	var invalid: Dictionary = host.request_workspace_task("fixture:create")
	assert_false(_ok(invalid))
	assert_eq(
		GFVariantData.get_option_int(
			invalid,
			"error_code",
			-1
		),
		ERR_INVALID_DATA
	)
	assert_eq(
		str(invalid.get("status")),
		"failed"
	)
	assert_false(invalid.has("receiver_report"))
	assert_false(str(invalid.get("message")).contains("inner-message"))
	assert_eq(
		str(nested_reports[0].get("status")),
		"inner_done"
	)
	outer.response = { "ok": true, "status": "outer_done" }
	var valid: Dictionary = host.request_workspace_task("fixture:create")
	assert_eq(
		str(valid.get("status")),
		"outer_done"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(valid, "receiver_report"),
		GFVariantData.as_dictionary(outer.response)
	)
	outer.before_response = Callable()
	host.clear()
	outer.free()
	inner.free()


func test_receiver_reconfiguration_cannot_publish_old_success_or_new_nested_report() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var old_page: TaskPage = TaskPage.new()
	var new_page: TaskPage = TaskPage.new()
	add_child(old_page)
	add_child(new_page)
	old_page.response = { "ok": true, "status": "old_success" }
	new_page.response = { "ok": true, "status": "new_success" }
	navigator.page = old_page
	host.configure(
		[_normalized_task()],
		[],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	var nested_reports: Array[Dictionary] = []
	old_page.before_response = func(_action_id: String) -> void:
		navigator.page = new_page
		host.configure(
			[_normalized_task()],
			[],
			[
				{ "path": _PAGE_PATH },
			],
			navigator
		)
		nested_reports.append(host.request_workspace_task("fixture:create"))
	var report: Dictionary = host.request_workspace_task("fixture:create")
	assert_false(_ok(report))
	assert_eq(
		GFVariantData.get_option_int(
			report,
			"error_code",
			-1
		),
		ERR_UNAVAILABLE
	)
	assert_eq(
		str(report.get("status")),
		"failed"
	)
	assert_false(report.has("receiver_report"))
	assert_true(_ok(nested_reports[0]))
	assert_eq(
		str(nested_reports[0].get("status")),
		"new_success"
	)
	assert_eq(
		str(host.request_workspace_task("fixture:create").get("status")),
		"new_success"
	)
	old_page.before_response = Callable()
	host.clear()
	old_page.free()
	new_page.free()


func test_receiver_page_retirement_rejects_calls_and_late_reports() -> void:
	for retire_during_call: bool in [false, true]:
		for queue_deletion: bool in [false, true]:
			var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
			var navigator: Navigator = Navigator.new()
			var page: TaskPage = TaskPage.new()
			add_child(page)
			page.response = { "ok": true, "status": "retired_success" }
			navigator.page = page
			host.configure(
				[_normalized_task()],
				[],
				[
					{ "path": _PAGE_PATH },
				],
				navigator
			)
			var retire: Callable = func(_action_id: String) -> void:
				if queue_deletion:
					page.queue_free()
				else:
					remove_child(page)
			if retire_during_call:
				page.before_response = retire
			else:
				var _retired: Variant = retire.call("")
			var report: Dictionary = host.request_workspace_task("fixture:create")
			assert_false(
				_ok(report),
				"离树或已排队释放的页面不能执行任务或发布成功结果。"
			)
			assert_eq(
				GFVariantData.get_option_int(
					report,
					"error_code",
					-1
				),
				ERR_UNAVAILABLE
			)
			assert_eq(
				str(report.get("status")),
				"failed"
			)
			assert_false(report.has("receiver_report"))
			assert_eq(
				page.calls.size(),
				1 if retire_during_call else 0
			)
			page.before_response = Callable()
			host.clear()
			if queue_deletion:
				await get_tree().process_frame
			else:
				page.free()


func test_discovery_does_not_open_pages_and_explicit_task_routes_once() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var page: TaskPage = TaskPage.new()
	add_child(page)
	navigator.page = page
	var tasks: Array[Dictionary] = [_normalized_task()]
	var pages: Array[Dictionary] = [
		{ "path": _PAGE_PATH },
	]
	host.configure(
		tasks,
		[],
		pages,
		navigator
	)
	var context: GFEditorToolContext = GFEditorToolContext.new()
	context.bind_workspace_host(host)
	var snapshots: Array[Dictionary] = context.get_workspace_tasks()
	assert_eq(
		snapshots.size(),
		1
	)
	assert_true(navigator.paths.is_empty())
	snapshots[0]["title"] = "changed"
	assert_eq(
		str(context.get_workspace_tasks()[0]["title"]),
		"创建示例"
	)
	var report: Dictionary = context.request_workspace_task("fixture:create")
	assert_true(_ok(report))
	assert_eq(
		str(report["message"]),
		"已打开创建对话框。"
	)
	assert_eq(
		navigator.paths,
		[_PAGE_PATH]
	)
	assert_eq(
		page.calls,
		["new_resource"]
	)
	context.bind_workspace_host(null)
	assert_false(_ok(context.request_workspace_task("fixture:create")))
	assert_eq(
		page.calls.size(),
		1
	)
	host.clear()
	page.free()


func test_disabled_task_opens_extension_selection_without_executing_task() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var page: TaskPage = TaskPage.new()
	add_child(page)
	navigator.page = page
	var tasks: Array[Dictionary] = [_normalized_task()]
	host.configure(
		tasks,
		[],
		[],
		navigator
	)
	assert_false(_available(host.get_workspace_tasks()[0]))
	assert_true(navigator.paths.is_empty())
	assert_true(_ok(host.request_workspace_task("fixture:create")))
	assert_eq(
		navigator.paths,
		["res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd"]
	)
	assert_true(page.calls.is_empty())
	host.clear()
	assert_false(_ok(host.request_workspace_task("fixture:create")))
	page.free()


func test_removed_generation_cannot_route_and_missing_host_is_unavailable() -> void:
	var host: _HOST_SCRIPT = _HOST_SCRIPT.new()
	var navigator: Navigator = Navigator.new()
	var tasks: Array[Dictionary] = [_normalized_task()]
	var pages: Array[Dictionary] = [
		{ "path": _PAGE_PATH },
	]
	host.configure(
		tasks,
		[],
		pages,
		navigator
	)
	assert_eq(
		host.invoke_workspace_record(
			"fixture:create",
			PackedStringArray(),
			-1
		),
		ERR_UNAVAILABLE
	)
	assert_true(navigator.paths.is_empty())
	navigator = null
	assert_false(_available(host.get_workspace_tasks()[0]))
	host.clear()


func test_resource_actions_follow_the_root_script_without_executing_it() -> void:
	var root: String = "res://ai_analysis/gf_root_type_%d" % Time.get_ticks_usec()
	assert_eq(
		DirAccess.make_dir_recursive_absolute(root),
		OK
	)
	var host: IndexedTypeHost = IndexedTypeHost.new()
	host.indexed_type = "Resource"
	var navigator: Navigator = Navigator.new()
	var page: TaskPage = TaskPage.new()
	add_child_autofree(page)
	navigator.page = page
	var action: Dictionary = _normalized_task()
	action["resource_types"] = ["Resource"]
	action["resource_classes"] = ["GFFlowGraph"]
	action["max_selection"] = 1
	host.configure(
		[],
		[action],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	var created: Array[String] = []
	var graph: GFFlowGraph = GFFlowGraph.new()
	var embedded: GDScript = GDScript.new()
	embedded.source_code = "@tool\nextends GFFlowGraph\n"
	assert_eq(
		embedded.reload(),
		OK
	)
	var child: Resource = Resource.new()
	child.set_script(embedded)
	var unrelated: Resource = Resource.new()
	unrelated.set_meta(&"not_the_root_script", graph)
	for entry: Array in [
		[
			"base",
			graph,
			true,
		],
		[
			"anonymous",
			child,
			true,
		],
		[
			"other",
			unrelated,
			false,
		],
	]:
		for format: Array in [
			["text.tres", 0],
			["plain.res", 0],
			["compressed.res", ResourceSaver.FLAG_COMPRESS],
			["big.res", ResourceSaver.FLAG_SAVE_BIG_ENDIAN | ResourceSaver.FLAG_COMPRESS],
		]:
			var path: String = root.path_join(str(entry[0]) + "_" + str(format[0]))
			created.append(path)
			var resource: Resource = entry[1]
			var flags: int = format[1]
			var expected: bool = entry[2]
			assert_eq(
				ResourceSaver.save(
					resource,
					path,
					flags
				),
				OK
			)
			assert_eq(
				_available(host.get_resource_actions(PackedStringArray([path]))[0]),
				expected,
				path
			)
	var marker: String = root.path_join("executed")
	var script_path: String = root.path_join("child.gd")
	var gd: FileAccess = FileAccess.open(script_path, FileAccess.WRITE)
	assert_true(gd.store_string("@tool\nextends GFFlowGraph\nstatic func _static_init() -> void:\n\tFileAccess.open(\"%s\", FileAccess.WRITE).close()\n" % marker))
	gd.close()
	created.append(script_path)
	var text_path: String = root.path_join("external.tres")
	var file: FileAccess = FileAccess.open(text_path, FileAccess.WRITE)
	assert_true(file.store_string('[gd_resource type="Resource" format=3]\n[ext_resource type="Script" path="%s" id="s"]\n[resource]\n"scr\\u0069pt" = ExtResource("s")\n' % script_path))
	file.close()
	created.append(text_path)
	assert_true(_available(host.get_resource_actions(PackedStringArray([text_path]))[0]))
	gd = FileAccess.open(script_path, FileAccess.WRITE)
	assert_true(gd.store_string('@tool\nextends r"res://addons/gf/extensions/flow/resources/gf_flow_graph.gd"\nstatic func _static_init() -> void:\n\tFileAccess.open("%s", FileAccess.WRITE).close()\n' % marker))
	gd.close()
	assert_true(_available(host.get_resource_actions(PackedStringArray([text_path]))[0]))
	assert_false(FileAccess.file_exists(marker))
	var classes_path: String = root.path_join("graph_types.gd")
	var class_file: FileAccess = FileAccess.open(classes_path, FileAccess.WRITE)
	var declarations: String = "\n".join(
		[
			'extends RefCounted; const Example = "; const SemicolonBase = Resource"; const SemicolonBase = preload("res://addons/gf/extensions/flow/resources/gf_flow_graph.gd")',
			"class SemicolonLeaf extends SemicolonBase: pass",
			'const SCRIPT_PATH = "res://addons/gf/extensions/flow/resources/gf_flow_graph.gd"',
			"const IndirectBase = preload(SCRIPT_PATH)",
			"class IndirectLeaf extends IndirectBase: pass",
			'var details: Dictionary = {"name": get("script")}; const DictionaryBase = SemicolonBase',
			"class DictionaryLeaf extends DictionaryBase: pass",
			"class GraphBase extends GFFlowGraph: pass",
			"class IndirectFamily extends IndirectBase:",
			"\tclass Shadowed extends GraphBase: pass",
			"class GraphBranch extends GraphBase: pass",
			"class GraphFamily:",
			"\tclass LocalBase extends GraphBranch: pass",
			"\tclass Holder:",
			"\t\tclass Leaf extends LocalBase: pass",
			"class OtherFamily:",
			"\tclass LocalBase extends Resource: pass",
			"\tclass Leaf extends LocalBase: pass",
			"class InheritedFamily extends GraphFamily:",
			"\tclass InheritedLeaf extends LocalBase: pass",
			"class AliasFamily:",
			"\tconst GraphBase = Resource",
			"\tconst GraphAlias = GraphFamily.LocalBase",
			'\tconst ExternalGraph = preload("res://addons/gf/extensions/flow/resources/gf_flow_graph.gd")',
			'\tconst RawGraph = preload(r"res://addons/gf/extensions/flow/resources/gf_flow_graph.gd")',
			"\tconst EscapedGraph = preload('res://addons/gf/extensions/flow/resources/gf_flow_\\U000067raph.gd')",
			'\tconst LiteralBackslash = preload(r"res://addons/gf/extensions/flow/resources/gf_flow_\\u0067raph.gd")',
			"\tclass LocalLeaf extends GraphBase: pass",
			"\tclass AliasLeaf extends GraphAlias: pass",
			"\tclass PreloadedLeaf extends ExternalGraph: pass",
			"\tclass RawLeaf extends RawGraph: pass",
			"\tclass EscapedLeaf extends EscapedGraph: pass",
			"\tclass LiteralLeaf extends LiteralBackslash: pass",
			"\tconst MultilineGraph = preload(",
			"\t\t# A comment inside the argument list.",
			'\t\t"res://addons/gf/extensions/flow/resources/gf_flow_graph.gd" # script',
			"\t)",
			"\tclass MultilineLeaf extends MultilineGraph: pass",
			"\tfunc make_value() -> void:",
			"\t\tconst GraphBranch = Resource",
			"\t\tpass",
			"\tclass NoMethodShadow extends GraphBranch: pass",
			"\tfunc local_alias() -> void: pass; const SemicolonBase = Resource",
			"\tclass NoInlineMethodShadow extends SemicolonBase: pass",
			"class QualifiedLeaf extends InheritedFamily.LocalBase: pass",
			"static func _static_init() -> void:",
			"\tFileAccess.open(\"%s\", FileAccess.WRITE).close()" % marker,
		]
	)
	assert_true(class_file.store_string(declarations))
	class_file.close()
	created.append(classes_path)
	var members: Dictionary[String, bool] = {
		"GraphBase": true,
		"SemicolonLeaf": true,
		"IndirectLeaf": false,
		"IndirectFamily.Shadowed": false,
		"DictionaryLeaf": true,
		"AliasFamily.NoInlineMethodShadow": true,
		"GraphBranch": true,
		"GraphFamily.Holder.Leaf": true,
		"OtherFamily.Leaf": false,
		"InheritedFamily.InheritedLeaf": true,
		"AliasFamily.LocalLeaf": false,
		"AliasFamily.AliasLeaf": true,
		"AliasFamily.PreloadedLeaf": true,
		"AliasFamily.RawLeaf": true,
		"AliasFamily.EscapedLeaf": true,
		"AliasFamily.LiteralLeaf": false,
		"AliasFamily.MultilineLeaf": true,
		"AliasFamily.NoMethodShadow": true,
		"QualifiedLeaf": true,
		"OtherFamily.Holder.Leaf": false,
	}
	for member: String in members:
		gd = FileAccess.open(script_path, FileAccess.WRITE)
		assert_true(gd.store_string('@tool\nextends "graph_types.gd".%s\n' % member))
		gd.close()
		assert_eq(
			_available(host.get_resource_actions(PackedStringArray([text_path]))[0]),
			members[member],
			member
		)
	class_file = FileAccess.open(classes_path, FileAccess.WRITE)
	assert_true(class_file.store_string("extends RefCounted\nclass First extends Second: pass\nclass Second extends First: pass\n"))
	class_file.close()
	gd = FileAccess.open(script_path, FileAccess.WRITE)
	assert_true(gd.store_string('@tool\nextends "graph_types.gd".First\n'))
	gd.close()
	assert_false(_available(host.get_resource_actions(PackedStringArray([text_path]))[0]))
	class_file = FileAccess.open(classes_path, FileAccess.WRITE)
	var shadowed: String = ("extends RefCounted\nclass Candidate extends GFFlowGraph: pass\nclass Family:\n\tclass Child extends Candidate: pass\n\t#" + "x".repeat(1024 * 1024) + "\n\tclass Candidate extends Resource: pass\n")
	assert_true(class_file.store_string(shadowed))
	class_file.close()
	gd = FileAccess.open(script_path, FileAccess.WRITE)
	assert_true(gd.store_string('@tool\nextends "graph_types.gd".Family.Child\n'))
	gd.close()
	assert_false(_available(host.get_resource_actions(PackedStringArray([text_path]))[0]))
	class_file = FileAccess.open(classes_path, FileAccess.WRITE)
	assert_true(class_file.store_string("extends RefCounted\nclass Family extends GFFlowGraph:\n\tclass Plain extends Resource: pass\n"))
	class_file.close()
	var partial: String = 'extends "graph_types.gd".Family ' + "\\\n"
	var padding: String = "#" + "x".repeat(1024 * 1024 - partial.length() - 2) + "\n"
	gd = FileAccess.open(script_path, FileAccess.WRITE)
	assert_true(gd.store_string(padding + partial + "    .Plain\n"))
	gd.close()
	assert_false(
		_available(host.get_resource_actions(PackedStringArray([text_path]))[0]),
		"A truncated continuation must not admit its shorter base."
	)
	assert_false(FileAccess.file_exists(marker))
	assert_true(navigator.paths.is_empty())
	host.clear()
	for path: String in created:
		assert_eq(
			DirAccess.remove_absolute(path),
			OK
		)
	if FileAccess.file_exists(marker):
		var _removed: Error = DirAccess.remove_absolute(marker)
	assert_eq(
		DirAccess.remove_absolute(root),
		OK
	)


func test_embedded_script_matches_only_declarations_within_the_utf8_byte_budget() -> void:
	var root: String = "user://gf_script_budget_%d" % Time.get_ticks_usec()
	var comment: String = "#" + "测".repeat(360000) + "\n"
	var declaration: String = "extends GFFlowGraph\n"
	for within_prefix: bool in [true, false]:
		var script: GDScript = GDScript.new()
		script.source_code = declaration + comment if within_prefix else comment + declaration
		assert_eq(
			script.reload(),
			OK
		)
		var sample: Resource = script.new()
		assert_true(sample is GFFlowGraph)
		for extension: String in ["tres", "res"]:
			var path: String = (
				"%s_%s.%s"
				% [
					root,
					str(within_prefix),
					extension,
				]
			)
			assert_eq(
				ResourceSaver.save(sample, path),
				OK
			)
			assert_eq(
				_IDENTITY.classify(
					path,
					"Resource",
					["GFFlowGraph"]
				),
				_IDENTITY.MatchResult.MATCH if within_prefix else _IDENTITY.MatchResult.UNKNOWN,
				path
			)
			assert_eq(
				DirAccess.remove_absolute(path),
				OK
			)


func test_previous_workspace_id_cannot_invoke_the_current_task() -> void:
	var host: IndexedTypeHost = IndexedTypeHost.new()
	var navigator: Navigator = Navigator.new()
	var page: TaskPage = TaskPage.new()
	add_child_autofree(page)
	navigator.page = page
	var task: Dictionary = _normalized_task()
	task["source_id"] = "fixture.open"
	host.configure(
		[task],
		[],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	assert_false(_ok(host.request_workspace_task("fixture:open")))
	assert_true(navigator.paths.is_empty())
	host.clear()


func test_global_resource_classes_match_native_action_types_without_loading_scripts() -> void:
	var host: IndexedTypeHost = IndexedTypeHost.new()
	var navigator: Navigator = Navigator.new()
	var page: TaskPage = TaskPage.new()
	add_child(page)
	navigator.page = page
	var action: Dictionary = _normalized_task()
	action["resource_types"] = ["Resource"]
	action["max_selection"] = 1
	host.configure(
		[],
		[action],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	var paths: PackedStringArray = PackedStringArray([_PAGE_PATH])
	for indexed_type: String in [
		"Resource",
		"GFAssetCatalogEntry",
		"GFAssetCatalog",
		"GradientTexture2D",
	]:
		host.indexed_type = indexed_type
		assert_true(
			_available(host.get_resource_actions(paths)[0]),
			indexed_type
		)
	assert_true(
		navigator.paths.is_empty(),
		"类型适用性查询不能打开页面或执行接收器。"
	)
	host.indexed_type = "GFAssetCatalogEntry"
	page.response = {
		"ok": true,
		"status": "source_selected",
		"data": { "resource": "fixture" },
	}
	var report: Dictionary = host.request_resource_action("fixture:create", paths)
	assert_true(_ok(report))
	assert_eq(
		str(report.get("status")),
		"source_selected"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(report, "receiver_report"),
		GFVariantData.as_dictionary(page.response)
	)
	assert_eq(
		page.calls,
		["new_resource"]
	)
	for indexed_type: String in [
		"UnknownProjectResource",
		"Node2D",
		"GFEditorToolContext",
		"",
	]:
		host.indexed_type = indexed_type
		assert_false(
			_available(host.get_resource_actions(paths)[0]),
			indexed_type
		)
		assert_false(_ok(host.request_resource_action("fixture:create", paths)))
	assert_eq(
		page.calls,
		["new_resource"],
		"非法或非 Resource 类型不能路由到接收器。"
	)
	action["resource_types"] = ["Texture2D"]
	host.configure(
		[],
		[action],
		[
			{ "path": _PAGE_PATH },
		],
		navigator
	)
	host.indexed_type = "GFAssetCatalogEntry"
	assert_false(_available(host.get_resource_actions(paths)[0]))
	host.indexed_type = "GradientTexture2D"
	assert_true(_available(host.get_resource_actions(paths)[0]))
	host.clear()
	page.free()


func test_oversized_extension_contribution_does_not_starve_later_valid_records() -> void:
	var oversized: GFExtensionManifest = _make_budget_manifest(0, 4_194_305)
	var valid: GFExtensionManifest = _make_budget_manifest(1, 0)
	var report: Dictionary = _HOST_SCRIPT.collect_extension_records([oversized, valid])
	var records: Array = GFVariantData.get_option_array(report, "task_records")
	assert_eq(
		records.size(),
		1,
		"单文件超限必须跳过，不能耗尽后续扩展的总预算。"
	)
	if records.size() == 1:
		assert_eq(
			str(GFVariantData.as_dictionary(records[0]).get("owner_package_id")),
			valid.id
		)
	_remove_budget_manifest(oversized)
	_remove_budget_manifest(valid)


func test_only_an_omitted_extension_group_uses_the_editor_language() -> void:
	var manifest: GFExtensionManifest = _make_budget_manifest(0, 0)
	var path: String = manifest.root_path.path_join("editor/gf_tool_contribution.json")
	var data: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(FileAccess.get_file_as_string(path)))
	var tasks: Array = data["task_records"]
	var declared: Dictionary = GFVariantData.as_dictionary(tasks[0]).duplicate()
	declared["source_id"] = "project"
	declared["group"] = "常用"
	tasks.append(declared)
	_write_json(path, data)
	var report: Dictionary = _HOST_SCRIPT.collect_extension_records([manifest])
	_remove_budget_manifest(manifest)
	var records: Array = report["task_records"]
	assert_eq(
		records.size(),
		2
	)
	if records.size() == 2:
		var implicit_group: String = GFVariantData.get_option_string(
			GFVariantData.as_dictionary(records[0]),
			"group"
		)
		var declared_group: String = GFVariantData.get_option_string(
			GFVariantData.as_dictionary(records[1]),
			"group"
		)
		assert_eq(
			GFEditorText.display(implicit_group, "en"),
			GFEditorText.text("editor.workspace_home.general", "en")
		)
		assert_eq(
			GFEditorText.display(declared_group, "en"),
			"常用"
		)


func test_extension_contribution_total_budget_stops_after_four_mebibytes() -> void:
	var manifests: Array[GFExtensionManifest] = []
	for index: int in range(5):
		manifests.append(_make_budget_manifest(index, 1_048_576))
	var report: Dictionary = _HOST_SCRIPT.collect_extension_records(manifests)
	var records: Array = GFVariantData.get_option_array(report, "task_records")
	assert_eq(
		records.size(),
		4
	)
	for index: int in range(
		mini(
			4,
			records.size()
		)
	):
		assert_eq(
			str(GFVariantData.as_dictionary(records[index]).get("owner_package_id")),
			manifests[index].id
		)
	for manifest: GFExtensionManifest in manifests:
		_remove_budget_manifest(manifest)


func test_records_reject_arbitrary_handlers_cross_owner_targets_and_duplicates() -> void:
	var pages: Dictionary = { _PAGE_PATH: "fixture" }
	var raw: Dictionary = _local_task()
	var report: Dictionary = _RECORDS_SCRIPT.parse_records(
		[raw],
		"fixture",
		pages
	)
	assert_eq(
		_errors(report),
		[]
	)
	raw["handler"] = "delete_everything"
	assert_false(
		_errors(
			_RECORDS_SCRIPT.parse_records(
				[raw],
				"fixture",
				pages
			)
		).is_empty()
	)
	var _erased: bool = raw.erase("handler")
	raw["owner_package_id"] = "other"
	assert_false(
		_errors(
			_RECORDS_SCRIPT.parse_records(
				[raw],
				"fixture",
				pages
			)
		).is_empty()
	)
	var _owner_erased: bool = raw.erase("owner_package_id")
	assert_false(
		_errors(
			_RECORDS_SCRIPT.parse_records(
				[raw, raw],
				"fixture",
				pages
			)
		).is_empty()
	)


func test_resource_actions_require_finite_native_types_and_selection_budget() -> void:
	var raw: Dictionary = _local_task()
	raw["resource_types"] = ["PackedScene"]
	raw["max_selection"] = 1
	var pages: Dictionary = { _PAGE_PATH: "fixture" }
	assert_eq(
		_errors(
			_RECORDS_SCRIPT.parse_records(
				[raw],
				"fixture",
				pages,
				true
			)
		),
		[]
	)
	raw["max_selection"] = 0
	assert_false(
		_errors(
			_RECORDS_SCRIPT.parse_records(
				[raw],
				"fixture",
				pages,
				true
			)
		).is_empty()
	)
	raw["max_selection"] = 1
	raw["resource_types"] = ["ProjectScriptThatMustNotLoad"]
	assert_false(
		_errors(
			_RECORDS_SCRIPT.parse_records(
				[raw],
				"fixture",
				pages,
				true
			)
		).is_empty()
	)


func test_extension_tool_contribution_accepts_only_the_current_schema() -> void:
	var data: Dictionary = {
		"extension_id": "author.fixture",
		"editor_dock_paths": [_PAGE_PATH],
	}
	for version: Variant in [
		2,
		3,
		4,
		6,
		5.5,
		"5",
		true,
	]:
		data["schema_version"] = version
		assert_false(
			_ok(_EXTENSION_SCRIPT.parse_dictionary(data)),
			str(version)
		)
	data["schema_version"] = 5
	data["task_records"] = [_local_task()]
	assert_true(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))
	data["arbitrary_loader"] = "script.gd"
	assert_false(_ok(_EXTENSION_SCRIPT.parse_dictionary(data)))


func test_builtin_manifest_accepts_only_v6_and_routes_its_declared_placements() -> void:
	var data: Dictionary = {
		"schema_version": 6,
		"package_id": "fixture",
		"dock_records": [
			{
				"owner_package_id": "fixture",
				"source_id": "page",
				"path": _PAGE_PATH,
				"label": "Fixture",
				"short_label": "Fixture",
				"presentation": "window",
				"order": 0,
			},
		],
	}
	var path: String = "user://gf_workspace_contribution_test.json"
	var task: Dictionary = _local_task()
	task["placements"] = ["project_menu"]
	data["task_records"] = [task]
	_write_json(path, data)
	var report: Dictionary = _READER_SCRIPT.load_manifest_report(path)
	assert_true(_ok(report))
	var dock: Dictionary = report["records"]["dock_records"][0]
	var action: Dictionary = report["records"]["task_records"][0]
	assert_eq(
		GFVariantData.get_option_string(dock, "presentation"),
		"window"
	)
	assert_eq(
		GFVariantData.get_option_array(action, "placements"),
		["project_menu"]
	)
	for version: Variant in [
		4,
		5,
		7,
		6.5,
		"6",
		true,
		null,
	]:
		data["schema_version"] = version
		_write_json(path, data)
		var invalid: Dictionary = _READER_SCRIPT.load_manifest_report(path)
		assert_false(
			_ok(invalid),
			str(version)
		)
		var issue: Dictionary = invalid["issues"][0]
		var records: Dictionary = invalid["records"]
		var tasks: Array = records["task_records"]
		assert_eq(
			GFVariantData.get_option_string(issue, "kind"),
			"unsupported_schema_version"
		)
		assert_eq(tasks, [])
	var _removed: Error = DirAccess.remove_absolute(path)


func test_builtin_authoring_records_route_to_their_own_contributed_pages() -> void:
	var report: Dictionary = _CATALOG_SCRIPT.load_catalog_report("res://addons/gf/gf_builtin_tool_contributions.json")
	assert_true(_ok(report))
	var records: Dictionary = report.get("records", {})
	var tasks: Array = records.get("task_records", [])
	var actions: Array = records.get("resource_action_records", [])
	assert_true(
		tasks.any(
			func(record: Dictionary) -> bool:
				return record.get("source_id") == "gf.tool.ui_review:ui_review.task.compare" and record.get("page_path") == "res://addons/gf/tools/ui_review/editor/gf_ui_review_dock.gd",
		)
	)
	assert_true(
		tasks.any(
			func(record: Dictionary) -> bool:
				return record.get("source_id") == "gf.tool.asset_browser:asset_browser.task.browse",
		)
	)
	assert_true(
		tasks.any(
			func(record: Dictionary) -> bool:
				return record.get("source_id") == "gf.tool.config_pipeline:config_pipeline.task.export",
		)
	)
	assert_true(
		tasks.any(
			func(record: Dictionary) -> bool:
				return (record.get("source_id") == "gf.tool.project_bootstrap:project_bootstrap.task.create" and record.get("action_id") == "create_module"),
		)
	)
	assert_true(
		actions.any(
			func(record: Dictionary) -> bool:
				return (
					record.get("source_id") == "gf.tool.scene_placement:scene_placement.action.select_scene"
					and record.get("resource_types") == ["PackedScene"]
					and record.get("max_selection") == 1
				),
		)
	)
	for extension: String in [
		"action_queue",
		"flow",
		"save",
	]:
		var path: String = "res://addons/gf/extensions/%s/editor/gf_tool_contribution.json" % extension
		var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var parsed: Dictionary = _EXTENSION_SCRIPT.parse_dictionary(
			raw,
			"gf." + extension
		)
		assert_true(
			_ok(parsed),
			path
		)
		var data: Dictionary = parsed.get("data", {})
		var extension_tasks: Array = data.get("task_records", [])
		if extension == "action_queue":
			var actions_on_page: Array[String] = []
			for task: Dictionary in extension_tasks:
				actions_on_page.append(str(task.get("action_id", "")))
			actions_on_page.sort()
			assert_eq(
				actions_on_page,
				["new_resource", "ui_motion"],
				path
			)
		else:
			assert_eq(
				extension_tasks.size(),
				1,
				path
			)


# --- 私有/辅助方法 ---

func _make_budget_manifest(index: int, target_size: int) -> GFExtensionManifest:
	var manifest: GFExtensionManifest = GFExtensionManifest.new()
	manifest.id = "fixture.budget%d" % index
	manifest.root_path = (
		"user://gf_workspace_budget_%d_%d"
		% [Time.get_ticks_usec(), index]
	)
	var directory: String = manifest.root_path.path_join("editor")
	assert_eq(
		DirAccess.make_dir_recursive_absolute(directory),
		OK
	)
	var data: Dictionary = {
		"schema_version": 5,
		"extension_id": manifest.id,
		"editor_dock_paths": ["editor/page.gd"],
		"task_records": [
			{
				"source_id": "create",
				"title": "Budget",
				"page_path": "editor/page.gd",
			},
		],
	}
	var text: String = JSON.stringify(data)
	if target_size > text.to_utf8_buffer().size():
		text += " ".repeat(target_size - text.to_utf8_buffer().size())
	var file: FileAccess = FileAccess.open(
		directory.path_join("gf_tool_contribution.json"),
		FileAccess.WRITE
	)
	assert_not_null(file)
	if file != null:
		assert_true(file.store_string(text))
		file.close()
	return manifest


func _remove_budget_manifest(manifest: GFExtensionManifest) -> void:
	var directory: String = manifest.root_path.path_join("editor")
	assert_eq(
		DirAccess.remove_absolute(directory.path_join("gf_tool_contribution.json")),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(directory),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(manifest.root_path),
		OK
	)


func _local_task() -> Dictionary:
	return {
		"source_id": "create",
		"title": "创建示例",
		"page_path": _PAGE_PATH,
		"action_id": "new_resource",
	}


func _normalized_task() -> Dictionary:
	var record: Dictionary = _local_task()
	record["source_id"] = "fixture:create"
	return record


func _errors(report: Dictionary) -> Array:
	var errors: Array = report["errors"]
	return errors


func _ok(report: Dictionary) -> bool:
	return report.get("ok", false) == true


func _available(report: Dictionary) -> bool:
	return report.get("available", false) == true


func _write_json(path: String, data: Dictionary) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	if file != null:
		var _stored: bool = file.store_string(JSON.stringify(data))
		file.close()
