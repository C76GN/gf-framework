@tool
# 遍历配置声明的存储字段，保留 Resource 边、数组位置与空槽。规则可独立说明外部依赖。
extends RefCounted


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _CONFIG_DECLARATION_EVIDENCE_UNIT: Array[StringName] = []

## 限制展开前的声明节点和 Resource 数组边数，与语义摘要的节点上限配合。
## [br]
## @api private
const _MAX_ITEMS: int = 65536


# --- 私有变量 ---

## 按首次发现顺序编号；同一对象在一次遍历中只展开一次。
## [br]
## @api private
var _ids: Dictionary = {}

## 尚需处理的声明对象。
## [br]
## @api private
var _nodes: Array[Resource] = []

## 声明结构工作量，超限时终止整份输入凭据。
## [br]
## @api private
var _items: int = 0

## 规则附加证据的总路径数，与必需声明预算分别计量。
## [br]
## @api private
var _proof_items: int = 0

## 没有完整规则证据时只禁止跳过编译。
## [br]
## @api private
var _reusable: bool = true

## 本次捕获已读取的规则脚本内存身份。
## [br]
## @api private
var _scripts: Dictionary = {}

## 只读依赖按 URI 去重，在本次捕获结束时统一按文件预算读取。
## [br]
## @api private
var _files: Dictionary = {}


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_CONFIG_DECLARATION_EVIDENCE_UNIT")


# --- 框架内部方法 ---

## 为一次捕获创建独立声明图；不调用用于展示的 describe()。
## [br]
## @api framework_internal
## [br]
## @param profile: 当前作者声明。
## [br]
## @return 语义图与需要读取的规则依赖。
## [br]
## @schema return: Dictionary with complete:bool, reusable:bool, nodes:Array, rule_settings:Dictionary, rules:Dictionary and files:Array.
func capture(profile: GFConfigPipelineProfile) -> Dictionary:
	var _root: int = _id(profile)
	var nodes: Array[Dictionary] = []
	var rules: Dictionary = {}
	var settings: Dictionary = {}
	while nodes.size() < _nodes.size() and _items <= _MAX_ITEMS:
		var resource: Resource = _nodes[nodes.size()]
		var script: Script = resource.get_script()
		var data: Dictionary = {}
		var edges: Dictionary = {}
		var node: Dictionary = {
			"class": resource.get_class(),
			"origin": resource.resource_path if script == null else "",
			"script": script.resource_path if script != null else "",
			"values": data,
			"edges": edges,
		}
		if resource is GFConfigValidationRule:
			var rule: GFConfigValidationRule = resource
			rules[nodes.size()] = _rule_evidence(rule)
			settings[nodes.size()] = data
			var _moved_settings: bool = node.erase("values")
		elif not resource is GFConfigPipelineProfile and script not in [
			GFConfigPipelineTableSource,
			GFConfigPipelineConsumerTarget,
			GFConfigTableSchema,
			GFConfigTableColumn,
			GFConfigTableIndexDefinition,
			GFConfigTableReference,
			GFConfigTypeDefinition,
		]:
			# 原生或项目资源可能读取未导出的状态，仍交给实际编译器执行。
			_reusable = false
		for prop: Dictionary in resource.get_property_list():
			var usage: int = GFVariantData.get_option_int(prop, "usage")
			if not (usage & PROPERTY_USAGE_STORAGE) or GFVariantData.get_option_string_name(prop, "name") == &"script":
				continue
			_items += 1
			if _items > _MAX_ITEMS:
				break
			var key: StringName = GFVariantData.get_option_string_name(prop, "name")
			var value: Variant = resource.get(key)
			if value is Resource:
				var child: Resource = value
				edges[key] = _id(child)
			elif value is Array:
				var children: Array = value
				if children.get_typed_builtin() != TYPE_OBJECT:
					data[key] = children
					continue
				_items += children.size()
				if _items > _MAX_ITEMS:
					break
				var references: Array[int] = []
				for child: Variant in children:
					if child is Resource:
						var linked: Resource = child
						references.append(_id(linked))
					else:
						if child != null:
							return { "complete": false }
						references.append(-1)
				edges[key] = references
			else:
				data[key] = value
		nodes.append(node)
	return {
		"complete": _items <= _MAX_ITEMS,
		"reusable": _reusable,
		"nodes": nodes,
		"rules": rules,
		"rule_settings": settings,
		"files": _files.keys(),
	}


# --- 私有/辅助方法 ---

## 为已发现的声明资源返回稳定的图内编号。
## [br]
## @api private
func _id(resource: Resource) -> int:
	if not _ids.has(resource):
		_ids[resource] = _nodes.size()
		_nodes.append(resource)
	return GFVariantData.get_option_int(_ids, resource)


## 核对具体实现的显式承诺；匿名实现、继承来的声明或不完整的文件列表都回到校验。
## [br]
## @api private
func _rule_evidence(rule: GFConfigValidationRule) -> Dictionary:
	var proof: Dictionary = rule.get_cache_evidence()
	var script: Script = rule.get_script()
	var key: Variant = proof.get("configuration_key")
	var files: Variant = proof.get("files")
	if (
		script == null
		or proof.get("implementation") != script
		or not key is String
		or not files is PackedStringArray
	):
		_reusable = false
		return {}
	var declared: PackedStringArray = files
	var config: String = key
	if config.length() > 65536 or declared.size() > _MAX_ITEMS - _proof_items:
		_reusable = false
		return {}
	_proof_items += declared.size()
	var paths: Dictionary = {}
	var implementations: Array[String] = []
	for path: String in declared:
		if (
			not (
				path.begins_with("res://")
				or path.begins_with("user://")
			)
			or path != path.simplify_path()
		):
			_reusable = false
			return {}
		paths[path] = true
	while script != null:
		var path: String = script.resource_path
		if (
			path.is_empty()
			or not path.ends_with(".gd")
			or (
				script.get_global_name() == &""
				and ResourceLoader.get_cached_ref(path) != script
			)
		):
			_reusable = false
			return {}
		paths[path] = true
		if not _scripts.has(script):
			var compiled: String = GFCompiledScriptSource._digest(script)
			if compiled.is_empty():
				_reusable = false
				return {}
			_scripts[script] = compiled
		implementations.append(GFVariantData.get_option_string(_scripts, script))
		script = script.get_base_script()
	_files.merge(paths)
	var ordered: Array = paths.keys()
	ordered.sort()
	return {
		"configuration_key": config,
		"files": ordered,
		"scripts": implementations,
	}
