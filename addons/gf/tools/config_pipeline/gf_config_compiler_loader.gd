@tool
# 一次自动导出的 GDScript 加载边界。入口由实际脚本对象与已声明宿主共同决定。
extends RefCounted


# --- 常量 ---

## 执行入口和资源快照都要求能无参实例化。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 复制项目字段中的容器，保留共享关系和外部对象身份。
## [br]
## @api private
const _VARIANT_ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 私有变量 ---

## 同一任务内每个宿主只生成一份执行入口。
## [br]
## @api private
var _compiled: Dictionary[Script, GDScript] = {}

## 宿主常量表中实际定义的内部类。转引常量仍指向被引用的原类。
## [br]
## @api private
var _hosts: Dictionary[Script, Script] = {}

## 实际编译时的脚本文本及类入口。只读凭据不随外部脚本的后续改动更新。
## [br]
## @api private
var _sources: Dictionary[Script, String] = {}

## 引擎在外部脚本缓存中解析的项目父类。按继承次序核验一次。
## [br]
## @api private
var _parents: Dictionary[Script, bool] = {}

## 内部类在宿主常量表中的完整路径。
## [br]
## @api private
var _names: Dictionary[Script, String] = {}

## 来自独立编译的可执行入口。
## [br]
## @api private
var _entries: Dictionary[Script, Script] = {}

## 只在交付调用结束时同步项目实例的运行统计。
## [br]
## @api private
var _instances: Array[Dictionary] = []


# --- 框架内部方法 ---

## 只接受引擎在独立编译时重新定义的内部类。比较实际对象，避免解释业务源码。
## [br]
## @api framework_internal
func resolve_host(inner: Script, candidates: Array[Script]) -> Script:
	for owner: Script in candidates:
		if not owner is GDScript or owner.resource_path.is_empty():
			continue
		if (
			not _hosts.has(inner)
			and not _compiled.has(owner)
			and _contains(
				owner,
				inner,
				{}
			)
		):
			var host: GDScript = owner
			var loaded: GDScript = _compile(host)
			if loaded != null:
				# 缓存可能是旧声明，当前文本已改成同名转引。用同一份编译输入独立确认归属。
				var witness: GDScript = _compile_text(host.resource_path, loaded.source_code)
				if witness != null:
					_index(
						host,
						host,
						loaded,
						witness
					)
		var resolved: Script = _hosts.get(inner)
		if resolved == null:
			continue
		if resolved == owner or _compiled.get(resolved) == owner:
			return resolved
	return null


## 以实际编译输入生成清单核验凭据。磁盘文件可能含文件头 BOM。
## [br]
## @api framework_internal
func digests(owner: Script) -> Array:
	var text: String = _sources.get(owner, owner.source_code)
	if owner.source_code != text:
		return []
	return [text.sha256_text(), ("\ufeff" + text).sha256_text()]


## 入口名由引擎的类对象及成员路径确定。实现变体由业务描述另行指定。
## [br]
## @api framework_internal
func entry_name(script: Script) -> String:
	if script == null:
		return ""
	return _names.get(script, script.resource_path)


## 用与清单核对的同一份文本编译入口。原实例只提供配置与运行观察值，不调用其编译阶段方法。
## [br]
## @api framework_internal
func instantiate(component: RefCounted, builtin: Script) -> RefCounted:
	var script: Script = component.get_script()
	if script == builtin and not component is GFConfigPipeline:
		return component
	if script == builtin:
		return GFConfigPipeline.new()
	if not script is GDScript:
		return null
	if not script.resource_path.is_empty():
		var source: GDScript = script
		if _compile(source) == null:
			return null
	var entry: GDScript = _entries.get(script)
	if entry == null or not entry.can_instantiate():
		return null
	if not _EVIDENCE.can_construct(entry) or not _bind_parents(entry, builtin):
		return null
	var instance: RefCounted = entry.new()
	var initial: Dictionary = {}
	if instance == null or not _transfer(
		component,
		instance,
		builtin,
		initial
	):
		return null
	_instances.append(
		{
			"original": component,
			"bound": instance,
			"initial": _VARIANT_ACCESS.duplicate_graph(initial),
		}
	)
	return instance


## 把项目实例字段中的统计值同步给调用方。框架自己的监听器、阶段引用和工作预算不参与。
## [br]
## @api framework_internal
func finish() -> void:
	for binding: Dictionary in _instances:
		var original: RefCounted = binding.original
		var bound: RefCounted = binding.bound
		var initial: Dictionary = binding.initial
		for key: StringName in initial:
			var value: Variant = bound.get(key)
			if not _matches_field(
				value,
				initial[key]
			) and _matches_field(
				original.get(key),
				initial[key]
			):
				original.set(key, value)
	_instances.clear()


# --- 私有/辅助方法 ---

## 只读与已加载脚本等长的源码，防止替换文件在编译前触发无界扫描。清单在摘要预算内独立复核。
## [br]
## @api private
func _matches_disk(script: Script) -> bool:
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


## 用脚本自身的路径解析相对依赖，不接管入口脚本的资源缓存。
## [br]
## @api private
func _compile(source: GDScript) -> GDScript:
	if _compiled.has(source):
		return _compiled[source]
	_compiled[source] = null
	if not source.has_source_code() or not is_same(
		ResourceLoader.get_cached_ref(source.resource_path),
		source
	):
		return null
	if not _matches_disk(source):
		return null
	var loaded: GDScript = _compile_text(source.resource_path, source.source_code)
	if loaded == null:
		return null
	_compiled[source] = loaded
	_sources[loaded] = loaded.source_code
	_sources[source] = loaded.source_code
	_entries[source] = loaded
	return loaded


## 同一文本在不同编译单元中定义独立的内部类，共用的外部引用仍指向同一对象。
## [br]
## @api private
func _compile_text(path: String, text: String) -> GDScript:
	var script: GDScript = GDScript.new()
	script.set_path_cache(path)
	script.source_code = text
	return script if script.reload() == OK else null


## 只沿匿名类走访，外部脚本必须单独提供来源。
## [br]
## @api private
func _contains(
	owner: Script,
	target: Script,
	seen: Dictionary
) -> bool:
	if seen.has(owner):
		return false
	seen[owner] = true
	for value: Variant in owner.get_script_constant_map().values():
		if value is Script:
			var child: Script = value
			if child == target:
				return true
			if child.resource_path.is_empty() and _contains(
				child,
				target,
				seen
			):
				return true
	return false


## 同名常量若仍是原对象，说明新宿主只转引了该类，不能作为来源。
## [br]
## @api private
func _index(
	owner: Script,
	cached: Script,
	loaded: Script,
	witness: Script
) -> void:
	var original: Dictionary = cached.get_script_constant_map()
	var compiled: Dictionary = loaded.get_script_constant_map()
	var verified: Dictionary = witness.get_script_constant_map()
	for key: StringName in original:
		if (
			not original[key] is Script
			or not compiled.get(key) is Script
			or not verified.get(key) is Script
		):
			continue
		var before: Script = original[key]
		var after: Script = compiled[key]
		var confirmed: Script = verified[key]
		if (
			before == after
			or after == confirmed
			or _entries.has(before)
			or not before.resource_path.is_empty()
			or not after.resource_path.is_empty()
		):
			continue
		_hosts[before] = owner
		_hosts[after] = owner
		var member: String = entry_name(cached) + "::" + String(key)
		_names[before] = member
		_names[after] = member
		_entries[before] = after
		_index(
			owner,
			before,
			after,
			confirmed
		)


## 独立编译入口不会重新编译跨文件的父类。只在实际继承链上从基类开始确认宿主。
## 同一文件中随入口重新定义的父类已独立编译，禁止重载当前调用栈中的宿主。
## [br]
## @api private
func _bind_parents(entry: Script, builtin: Script) -> bool:
	var parents: Array[GDScript] = []
	var script: Script = entry.get_base_script()
	while script != null and script != builtin:
		if not _entries.values().has(script):
			var parent_script: Script = _hosts.get(script, script)
			var host: GDScript = parent_script as GDScript
			if (
				host == null
				or host.resource_path.is_empty()
				or not host.has_source_code()
			):
				return false
			if not _parents.has(host) and not parents.has(host):
				parents.push_front(host)
		script = script.get_base_script()
	for parent: GDScript in parents:
		if not is_same(
			ResourceLoader.get_cached_ref(parent.resource_path),
			parent
		):
			return false
		for frame: Dictionary in get_stack():
			if frame.get("source") == parent.resource_path:
				return false
		# 只重新编译与磁盘一致的父类，保留已加载实例的状态，不把磁盘改动写回编辑器。
		if not _matches_disk(parent):
			return false
		_sources[parent] = parent.source_code
		if parent.reload(true) != OK or parent.source_code != _sources[parent]:
			return false
		_parents[parent] = true
	return script == builtin


## 只同步项目声明的实例属性，不替换脚本或调用方管线中的阶段引用。
## [br]
## @api private
func _transfer(
	source: RefCounted,
	target: RefCounted,
	builtin: Script,
	initial: Dictionary
) -> bool:
	var excluded: Dictionary = {}
	for field: Dictionary in builtin.get_script_property_list():
		excluded[field.name] = true
	for property: Dictionary in source.get_property_list():
		if not (GFVariantData.get_option_int(property, "usage") & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var key: StringName = GFVariantData.get_option_string_name(property, "name")
		if excluded.has(key):
			continue
		initial[key] = source.get(key)
	# 首次还原后允许一次修正，例如预设 setter 将先前设置的字段恢复为默认值。
	# 不追逐任意 setter 之间的依赖。整组无法稳定还原时，拒绝执行且不登记运行统计。
	for _attempt: int in 2:
		var assigned: Dictionary = _VARIANT_ACCESS.duplicate_graph(initial)
		for key: StringName in assigned:
			if not is_same(
				target.get(key),
				assigned[key]
			):
				target.set(
					key,
					assigned[key]
				)
		if _matches_instance(
			target,
			assigned,
			initial
		):
			return true
	return false


## 全部赋值结束后再检查每个字段，既核对实例绑定，也核对被 setter 原地修改的容器内容。
## [br]
## @api private
func _matches_instance(
	target: RefCounted,
	assigned: Dictionary,
	initial: Dictionary
) -> bool:
	for key: StringName in initial:
		var value: Variant = target.get(key)
		if not is_same(
			value,
			assigned[key]
		) or not _matches_field(
			value,
			initial[key]
		):
			return false
	return true


## 容器独立复制后按内容判断是否变化。对象仍以原始引用为准。
## [br]
## @api private
func _matches_field(value: Variant, expected: Variant) -> bool:
	if is_same(value, expected):
		return true
	if typeof(value) != typeof(expected):
		return false
	if (
		value is Array
		or value is Dictionary
		or typeof(value) >= TYPE_PACKED_BYTE_ARRAY
	):
		return value == expected
	return false
