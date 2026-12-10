@tool
## 保留 GDScript 编译时的源文本，供制作工具核对实际执行的代码。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since unreleased
class_name GFCompiledScriptSource
extends RefCounted


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _COMPILED_SCRIPT_SOURCE_UNIT: Array[StringName] = []


# --- Godot 生命周期方法 ---

## 固定本工具自己的编译来源。
## [br]
## @api private
static func _static_init() -> void:
	capture(_static_init, &"_COMPILED_SCRIPT_SOURCE_UNIT")


# --- 公共方法 ---

## 在 GDScript 的 _static_init 中记录编译单元，供制作工具按需核验。保留写时复制的字符串，不在启动时计算哈希。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param initializer: 本单元的 _static_init 可调用对象。
## [br]
## @param unit_constant: 本文件声明的只读数组常量名。数组可列出本文件的内部类名。
static func capture(initializer: Callable, unit_constant: StringName) -> void:
	var unit: Script = initializer.get_object() as Script
	if (
		unit == null
		or not unit.has_source_code()
		or initializer.get_method() != &"_static_init"
	):
		return
	# 仅编译器运行静态初始化器时接受新凭据。发布模板不提供调用栈时放弃复用。
	var stack: Array[Dictionary] = get_stack()
	if (
		stack.size() < 3
		or stack[1].function != "_static_init"
		or stack[2].function != "@static_initializer"
		or stack[1].source != unit.resource_path
		or stack[2].source != unit.resource_path
	):
		return
	var constants: Dictionary = unit.get_script_constant_map()
	var value: Variant = constants.get(unit_constant)
	if not value is Array:
		return
	var generation: Array = value
	if not generation.is_read_only():
		return
	var receipt: Dictionary = {
		"owner": weakref(unit),
		"constant": unit_constant,
		"generation": generation,
		"source": unit.source_code,
		"sha256": "",
	}
	unit.set_meta(&"_gf_compiled_source", receipt)
	for inner_name: Variant in generation:
		if inner_name is StringName or inner_name is String:
			var member: Variant = constants.get(inner_name)
			if not member is Script:
				continue
			var inner: Script = member
			if inner != null and inner.resource_path.is_empty():
				inner.set_meta(&"_gf_compiled_source", receipt)


# --- 私有/辅助方法 ---

## 从实际 Script 取得编译单元的摘要。内部类必须由声明文件的同一编译对象持有。
## [br]
## @api private
static func _digest(script: Script, declared_path: String = "") -> String:
	if script == null:
		return ""
	# 独立包可以在 GDScript 静态初始化时直接提供相同的凭据，无需加载宿主内核。
	var registered: bool = script.has_meta(&"_gf_compiled_source")
	var value: Variant = script.get_meta(&"_gf_compiled_source") if registered else script.get(&"gf_compiled_source_receipt")
	if not value is Dictionary:
		return ""
	var receipt: Dictionary = value
	var handle: Variant = receipt.get("owner")
	if not handle is WeakRef:
		return ""
	var owner_ref: WeakRef = handle
	var candidate: Object = owner_ref.get_ref()
	var owner: Script = candidate as Script
	var field: Variant = receipt.get("constant")
	var token: Variant = receipt.get("generation")
	if (
		not field is StringName
		or not token is Array
		or owner == null
		or (
			not registered
			and owner != script
		)
	):
		return ""
	var key: StringName = field
	var generation: Array = token
	if not generation.is_read_only() or not is_same(
		owner.get(key),
		generation
	):
		return ""
	if not declared_path.is_empty() and owner.resource_path != declared_path:
		return ""
	var captured: Variant = receipt.get("source")
	if not captured is String:
		return ""
	var source: String = captured
	if source.is_empty() or source.length() > 4 * 1024 * 1024:
		return ""
	if not registered:
		return source.sha256_text()
	if receipt.sha256 == "":
		receipt.sha256 = source.sha256_text()
	return receipt.sha256


## 对声明为文件依赖的脚本检查当前引擎缓存。尚未装载的文件仍由开始和结束的磁盘核验覆盖。
## [br]
## @api private
static func _matches(path: String, digest: String) -> bool:
	if not path.ends_with(".gd"):
		return true
	var loaded: Script = ResourceLoader.get_cached_ref(path) as Script
	return (
		loaded == null
		or (
			not digest.is_empty()
			and _digest(loaded) == digest
		)
	)
