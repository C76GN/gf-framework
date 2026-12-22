@tool

# 项目骨架分两步，先独立确认声明，再从磁盘上的许可生成接线。
extends RefCounted


# --- 常量 ---

## 复用启动器的单例与入口前提，不调用旧的文件提交路径。
## [br]
## @api private
const _BOOT = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")

## 仅发布新增文件。
## [br]
## @api private
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")

## v6 直接许可与生成内容检查。
## [br]
## @api private
const _RELATIONS = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_relations.gd")

## 模块声明与接线共用项目契约。
## [br]
## @api private
const _CONTRACT: String = "res://.gf/project_contract.json"

## 已有工程不改写布局。
## [br]
## @api private
const _PROFILE: String = "res://gf_project_profile.json"

## 主场景仅在初始化时设置。
## [br]
## @api private
const _MAIN: String = "application/run/main_scene"

## 空项目使用现有布局样例。
## [br]
## @api private
const _LAYOUT: String = "res://addons/gf/tools/project_bootstrap/templates/modules/feature_cohesive_v2.json"

## 模块声明复用随工具发布的 v6 模板。
## [br]
## @api private
const _INTENT: String = "res://addons/gf/tools/project_bootstrap/templates/modules/gf_project_contract.json"

## 固定模板根，不读取用户提供的可执行模板。
## [br]
## @api private
const _TEMPLATES: String = "res://addons/gf/tools/project_bootstrap/templates/"

## 只信任已核对的固定模板语法。引用仍逐条检查；新增动态表达式或相对引用需要显式更新模板与测试。
## [br]
## @api private
const _REVIEWED: Dictionary = {
	"modules/action.gd.txt": "081aa9f4cd96cec8ad883db92f7ae3eede055a667301b1ba4c39076e8be5f18f",
	"modules/action.tscn.txt": "43afbebf96cf9be96531ad2b091aca192ef382180f6dae3afd9335b3c7a7afb8",
	"modules/compose.tscn.txt": "ddaeead4bdafc0518867f0bed29a97714436615435d7bcc9a05f9dee220b4c70",
	"modules/provider.gd.txt": "de263e8ddd58a3576673f4134489b19630df2e12fd031a12af675db613a9fecd",
	"empty_project/boot.gd.txt": "5f25242bae614b1f8b1e8a78cfdc53445a83612b0e7488252446059e773e1197",
	"empty_project/boot.tscn.txt": "ad148e3259a47d5be95b4df461a4c72ae77456abdca0af245ab58a69f6e16235",
}


# --- 私有变量 ---

## 主线程内保护预检和发布，跨进程由文件系统排他创建提供保护。
## [br]
## @api private
static var _busy: bool = false


# --- 框架内部方法 ---

## 返回绑定渲染结果、配置、入口和主场景状态的只读计划。
## [br]
## @api framework_internal
## [br]
## @param request: 当前向导提交的生成选项。
## [br]
## @schema request: Dictionary，mode 为 declare、start、action 或 wire。可选 grant:bool 仅用于声明。root、id 和 entry 均为 String，依次表示接收模块根、文件名和本次确认的入口。
## [br]
## @return 校验失败的原因或可以交给 apply 的完整预览。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String。失败时可含 path:String。成功时提供 request:Dictionary、files:Dictionary、edges:Array、main_scene:String 与 signature:String。首屏另列出 main_scene_overrides:Array[String]。
static func preview(request: Dictionary) -> Dictionary:
	if not Thread.is_main_thread() or not request.get("mode") in [
		"declare",
		"start",
		"action",
		"wire",
	]:
		return _reject("request")
	for key: String in [
		"root",
		"id",
		"entry",
	]:
		if not request.get(key, "") is String:
			return _reject("request")
	var files: Dictionary = {}
	var observed: Dictionary = { "res://project.godot": FileAccess.get_sha256("res://project.godot") }
	if FileAccess.file_exists(_PROFILE):
		observed[_PROFILE] = FileAccess.get_sha256(_PROFILE)
	var report: Dictionary = _render(
		request,
		files,
		observed
	)
	if report["ok"] != true:
		return report
	for path: String in observed:
		if path.begins_with(_TEMPLATES) and path.ends_with(".txt"):
			var template: String = FileAccess.get_file_as_string(path)
			var digest: String = template.replace("\r\n", "\n").sha256_text()
			if observed[path] != template.sha256_text() or _REVIEWED.get(path.trim_prefix(_TEMPLATES)) != digest:
				return _reject("template", path)
		if path.begins_with("res://") and _edited(path):
			return _reject("unsaved", path)
	for path: String in files:
		if not _PUBLISHER.safe_target(path):
			return _reject("conflict", path)
		var ignored: String = _PUBLISHER.ignored_at(path)
		if not ignored.is_empty():
			return _reject("ignored", ignored)
		if _edited(path):
			return _reject("unsaved", path)
		var conflict: String = _PUBLISHER.conflict_at(path)
		if not conflict.is_empty():
			return _reject("conflict", conflict)
		if files[path] == "":
			return _reject("template", path)
	var setting: String = "res://app/boot/boot.tscn" if request["mode"] == "start" else ""
	report["main_scene"] = setting
	report["status"] = "preview"
	report["files"] = files
	report["request"] = request.duplicate(true)
	report["signature"] = var_to_str(
		[
			request,
			files,
			report["edges"],
			report.get("main_scene_overrides", []),
			observed,
			setting,
		]
	).sha256_text()
	return report


## 主线程提交，hook 仅用于模拟最后一刻出现同名文件的测试。
## [br]
## @api framework_internal
## [br]
## @param plan: 上次预览返回的完整计划，提交前会重新渲染并比较。
## [br]
## @schema plan: Dictionary，含 ok:bool、status:String、request:Dictionary、files:Dictionary、edges:Array、main_scene:String 和 signature:String。
## [br]
## @param hook: 可选测试回调，在每个最终文件名发布前接收目标路径 String。生产调用留空。
## [br]
## @return 写入、设置保存或资源加载的结果。
## [br]
## @schema return: Dictionary，含 ok:bool 和 status:String。按阶段可含 path:String、written:Array 和 retained:Array，分别指示问题路径、已发布文件与暂存残留。
static func apply(plan: Dictionary, hook: Callable = Callable()) -> Dictionary:
	if not Thread.is_main_thread() or _busy:
		return _reject("busy")
	_busy = true
	var report: Dictionary = _commit(plan, hook)
	_busy = false
	return report


# --- 私有/辅助方法 ---

## 错误代码供编辑器本地化，不混淆预检、写入和后续步骤。
## [br]
## @api private
static func _reject(status: String, path: String = "") -> Dictionary:
	return {
		"ok": false,
		"status": status,
		"path": path,
		"written": [],
	}


## 绑定单次读取的原始字节，尤其拒绝重复字段。
## [br]
## @api private
static func _document(path: String, observed: Dictionary) -> Dictionary:
	var report: Dictionary = GFJsonDocumentReader.read_file(
		path,
		GFJsonDocumentReader.Root.OBJECT,
		{
			"reject_duplicate_members": true,
			"include_content_sha256": true,
			"exact_integers": true,
		}
	)
	if report["ok"] != true:
		return {}
	observed[path] = report["content_sha256"]
	return report["data"]


## 仅在声明操作中持久化用户显式选择的单向许可。
## [br]
## @api private
static func _declare(
	grant: bool,
	files: Dictionary,
	observed: Dictionary
) -> bool:
	var contract: Dictionary = _document(_INTENT, observed)
	var profile: Dictionary = _document(_LAYOUT, observed)
	if (
		not is_same(
			contract.get("schema_version"),
			6
		)
		or not contract.get("architecture") is Dictionary
		or not is_same(
			profile.get("schema_version"),
			2
		)
	):
		return false
	var architecture: Dictionary = contract["architecture"]
	architecture["modules"] = [
		{
			"id": "app",
			"responsibility": "Startup and composition.",
			"roots": ["res://app"],
			"allowed_dependencies": ["game"] if grant else [],
			"forbidden_dependencies": [],
			"ownership": "project",
		},
		{
			"id": "game",
			"responsibility": "First playable interaction.",
			"roots": ["res://features/game"],
			"allowed_dependencies": [],
			"forbidden_dependencies": [],
			"ownership": "project",
		},
	]
	architecture["source_domains"] = [
		{ "root": "res://app", "domain": "runtime" },
		{ "root": "res://features/game", "domain": "runtime" },
	]
	architecture["project_profile_path"] = _PROFILE.trim_prefix("res://")
	files[_PROFILE] = JSON.stringify(
		profile,
		"  ",
		false
	) + "\n"
	files[_CONTRACT] = JSON.stringify(
		contract,
		"  ",
		false
	) + "\n"
	return true


## 读取已发布模板，同时记录原文摘要。修改后旧预览不可复用。
## [br]
## @api private
static func _template(name_: String, observed: Dictionary) -> String:
	var path: String = _TEMPLATES.path_join(name_ + ".txt")
	var content: String = FileAccess.get_file_as_string(path)
	observed[path] = content.sha256_text()
	return content


## 新交互属于已有的一个模块，名称不参与归属推断。
## [br]
## @api private
static func _action(
	files: Dictionary,
	observed: Dictionary,
	root: String,
	id: String
) -> void:
	var script: String = root.path_join("scripts/" + id + ".gd")
	files[script] = _template("modules/action.gd", observed)
	files[root.path_join("scenes/" + id + ".tscn")] = _template("modules/action.tscn", observed).replace("__SCRIPT__", script)


## 只读取已确认的入口，场景直接装配，脚本和资源交由项目代码消费。
## [br]
## @api private
static func _wire(
	files: Dictionary,
	observed: Dictionary,
	base: String,
	entry: String
) -> void:
	if entry.ends_with(".tscn"):
		files[base + ".tscn"] = _template("modules/compose.tscn", observed).replace("__ENTRY__", entry)
	else:
		files[base + ".gd"] = _template("modules/provider.gd", observed).replace("__ENTRY__", entry)


## 初始接线也必须通过与后续功能相同的检查。
## [br]
## @api private
static func _starter(files: Dictionary, observed: Dictionary) -> Dictionary:
	var boot: Dictionary = _BOOT.get_plan(
		"res://app/boot",
		{ "create_installer": false }
	)
	if boot["ok"] != true:
		return _reject(
			"bootstrap",
			str(boot["issues"])
		)
	observed["boot"] = boot["signature"]
	for item: Dictionary in boot["entries"]:
		var path: String = item["target_path"]
		if path.ends_with("/main.tscn"):
			continue
		var source: String = _template(
			"empty_project/" + path.get_file(),
			observed
		)
		var rendered: String = source.replace("__ROOT__", "res://app/boot")
		if rendered != item["text"]:
			return _reject("template", path)
		if path.ends_with(".tscn"):
			rendered = rendered.replace('type="Node"]', 'type="Node" unique_id=1]')
		files[path] = rendered
	_action(
		files,
		observed,
		"res://features/game",
		"game"
	)
	var entry: String = "res://features/game/scenes/game.tscn"
	_wire(
		files,
		observed,
		"res://app/boot/main",
		entry
	)
	return { "ok": true, "entry": entry }


## 校验配置和目标，避免把用户输入解释为路径片段或模板代码。
## [br]
## @api private
static func _render(
	request: Dictionary,
	files: Dictionary,
	observed: Dictionary
) -> Dictionary:
	var mode: String = request["mode"]
	if mode == "declare":
		if not _declare(
			is_same(
				request.get("grant"),
				true
			),
			files,
			observed
		):
			return _reject("template")
		return {
			"ok": true,
			"edges": ["app → game"] if is_same(
				request.get("grant"),
				true
			) else [],
		}
	if not _PUBLISHER.safe_path(_CONTRACT) or not FileAccess.file_exists(_CONTRACT):
		return _reject("contract", _CONTRACT)
	var policy: Dictionary = _RELATIONS.read_policy(_document(_CONTRACT, observed))
	if policy.is_empty():
		return _reject("contract", _CONTRACT)
	var roots: Dictionary = policy["roots"]
	var grants: Dictionary = policy["grants"]
	var entry: String = ""
	var overrides: Array[String] = []
	if mode == "start":
		if _startup_settings(overrides) == null:
			var rejected: Dictionary = _reject("settings_changed", "res://project.godot")
			rejected["main_scene_overrides"] = overrides
			return rejected
		if roots.get("res://app") != "app" or roots.get("res://features/game") != "game":
			return _reject("owner")
		var startup: Dictionary = _starter(files, observed)
		if startup["ok"] != true:
			return startup
		entry = startup["entry"]
	else:
		var root: String = request.get("root", "")
		var id: String = request.get("id", "")
		if not roots.has(root) or not grants.has(roots[root]):
			return _reject("owner", root)
		if RegEx.create_from_string("^[a-z][a-z0-9_]{0,63}$").search(id) == null:
			return _reject("name", id)
		if mode == "action":
			_action(
				files,
				observed,
				root,
				id
			)
		else:
			entry = request.get("entry", "")
			if _PUBLISHER.safe_path(entry) and _edited(entry):
				return _reject("unsaved", entry)
			var extension: String = entry.get_extension()
			if (
				not _PUBLISHER.safe_path(entry)
				or not extension in [
					"tscn",
					"gd",
					"tres",
				]
				or not FileAccess.file_exists(entry)
			):
				return _reject("manual", entry)
			var ignored: String = _PUBLISHER.ignored_at(entry)
			if not ignored.is_empty():
				return _reject("ignored", ignored)
			observed[entry] = FileAccess.get_sha256(entry)
			if observed[entry] == "":
				return _reject("manual", entry)
			var folder: String = "scenes" if entry.ends_with(".tscn") else "scripts"
			_wire(
				files,
				observed,
				root.path_join(folder).path_join(id),
				entry
			)
	var report: Dictionary = _RELATIONS.inspect(
		policy,
		files,
		entry
	)
	if mode == "start":
		report["main_scene_overrides"] = overrides
	return report


## 检查脚本缓冲区、场景与资源编辑记录，不偷偷保存用户内容。
## [br]
## @api private
static func _edited(path: String) -> bool:
	if not Engine.is_editor_hint() or not Engine.has_singleton("EditorInterface"):
		return false
	var editor: Object = Engine.get_singleton("EditorInterface")
	var scripts: ScriptEditor = editor.call("get_script_editor")
	if scripts != null and path in scripts.get_unsaved_files():
		return true
	if path in editor.call("get_unsaved_scenes"):
		return true
	if ResourceLoader.has_cached(path):
		var resource: Resource = ResourceLoader.get_cached_ref(path)
		return resource != null and editor.call("is_object_edited", resource) == true
	return false


## 首次预览也要检查磁盘，不能用过期的编辑器设置覆盖已经存在的主场景或其他改动。
## [br]
## @api private
static func _startup_settings(overrides: Array[String] = []) -> ConfigFile:
	var disk: ConfigFile = ConfigFile.new()
	if disk.load(ProjectSettings.globalize_path("res://project.godot")) != OK:
		return null
	if not _BOOT.can_start_new_project(disk, overrides):
		return null
	# 主场景写入以磁盘为准。只核对工程身份和启动依赖，不比较 InputEvent 等对象的实例身份。
	var name_: Variant = disk.get_value(
		"application",
		"config/name",
		""
	)
	if not is_same(
		name_,
		ProjectSettings.get_setting("application/config/name", "")
	):
		return null
	return disk


## 只修改重新核对过的磁盘配置。写入并回读成功后，才同步内存中的主场景。
## [br]
## @api private
static func _save_main(scene: String, digest: String) -> bool:
	var disk: ConfigFile = _startup_settings()
	var path: String = ProjectSettings.globalize_path("res://project.godot")
	if (
		disk == null
		or digest.is_empty()
		or digest != FileAccess.get_sha256(path)
	):
		return false
	disk.set_value(
		"application",
		"run/main_scene",
		scene
	)
	if disk.save(path) != OK:
		return false
	var check: ConfigFile = ConfigFile.new()
	if check.load(path) != OK or check.get_value(
		"application",
		"run/main_scene",
		""
	) != scene:
		return false
	ProjectSettings.set_setting(_MAIN, scene)
	return true


## 单独把已确认入口作为加载根，从磁盘读取，不依赖装配场景对外部引用的容错行为。
## [br]
## @api private
static func _valid_entry(path: String) -> bool:
	var resource: Resource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	if path.ends_with(".tscn"):
		var packed: PackedScene = resource as PackedScene
		return packed != null and packed.can_instantiate()
	if path.ends_with(".gd"):
		var script: Script = resource as Script
		return script != null and script.reload() == OK
	return resource != null


## 只查打包状态中的直接实例。向导不在编辑器运行项目场景的生命周期。
## [br]
## @api private
static func _has_feature(scene: PackedScene) -> bool:
	var state: SceneState = scene.get_state()
	for index: int in state.get_node_count():
		if state.get_node_path(index) == ^"./Feature":
			var feature: PackedScene = state.get_node_instance(index)
			return feature != null and feature.can_instantiate()
	return false


## 从磁盘校验脚本和场景，装配产物必须包含可实例化的直接入口。
## [br]
## @api private
static func _verify(files: Dictionary, mode: String) -> String:
	for path: String in files:
		if FileAccess.get_sha256(path) != str(files[path]).sha256_text():
			return path
		if path.ends_with(".json"):
			continue
		var resource: Resource = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		if resource == null:
			return path
		if path.ends_with(".gd"):
			var script: Script = resource as Script
			# 编辑器禁用普通运行时脚本的实例化。仍须在当前宿主下实际编译脚本。
			if script == null or script.reload() != OK:
				return path
			if not Engine.is_editor_hint() and not script.can_instantiate():
				return path
		if path.ends_with(".tscn"):
			var scene: PackedScene = resource as PackedScene
			if scene == null or not scene.can_instantiate():
				return path
			var startup_scene: bool = mode == "start" and path.ends_with("/main.tscn")
			var composed: bool = mode == "wire" or startup_scene
			if composed and not _has_feature(scene):
				return path
	return ""


## 只使用重新渲染的文件。外部修改预览字典也不能替换实际提交内容。
## [br]
## @api private
static func _commit(plan: Dictionary, hook: Callable) -> Dictionary:
	if plan.get("ok") != true or not plan.get("request") is Dictionary:
		return _reject("request")
	var before: String = FileAccess.get_sha256("res://project.godot")
	var request: Dictionary = plan["request"]
	var current: Dictionary = preview(request)
	if current["ok"] != true:
		return current
	if current != plan:
		return _reject("stale")
	var mode: String = request["mode"]
	if mode == "wire":
		var entry: String = request["entry"]
		if not _valid_entry(entry):
			return _reject("import_failed", entry)
	var files: Dictionary = current["files"]
	var report: Dictionary = _PUBLISHER.publish(files, hook)
	if report["ok"] != true:
		return report
	var scene: String = current["main_scene"]
	if not scene.is_empty() and not _save_main(scene, before):
		report["ok"] = false
		report["status"] = "settings_failed"
		report["path"] = "res://project.godot"
		return report
	var problem: String = _verify(files, mode)
	if not problem.is_empty():
		report["ok"] = false
		report["status"] = "import_failed"
		report["path"] = problem
		return report
	report["status"] = "created"
	return report
