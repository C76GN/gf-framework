## 验证框架 GDScript 文件的 section 布局约束。
extends GutTest


# --- 常量 ---

const SOURCE_ROOT: String = "res://addons/gf"
const TEST_ROOT: String = "res://tests/gf_core"
const SECTION_PREFIX: String = "# --- "
const SECTION_SUFFIX: String = " ---"
const PRIVATE_SECTION_MARKERS: Array[String] = [
	"私有",
	"内部",
	"辅助",
	"private",
	"internal",
	"helper",
]
const LIFECYCLE_SECTION_MARKERS: Array[String] = [
	"生命周期",
	"回调",
	"callback",
	"callbacks",
	"lifecycle",
]
const SIGNAL_CALLBACK_SECTION_MARKERS: Array[String] = [
	"信号处理",
	"信号回调",
	"signal handler",
	"signal callback",
]
const VARIABLE_SECTION_MARKERS: Array[String] = ["变量", "variable",]
const VIRTUAL_SECTION_MARKERS: Array[String] = [
	"虚方法",
	"可重写",
	"重写钩子",
	"hook",
	"hooks",
	"protected",
	"virtual",
]
const GODOT_CALLBACK_NAMES: Dictionary = {
	"_can_drop_data": true,
	"_can_handle": true,
	"_capture": true,
	"_disable_plugin": true,
	"_draw": true,
	"_drop_data": true,
	"_enter_tree": true,
	"_export_begin": true,
	"_export_end": true,
	"_export_file": true,
	"_exit_tree": true,
	"_finalize": true,
	"_forward_3d_gui_input": true,
	"_generate": true,
	"_get": true,
	"_get_configuration_warnings": true,
	"_get_drag_data": true,
	"_get_name": true,
	"_get_plugin_name": true,
	"_get_property_list": true,
	"_gui_input": true,
	"_handles": true,
	"_has_capture": true,
	"_init": true,
	"_static_init": true,
	"_initialize": true,
	"_input": true,
	"_make_custom_tooltip": true,
	"_notification": true,
	"_parse_begin": true,
	"_parse_category": true,
	"_parse_end": true,
	"_parse_group": true,
	"_parse_property": true,
	"_physics_process": true,
	"_popup_menu": true,
	"_process": true,
	"_property_can_revert": true,
	"_property_get_revert": true,
	"_ready": true,
	"_set": true,
	"_set_read_only": true,
	"_setup_session": true,
	"_shortcut_input": true,
	"_to_string": true,
	"_unhandled_input": true,
	"_unhandled_key_input": true,
	"_update_property": true,
	"_validate_property": true,
}
const SECTION_ORDER_RULES: Array[Dictionary] = [
	{
		"markers": [
			"信号处理",
			"信号回调",
			"signal handler",
			"signal callback",
		],
		"rank": 115,
	},
	{
		"markers": ["信号"],
		"rank": 10,
	},
	{
		"markers": ["枚举"],
		"rank": 20,
	},
	{
		"markers": ["常量"],
		"rank": 30,
	},
	{
		"markers": ["导出变量"],
		"rank": 40,
	},
	{
		"markers": ["公共变量"],
		"rank": 50,
	},
	{
		"markers": ["私有变量", "私有静态变量"],
		"rank": 60,
	},
	{
		"markers": ["@onready"],
		"rank": 70,
	},
	{
		"markers": [
			"生命周期",
			"回调",
			"lifecycle",
			"callback",
		],
		"rank": 80,
	},
	{
		"markers": [
			"公共方法",
			"获取方法",
			"注册方法",
			"事件系统",
			"命令",
			"查询",
		],
		"rank": 90,
	},
	{
		"markers": [
			"虚方法",
			"可重写",
			"hook",
			"virtual",
		],
		"rank": 100,
	},
	{
		"markers": ["框架内部方法", "framework internal"],
		"rank": 105,
	},
	{
		"markers": ["层内方法", "layer internal"],
		"rank": 107,
	},
	{
		"markers": [
			"私有",
			"内部",
			"辅助",
			"private",
			"internal",
			"helper",
		],
		"rank": 110,
	},
	{
		"markers": ["内部类", "subclass"],
		"rank": 120,
	},
]
const GF_VARIANT_ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")
const CONTRACT_SOURCES = preload("res://tests/gf_core/maintenance/helpers/gf_comment_contract_sources.gd")
const STRUCTURE_CACHE_MAX_PATHS: int = 2048
const STRUCTURE_CACHE_MAX_CHARACTERS: int = 32 * 1024 * 1024


# --- 私有变量 ---

var _structure_cache: Dictionary = {}
var _structure_cache_characters: int = 0
var _structure_cache_path_limit: int = STRUCTURE_CACHE_MAX_PATHS
var _structure_cache_character_limit: int = STRUCTURE_CACHE_MAX_CHARACTERS


# --- 生命周期方法 ---

func before_all() -> void:
	_clear_structure_cache()


func after_all() -> void:
	_clear_structure_cache()


# --- 测试用例 ---

func test_underscore_methods_use_matching_sections() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_underscore_method_section_issues(path))

	assert_eq(
		issues,
		[],
		"下划线方法应放在匹配语义的 section 中：\n%s" % _join_lines(issues)
	)


func test_top_level_private_variables_use_private_sections() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_private_variable_section_issues(path))

	assert_eq(
		issues,
		[],
		"私有变量应放在私有变量 section 中：\n%s" % _join_lines(issues)
	)


func test_private_exports_keep_export_sections() -> void:
	for declaration: String in ["@export var _source: Resource", "@export_storage var _configured: bool = false"]:
		assert_true(
			_private_variable_section_is_valid(declaration, "导出变量"),
			"私有性不改变导出声明的分区。"
		)
		assert_false(
			_private_variable_section_is_valid(declaration, "私有变量"),
			"导出声明不能混入普通私有变量。"
		)
	assert_true(_private_variable_section_is_valid("static var _cache: Dictionary = {}", "私有变量"))
	assert_false(_private_variable_section_is_valid("var _cache: Dictionary = {}", "导出变量"))


func test_public_methods_do_not_use_private_sections() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_public_method_in_private_section_issues(path))

	assert_eq(
		issues,
		[],
		"普通公共方法不应放在私有/辅助 section 中：\n%s" % _join_lines(issues)
	)


func test_private_helper_sections_do_not_return_to_public_sections() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_section_regression_issues(path))

	assert_eq(
		issues,
		[],
		"私有/辅助方法 section 后不应再回到普通公共 section：\n%s" % _join_lines(issues)
	)


func test_class_name_files_document_class_before_class_name() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_class_doc_order_issues(path))

	assert_eq(
		issues,
		[],
		"class_name 文件应先写文件级说明再声明 class_name：\n%s" % _join_lines(issues)
	)


func test_top_level_inner_classes_use_inner_class_sections() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_inner_class_section_issues(path))

	assert_eq(
		issues,
		[],
		"顶层内部类应放在内部类 section 中：\n%s" % _join_lines(issues)
	)


func test_top_level_sections_follow_documented_order() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_section_order_issues(path))

	assert_eq(
		issues,
		[],
		"顶层 section 应遵循 CODING_STYLE.md 的布局顺序：\n%s" % _join_lines(issues)
	)


func test_framework_internal_type_section_is_not_treated_as_inner_class() -> void:
	var framework_internal_rank: int = _get_section_order_rank("框架内部方法（类型收窄）")
	var private_helper_rank: int = _get_section_order_rank("私有/辅助方法")

	assert_false(
		_section_is_inner_class_section("框架内部方法（类型收窄）"),
		"“类型”中的“类”不应令框架内部方法 section 被误判为内部类。",
	)
	assert_lt(
		framework_internal_rank,
		private_helper_rank,
		"框架内部方法应按 canonical 顺序排在私有/辅助方法之前。",
	)
	assert_true(
		_section_is_inner_class_section("内部类"),
		"canonical 内部类 section 应继续被识别。"
	)


func test_editor_plugin_native_callbacks_use_callback_sections() -> void:
	for method_name: String in [
		"_forward_3d_gui_input",
		"_popup_menu",
		"_get_plugin_name",
		"_make_custom_tooltip",
		"_handles",
		"_generate",
		"_set_read_only",
		"_update_property",
		"_get_drag_data",
		"_can_drop_data",
		"_drop_data",
	]:
		assert_true(
			_underscore_method_section_is_valid(method_name, "Godot 回调方法"),
			"EditorPlugin 原生虚回调应保留 Godot 回调 section：" + method_name,
		)
	assert_false(
		_underscore_method_section_is_valid("_compute_placement", "Godot 回调方法"),
		"普通私有 helper 不能仅因位于编辑器脚本中就作为 Godot 回调。",
	)


func test_initialize_preserves_native_callback_and_framework_hook_sections() -> void:
	var declares_initialize: bool = false
	for method: Dictionary in ClassDB.class_get_method_list(&"MainLoop", true):
		var method_name: Variant = method.get("name")
		if (
			(
				method_name is String
				or method_name is StringName
			)
			and method_name == &"_initialize"
		):
			declares_initialize = true
			break
	assert_true(declares_initialize, "引擎声明的 MainLoop 原生回调应进入维护布局契约。")
	var source: String = "extends SceneTree\n# --- Godot 回调方法 ---\nfunc _initialize() -> void:\n\tpass\n"
	assert_eq(
		_collect_underscore_method_section_issues_from_source(source, "main_loop_callback.gd"),
		[],
		"SceneTree 继承的原生初始化回调应能使用 Godot 回调分区。",
	)
	var helper_source: String = source.replace("_initialize()", "_initialize_workflow()")
	var helper_issues: Array[String] = _collect_underscore_method_section_issues_from_source(helper_source, "main_loop_helper.gd",)
	assert_eq(
		helper_issues.size(),
		1,
		"相似命名的普通 helper 仍必须满足原有分区约束。"
	)
	assert_true(_join_lines(helper_issues).contains("_initialize_workflow"))
	var hook_source: String = ("extends RefCounted\n# --- 可重写钩子 / 虚方法 ---\n## 初始化框架组件。\n## [br]\n## @api protected\nfunc _initialize() -> bool:\n\treturn true\n")
	assert_eq(
		_collect_underscore_method_section_issues_from_source(hook_source, "framework_initialize_hook.gd"),
		[],
		"同名的框架 protected 初始化钩子应保留原有虚方法分区。",
	)
	var public_source: String = hook_source.replace("可重写钩子 / 虚方法", "公共方法")
	var public_issues: Array[String] = _collect_underscore_method_section_issues_from_source(public_source, "public_initialize_helper.gd",)
	assert_eq(
		public_issues.size(),
		1,
		"初始化名称不能放宽普通公共方法分区。"
	)
	assert_true(_join_lines(public_issues).contains("_initialize"))
	var other_callback_source: String = hook_source.replace("RefCounted", "Node").replace("_initialize", "_ready")
	assert_eq(
		_collect_underscore_method_section_issues_from_source(other_callback_source, "other_native_callback.gd").size(),
		1,
		"初始化的双重角色不能扩展到其他原生回调名称。",
	)


func test_finalize_uses_native_callback_sections() -> void:
	var declares_finalize: bool = false
	for method: Dictionary in ClassDB.class_get_method_list(&"MainLoop", true):
		var method_name: Variant = method.get("name")
		if (
			(
				method_name is String
				or method_name is StringName
			)
			and method_name == &"_finalize"
		):
			declares_finalize = true
			break
	assert_true(declares_finalize, "引擎声明的 MainLoop 结束回调应进入维护布局契约。")
	var source: String = "extends MainLoop\n# --- Godot 回调方法 ---\nfunc _finalize() -> void:\n\tpass\n"
	assert_eq(
		_collect_underscore_method_section_issues_from_source(source, "main_loop_finalize.gd"),
		[],
		"MainLoop 原生结束回调应能使用 Godot 回调分区。"
	)
	var helper_source: String = source.replace("_finalize()", "_finalize_workflow()")
	var helper_issues: Array[String] = _collect_underscore_method_section_issues_from_source(helper_source, "main_loop_finalize_helper.gd")
	assert_eq(
		helper_issues.size(),
		1,
		"相似命名的普通结束 helper 仍必须满足原有分区约束。"
	)
	assert_true(_join_lines(helper_issues).contains("_finalize_workflow"))
	var virtual_source: String = source.replace("Godot 回调方法", "可重写钩子 / 虚方法")
	assert_eq(
		_collect_underscore_method_section_issues_from_source(virtual_source, "main_loop_finalize_virtual.gd").size(),
		1,
		"初始化钩子的双重角色不能扩展到 MainLoop 结束回调。"
	)


func test_editor_generation_templates_use_documented_sections() -> void:
	var file: FileAccess = FileAccess.open("res://addons/gf/plugin.gd", FileAccess.READ)
	assert_not_null(file, "应能读取 GF 编辑器插件源码。")
	if file == null:
		return

	var source: String = file.get_as_text()
	file.close()
	var actions_file: FileAccess = FileAccess.open("res://addons/gf/kernel/editor/gf_plugin_actions.gd", FileAccess.READ)
	assert_not_null(actions_file, "应能读取 GF 插件菜单动作源码。")
	if actions_file == null:
		return

	var actions_source: String = actions_file.get_as_text()
	actions_file.close()

	assert_false(
		source.contains("# --- 私有辅助方法 ---") or actions_source.contains("# --- 私有辅助方法 ---"),
		"编辑器代码生成模板应使用规范 section 名称。"
	)
	assert_false(
		_source_contains_lifecycle_template(actions_source, "Godot 生命周期方法"),
		"GF 模块模板不应把 GF 生命周期误写成 Godot 生命周期。"
	)
	assert_true(
		source.contains("# --- 私有/辅助方法 ---"),
		"编辑器代码生成模板应包含私有/辅助方法 section。"
	)
	assert_true(
		_source_contains_lifecycle_template(actions_source, "GF 生命周期方法"),
		"编辑器代码生成模板应包含 GF 生命周期 section。"
	)


func test_local_variables_do_not_shadow_node_name_property() -> void:
	var script_paths: Array[String] = _collect_gdscript_files(SOURCE_ROOT)
	script_paths.append_array(_collect_gdscript_files(TEST_ROOT))
	var issues: Array[String] = []
	for path: String in script_paths:
		issues.append_array(_collect_local_name_shadow_issues(path))

	assert_eq(
		issues,
		[],
		"局部变量不应命名为 name，以免在 Node 派生脚本和 GUT 测试中遮蔽 Node.name：\n%s" % _join_lines(issues)
	)


func test_layout_scanner_does_not_hide_methods_after_comment_quotes() -> void:
	for delimiter: String in ['"""', "'''"]:
		var source: String = ("extends RefCounted\n# 示例分隔符为 %s\n# --- 公共方法 ---\nfunc _hidden() -> void: pass\n" % delimiter)
		var issues: Array[String] = _collect_underscore_method_section_issues_from_source(source, "comment_fixture.gd.txt")
		assert_eq(
			issues.size(),
			1,
			"普通注释中的引号不能屏蔽真实私有方法的分区错误。"
		)
		assert_true(_join_lines(issues).contains("_hidden"))


func test_layout_scanner_ignores_both_multiline_string_forms() -> void:
	for delimiter: String in ['"""', "'''"]:
		var source: String = (
			"extends RefCounted\nconst EXAMPLE = %s\n# --- 公共方法 ---\nfunc _phantom() -> void: pass\n%s\n# --- 私有/辅助方法 ---\nfunc _real() -> void: pass\n"
			% [delimiter, delimiter]
		)
		assert_eq(
			_collect_underscore_method_section_issues_from_source(source, "literal_fixture.gd"),
			[],
			"字符串中的伪分区和声明不能进入布局校验。"
		)
		var lines: PackedStringArray = _structure_lines(source)
		assert_eq(
			lines.size(),
			source.split("\n").size(),
			"词法屏蔽必须保留诊断行号。"
		)
		assert_false("\n".join(lines).contains("_phantom"))
		assert_true("\n".join(lines).contains("_real"))


func test_export_annotations_remain_bound_across_lines() -> void:
	for annotation: String in [
		"@export_storage",
		"@export # 说明",
		"@export_range(\n\t0, 10,\n)",
	]:
		for path: String in ["export_fixture.gd", "export_fixture.gd.txt"]:
			var source: String = ("extends Resource\n# --- 导出变量 ---\n## 序列化设置。\n## [br]\n## @api private\n%s\nvar _configured: int = 0\n" % annotation)
			var lines: PackedStringArray = _structure_lines(CONTRACT_SOURCES.render_source(source, path))
			var declaration: String = lines[lines.size() - 2]
			assert_true(
				_line_starts_private_variable(declaration),
				"跨行注解仍必须枚举私有字段。"
			)
			assert_true(
				_private_variable_section_is_valid(declaration, "导出变量"),
				"独立与多行导出注解和同一行注解的分区契约相同。"
			)
			assert_false(
				_private_variable_section_is_valid(declaration, "私有变量"),
				"导出字段仍不能藏到普通私有区。"
			)


func test_leading_annotations_preserve_variable_sections() -> void:
	for path: String in ["annotations.gd", "annotations.gd.txt"]:
		for annotations: String in [
			"@warning_ignore(\"unused_private_class_variable\")\n@onready\n",
			"@warning_ignore(\"unused_private_class_variable\") @onready ",
			"@onready\n@warning_ignore(\n\t\"unused_private_class_variable\",\n)\n",
		]:
			var source: String = "extends Node\n%svar _value: Node = null\nvar _ordinary: int = 0\n" % annotations
			var lines: PackedStringArray = _structure_lines(CONTRACT_SOURCES.render_source(source, path))
			var declaration: String = lines[lines.size() - 3]
			assert_true(
				_line_starts_private_variable(declaration),
				"前置注解不能隐藏私有字段。"
			)
			assert_true(
				_private_variable_section_is_valid(declaration, "@onready 变量"),
				"完整注解块决定 onready 分区。"
			)
			assert_false(
				_private_variable_section_is_valid(declaration, "私有变量"),
				"onready 字段不能混入普通私有区。"
			)
			assert_true(
				_private_variable_section_is_valid(
					lines[lines.size() - 2],
					"私有变量"
				),
				"注解不能泄漏到下一声明。"
			)
		for annotations: String in ["@warning_ignore(\"unused_private_class_variable\")\n@export_range(\n\t0, 10,\n)\n", "@warning_ignore(\"unused_private_class_variable\") @export ",]:
			var lines: PackedStringArray = _structure_lines("extends Resource\n%svar _value: int = 0\n" % annotations)
			var declaration: String = lines[lines.size() - 2]
			assert_true(_line_starts_private_variable(declaration))
			assert_true(_private_variable_section_is_valid(declaration, "导出变量"))
			assert_false(_private_variable_section_is_valid(declaration, "私有变量"))
		var literal_lines: PackedStringArray = _structure_lines("extends Node\n@warning_ignore(\"@onready @export\")\nvar _text: String = \"@onready @export\"\n")
		assert_true(
			_private_variable_section_is_valid(
				literal_lines[literal_lines.size() - 2],
				"私有变量"
			),
			"字符串中的伪注解不改变字段分区。"
		)


func test_structure_reuse_observes_source_changes_and_detaches_results() -> void:
	var path: String = "res://layout_reuse_fixture.gd"
	var first: String = "extends Node\n# --- 私有/辅助方法 ---\nfunc _first() -> void:\n\tpass\n"
	var changed: String = first.replace("_first", "_second")
	var lines: PackedStringArray = _structure_lines_for_path(first, path)
	assert_eq(
		lines,
		_structure_lines(first)
	)
	lines[0] = "caller mutation"
	assert_eq(
		_structure_lines_for_path(first, path),
		_structure_lines(first)
	)
	assert_eq(
		_structure_lines_for_path(changed, path),
		_structure_lines(changed)
	)
	assert_eq(
		_structure_lines_for_path(first, path),
		_structure_lines(first)
	)
	assert_eq(
		_structure_lines_for_path(changed, "res://other_layout.gd"),
		_structure_lines(changed)
	)
	var bad: String = first.replace("私有/辅助方法", "公共方法")
	assert_false(_collect_underscore_method_section_issues_from_source(bad, path).is_empty())
	assert_eq(
		_collect_underscore_method_section_issues_from_source(first, path),
		[]
	)
	assert_false(_collect_underscore_method_section_issues_from_source(bad, path).is_empty())


func test_structure_reuse_saturation_preserves_complete_parsing() -> void:
	_clear_structure_cache()
	_structure_cache_path_limit = 1
	_structure_cache_character_limit = 128
	var source: String = "var value = 1\n"
	assert_eq(
		_structure_lines_for_path(source, "first"),
		_structure_lines(source)
	)
	assert_eq(
		_structure_lines_for_path(source, "second"),
		_structure_lines(source)
	)
	assert_eq(
		_structure_cache.size(),
		1
	)
	var oversized: String = "# retained comment\n".repeat(16)
	assert_eq(
		_structure_lines_for_path(oversized, "first"),
		_structure_lines(oversized)
	)
	assert_eq(
		_structure_cache.size(),
		0
	)
	assert_eq(_structure_cache_characters, 0)
	assert_eq(
		_structure_lines_for_path(source, "first"),
		_structure_lines(source)
	)
	assert_eq(
		_structure_cache.size(),
		1
	)
	_clear_structure_cache()
	assert_eq(_structure_cache_characters, 0)
	assert_eq(
		_structure_cache.size(),
		0
	)
	_structure_cache_path_limit = STRUCTURE_CACHE_MAX_PATHS
	_structure_cache_character_limit = STRUCTURE_CACHE_MAX_CHARACTERS


func test_structure_reuse_keeps_current_file_reads_authoritative() -> void:
	var path: String = "user://gf_layout_reuse_%s.gd" % Time.get_ticks_usec()
	var source: String = "extends Node\n# --- 私有/辅助方法 ---\nfunc _helper() -> void:\n\tpass\n"
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	if file == null:
		return
	var _first_write: bool = file.store_string(source)
	file.close()
	assert_eq(
		_collect_underscore_method_section_issues(path),
		[]
	)
	file = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	if file != null:
		var _second_write: bool = file.store_string(source.replace("私有/辅助方法", "公共方法"))
		file.close()
		assert_false(_collect_underscore_method_section_issues(path).is_empty())
	var removal: Error = DirAccess.remove_absolute(path)
	assert_eq(removal, OK)
	assert_false(_collect_underscore_method_section_issues(path).is_empty())


# --- 私有/辅助方法 ---

func _clear_structure_cache() -> void:
	_structure_cache.clear()
	_structure_cache_characters = 0


func _structure_lines_for_path(source: String, path: String) -> PackedStringArray:
	# 只保留每个路径当前文本；文件读取和模板展开始终在调用前执行。
	if _structure_cache.has(path):
		var previous: Dictionary = _structure_cache[path]
		var previous_source: String = previous["source"]
		if previous_source == source:
			var cached_lines: PackedStringArray = previous["lines"]
			return cached_lines.duplicate()
		var previous_characters: int = previous["characters"]
		_structure_cache_characters -= previous_characters
		var _erased: bool = _structure_cache.erase(path)
	var lines: PackedStringArray = _structure_lines(source)
	var characters: int = source.length()
	for line: String in lines:
		characters += line.length()
	if (_structure_cache.size() < _structure_cache_path_limit and characters <= _structure_cache_character_limit - _structure_cache_characters):
		_structure_cache[path] = {
			"source": source,
			"lines": lines.duplicate(),
			"characters": characters,
		}
		_structure_cache_characters += characters
	return lines


func _structure_lines(source: String) -> PackedStringArray:
	var lines: PackedStringArray = source.split("\n")
	var delimiter: String = ""
	var pending_annotations: String = ""
	for index: int in range(lines.size()):
		var raw_line: String = _trim_cr(lines[index])
		var lexical: Dictionary = CONTRACT_SOURCES.lex_line(raw_line, delimiter)
		delimiter = GF_VARIANT_ACCESS.get_option_string(lexical, "multiline_delimiter")
		# 保留真正的文档和 section 注释；字符串内同样的文本只保留空白位置。
		if (not GF_VARIANT_ACCESS.get_option_bool(lexical, "starts_in_multiline") and raw_line.strip_edges().begins_with("#")):
			lines[index] = raw_line
		else:
			lines[index] = GF_VARIANT_ACCESS.get_option_string(lexical, "code")
		var structure: String = lines[index]
		if structure.strip_edges().is_empty() or structure.strip_edges().begins_with("#"):
			continue
		if pending_annotations.is_empty() and not structure.begins_with("@"):
			continue
		# 字符串和注释已由词法层屏蔽，前导注解可安全跨行累积。
		pending_annotations += " " + structure.strip_edges()
		var normalized: String = _normalize_annotated_declaration(pending_annotations)
		if normalized.is_empty():
			continue
		# 保留实际声明行号，并仅携带会影响变量分区的注解。
		lines[index] = normalized
		pending_annotations = ""
	return lines


func _normalize_annotated_declaration(structure: String) -> String:
	var remaining: String = structure.strip_edges()
	var is_export: bool = false
	var is_onready: bool = false
	while remaining.begins_with("@"):
		var offset: int = 1
		while (
			offset < remaining.length()
			and (
				remaining[offset].is_valid_identifier()
				or remaining[offset].is_valid_int()
			)
		):
			offset += 1
		var annotation: String = remaining.substr(
			1,
			offset - 1
		)
		is_onready = is_onready or annotation == "onready"
		is_export = (
			is_export
			or (
				annotation.begins_with("export")
				and annotation not in [
					"export_category",
					"export_group",
					"export_subgroup",
				]
			)
		)
		remaining = remaining.substr(offset).strip_edges()
		if remaining.begins_with("("):
			var depth: int = 0
			offset = 0
			while offset < remaining.length():
				if remaining[offset] == "(":
					depth += 1
				elif remaining[offset] == ")":
					depth -= 1
				offset += 1
				if depth == 0:
					break
			if depth != 0:
				return ""
			remaining = remaining.substr(offset).strip_edges()
	if remaining.begins_with("var "):
		if is_onready:
			return "@onready " + remaining
		if is_export:
			return "@export " + remaining
	return remaining


func _collect_gdscript_files(root_path: String) -> Array[String]:
	var issues: Array[String] = []
	var paths: Array[String] = CONTRACT_SOURCES.collect_files(root_path, issues)
	assert_eq(
		issues,
		[],
		"完整扫描必须能枚举每个目录：%s" % _join_lines(issues)
	)
	return paths


func _collect_underscore_method_section_issues(path: String) -> Array[String]:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ["%s: cannot open file" % path]

	var source: String = file.get_as_text()
	file.close()
	return _collect_underscore_method_section_issues_from_source(source, path)


func _collect_underscore_method_section_issues_from_source(source: String, path: String) -> Array[String]:
	var lines: PackedStringArray = _structure_lines_for_path(
		CONTRACT_SOURCES.render_source(source, path),
		path
	)
	var issues: Array[String] = []
	var current_section: String = ""
	for line_index: int in range(lines.size()):
		var raw_line: String = _trim_cr(String(lines[line_index]))

		var section_name: String = _parse_section_name(raw_line)
		if not section_name.is_empty():
			current_section = section_name
			continue

		var function_name: String = _parse_top_level_function_name(raw_line)
		if function_name.is_empty() or not function_name.begins_with("_"):
			continue
		if _underscore_method_section_is_valid(function_name, current_section):
			continue

		issues.append(
			"%s:%d %s 位于不匹配的 section：%s"
			% [
				path,
				line_index + 1,
				function_name,
				_get_section_label(current_section),
			]
		)
	return issues


func _collect_private_variable_section_issues(path: String) -> Array[String]:
	var issues: Array[String] = []
	_scan_top_level_source(
		path,
		func(
			line: String,
			line_number: int,
			section_name: String
		) -> void:
			if _line_starts_private_variable(line) and not _private_variable_section_is_valid(line, section_name):
				issues.append(
					"%s:%d 私有变量位于不匹配的 section：%s"
					% [
						path,
						line_number,
						_get_section_label(section_name),
					]
				)
	)
	return issues


func _collect_public_method_in_private_section_issues(path: String) -> Array[String]:
	var issues: Array[String] = []
	_scan_top_level_source(
		path,
		func(
			line: String,
			line_number: int,
			section_name: String
		) -> void:
			var function_name: String = _parse_top_level_function_name(line)
			if function_name.is_empty() or function_name.begins_with("_"):
				return
			if _section_is_private_helper_section(section_name):
				issues.append(
					"%s:%d %s 位于私有/辅助 section：%s"
					% [
						path,
						line_number,
						function_name,
						_get_section_label(section_name),
					]
				)
	)
	return issues


func _collect_section_regression_issues(path: String) -> Array[String]:
	var issues: Array[String] = []
	var state: Dictionary = { "private_helper_section_seen": false, }
	_scan_top_level_source(
		path,
		func(
			line: String,
			line_number: int,
			_section_name: String
		) -> void:
			var parsed_section: String = _parse_section_name(line)
			if parsed_section.is_empty():
				return

			if (
				GF_VARIANT_ACCESS.get_option_bool(
					state,
					"private_helper_section_seen",
					false
				)
				and not _section_is_allowed_after_private_helper_section(parsed_section)
			):
				issues.append(
					"%s:%d section 不应出现在私有/辅助方法 section 之后：%s"
					% [
						path,
						line_number,
						_get_section_label(parsed_section),
					]
				)
			if _section_is_private_helper_section(parsed_section):
				state["private_helper_section_seen"] = true
	)
	return issues


func _collect_class_doc_order_issues(path: String) -> Array[String]:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ["%s: cannot open file" % path]

	var lines: PackedStringArray = _structure_lines_for_path(
		CONTRACT_SOURCES.render_source(
			file.get_as_text(),
			path
		),
		path
	)
	file.close()
	var first_doc_line: int = -1
	var class_name_line: int = -1
	for line_index: int in range(lines.size()):
		var line: String = _trim_cr(String(lines[line_index])).strip_edges()
		if first_doc_line == -1 and line.begins_with("##"):
			first_doc_line = line_index + 1
		if line.begins_with("class_name "):
			class_name_line = line_index + 1
			break

	if class_name_line == -1:
		return []
	if first_doc_line != -1 and first_doc_line < class_name_line:
		return []
	return [
		"%s:%d class_name 出现在文件级说明之前"
		% [path, class_name_line],
	]


func _collect_inner_class_section_issues(path: String) -> Array[String]:
	var issues: Array[String] = []
	_scan_top_level_source(
		path,
		func(
			line: String,
			line_number: int,
			section_name: String
		) -> void:
			var inner_class_name: String = _parse_top_level_inner_class_name(line)
			if inner_class_name.is_empty():
				return
			if _section_is_inner_class_section(section_name):
				return
			issues.append(
				"%s:%d %s 位于非内部类 section：%s"
				% [
					path,
					line_number,
					inner_class_name,
					_get_section_label(section_name),
				]
			)
	)
	return issues


func _collect_section_order_issues(path: String) -> Array[String]:
	var issues: Array[String] = []
	var state: Dictionary = { "last_rank": -1, "last_section": "", }
	_scan_top_level_source(
		path,
		func(
			line: String,
			line_number: int,
			_section_name: String
		) -> void:
			var parsed_section: String = _parse_section_name(line)
			if parsed_section.is_empty():
				return

			var rank: int = _get_section_order_rank(parsed_section)
			if rank == -1:
				return

			var last_rank: int = GF_VARIANT_ACCESS.get_option_int(
				state,
				"last_rank",
				-1
			)
			if last_rank != -1 and rank < last_rank:
				issues.append(
					"%s:%d section 顺序倒退：%s 出现在 %s 之后"
					% [
						path,
						line_number,
						_get_section_label(parsed_section),
						_get_section_label(GF_VARIANT_ACCESS.get_option_string(state, "last_section")),
					]
				)
			state["last_rank"] = rank
			state["last_section"] = parsed_section
	)
	return issues


func _collect_local_name_shadow_issues(path: String) -> Array[String]:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ["%s: cannot open file" % path]

	var lines: PackedStringArray = _structure_lines_for_path(
		CONTRACT_SOURCES.render_source(
			file.get_as_text(),
			path
		),
		path
	)
	file.close()
	var issues: Array[String] = []
	var function_indent: int = -1
	for line_index: int in range(lines.size()):
		var raw_line: String = _trim_cr(String(lines[line_index]))

		var trimmed: String = raw_line.strip_edges()
		if trimmed.is_empty() or trimmed.begins_with("#"):
			continue

		var indent: int = _get_indent_level(raw_line)
		if function_indent != -1 and indent <= function_indent:
			function_indent = -1
		if trimmed.begins_with("func ") or trimmed.begins_with("static func "):
			function_indent = indent
			continue
		if function_indent == -1:
			continue
		if not _declares_reserved_local_name(trimmed):
			continue

		issues.append(
			"%s:%d local variable 'name' shadows Node.name; use a semantic name"
			% [path, line_index + 1]
		)
	return issues


func _scan_top_level_source(path: String, callback: Callable) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		callback.call(
			"cannot open file",
			0,
			""
		)
		return

	var lines: PackedStringArray = _structure_lines_for_path(
		CONTRACT_SOURCES.render_source(
			file.get_as_text(),
			path
		),
		path
	)
	file.close()
	var current_section: String = ""
	for line_index: int in range(lines.size()):
		var raw_line: String = _trim_cr(String(lines[line_index]))

		var section_name: String = _parse_section_name(raw_line)
		if not section_name.is_empty():
			current_section = section_name
		callback.call(
			raw_line,
			line_index + 1,
			current_section
		)


func _parse_section_name(line: String) -> String:
	if line.begins_with("\t") or line.begins_with(" "):
		return ""

	var trimmed: String = line.strip_edges()
	if not trimmed.begins_with(SECTION_PREFIX):
		return ""
	if not trimmed.ends_with(SECTION_SUFFIX):
		return ""
	var start_index: int = SECTION_PREFIX.length()
	var content_length: int = trimmed.length() - SECTION_PREFIX.length() - SECTION_SUFFIX.length()
	if content_length <= 0:
		return ""
	return trimmed.substr(start_index, content_length).strip_edges()


func _parse_top_level_function_name(line: String) -> String:
	var signature: String = ""
	if line.begins_with("func "):
		signature = line.substr("func ".length())
	elif line.begins_with("static func "):
		signature = line.substr("static func ".length())
	else:
		return ""

	var open_index: int = signature.find("(")
	if open_index == -1:
		return ""
	return signature.substr(0, open_index).strip_edges()


func _parse_top_level_inner_class_name(line: String) -> String:
	if not line.begins_with("class "):
		return ""
	var signature: String = line.substr("class ".length()).strip_edges()
	if signature.is_empty():
		return ""

	var end_index: int = signature.find(" ")
	var colon_index: int = signature.find(":")
	if (
		end_index == -1
		or (
			colon_index != -1
			and colon_index < end_index
		)
	):
		end_index = colon_index
	if end_index == -1:
		return signature
	return signature.substr(0, end_index).strip_edges()


func _line_starts_private_variable(line: String) -> bool:
	if line.begins_with("var _") or line.begins_with("static var _"):
		return true
	return (
		(
			line.begins_with("@export")
			or line.begins_with("@onready ")
		)
		and line.contains(" var _")
	)


func _private_variable_section_is_valid(line: String, section_name: String) -> bool:
	if line.begins_with("@onready "):
		return section_name.begins_with("@onready 变量")
	if line.begins_with("@export"):
		return section_name.begins_with("导出变量")
	return _section_is_private_variable_section(section_name)


func _declares_reserved_local_name(trimmed_line: String) -> bool:
	return (
		_starts_with_keyword_identifier(
			trimmed_line,
			"var",
			"name"
		)
		or _starts_with_keyword_identifier(
			trimmed_line,
			"for",
			"name"
		)
	)


func _starts_with_keyword_identifier(
	trimmed_line: String,
	keyword: String,
	identifier: String
) -> bool:
	var prefix: String = (
		"%s %s"
		% [keyword, identifier]
	)
	if not trimmed_line.begins_with(prefix):
		return false
	if trimmed_line.length() == prefix.length():
		return true

	var next_character: String = trimmed_line[prefix.length()]
	return [
		" ",
		"\t",
		":",
		"=",
		",",
	].has(next_character)


func _underscore_method_section_is_valid(function_name: String, section_name: String) -> bool:
	if _section_has_marker(section_name, PRIVATE_SECTION_MARKERS):
		return true
	if GODOT_CALLBACK_NAMES.has(function_name):
		return (
			_section_has_marker(section_name, LIFECYCLE_SECTION_MARKERS)
			or (
				function_name == "_initialize"
				and _section_has_marker(section_name, VIRTUAL_SECTION_MARKERS)
			)
		)
	if function_name.begins_with("_on_"):
		return (_section_has_marker(section_name, SIGNAL_CALLBACK_SECTION_MARKERS) or _section_has_marker(section_name, VIRTUAL_SECTION_MARKERS))
	return _section_has_marker(section_name, VIRTUAL_SECTION_MARKERS)


func _section_is_private_variable_section(section_name: String) -> bool:
	return (_section_has_marker(section_name, PRIVATE_SECTION_MARKERS) and _section_has_marker(section_name, VARIABLE_SECTION_MARKERS))


func _section_is_private_helper_section(section_name: String) -> bool:
	return (
		_section_has_marker(section_name, PRIVATE_SECTION_MARKERS)
		and not _section_is_framework_or_layer_internal_section(section_name)
		and not _section_has_marker(section_name, VARIABLE_SECTION_MARKERS)
	)


func _section_is_framework_or_layer_internal_section(section_name: String) -> bool:
	return (
		section_name.contains("框架内部")
		or section_name.contains("层内")
		or section_name.to_lower().contains("framework internal")
		or section_name.to_lower().contains("layer internal")
	)


func _section_is_allowed_after_private_helper_section(section_name: String) -> bool:
	return (
		_section_is_private_helper_section(section_name)
		or _section_has_marker(section_name, SIGNAL_CALLBACK_SECTION_MARKERS)
		or _section_has_marker(section_name, VIRTUAL_SECTION_MARKERS)
		or _section_is_inner_class_section(section_name)
	)


func _section_is_inner_class_section(section_name: String) -> bool:
	var lower_section: String = section_name.to_lower()
	return (
		lower_section.contains("subclass")
		or lower_section.contains("inner class")
		or section_name.contains("内部类")
	)


func _get_section_order_rank(section_name: String) -> int:
	if _section_is_inner_class_section(section_name):
		return 120

	for rule: Dictionary in SECTION_ORDER_RULES:
		var markers: Array = GF_VARIANT_ACCESS.get_option_array(
			rule,
			"markers",
			[]
		)
		for marker: String in markers:
			if section_name.to_lower().contains(marker.to_lower()):
				return GF_VARIANT_ACCESS.get_option_int(
					rule,
					"rank",
					-1
				)
	return -1


func _source_contains_lifecycle_template(source: String, section_name: String) -> bool:
	var typed_template: String = "var lifecycle_template: String = \"\"\"# --- %s ---" % section_name
	var inferred_template: String = "var lifecycle_template :" + "= \"\"\"# --- %s ---" % section_name
	return source.contains(typed_template) or source.contains(inferred_template)


func _section_has_marker(section_name: String, markers: Array[String]) -> bool:
	var lower_section: String = section_name.to_lower()
	for marker: String in markers:
		if lower_section.contains(marker.to_lower()):
			return true
	return false


func _trim_cr(text: String) -> String:
	if text.ends_with("\r"):
		return text.substr(
			0,
			text.length() - 1
		)
	return text


func _get_indent_level(line: String) -> int:
	var result: int = 0
	for index: int in range(line.length()):
		var character: String = line[index]
		if character == "\t":
			result += 1
		elif character == " ":
			result += 1
		else:
			break
	return result


func _get_section_label(section_name: String) -> String:
	if section_name.is_empty():
		return "<none>"
	return section_name


func _join_lines(lines: Array[String]) -> String:
	var packed: PackedStringArray = PackedStringArray()
	for line: String in lines:
		var _append_result_645: Variant = packed.append(line)
	return "\n".join(packed)
