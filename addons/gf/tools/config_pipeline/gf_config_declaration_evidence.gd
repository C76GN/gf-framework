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

## 编译参数与扩展实例字段共用带类型的容器图复制。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")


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

## 数据库预检沿用当前目标的编译预算。空值表示按固定的作者声明上限取证。
## [br]
## @api private
var _preview_budget: GFConfigWorkBudget

## 同一遍历得到的声明内容和路径构成同一份凭据，空数组表示无法完整取证。
## [br]
## @api private
var _declaration: Array[Dictionary] = []

## 只读取磁盘宿主自身。外部节点由其文件单独作证，不沿缓存对象展开。
## [br]
## @api private
var _host: String = ""

## 作者声明、扩展实例和参数快照按同一规则记录可观察的容器身份。
## [br]
## @api private
var _containers: _ContainerIndex = _ContainerIndex.new()


# --- Godot 生命周期方法 ---

## 枚举传入的实际资源图，包含尚未写入 Profile 文件的引用。
## [br]
## @api private
func _init(
	root: Resource,
	host: String = "",
	preview_budget: GFConfigWorkBudget = null,
	parameters: bool = false
) -> void:
	_host = host
	_preview_budget = preview_budget
	_declaration = _capture(root)
	# 参数快照拥有的内嵌节点按图中位置标识。宿主局部路径随复制消失，不能充当文件依赖。
	# Profile 的来源凭据及外部资源仍保留真正的磁盘路径。
	if parameters and not _declaration.is_empty():
		for index: int in _snapshot_nodes():
			_declaration[index]["origin"] = ""


# --- 框架内部方法 ---

## 只读与已加载脚本等长的源码，防止替换文件在编译前触发无界扫描。清单在摘要预算内独立复核。
## [br]
## @api framework_internal
static func matches_disk(script: Script) -> bool:
	var file: FileAccess = FileAccess.open(script.resource_path, FileAccess.READ)
	if file == null:
		return false
	var size: int = file.get_length()
	var source: PackedByteArray = script.source_code.to_utf8_buffer()
	if size != source.size() and size != source.size() + 3:
		return false
	if size != source.size() and file.get_buffer(3) != PackedByteArray(
		[
			0xef,
			0xbb,
			0xbf,
		]
	):
		return false
	return file.get_buffer(source.size()) == source


## 复制前检查脚本构造要求，复制后核对全部存储字段、脚本、共享边和外部资源身份。
## 引擎复制失败可能仍返回 Resource，因此不能直接把返回值当作预检依据。
## [br]
## @api framework_internal
## [br]
## @param isolate_files: 给生成器的可写视图也必须隔离外部文件持有的值。
## @return 通过核验的独立载体，无法无损复制时返回 null。
## [br]
## @param origins: 目标编译使用的文件副本与原声明映射，仅在复制成功后交给调用方使用。
## [br]
## @schema origins: Dictionary of detached file resources to their original references.
func copy_internal(isolate_files: bool = false, origins: Dictionary[Resource, Resource] = {}) -> Resource:
	return _copy_into(
		_FIELDS.new(),
		isolate_files,
		origins
	)


## 核验与调用方共享一次复制会话，失败时整份会话废弃。
## [br]
## @api private
func _copy_into(
	graph: _FIELDS,
	isolate_files: bool,
	origins: Dictionary[Resource, Resource]
) -> Resource:
	if _declaration.is_empty():
		return null
	var owned: Dictionary[int, bool] = _snapshot_nodes(isolate_files)
	for index: int in owned:
		var script: Script = _nodes[index].get_script()
		if not _FIELDS.can_construct(script):
			return null
	var copy: Resource = _copy_parameters(
		graph,
		owned,
		isolate_files,
		origins
	)
	if copy == null:
		return null
	return copy if new(
		copy,
		"",
		_preview_budget,
		true
	)._matches_copy(
		_nodes,
		_ids,
		_containers,
		_declaration,
		owned
	) else null


## 扩展实例的 setter 执行后再次核验实际字段。外部依赖必须仍为原引用，内嵌节点必须独立。
## [br]
## @api framework_internal
func matches_settings(settings: Dictionary) -> bool:
	if _declaration.is_empty():
		return false
	return new(
		_settings_root(settings),
		"",
		null,
		true
	)._matches_copy(
		_nodes,
		_ids,
		_containers,
		_declaration,
		_snapshot_nodes()
	)


## 冻结参数时只复制其可存储内容。实现对象、依赖和预算由编译会话单独管理。
## [br]
## @api framework_internal
static func parameters_for(settings: Dictionary, budget: GFConfigWorkBudget = null) -> RefCounted:
	return new(
		_settings_root(settings),
		"",
		budget,
		true
	)


## 类型脚本也是参数的来源。若脚本的源文本与清单将要记录的磁盘文件不符，拒绝本次计划。
## [br]
## @api framework_internal
func mismatched_script() -> String:
	for node: Resource in _nodes:
		if node is GDScript and node.resource_path.ends_with(".gd"):
			var script: GDScript = node
			if not matches_disk(script):
				return script.resource_path
	return ""


## 已采集节点中的作者规则逐项核对，宿主不构造或运行规则，运行时登记不参与名称选择。
## [br]
## @api framework_internal
func validate_rule_bindings() -> bool:
	var bindings: Dictionary[StringName, GDScript] = {}
	for node: Resource in _nodes:
		if not node is GFConfigValidationRule or node is GFConfigRuleDeclaration:
			continue
		var author: GFConfigValidationRule = node
		var program: GDScript = author.get_script()
		var identity: StringName = GFConfigRuleDeclaration._program_key(author)
		if not GFConfigRuleDeclaration._matches_program(identity, program):
			return false
		if bindings.get(identity, program) != program:
			return false
		bindings[identity] = program
	return true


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


## 获取参与本轮计算的实际外部资源。内嵌节点的内容计入宿主，脚本作为文件依赖单独核验。
## [br]
## @api framework_internal
## [br]
## @return: 只供导出计划核对内存与磁盘的存储字段。
func get_external_resources() -> Array[Resource]:
	var result: Array[Resource] = []
	for node: Resource in _nodes:
		if not node.is_built_in() and not node is Script:
			result.append(node)
	return result


## 作者声明可以借用别的任务保存的完整表来源。只有显式登记的来源实例拥有这个身份。
## 交付参数中的子资源仍须从实际宿主可达。路径相同的另一份实例不能替代它。
## [br]
## @api framework_internal
func unbound_subresource(profile_path: String, source_roots: Dictionary[Resource, bool]) -> String:
	var own_host: String = profile_path.get_slice("::", 0)
	var pending: Array[int] = []
	var unbound: Dictionary[int, String] = {}
	for index: int in _declaration.size():
		var resource: Resource = _nodes[index]
		if resource is Script:
			continue
		var path: String = resource.resource_path
		if not resource.is_built_in() or source_roots.has(resource):
			pending.append(index)
		elif path.contains("::") and path.get_slice("::", 0) != own_host:
			unbound[index] = path
	if unbound.is_empty():
		return ""
	# 只沿同一文件的真实存储边传递归属。另一文件中的子资源要由它自己的宿主负责。
	var visited: Dictionary[int, bool] = {}
	var cursor: int = 0
	while cursor < pending.size():
		var current: int = pending[cursor]
		cursor += 1
		if visited.has(current):
			continue
		visited[current] = true
		var host: String = _nodes[current].resource_path.get_slice("::", 0)
		var children: Array[int] = []
		_append_children(
			_declaration[current],
			children
		)
		for child: int in children:
			if child < 0 or not unbound.has(child):
				continue
			if unbound[child].get_slice("::", 0) == host:
				var _removed: bool = unbound.erase(child)
				pending.append(child)
	return "" if unbound.is_empty() else unbound.values()[0]


## 从已经捕获的来源声明向下登记交付依赖。来源本身可临时换表，其存储字段引用的外部值须与磁盘相符。
## [br]
## @api framework_internal
func register_source_dependencies(settings: Dictionary) -> bool:
	if _declaration.is_empty():
		return false
	var indices: Array[int] = []
	for index: int in _nodes.size():
		if _nodes[index] is GFConfigPipelineTableSource:
			_append_children(
				_declaration[index],
				indices
			)
	var seen: Dictionary[int, bool] = {}
	var resources: Array[Resource] = []
	var cursor: int = 0
	while cursor < indices.size():
		var index: int = indices[cursor]
		cursor += 1
		if index < 0 or seen.has(index):
			continue
		seen[index] = true
		var node: Resource = _nodes[index]
		if node is Script:
			continue
		if not node.is_built_in():
			# 外部节点的全部子依赖由同一次参数取证展开，含文件中的内嵌资源。
			resources.append(node)
		else:
			_append_children(
				_declaration[index],
				indices
			)
	if not resources.is_empty():
		settings["source_dependencies"] = resources
	return true


## 收集扩展字段引用的原表。已存在编译收据的主表不再重复计费。
## [br]
## @api framework_internal
## [br]
## @return: 当前声明中额外的原表路径。
func get_extension_sources() -> PackedStringArray:
	if _declaration.is_empty():
		return []
	var paths: Dictionary = {}
	for index: int in _nodes.size():
		if _nodes[index] is GFConfigPipelineTableSource:
			var data: Dictionary = _scalar_fields(_declaration[index])
			paths[GFVariantData.get_option_string(data, "source_path")] = true
	var edges: Dictionary = _declaration[0].edges
	var sources: Dictionary = GFVariantData.get_option_dictionary(edges, "sources")
	for index: int in GFVariantData.get_option_array(sources, "items"):
		if index >= 0:
			var data: Dictionary = _scalar_fields(_declaration[index])
			var _removed: bool = paths.erase(GFVariantData.get_option_string(data, "source_path"))
	return PackedStringArray(paths.keys())


## 将存储字段的资源边投影为只读目录凭据，不保留调用方的 Resource 引用。
## [br]
## @api framework_internal
## [br]
## @return: 每个任务的声明、表路径和外部作者文件。空字典表示无法完整取证。
## [br]
## @schema return: Dictionary with origin, hosts, sources, outputs, stored_outputs, resource_path, optional producer, template_only, input_roots, generated_root and nested declarations.
func get_directory_declaration() -> Dictionary:
	if _declaration.is_empty():
		return {}
	# 目录投影单独限制引用边数，多个任务共享同一声明子图也不能无限展开。
	_items = 0
	var root: Dictionary = _scope(0)
	var nested: Array[Dictionary] = []
	for index: int in range(
		1,
		_nodes.size()
	):
		if _nodes[index] is GFConfigPipelineProfile and not _external(_nodes[index]):
			var child: Dictionary = _scope(index)
			child.make_read_only()
			nested.append(child)
	if _items > _MAX_ITEMS:
		return {}
	nested.make_read_only()
	root["nested"] = nested
	# 外置目标可能仍由编辑器持有，磁盘宿主只为自己保存的对象提供路径证据。
	var stored: Dictionary = {}
	if not _host.is_empty():
		for index: int in _nodes.size():
			var node: Resource = _nodes[index]
			if not node is GFConfigPipelineConsumerTarget:
				continue
			if not _external(node) and not node.resource_path.is_empty():
				stored[node.resource_path] = _output_rows(index)
	stored.make_read_only()
	root["stored_outputs"] = stored
	root.make_read_only()
	return root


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
	var encoded: Dictionary = encoder.encode(
		{
			"rule_binding": 1,
			"declaration": _declaration,
			"resources": dependencies,
		}
	)
	return GFVariantData.get_option_string(encoded, "hash")


# --- 私有/辅助方法 ---

## 让字典根和 Profile 根使用同一份声明遍历。
## [br]
## @api private
static func _settings_root(settings: Dictionary) -> Resource:
	var holder: Resource = Resource.new()
	holder.set_meta(&"settings", settings)
	return holder


## 路径检查读取同一次取证的值。标量和 Packed 数组的最后一项是原始值，普通容器只有结构描述。
## [br]
## @api private
static func _scalar_fields(entry: Dictionary) -> Dictionary:
	var fields: Dictionary = entry["values"]
	var values: Dictionary = {}
	for key: StringName in fields:
		var field: Array = fields[key]
		if field[0] != TYPE_ARRAY and field[0] != TYPE_DICTIONARY:
			values[key] = field.back()
	return values


## 引擎复制 Resource 图时会拆开重复容器并去掉只读约束。让引擎只复制资源池，
## 然后统一重建资源字段和外层参数图。资源内部 setter 造成的任何有损变化仍由全图复核拒绝。
## [br]
## @api private
func _copy_parameters(
	graph: _FIELDS,
	owned: Dictionary[int, bool],
	isolate_files: bool,
	origins: Dictionary[Resource, Resource]
) -> Resource:
	var pool: Array[Resource] = []
	var replacements: Dictionary = graph._resources
	for index: int in range(
		1,
		_nodes.size()
	):
		if owned.has(index):
			pool.append(_nodes[index])
		else:
			graph.retain_resource(_nodes[index])
	if not pool.is_empty():
		var holder: Resource = Resource.new()
		holder.set_meta(&"pool", pool)
		var duplicated: Resource = holder.duplicate_deep(Resource.DEEP_DUPLICATE_ALL if isolate_files else Resource.DEEP_DUPLICATE_INTERNAL)
		if duplicated == null:
			return null
		var copies: Array = GFVariantData.as_array(duplicated.get_meta(&"pool"))
		if copies.size() != pool.size():
			return null
		for i: int in pool.size():
			var target: Resource = copies[i]
			if (
				target == null
				or _ids.has(target)
				or replacements.has(pool[i])
			):
				return null
			if isolate_files and not pool[i].resource_path.is_empty():
				# 保留文件引用及其子资源的宿主路径，不向缓存注册副本。
				target.set_path_cache(pool[i].resource_path)
				if not pool[i].is_built_in():
					origins[target] = pool[i]
			replacements[pool[i]] = target
		# 引擎负责创建资源对象。存储容器必须使用同一张映射重建，尤其是记录及其索引。
		for source: Resource in pool:
			var target: Resource = replacements[source]
			for key: StringName in _FIELDS.stored_fields(source):
				var value: Variant = source.get(key)
				if _FIELDS.is_container(value):
					target.set(
						key,
						graph.copy(value)
					)
	var settings: Dictionary = _nodes[0].get_meta(&"settings")
	var copy: Resource = Resource.new()
	copy.set_meta(
		&"settings",
		graph.copy(settings)
	)
	return copy


## 参数沿外部文件边界停止，生成器可写视图跨过该边界。两者均只引用脚本。
## 这里只选择需要分离的节点，内容核验和依赖收集仍检查完整声明图。
## [br]
## @api private
func _snapshot_nodes(isolate_files: bool = false) -> Dictionary[int, bool]:
	var owned: Dictionary[int, bool] = {}
	var indices: Array[int] = [0]
	var cursor: int = 0
	while cursor < indices.size():
		var index: int = indices[cursor]
		cursor += 1
		if index < 0 or owned.has(index):
			continue
		var node: Resource = _nodes[index]
		if node is Script:
			continue
		if not isolate_files and not node.is_built_in():
			continue
		owned[index] = true
		_append_children(
			_declaration[index],
			indices
		)
	return owned


## 核对原图和执行图中每条边的语义。借用边必须沿用原对象，拥有的节点必须完全分离且保留文件来源。
## [br]
## @api private
func _matches_copy(
	originals: Array[Resource],
	identifiers: Dictionary,
	containers: _ContainerIndex,
	expected: Array[Dictionary],
	owned: Dictionary[int, bool]
) -> bool:
	if _nodes.size() != originals.size() or _declaration.is_empty():
		return false
	var borrowed: _FIELDS = _FIELDS.new()
	for index: int in _nodes.size():
		var original: Resource = originals[index]
		var candidate: Resource = _nodes[index]
		if not owned.has(index):
			if not is_same(original, candidate):
				return false
			borrowed.retain_resource(original)
		elif (
			identifiers.has(candidate)
			or original.is_built_in() != candidate.is_built_in()
			or (
				not original.is_built_in()
				and original.resource_path != candidate.resource_path
			)
			or original.get_script() != candidate.get_script()
		):
			return false
	return _same_declaration(_declaration, expected) and not _containers.intersects(containers, borrowed)


## 采集时已把引用和回边编码为节点编号。按结构比较这棵有限的声明树，逐项核对 setter 实际保留的数值。
## [br]
## @api private
static func _same_declaration(left: Variant, right: Variant) -> bool:
	if typeof(left) != typeof(right):
		return false
	if left is Array:
		var items: Array = left
		var other: Array = right
		if items.size() != other.size():
			return false
		for index: int in items.size():
			if not _same_declaration(
				items[index],
				other[index]
			):
				return false
		return true
	if left is Dictionary:
		var fields: Dictionary = left
		var other: Dictionary = right
		if fields.size() != other.size():
			return false
		for key: Variant in fields:
			if not other.has(key) or not _same_declaration(
				fields[key],
				other[key]
			):
				return false
		return true
	return _FIELDS.same_leaf(left, right)


## 只读取已经过数量和深度限制的引用边，保留声明顺序及空槽。
## [br]
## @api private
func _append_children(entry: Dictionary, indices: Array[int]) -> void:
	var edges: Dictionary = entry.edges
	for edge: Variant in edges.values():
		if edge is Dictionary:
			var links: Dictionary = edge
			var children: Array[int] = links.items
			indices.append_array(children)
		else:
			var child: int = edge
			indices.append(child)


## 仅提取任务直接声明的目标，普通任务以空目标编号登记数据库和访问器。
## [br]
## @api private
func _output_rows(start: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var indices: Array = []
	if _nodes[start] is GFConfigPipelineProfile:
		var edges: Dictionary = _declaration[start].edges
		var targets: Dictionary = GFVariantData.as_dictionary(edges.get("consumer_targets"))
		indices = GFVariantData.as_array(targets.get("items"))
	if indices.is_empty():
		if _nodes[start] is GFConfigPipelineProfile or _nodes[start] is GFConfigPipelineConsumerTarget:
			indices = [start]
	for index: int in indices:
		if index < 0:
			continue
		var node: Resource = _nodes[index]
		var row: Dictionary = { "origin": node.resource_path }
		if not _external(node):
			var values: Dictionary = _scalar_fields(_declaration[index])
			row["target_id"] = GFVariantData.get_option_string_name(values, "target_id")
			row["output_path"] = GFVariantData.get_option_string(values, "output_path")
			row["access_output_path"] = GFVariantData.get_option_string(values, "access_output_path")
		row.make_read_only()
		result.append(row)
	result.make_read_only()
	return result


## 从任务或宿主沿已捕获的边收集作者输入。嵌套任务按自己的声明独立授权。
## [br]
## @api private
func _scope(start: int) -> Dictionary:
	var origin: String = GFVariantData.get_option_string(
		_declaration[start],
		"origin"
	).get_slice("::", 0)
	var path: String = _nodes[start].resource_path
	var result: Dictionary = { "origin": origin, "resource_path": path }
	if _nodes[start] is GFConfigPipelineProfile:
		var values: Dictionary = _scalar_fields(_declaration[start])
		var roots: Array = Array(GFVariantData.get_option_packed_string_array(values, "input_roots"))
		roots.make_read_only()
		# 仅在一次准入中识别同一生产者。独立读取同一宿主时路径一致，未保存的任务按实例区分。
		# 不将进程内编号写入声明散列、构建参数或清单。
		result["producer"] = path if not path.is_empty() else "instance:%s" % _nodes[start].get_instance_id()
		result["template_only"] = GFVariantData.get_option_bool(values, "template_only")
		if not result.template_only:
			result["outputs"] = _output_rows(start)
		result["input_roots"] = roots
		result["generated_root"] = GFVariantData.get_option_string(values, "generated_root")
	var hosts: Dictionary = {}
	var sources: Dictionary = {}
	var indices: Array[int] = [start]
	var seen: Dictionary = {}
	var cursor: int = 0
	while cursor < indices.size() and _items <= _MAX_ITEMS:
		var index: int = indices[cursor]
		cursor += 1
		if index < 0 or seen.has(index):
			continue
		seen[index] = true
		var node: Resource = _nodes[index]
		if node is Script:
			continue
		var entry: Dictionary = _declaration[index]
		var host: String = GFVariantData.get_option_string(entry, "origin").get_slice("::", 0)
		if not host.is_empty() and host != origin:
			hosts[host] = true
		if _external(node):
			continue
		if node is GFConfigPipelineProfile and index != start:
			continue
		if node is GFConfigPipelineTableSource:
			var data: Dictionary = _scalar_fields(entry)
			sources[GFVariantData.get_option_string(data, "source_path")] = true
		var previous: int = indices.size()
		_append_children(entry, indices)
		_items += indices.size() - previous
	var files: Array = hosts.keys()
	var paths: Array = sources.keys()
	files.make_read_only()
	paths.make_read_only()
	result["hosts"] = files
	result["sources"] = paths
	return result


## 已存宿主的外部依赖只能使用独立文件的证据。
## [br]
## @api private
func _external(node: Resource) -> bool:
	if _host.is_empty() or node.resource_path.is_empty():
		return false
	return node.resource_path.get_slice("::", 0) != _host


## 逐节点编码存储属性和引用边，遇到不可表示的数据或超限时丢弃整份声明。
## [br]
## @api private
func _capture(root: Resource) -> Array[Dictionary]:
	var _root: int = _id(root)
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
		var skip_script: bool = not _host.is_empty() and resource is Script
		if skip_script or _external(resource):
			nodes.append(node)
			continue
		if resource is Script:
			var script: Script = resource
			if not script.has_source_code():
				return []
			node["source"] = script.source_code
			var base: Script = script.get_base_script()
			if base != null:
				node["base_script"] = _id(base)
		# 仅作为本次编译可观察到的顺序证据。目录与 Profile 探测仍按字段名读取。
		var stored: Array[StringName] = _FIELDS.stored_fields(resource)
		node["storage_order"] = stored
		node["metadata_order"] = resource.get_meta_list()
		for key: StringName in stored:
			if _preview_budget == null:
				_items += 1
				if _items > _MAX_ITEMS:
					return []
			var value: Variant = resource.get(key)
			# 复制前和副本核验时各准入一次。admit_value 已覆盖整棵容器树、字典键、深度和载荷。
			# Resource 是引用边，每个不同的对象只在出队时展开其存储字段。
			if _preview_budget != null and not _preview_budget.admit_value(value, "pipeline.preview_snapshot"):
				return []
			if value is Resource:
				var child: Resource = value
				edges[key] = _id(child)
			elif value is Array and GFVariantData.as_array(value).get_typed_builtin() == TYPE_OBJECT:
				var children: Array = value
				if _preview_budget == null:
					_items += children.size()
					if _items > _MAX_ITEMS:
						return []
				var references: Array[int] = []
				for child: Variant in children:
					if child is Resource:
						var linked: Resource = child
						references.append(_id(linked))
					else:
						if child != null:
							return []
						references.append(-1)
				edges[key] = { "type": _array_contract(children), "items": references, }
			elif value is Dictionary or value is Array:
				# 普通容器和嵌套资源共用有序表示，快照、构建分组和清单观察同一份内容。
				var links: Array[int] = []
				var shape: Variant = _container(
					value,
					links,
					0
				)
				if links.is_empty():
					data[key] = shape
				else:
					edges[key] = { "items": links, "shape": shape }
			else:
				data[key] = _leaf(value)
		nodes.append(node)
	if _items > _MAX_ITEMS:
		return []
	return nodes


## 即使没有任何元素，容器类型也决定 Reader 能观察到的构建条件。
## 类型脚本按实际引用进入同一资源图，宿主及父脚本同时纳入文件依赖。
## [br]
## @api private
func _array_contract(sequence: Array) -> Array:
	var script: Script = sequence.get_typed_script()
	return [
		sequence.get_typed_builtin(),
		sequence.get_typed_class_name(),
		_id(script) if script != null else -1,
		sequence.is_read_only(),
		_containers.container_index(sequence),
	]


## 字典键和值分别具有独立的原生类型、类和脚本约束。
## [br]
## @api private
func _dictionary_contract(mapping: Dictionary) -> Array:
	var key: Script = mapping.get_typed_key_script()
	var value: Script = mapping.get_typed_value_script()
	return [
		mapping.get_typed_key_builtin(),
		mapping.get_typed_key_class_name(),
		_id(key) if key != null else -1,
		mapping.get_typed_value_builtin(),
		mapping.get_typed_value_class_name(),
		_id(value) if value != null else -1,
		mapping.is_read_only(),
		_containers.container_index(mapping),
	]


## 只展开有界的容器树。用类型标签区分资源边、普通整数和用户数据，资源仍由全图统一编号。
## [br]
## @api private
func _container(
	value: Variant,
	links: Array[int],
	depth: int
) -> Variant:
	if _preview_budget == null:
		_items += 1
		if depth > 64 or _items > _MAX_ITEMS:
			_items = _MAX_ITEMS + 1
			return null
	if value is Resource:
		var resource: Resource = value
		var index: int = _id(resource)
		links.append(index)
		return [TYPE_OBJECT, index]
	if value is Array:
		var sequence: Array = value
		var elements: Array = []
		for item: Variant in sequence:
			elements.append(
				_container(
					item,
					links,
					depth + 1
				)
			)
			if _items > _MAX_ITEMS:
				break
		return [
			TYPE_ARRAY,
			_array_contract(sequence),
			elements,
		]
	if value is Dictionary:
		var mapping: Dictionary = value
		# Dictionary 的相等比较和规范编码都会忽略插入顺序，Reader 却能按插入顺序遍历。
		# 按遍历顺序交错保存键和值，避免把业务字典再次当成无序映射。
		var entries: Array = []
		for key: Variant in mapping:
			# 字典的资源键按对象身份查找，无法在独立回读中重建。
			if key is Object:
				_items = _MAX_ITEMS + 1
				return null
			var encoded_key: Variant = key
			if key is Dictionary or key is Array:
				var previous_links: int = links.size()
				encoded_key = _container(
					key,
					links,
					depth + 1
				)
				# 复合键也可以包含资源，不能将对象身份作为可重建的存储键。
				if links.size() != previous_links or _items > _MAX_ITEMS:
					_items = _MAX_ITEMS + 1
					return null
			else:
				encoded_key = _leaf(key)
			entries.append(encoded_key)
			entries.append(
				_container(
					mapping[key],
					links,
					depth + 1
				)
			)
			if _items > _MAX_ITEMS:
				break
		return [
			TYPE_DICTIONARY,
			_dictionary_contract(mapping),
			entries,
		]
	return _leaf(value)


## 叶值也可能是引用容器。所有层级和字典键沿用与复制相同的容器分类及编号域。
## [br]
## @api private
func _leaf(value: Variant) -> Variant:
	if _FIELDS.is_container(value):
		return [
			typeof(value),
			_containers.container_index(value),
			value,
		]
	return [typeof(value), value]


## 为已发现的声明资源返回稳定的图内编号。
## [br]
## @api private
func _id(resource: Resource) -> int:
	if not _ids.has(resource):
		_ids[resource] = _nodes.size()
		_nodes.append(resource)
	return GFVariantData.get_option_int(_ids, resource)


# --- 内部类 ---

## 参数取证和跨阶段隔离检查共用这张表。编号只取决于遍历顺序，哈希只负责定位候选。
## [br]
## @api framework_internal
class _ContainerIndex extends RefCounted:
	var _buckets: _FIELDS.CandidateIndex = _FIELDS.CandidateIndex.new()
	var _count: int = 0


	func container_index(value: Variant) -> int:
		var bucket: Array = _buckets.bucket(value)
		for pair: Array in bucket:
			if is_same(
				pair[0],
				value
			):
				return pair[1]
		var index: int = _count
		_count += 1
		bucket.append([value, index])
		return index


	func intersects(other: _ContainerIndex, borrowed: _FIELDS = null) -> bool:
		# 两张图的桶可能在不同时间细分。以实际容器查询另一张图，避免遗漏跨图共享。
		for entries: Array in _buckets.values():
			for left: Array in entries:
				for right: Array in other._buckets.bucket(
					left[0],
					false
				):
					if is_same(
						left[0],
						right[0]
					):
						if borrowed == null or not borrowed.retains(left[0]):
							return true
						break
		return false
