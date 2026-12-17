## Tests the internal module ownership boundary of the optional AI Developer Kit.
extends GutTest

const ADDON_ROOT: String = "res://addons/gf/tools/ai_developer"
const PACKAGE_PATH: String = "res://packages/tools/gf.tool.ai_developer.json"


func test_module_api_matches_native_nodes_and_equivalent_lookup_paths() -> void:
	var names: PackedStringArray = ClassDB.get_inheriters_from_class(&"Node")
	var _root_added: bool = names.append("Node")
	var catalog: PackedStringArray = FileAccess.get_file_as_string(ADDON_ROOT.path_join("gf_ai/native_nodes.txt")).split("\n", false)
	for type_name: String in names:
		if ClassDB.class_get_api_type(type_name) in [ClassDB.API_CORE, ClassDB.API_EDITOR]:
			assert_true(
				catalog.has(type_name),
				type_name
			)
	for node: Node in [Node2D.new(), Control.new()]:
		add_child_autofree(node)
		for path: NodePath in [
			^"/root/Gf",
			^"/root//Gf",
			^"/root/./Gf",
			^"//root/Gf/",
		]:
			assert_same(
				node.get_node(path),
				Gf
			)


func test_runtime_and_compile_time_loads_resolve_the_same_framework_script() -> void:
	var script: Script = preload("../../../../addons/gf/kernel/core/gf_json_document_reader.gd")
	assert_same(
		load("addons/gf/kernel/core/gf_json_document_reader.gd"),
		script
	)
	assert_same(
		ResourceLoader.load("addons/gf/kernel/core/gf_json_document_reader.gd"),
		script
	)
	assert_same(script, GFJsonDocumentReader)


func test_module_api_grouped_lookups_and_forward_loads_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_access.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var checks: Array = GFVariantData.as_array(instance.call(&"run"))
	assert_eq(
		checks,
		[
			true,
			true,
			true,
			true,
			true,
			true,
			true,
			true,
		]
	)


func test_module_api_enum_receivers_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_enums.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: RefCounted = script.new()
	var expected: Array = []
	for _i: int in 9:
		expected.append(GFJsonDocumentReader.Root.OBJECT)
	assert_eq(
		GFVariantData.as_array(instance.call(&"run")),
		expected
	)


func test_module_api_node_path_receivers_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_node_paths.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	var local: Node = Node.new()
	local.name = "Gf"
	instance.add_child(local)
	local.owner = instance
	local.unique_name_in_owner = true
	add_child_autofree(instance)
	var nodes: Array = GFVariantData.as_array(instance.call(&"local_nodes"))
	assert_eq(
		nodes.size(),
		3
	)
	for node: Variant in nodes:
		assert_true(is_same(node, local))
		assert_false(is_same(node, Gf))
	for method: StringName in [
		&"direct",
		&"class_chain",
		&"local_chain",
		&"plain_field",
		&"setter",
		&"getter",
		&"with_comment",
		&"continued",
		&"mapped",
	]:
		var values: Array = GFVariantData.as_array(instance.call(method))
		assert_true(
			is_same(
				values[0],
				Gf
			),
			str(method)
		)
		assert_eq(
			GFVariantData.to_bool(values[1]),
			Gf.has_architecture()
		)


func test_grouped_receivers_and_relative_node_paths_match_godot() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_receiver_boundaries.gd.txt")
	var status: Error = script.reload()
	assert_eq(status, OK)
	if status != OK:
		return
	var instance: Node = script.new()
	var child: Node = Node.new()
	child.name = "Gf"
	instance.add_child(child)
	get_tree().root.add_child(instance)
	var active: bool = Gf.has_architecture()
	for flag: bool in [true, false]:
		var branch: bool = flag or active
		assert_eq(
			GFVariantData.as_array(instance.call(&"branches", flag)),
			[
				branch,
				branch,
				branch,
				active,
				not flag and active,
			]
		)
	assert_true(
		is_same(
			instance.call(&"loaded", false),
			Gf.get_script()
		)
	)
	var skipped: Variant = instance.call(&"loaded", true)
	assert_true(skipped == null)
	var parents: Array = GFVariantData.as_array(instance.call(&"parent_paths"))
	assert_eq(
		parents,
		[
			Gf,
			Gf,
			Gf,
			active,
		]
	)
	assert_eq(
		GFVariantData.as_array(instance.call(&"child_paths")),
		[
			child,
			child,
			child,
		]
	)
	instance.free()


func test_getter_match_and_default_receivers_follow_runtime_values() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_receiver_sources.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var active: bool = Gf.has_architecture()
	assert_true(
		is_same(
			instance.call(&"read_gf"),
			active
		)
	)
	assert_true(
		is_same(
			instance.call(&"read_local"),
			777
		)
	)
	assert_true(
		is_same(
			instance.call(&"capture"),
			active
		)
	)
	assert_true(
		is_same(
			instance.call(&"optional"),
			active
		)
	)


func test_array_callback_bindings_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_array_callbacks.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	_assert_service_results(
		instance.call(&"framework"),
		34,
		Gf.has_architecture()
	)
	_assert_service_results(
		instance.call(&"unrelated"),
		16,
		"local"
	)


func test_literal_selections_and_both_conditional_arms_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_literal_receivers.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var active: bool = Gf.has_architecture()
	for flag: bool in [true, false]:
		_assert_service_results(
			instance.call(&"exact", flag),
			111,
			active
		)
		var expected: Variant = active
		if not flag:
			expected = "local"
		_assert_service_results(
			instance.call(&"branches", flag),
			14,
			expected
		)
	_assert_service_results(
		instance.call(&"unrelated", "key"),
		39,
		"local"
	)
	_assert_service_results(
		instance.call(
			&"dynamic",
			1,
			"key"
		),
		4,
		active
	)
	assert_eq(
		GFVariantData.as_array(
			instance.call(
				&"dynamic",
				0,
				"key"
			)
		),
		[
			"local",
			active,
			"local",
			active,
		]
	)


func _assert_service_results(
	raw: Variant,
	count: int,
	expected: Variant
) -> void:
	var results: Array = GFVariantData.as_array(raw)
	assert_eq(
		results.size(),
		count
	)
	for result: Variant in results:
		assert_true(is_same(result, expected))


func test_property_and_branch_assignments_match_runtime_receivers() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_assignment_flow.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var active: bool = Gf.has_architecture()
	var local: Variant = instance.get("active")
	assert_true(
		is_same(
			instance.call(
				&"select",
				true,
				local
			),
			777
		)
	)
	assert_true(
		is_same(
			instance.call(
				&"select",
				true,
				null
			),
			active
		)
	)
	assert_eq(
		GFVariantData.as_array(instance.call(&"assign")),
		[active, active]
	)
	assert_true(
		is_same(
			instance.get("active"),
			Gf
		)
	)
	assert_eq(
		GFVariantData.as_array(await instance.call(&"capture")),
		[
			active,
			active,
			777,
			active,
		]
	)


func test_module_property_receivers_match_godot() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_property_receivers.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var active: bool = Gf.has_architecture()
	var expected: Array = []
	assert_eq(
		expected.resize(16),
		OK
	)
	expected.fill(active)
	expected.append("LOCAL")
	assert_eq(
		GFVariantData.as_array(instance.call(&"run")),
		expected
	)


func test_audited_node_identities_and_native_branches_match_godot() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_node_identity.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var nodes: Array = GFVariantData.as_array(instance.call(&"nodes"))
	nodes.append_array(GFVariantData.as_array(instance.call(&"subname_nodes")))
	var methods: Array = GFVariantData.as_array(instance.call(&"methods"))
	methods.append_array(GFVariantData.as_array(instance.call(&"subname_methods")))
	assert_eq(
		nodes.size(),
		14
	)
	assert_eq(
		methods.size(),
		14
	)
	for node: Variant in nodes:
		assert_true(is_same(node, Gf))
	for value: Variant in methods:
		assert_eq(
			GFVariantData.to_bool(value),
			Gf.has_architecture()
		)
	for method: StringName in [
		&"direct",
		&"conditional",
		&"typed",
	]:
		assert_true(GFVariantData.to_bool(instance.call(method)))


func test_module_api_receiver_identity_matches_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_receiver_identity.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: Node = script.new()
	add_child_autofree(instance)
	var nodes: Array = GFVariantData.as_array(instance.call(&"known_paths"))
	assert_eq(
		nodes.size(),
		5
	)
	for node: Variant in nodes:
		assert_true(is_same(node, Gf))
	var paths: Array = GFVariantData.as_array(instance.call(&"tree_paths"))
	assert_eq(
		paths.size(),
		5
	)
	for node: Variant in paths:
		assert_true(is_same(node, Gf))
	assert_eq(
		GFVariantData.as_array(instance.call(&"loop_and_super")),
		[
			true,
			false,
			true,
			false,
		]
	)
	var fields: Array = GFVariantData.as_array(instance.call(&"fields"))
	assert_eq(
		fields.size(),
		4
	)
	for value: Variant in fields:
		assert_eq(
			GFVariantData.to_bool(value),
			Gf.has_architecture()
		)
	assert_true(
		is_same(
			instance.call(&"lookup", ^"/root/Gf"),
			Gf
		)
	)
	assert_true(
		is_same(
			instance.call(&"lookup", ^"."),
			instance
		)
	)
	assert_eq(
		GFVariantData.as_array(instance.call(&"dispatch")),
		[
			true,
			false,
			true,
			false,
			false,
			true,
		]
	)


func test_module_api_argument_lambdas_and_typed_dispatch_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_dispatch.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: RefCounted = script.new()
	var expected: Array = [
		true,
		true,
		true,
		true,
		true,
		true,
		false,
		true,
		false,
		true,
		true,
		false,
		true,
		true,
	]
	assert_eq(
		GFVariantData.as_array(instance.call(&"run")),
		expected
	)


func test_module_api_inheritance_and_lambda_captures_match_the_engine() -> void:
	var script: GDScript = GDScript.new()
	script.source_code = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_scopes.gd.txt")
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: RefCounted = script.new()
	assert_eq(
		GFVariantData.as_array(instance.call(&"run")),
		[
			true,
			true,
			false,
			true,
			true,
		]
	)


func test_module_api_bindings_match_the_engine() -> void:
	var source: String = FileAccess.get_file_as_string("res://tests/gf_core/tools/ai_developer/module_bindings.gd.txt")
	var script: GDScript = GDScript.new()
	script.source_code = source
	var result: Error = script.reload()
	assert_eq(result, OK)
	if result != OK:
		return
	var instance: RefCounted = script.new()
	var command_path: String = "res://addons/gf/kernel/base/gf_command.gd"
	assert_eq(
		GFVariantData.as_array(instance.call(&"run")),
		[
			command_path,
			command_path,
			42,
			42,
			42,
			[42],
			true,
			42,
			42,
			42,
			42,
			42,
		]
	)


func test_ai_developer_package_declares_optional_tool_boundary() -> void:
	var package: Dictionary = _load_json_dictionary(PACKAGE_PATH)

	assert_eq(
		GFVariantData.get_option_string(package, "id"),
		"gf.tool.ai_developer"
	)
	assert_eq(
		GFVariantData.get_option_string(package, "kind"),
		"tool"
	)
	assert_eq(
		GFVariantData.get_option_array(package, "dependencies"),
		["gf.kernel"]
	)
	assert_eq(
		GFVariantData.get_option_array(package, "paths"),
		["addons/gf/tools/ai_developer/**"]
	)


func test_ai_developer_schemas_and_templates_are_valid_json() -> void:
	for relative_path: String in [
		"schemas/project_contract.schema.json",
		"schemas/project_snapshot.schema.json",
		"schemas/feedback_candidate.schema.json",
		"schemas/capability_catalog.schema.json",
		"schemas/recipe_catalog.schema.json",
		"templates/gf_project_contract.json",
		"templates/feedback_candidate.json",
		"knowledge/capabilities.json",
		"knowledge/recipes.json",
	]:
		var data: Dictionary = _load_json_dictionary(ADDON_ROOT.path_join(relative_path))
		assert_false(
			data.is_empty(),
			"%s must contain a JSON object." % relative_path
		)


func test_ai_developer_api_index_matches_installed_framework_version() -> void:
	var index: Dictionary = _load_json_dictionary(ADDON_ROOT.path_join("knowledge/api_index.json"))
	var plugin_config: ConfigFile = ConfigFile.new()
	var load_error: Error = plugin_config.load("res://addons/gf/plugin.cfg")

	assert_eq(
		load_error,
		OK,
		"GF plugin.cfg must be readable."
	)
	assert_eq(
		GFVariantData.get_option_string(index, "framework_version"),
		str(
			plugin_config.get_value(
				"plugin",
				"version",
				""
			)
		),
		"AI API knowledge must be version-bound to the installed GF release."
	)
	assert_gt(
		GFVariantData.get_option_int(index, "class_count"),
		500,
		"AI API index must cover the public GF surface."
	)
	assert_false(GFVariantData.get_option_dictionary(index, "classes").is_empty())
	assert_eq(
		GFVariantData.get_option_int(index, "schema_version"),
		3
	)
	assert_eq(
		GFVariantData.get_option_int(index, "autoload_count"),
		1
	)
	var autoloads: Dictionary = GFVariantData.get_option_dictionary(index, "autoloads")
	var gf_owner: Dictionary = GFVariantData.get_option_dictionary(autoloads, "Gf")
	assert_eq(
		GFVariantData.get_option_string(gf_owner, "owner_kind"),
		"autoload"
	)
	assert_eq(
		GFVariantData.get_option_string(gf_owner, "package_id"),
		"gf.kernel"
	)
	assert_eq(
		GFVariantData.get_option_string(gf_owner, "path"),
		"addons/gf/kernel/core/gf.gd"
	)
	assert_false(GFVariantData.get_option_dictionary(index, "classes").has("Gf"))


func test_ai_developer_skill_feedback_and_migration_policy_are_shipped() -> void:
	var skill_path: String = ADDON_ROOT.path_join("templates/skills/gf-project-development/SKILL.md")
	var feedback_path: String = ADDON_ROOT.path_join("knowledge/feedback.md")
	var migration_path: String = ADDON_ROOT.path_join("knowledge/migration.md")
	var skill_text: String = FileAccess.get_file_as_string(skill_path)
	var feedback_text: String = FileAccess.get_file_as_string(feedback_path)
	var migration_text: String = FileAccess.get_file_as_string(migration_path)

	assert_true(FileAccess.file_exists(skill_path))
	assert_true(skill_text.begins_with("---\nname: gf-project-development\n"))
	assert_true(feedback_text.contains("MCP intentionally cannot submit"))
	assert_true(feedback_text.contains("interactive terminal"))
	assert_true(migration_text.contains("expected-plan-sha256"))
	assert_true(migration_text.contains("MCP exposes the read-only plan only"))
	assert_true(migration_text.contains("decision_state: pending_review"))
	assert_true(migration_text.contains("Project snapshots are generated evidence"))


func _load_json_dictionary(path: String) -> Dictionary:
	assert_true(
		FileAccess.file_exists(path),
		"%s must exist." % path
	)
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_true(
		value is Dictionary,
		"%s must parse as a JSON Dictionary." % path
	)
	return GFVariantData.as_dictionary(value)
