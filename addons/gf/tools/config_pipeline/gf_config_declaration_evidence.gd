@tool
# 遍历配置声明的存储字段，保留 Resource 边、数组位置与空槽。规则可独立说明外部依赖。
extends RefCounted


# --- 常量 ---

## 为配置声明保留容器类型的有界编码器。
## [br]
## @api private
const _ENCODER = preload("res://addons/gf/standard/foundation/deterministic/gf_canonical_encoder.gd")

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

## 同一遍历得到的声明内容和路径构成同一份凭据，空数组表示无法完整取证。
## [br]
## @api private
var _declaration: Array[Dictionary] = []


# --- Godot 生命周期方法 ---

## 枚举传入的实际资源图，包含尚未写入 Profile 文件的引用。
## [br]
## @api private
func _init(profile: GFConfigPipelineProfile) -> void:
	_declaration = _capture(profile)


# --- 框架内部方法 ---

## 返回声明中所有资源的宿主文件。内嵌资源归属于其外层文件。
## [br]
## @api framework_internal
## [br]
## @return 去重后的作者资源路径。
func get_backing_paths() -> PackedStringArray:
	var paths: Dictionary = {}
	for node: Dictionary in _declaration:
		var path: String = GFVariantData.get_option_string(node, "origin").get_slice("::", 0)
		if not path.is_empty():
			paths[path] = true
	var result: PackedStringArray = PackedStringArray(paths.keys())
	result.sort()
	return result


## 返回声明图可达的独立表来源路径，包含项目扩展的存储字段引用。
## [br]
## @api framework_internal
## [br]
## @return: 按首次访问顺序排列的外部表来源文件。
func get_external_source_paths() -> PackedStringArray:
	var paths: PackedStringArray = []
	if _declaration.is_empty():
		return paths
	for node: Resource in _nodes:
		if node is GFConfigPipelineTableSource and not node.is_built_in():
			var _added: bool = paths.append(node.resource_path)
	return paths


## 为已捕获声明和文件依赖生成完整的输入身份。
## [br]
## @api framework_internal
## [br]
## @param dependencies: 已验收的作者资源依赖。
## [br]
## @schema dependencies: Array of captured resource entries.
## [br]
## @param limits: 编码和遍历预算。
## [br]
## @schema limits: Same bounds as GFDeterministicVariantSerializer.hash_result.
## [br]
## @return: 完整 SHA-256，无法完整取证时为空。
func hash_profile(dependencies: Array[Dictionary], limits: Dictionary) -> String:
	if _declaration.is_empty():
		return ""
	var encoder: _ENCODER = _ENCODER.new(
		limits,
		&"hash",
		true
	)
	var encoded: Dictionary = encoder.encode({ "declaration": _declaration, "resources": dependencies })
	return GFVariantData.get_option_string(encoded, "hash")


# --- 私有/辅助方法 ---

## 逐节点编码存储属性和引用边，遇到不可表示的数据或超限时丢弃整份声明。
## [br]
## @api private
func _capture(profile: GFConfigPipelineProfile) -> Array[Dictionary]:
	var _root: int = _id(profile)
	var nodes: Array[Dictionary] = []
	while nodes.size() < _nodes.size() and _items <= _MAX_ITEMS:
		var resource: Resource = _nodes[nodes.size()]
		var data: Dictionary = {}
		var edges: Dictionary = {}
		var node: Dictionary = {
			"class": resource.get_class(),
			"origin": resource.resource_path,
			"values": data,
			"edges": edges,
		}
		if resource is Script:
			var script: Script = resource
			if not script.has_source_code():
				return []
			node["source"] = script.source_code
			var base: Script = script.get_base_script()
			if base != null:
				node["base_script"] = _id(base)
		for prop: Dictionary in resource.get_property_list():
			var usage: int = GFVariantData.get_option_int(prop, "usage")
			if not (usage & PROPERTY_USAGE_STORAGE):
				continue
			_items += 1
			if _items > _MAX_ITEMS:
				break
			var key: StringName = GFVariantData.get_option_string_name(prop, "name")
			if resource is GDScript and key == &"script/source":
				continue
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
							return []
						references.append(-1)
				var element_script: Script = children.get_typed_script()
				edges[key] = {
					"class": children.get_typed_class_name(),
					"script": _id(element_script) if element_script != null else -1,
					"items": references,
				}
			else:
				data[key] = value
		nodes.append(node)
	if _items > _MAX_ITEMS:
		return []
	return nodes


## 为已发现的声明资源返回稳定的图内编号。
## [br]
## @api private
func _id(resource: Resource) -> int:
	if not _ids.has(resource):
		_ids[resource] = _nodes.size()
		_nodes.append(resource)
	return GFVariantData.get_option_int(_ids, resource)
