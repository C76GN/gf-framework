@tool

# 仅读取已保存的 v6 模块与直接许可。检查对象限于封闭模板产物。
extends RefCounted


# --- 常量 ---

## 保持路径规则与发布器一致。
## [br]
## @api private
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")

## 模块、适配器与项目资源在同一组 v6 路径身份上检查冲突。
## [br]
## @api private
const _IDENTITY = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_path_identity.gd")


# --- 框架内部方法 ---

## 只允许项目所有的模块参与生成。其他所有者占位，以防止误判为项目模块。
## [br]
## @api framework_internal
## [br]
## @param contract: 严格读取的 v6 项目意图。
## [br]
## @schema contract: Dictionary，读取 schema_version:int、architecture.modules:Array 和 framework.adapter_boundaries:Array。
## [br]
## @return 可用于本次生成的归属和授权关系。解析失败时返回空字典。
## [br]
## @schema return: Dictionary，空字典或包含 roots:Dictionary 和 grants:Dictionary，分别按根路径查归属和按模块标识查直接许可。
static func read_policy(contract: Dictionary) -> Dictionary:
	if not is_same(
		contract.get("schema_version"),
		6
	) or not contract.get("architecture") is Dictionary:
		return {}
	var architecture: Dictionary = contract["architecture"]
	if not contract.get("framework") is Dictionary:
		return {}
	var framework: Dictionary = contract["framework"]
	if (not architecture.get("modules") is Array or not framework.get("adapter_boundaries") is Array):
		return {}
	var roots: Dictionary = {}
	var grants: Dictionary = {}
	var modules: Array = architecture["modules"]
	var adapters: Array = framework["adapter_boundaries"]
	var ids: Dictionary = { "gf": true, "godot": true }
	var pattern: RegEx = RegEx.create_from_string("^[a-z][a-z0-9_-]*\\z")
	if modules.size() > 120 or adapters.size() > 40:
		return {}
	for raw: Variant in modules + adapters:
		if not raw is Dictionary:
			return {}
		var component: Dictionary = raw
		var id: Variant = component.get("id")
		if (
			not id is String
			or pattern.search(str(id)) == null
			or ids.has(id)
		):
			return {}
		ids[id] = true
	var dependencies: Dictionary = {}
	for item: Dictionary in modules:
		if not _register_module(
			roots,
			item,
			ids
		):
			return {}
		dependencies[item["id"]] = item["allowed_dependencies"]
		if item["ownership"] == "project":
			grants[item["id"]] = item["allowed_dependencies"]
	for adapter: Dictionary in adapters:
		if not _register(
			roots,
			adapter.get("project_root"),
			""
		):
			return {}
	if not _acyclic(dependencies) or not _unique_ownership(
		roots,
		architecture.get("owned_resources", [])
	):
		return {}
	return { "roots": roots, "grants": grants }


## 检查最终文本中的每个资源地址和已注册项目类型。无法解释的引用拒绝自动接线。
## [br]
## @api framework_internal
## [br]
## @param policy: 从已保存的项目契约读取的许可。
## [br]
## @schema policy: Dictionary，roots:Dictionary 按路径登记所有者，grants:Dictionary 按模块列出直接许可。
## [br]
## @param files: 已经完成模板替换的各个文件。
## [br]
## @schema files: Dictionary，键为 res:// 路径 String，值为渲染后的文件文本 String。
## [br]
## @param entry: 本次唯一获确认的跨模块目标路径。没有对外接线时传入空字符串。
## [br]
## @return 检查结果和实际引用证据。
## [br]
## @schema return: Dictionary，含 ok:bool。成功时提供 edges:Array，失败时提供 status:String 和 path:String。
static func inspect(
	policy: Dictionary,
	files: Dictionary,
	entry: String
) -> Dictionary:
	var paths: RegEx = RegEx.create_from_string("[\"'](res://[^\"'\\r\\n]+)[\"']")
	# 固定模板仅使用单行字面量。资源地址单独核对，注释和引号内的目录名不参与类型匹配。
	var names: RegEx = RegEx.create_from_string("\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'|#[^\\r\\n]*|([a-zA-Z_][a-zA-Z_0-9]*)")
	var classes: Dictionary = {}
	for record: Dictionary in ProjectSettings.get_global_class_list():
		classes[record["class"]] = record["path"]
	var evidence: Array[String] = []
	for source: String in files:
		var text: String = files[source]
		var targets: Array[String] = []
		var grants: Dictionary = policy["grants"]
		if not grants.has(_owner(policy, source)):
			return {
				"ok": false,
				"status": "owner",
				"path": source,
			}
		for match_: RegExMatch in paths.search_all(text):
			targets.append(match_.get_string(1))
		if (
			text.count("res://") != targets.size()
			or text.contains("uid://")
			or text.contains("user://")
		):
			return {
				"ok": false,
				"status": "unknown",
				"path": source,
			}
		if source.ends_with(".gd"):
			for token: RegExMatch in names.search_all(text):
				var name_: String = token.get_string(1)
				if classes.has(name_):
					targets.append(classes[name_])
		for target: String in targets:
			if not _accept(
				policy,
				source,
				target,
				entry
			):
				return {
					"ok": false,
					"status": "denied",
					"path": source + " → " + target,
				}
			evidence.append(source + " → " + target)
	return { "ok": true, "edges": evidence }


# --- 私有/辅助方法 ---

## 先确认完整命名空间，再校验两组许可，防止后声明的目标被误判为未知。
## [br]
## @api private
static func _register_module(
	roots: Dictionary,
	item: Dictionary,
	ids: Dictionary
) -> bool:
	if not item.get("ownership") in [
		"project",
		"generated",
		"external_adapter",
	]:
		return false
	if not item.get("roots") is Array:
		return false
	var paths: Array = item["roots"]
	if paths.is_empty() or paths.size() > 20:
		return false
	for path: Variant in paths:
		if not _register(
			roots,
			path,
			str(item["id"])
		):
			return false
	var seen: Dictionary = {}
	for key: String in ["allowed_dependencies", "forbidden_dependencies"]:
		if not item.get(key) is Array:
			return false
		var targets: Array = item[key]
		if targets.size() > 120:
			return false
		for target: Variant in targets:
			if (
				not target is String
				or not ids.has(target)
				or seen.has(target)
			):
				return false
			seen[target] = true
	return true


## 逐层移除无需等待其他模块的节点。适配器、GF 和 Godot 都是终点。
## [br]
## @api private
static func _acyclic(dependencies: Dictionary) -> bool:
	var pending: Dictionary = dependencies.duplicate()
	while not pending.is_empty():
		var previous: int = pending.size()
		for id: String in pending.keys():
			var ready: bool = true
			for target: String in pending[id]:
				if pending.has(target):
					ready = false
					break
			if ready:
				var _removed: bool = pending.erase(id)
		if pending.size() == previous:
			return false
	return true


## 原始路径用于实际接线，不允许后一个声明覆盖先前的同名根。
## [br]
## @api private
static func _register(
	roots: Dictionary,
	path: Variant,
	id: String
) -> bool:
	if not path is String or roots.has(path):
		return false
	roots[path] = id
	return true


## 同时核对模块根、适配器根和 owned_resources。末尾斜杠区分 game 与 game_ui。
## [br]
## @api private
static func _unique_ownership(roots: Dictionary, resources: Variant) -> bool:
	if not resources is Array:
		return false
	var owned: Array = resources
	if owned.size() > 100:
		return false
	var keys: Array[String] = []
	for path: String in roots:
		var key: String = _IDENTITY.ownership_key(path)
		if key.is_empty():
			return false
		keys.append(key + "/")
	keys.sort()
	for index: int in range(
		1,
		keys.size()
	):
		if keys[index].begins_with(keys[index - 1]):
			return false
	var seen: Dictionary = {}
	for item: Variant in owned:
		if (
			not item is String
			or seen.has(item)
			or str(item).length() > 240
		):
			return false
		seen[item] = true
		var resource: String = _IDENTITY.ownership_key(str(item))
		if resource.is_empty():
			return false
		var candidate: String = resource + "/"
		for key: String in keys:
			if key.begins_with(candidate) or candidate.begins_with(key):
				return false
	return true


## 路径匹配必须在目录分隔符上结束。
## [br]
## @api private
static func _owner(policy: Dictionary, path: String) -> String:
	for root: String in policy["roots"]:
		if path.begins_with(root + "/"):
			return policy["roots"][root]
	return ""


## 记录实际引用。即使已有授权，跨模块也必须匹配本次确认的唯一入口。
## [br]
## @api private
static func _accept(
	policy: Dictionary,
	source: String,
	target: String,
	entry: String
) -> bool:
	if not _PUBLISHER.safe_path(target):
		return false
	var id: String = _owner(policy, source)
	var to: String = _owner(policy, target)
	var grants: Dictionary = policy["grants"]
	if not grants.has(id) or not grants.has(to):
		return false
	if id == to:
		return true
	return target == entry and to in grants[id]
