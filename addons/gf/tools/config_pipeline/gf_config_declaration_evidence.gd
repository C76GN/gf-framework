@tool
# 遍历配置声明的存储字段，保留 Resource 边、数组位置与空槽。规则可独立说明外部依赖。
extends RefCounted


# --- 常量 ---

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


# --- 框架内部方法 ---

## 为一次捕获创建独立声明图；不调用用于展示的 describe()。
## [br]
## @api framework_internal
## [br]
## @param profile: 当前作者声明。
## [br]
## @return 语义图与需要读取的规则依赖。
## [br]
## @schema return: Dictionary with complete:bool and nodes:Array.
func capture(profile: GFConfigPipelineProfile) -> Dictionary:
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
				return { "complete": false }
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
							return { "complete": false }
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
	return { "complete": _items <= _MAX_ITEMS, "nodes": nodes, }


# --- 私有/辅助方法 ---

## 为已发现的声明资源返回稳定的图内编号。
## [br]
## @api private
func _id(resource: Resource) -> int:
	if not _ids.has(resource):
		_ids[resource] = _nodes.size()
		_nodes.append(resource)
	return GFVariantData.get_option_int(_ids, resource)
