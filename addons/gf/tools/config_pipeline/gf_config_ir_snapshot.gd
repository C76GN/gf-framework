## IR 的一次所有权转移。每次封存、读取或物化使用独立会话。
## 容器与资源内部字段共享一份映射。行数据不计入编译器参数声明的大小上限。
## [br]
## @api framework_internal
extends RefCounted


# --- 常量 ---

## 对存储属性、类型、顺序和复制完整性使用与编译声明相同的核验。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 按身份登记已经访问的容器。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")


# --- 私有变量 ---

## 一次读取的资源根。内部资源关系由声明取证统一遍历。
## [br]
## @api private
var _roots: Dictionary[Resource, bool] = {}

## 同一容器只登记一次，正在遍历的回边不属于可发布数据。
## [br]
## @api private
var _seen: _FIELDS.CandidateIndex = _FIELDS.CandidateIndex.new()


# --- 框架内部方法 ---

## 对指定视图整体复制。失败时不发布任何部分值。
## [br]
## @api framework_internal
static func read(data: Variant, reason: String = "invalid_ir_metadata") -> GFConfigIRReadResult:
	return new()._copy(data, reason)


# --- 私有/辅助方法 ---

## 所有字段共享会话。只有完整核验后的视图可以离开这个边界。
## [br]
## @api private
func _copy(data: Variant, reason: String) -> GFConfigIRReadResult:
	if not _collect(data, 0):
		return GFConfigIRReadResult.rejected(reason)
	var graph: _FIELDS = _FIELDS.new()
	if not _roots.is_empty():
		var roots: Array[Resource] = _roots.keys()
		var evidence: _EVIDENCE = _EVIDENCE.parameters_for({ "resources": roots })
		if not evidence.isolate_resources(graph) or not _preserves_links(graph):
			return GFConfigIRReadResult.rejected(reason)
	return GFConfigIRReadResult.accepted(graph.copy(data))


## 存储属性与普通容器遵循相同的准入规则，禁止跨资源形成循环或借出可变对象句柄。
## [br]
## @api private
func _collect(data: Variant, depth: int) -> bool:
	if depth > 256:
		return false
	if data is Resource:
		var resource: Resource = data
		if resource is Script:
			return false
		if _roots.has(resource):
			return _roots[resource]
		_roots[resource] = false
		for key: StringName in _FIELDS.stored_fields(resource):
			if key == &"script":
				continue
			if not _collect(
				resource.get(key),
				depth + 1
			):
				return false
		_roots[resource] = true
		return true
	if not (data is Array or data is Dictionary):
		return typeof(data) not in [
			TYPE_OBJECT,
			TYPE_CALLABLE,
			TYPE_SIGNAL,
		]
	var bucket: Array = _seen.bucket(data)
	for entry: Array in bucket:
		if is_same(
			entry[0],
			data
		):
			return entry[1]
	var visit: Array = [data, false]
	bucket.append(visit)
	if data is Dictionary:
		var fields: Dictionary = data
		for key: Variant in fields:
			if not _collect(
				key,
				depth + 1
			) or not _collect(
				fields[key],
				depth + 1
			):
				return false
	else:
		var items: Array = data
		for item: Variant in items:
			if not _collect(
				item,
				depth + 1
			):
				return false
	visit[1] = true
	return true


## setter 可能返回等值的新容器。核验跨越资源边界的容器仍指向同一会话中的副本。
## [br]
## @api private
func _preserves_links(graph: _FIELDS) -> bool:
	for source: Resource in _roots:
		var target: Resource = graph.copy(source)
		for key: StringName in _FIELDS.stored_fields(source):
			var value: Variant = source.get(key)
			if value is Array or value is Dictionary:
				if not is_same(
					graph.copy(value),
					target.get(key)
				):
					return false
	return true
