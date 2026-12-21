@tool

# 仅读取已保存的 v6 模块与直接许可。检查对象限于封闭模板产物。
extends RefCounted


# --- 常量 ---

## 保持路径规则与发布器一致。
## [br]
## @api private
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")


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
	if contract.get("schema_version") != 6 or not contract.get("architecture") is Dictionary:
		return {}
	var architecture: Dictionary = contract["architecture"]
	if not contract.get("framework") is Dictionary:
		return {}
	var framework: Dictionary = contract["framework"]
	if (not architecture.get("modules") is Array or not framework.get("adapter_boundaries") is Array):
		return {}
	var roots: Dictionary = {}
	var grants: Dictionary = {}
	var ids: Array[String] = ["gf", "godot"]
	for raw: Variant in architecture["modules"]:
		if not raw is Dictionary:
			return {}
		var item: Dictionary = raw
		if (not item.get("id") is String or not item.get("roots") is Array):
			return {}
		var id: String = item["id"]
		var directories: Array = item["roots"]
		if (
			id.is_empty()
			or id in ids
			or directories.is_empty()
		):
			return {}
		ids.append(id)
		for path: Variant in item["roots"]:
			if not _register(
				roots,
				path,
				id
			):
				return {}
		var allowed: Variant = item.get("allowed_dependencies")
		var forbidden: Variant = item.get("forbidden_dependencies")
		if not allowed is Array or not forbidden is Array:
			return {}
		for target: Variant in allowed:
			if (
				not target is String
				or target in forbidden
				or target == id
			):
				return {}
		if item.get("ownership") == "project":
			grants[id] = allowed
	for raw: Variant in framework["adapter_boundaries"]:
		if not raw is Dictionary:
			return {}
		var adapter: Dictionary = raw
		if not _register(
			roots,
			adapter.get("project_root"),
			""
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
	var names: RegEx = RegEx.create_from_string("[a-zA-Z_][a-zA-Z_0-9]*")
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
				var name_: String = token.get_string()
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

## 拒绝归属冲突，尤其不能把内部根错误地解析成更外层的模块。
## [br]
## @api private
static func _register(
	roots: Dictionary,
	path: Variant,
	id: String
) -> bool:
	if not path is String or not _PUBLISHER.safe_path(str(path)):
		return false
	var candidate: String = str(path).to_lower() + "/"
	for other: String in roots:
		var existing: String = other.to_lower() + "/"
		if existing.begins_with(candidate) or candidate.begins_with(existing):
			return false
	roots[path] = id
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
