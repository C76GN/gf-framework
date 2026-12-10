## GFVariantJsonCodec: Godot Variant 的 JSON 兼容转换与确定性文本编解码。
##
## 负责在 JSON.stringify() 可编码的数据和常见 Godot Variant 类型之间往返转换。
## encode_deterministic_result()/decode_deterministic_result() 使用独立版本化格式，保留纯数据类型并提供有界失败报告。
## 该类不负责集合复制或默认值合并；这类数据操作由 GFVariantData 提供。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFVariantJsonCodec
extends RefCounted


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _VARIANT_JSON_CODEC_UNIT: Array[StringName] = []

## 确定性文本使用独立写入器，不参与 canonical 二进制哈希。
## [br]
## @api private
const _DETERMINISTIC_WRITER_SCRIPT = preload("res://addons/gf/standard/foundation/variant/gf_deterministic_json_writer.gd")

## 有界读取器直接恢复类型化数据，不调用整份文本的 JSON.parse。
## [br]
## @api private
const _DETERMINISTIC_READER_SCRIPT = preload("res://addons/gf/standard/foundation/variant/gf_deterministic_json_reader.gd")

## JSON 对象中存放 GF Variant 类型标记的字段名。
## [br]
## @api framework_internal
const JSON_MARKER_KEY: String = "__gf_variant__"

## JSON 类型标记中的版本字段名。
## [br]
## @api framework_internal
const JSON_VERSION_KEY: String = "version"

## JSON 类型标记中的类型字段名。
## [br]
## @api framework_internal
const JSON_TYPE_KEY: String = "type"

## JSON 类型标记中的值字段名。
## [br]
## @api framework_internal
const JSON_VALUE_KEY: String = "value"

## JSON 类型标记中的 codec 身份字段名。
## [br]
## @api framework_internal
## [br]
## @since 8.0.0
const JSON_CODEC_KEY: String = "codec"

## 当前 typed marker 的 codec 身份。
## [br]
## @api framework_internal
## [br]
## @since 8.0.0
const JSON_CODEC_ID: String = "gf.variant-json"

## 当前 Variant JSON 标记格式版本。
## [br]
## @api framework_internal
const JSON_SCHEMA_VERSION: int = 1

## JSON Number 可安全表达的最大整数。
## [br]
## @api framework_internal
const JSON_SAFE_INTEGER_MAX: int = 9_007_199_254_740_991

## JSON Number 可安全表达的最小整数。
## [br]
## @api framework_internal
const JSON_SAFE_INTEGER_MIN: int = -9_007_199_254_740_991

## 原生字典中完整类型标记的转义前缀。每次解码只移除一层，保留其字面结构。
## [br]
## @api private
const _LITERAL_MARKER_PREFIX: String = "Literal/"

## 非有限浮点数类型标记使用的类型名。
## [br]
## @api private
## [br]
const _FLOAT_TYPE_NAME: String = "Float"

## NaN 浮点值的标记文本。
## [br]
## @api private
## [br]
const _FLOAT_NAN_TEXT: String = "NaN"

## 正无穷浮点值的标记文本。
## [br]
## @api private
## [br]
const _FLOAT_POSITIVE_INF_TEXT: String = "INF"

## 负无穷浮点值的标记文本。
## [br]
## @api private
## [br]
const _FLOAT_NEGATIVE_INF_TEXT: String = "-INF"

## 遍历预算耗尽时使用的类型标记名。
## [br]
## @api private
## [br]
const _TRAVERSAL_LIMIT_TYPE_NAME: String = "TraversalLimit"

## JSON 转换默认允许的最大递归深度。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_DEPTH: int = 64

## JSON 转换默认允许访问的最大节点数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_NODES: int = 16_384

## JSON 转换默认允许遍历的集合元素总数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_COLLECTION_ITEMS: int = 65_536

## Float32 可表示的最大有限值，用于完整载荷校验。
## [br]
## @api private
## [br]
const _FLOAT32_MAX: float = 3.4028234663852886e38


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_VARIANT_JSON_CODEC_UNIT")


# --- 公共方法 ---

## 编码 gf.variant-json-deterministic v1 文本；Dictionary 按完整类型化键编码排序。
## 输出固定两空格缩进、LF 换行及末尾 LF，不影响 canonical v2 二进制格式或摘要。
## 保留内建容器类型声明及 Packed 类型；共享容器按值展开，拒绝循环和活对象。
## int64 以十进制字符串保存；有限非零 float 使用十进制展示加小端 binary64 十六进制位模式，负零与 NaN 归一。
## 调用期间输入必须稳定；快照借用内部只读树，既不复制载荷，也不修改来源。
## 时间与取消检查是协作式的，不能抢占单次原生操作；排序预算是逻辑成本，不代表进程内存上限。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param value: 纯 Variant 值树或已就绪 GFDataSnapshot；Object 类型的容器即使为空也拒绝。
## [br]
## @schema value: Nil, bool, int, float, String, StringName, NodePath, built-in math values, supported Packed arrays, recursively pure Array/Dictionary, or ready GFDataSnapshot; no Object, Resource, Callable, Signal, RID, cycles or U+0000.
## [br]
## @param options: 闭合选项集；数值限制必须为正整数，未知字段或错误类型返回 invalid_options。
## [br]
## @schema options: max_items:int=100000 (Variant nodes plus Packed elements), max_depth:int=64 (root=0, at most 256), max_key_depth:int=64 (nested containers from outermost key root, at most 64), max_string_length:int=1048576 (characters), max_output_bytes:int=16777216 (UTF-8), max_sort_bytes:int=16777216 (live logical sorting cost), max_elapsed_msec:int=30000, cancel_token:GFCancellationToken=null. Keys must be String or StringName; max_input_bytes is not accepted.
## [br]
## @return 成功时完整文本；失败时 text 为空、counts_complete 为 false，仅保留已处理部分的计量和首次失败。
## [br]
## @schema return: ok:bool, text:String, format_id:String="gf.variant-json-deterministic", format_version:int=1, counts_complete:bool, items:int, packed_items:int, input_bytes:int=0, output_bytes:int, maximum_depth:int, peak_sort_bytes:int, error_kind:String, error_path:String, limit_kind:String, limit:int, observed:int. Success has empty error fields; limit_exceeded includes a possibly saturated observed lower bound. Other failures include invalid_options, unsupported_type, invalid_unicode, cycle, ambiguous_dictionary_key, snapshot_unavailable and cancelled.
static func encode_deterministic_result(value: Variant, options: Dictionary = {}) -> Dictionary:
	return _DETERMINISTIC_WRITER_SCRIPT.new().run(value, options)


## 有界解码 gf.variant-json-deterministic v1，直接恢复可变纯数据树，不物化整份 JSON 中间树。
## 根字段固定为 format、version、value；接受 JSON 空白和未排序字典条目，拒绝重复键、未知版本、额外字段及尾随内容。
## 严格校验类型、数值范围与精度；不加载资源或实例化脚本。恢复类型声明，但不恢复容器别名或只读标记。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param text: 本类确定性编码器生成的文本；普通 JSON 与旧规范 JSON 不属于此格式。
## [br]
## @param options: 闭合的正整数预算和可选取消令牌；超限立即停止，不发布部分树。
## [br]
## @schema options: max_items:int=100000, max_depth:int=64 (root=0, at most 256), max_key_depth:int=64 (at most 64), max_string_length:int=1048576, max_input_bytes:int=16777216 (UTF-8), max_sort_bytes:int=16777216, max_elapsed_msec:int=30000, cancel_token:GFCancellationToken=null. Counting and cooperative execution match encode_deterministic_result; max_output_bytes is not accepted.
## [br]
## @return 成功时完整恢复值；失败时 value 为 null、counts_complete 为 false。合法 null 也返回 null，必须检查 ok。
## [br]
## @schema return: ok:bool, value:Variant, format_id:String="gf.variant-json-deterministic", format_version:int=1, counts_complete:bool, items:int, packed_items:int, input_bytes:int, output_bytes:int=0, maximum_depth:int, peak_sort_bytes:int, error_kind:String, error_path:String, limit_kind:String, limit:int, observed:int. Failure kinds include invalid_options, unsupported_format, unsupported_version, invalid_envelope, invalid_json, invalid_payload, invalid_unicode, invalid_number, invalid_node_path, unsupported_type, type_mismatch, number_out_of_range, precision_loss, duplicate_dictionary_key, limit_exceeded and cancelled; error_path never embeds user key text.
static func decode_deterministic_result(text: String, options: Dictionary = {}) -> Dictionary:
	return _DETERMINISTIC_READER_SCRIPT.new().run(text, options)


## 将 Variant 转为 JSON.stringify() 可安全编码的值。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param value: 待转换的 Variant。
## [br]
## @param options: 可选项；encode_dictionary_keys 为 true 时会保留非字符串字典键；encode_unsafe_ints 为 false 时不标记超出 JSON 安全范围的整数；max_depth、max_nodes 和 max_collection_items 控制递归工作预算，小于等于 0 表示不限制。
## [br]
## @return JSON 兼容值；Godot 专有类型会带类型标记。
## [br]
## @schema value: Variant value to encode.
## [br]
## @schema options: Dictionary with encode_dictionary_keys, encode_unsafe_ints, unsupported, circular_reference, max_depth, max_nodes, and max_collection_items options.
## [br]
## @schema return: Variant made only from JSON-compatible values and typed marker dictionaries; traversal exhaustion returns a top-level TraversalLimit marker.
static func variant_to_json_compatible(value: Variant, options: Dictionary = {}) -> Variant:
	var traversal_state: Dictionary = _make_traversal_state(options)
	var encoded: Variant = _variant_to_json_compatible(
		value,
		options,
		[],
		0,
		traversal_state
	)
	if _is_traversal_exhausted(traversal_state):
		return _make_traversal_limit_marker(traversal_state)
	return encoded


## 从 variant_to_json_compatible() 生成的值恢复 Godot Variant。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param value: JSON.parse_string() 后的值。
## [br]
## @param options: 可选项；decode_typed_markers 为 false 时只递归恢复集合；max_depth、max_nodes 和 max_collection_items 控制递归工作预算，小于等于 0 表示不限制；traversal_limit 指定超限返回值。
## [br]
## @return 恢复后的 Variant。
## [br]
## @schema value: Variant parsed from JSON-compatible data.
## [br]
## @schema options: Dictionary with decode_typed_markers, key decoding, max_depth, max_nodes, max_collection_items, and traversal_limit options.
## [br]
## @schema return: Variant restored from JSON-compatible data, or the traversal_limit fallback when traversal is incomplete.
static func json_compatible_to_variant(value: Variant, options: Dictionary = {}) -> Variant:
	var traversal_state: Dictionary = _make_traversal_state(options)
	var decoded: Variant = _json_compatible_to_variant(
		value,
		options,
		[],
		0,
		traversal_state
	)
	if _is_traversal_exhausted(traversal_state):
		return _make_traversal_limit_fallback(options)
	return decoded


## 编码可恢复数据，并显式报告预算耗尽、循环引用及不支持的值。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param value: 待编码值。
## [br]
## @param options: 与 variant_to_json_compatible 相同的编码选项。
## [br]
## @return: 完整编码结果；失败不返回部分值。
## [br]
## @schema value: 任意待编码 Variant。
## [br]
## @schema options: 包含 encode_dictionary_keys、encode_unsafe_ints、max_depth、max_nodes 和 max_collection_items 的 Dictionary。
## [br]
## @schema return: Dictionary，包含 ok: bool、value: Variant、error: String；失败时 value 为 null。
static func variant_to_json_compatible_result(value: Variant, options: Dictionary = {}) -> Dictionary:
	var traversal_state: Dictionary = _make_traversal_state(options)
	traversal_state["require_complete"] = true
	var encoded: Variant = _variant_to_json_compatible(
		value,
		options,
		[],
		0,
		traversal_state
	)
	return _make_complete_result(encoded, traversal_state)


## 解码可恢复数据；预算耗尽、不可恢复标记和损坏的类型载荷会返回失败。
## max_depth 和 max_nodes 按还原后的 Variant 结构计量，不重复计算类型标记的固定包装；
## PackedArray 元素总数仍受 max_collection_items 限制。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param value: 已编码的值。
## [br]
## @param options: 与 json_compatible_to_variant 相同的解码选项。
## [br]
## @return: 完整解码结果；失败不返回部分值。
## [br]
## @schema value: GF JSON 兼容数据和类型标记。
## [br]
## @schema options: 包含 decode_typed_markers、max_depth、max_nodes 和 max_collection_items 的 Dictionary。
## [br]
## @schema return: Dictionary，包含 ok: bool、value: Variant、error: String；失败时 value 为 null。
static func json_compatible_to_variant_result(value: Variant, options: Dictionary = {}) -> Dictionary:
	var traversal_state: Dictionary = _make_traversal_state(options)
	traversal_state["require_complete"] = true
	var decoded: Variant = _json_compatible_to_variant(
		value,
		options,
		[],
		0,
		traversal_state
	)
	return _make_complete_result(decoded, traversal_state)


## 将任意 Variant 转为 JSON 兼容值后序列化为文本。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param value: 待序列化的 Variant。
## [br]
## @param indent: 缩进字符串；空字符串表示压缩输出。
## [br]
## @param sort_keys: 是否按键名排序 Dictionary。
## [br]
## @param options: 传给 variant_to_json_compatible() 的编码选项。
## [br]
## @return JSON 文本。
## [br]
## @schema value: Variant value to encode before JSON.stringify().
## [br]
## @schema options: Dictionary with encode_dictionary_keys, encode_unsafe_ints, unsupported, circular_reference, max_depth, max_nodes, and max_collection_items options.
static func stringify_json_compatible(
	value: Variant,
	indent: String = "",
	sort_keys: bool = false,
	options: Dictionary = {}
) -> String:
	var encoded: Variant = variant_to_json_compatible(value, options)
	return JSON.stringify(
		encoded,
		indent,
		sort_keys
	)


## 解析 JSON 文本并把 GF Variant 类型标记恢复为 Godot Variant。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param text: JSON 文本。
## [br]
## @param fallback: 解析失败时返回的值。
## [br]
## @param options: 传给 json_compatible_to_variant() 的解码选项。
## [br]
## @return 恢复后的 Variant，或 fallback。
## [br]
## @schema fallback: Variant returned unchanged when JSON parsing fails.
## [br]
## @schema options: Dictionary with decode_typed_markers, key decoding, max_depth, max_nodes, max_collection_items, and traversal_limit options.
## [br]
## @schema return: Variant restored from GF JSON-compatible data, or fallback on parse error.
static func parse_json_compatible_text(
	text: String,
	fallback: Variant = null,
	options: Dictionary = {}
) -> Variant:
	var json: JSON = JSON.new()
	var error: Error = json.parse(text)
	if error != OK:
		return fallback
	return json_compatible_to_variant(json.data, options)


## 解析 JSON 文本，失败时返回 fallback。
## [br]
## @api public
## [br]
## @param text: JSON 文本。
## [br]
## @param fallback: 解析失败时返回的值。
## [br]
## @return 解析后的 JSON 值，或 fallback。
## [br]
## @schema fallback: Variant returned unchanged when JSON parsing fails.
## [br]
## @schema return: Variant parsed by Godot JSON, or fallback on parse error.
static func parse_json_text(text: String, fallback: Variant = null) -> Variant:
	var json: JSON = JSON.new()
	var error: Error = json.parse(text)
	if error != OK:
		return fallback
	return json.data


## 格式化 JSON 文本，失败时返回 fallback。
## [br]
## @api public
## [br]
## @param text: JSON 文本。
## [br]
## @param indent: 缩进字符串；默认使用 Tab。
## [br]
## @param sort_keys: 是否按键名排序 Dictionary。
## [br]
## @param fallback: 解析失败时返回的文本。
## [br]
## @return 格式化后的 JSON 文本，或 fallback。
static func format_json_text(
	text: String,
	indent: String = "\t",
	sort_keys: bool = false,
	fallback: String = ""
) -> String:
	var json: JSON = JSON.new()
	var error: Error = json.parse(text)
	if error != OK:
		return fallback
	return JSON.stringify(
		json.data,
		indent,
		sort_keys
	)


## 压缩 JSON 文本，失败时返回 fallback。
## [br]
## @api public
## [br]
## @since 3.24.0
## [br]
## @param text: JSON 文本。
## [br]
## @param sort_keys: 是否按键名排序 Dictionary。
## [br]
## @param fallback: 解析失败时返回的文本。
## [br]
## @return 去除非必要空白后的 JSON 文本，或 fallback。
static func compact_json_text(
	text: String,
	sort_keys: bool = false,
	fallback: String = ""
) -> String:
	var json: JSON = JSON.new()
	var error: Error = json.parse(text)
	if error != OK:
		return fallback
	return JSON.stringify(
		json.data,
		"",
		sort_keys
	)


## 将 Vector2 转成 JSON 友好的数组，非有限分量使用 Float typed marker。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param value: 待转换的 Vector2。
## [br]
## @return [x, y] 数组。
## [br]
## @schema return: Array with two JSON-compatible float values; non-finite components use Float typed markers.
static func vector2_to_array(value: Vector2) -> Array:
	return _float_array_to_json_compatible([value.x, value.y])


## 从数组读取 Vector2，失败时返回 fallback。
## [br]
## @api public
## [br]
## @param value: 输入值。
## [br]
## @param fallback: 转换失败时返回的值。
## [br]
## @return Vector2 值。
## [br]
## @schema value: Variant expected to be an Array with at least two numeric values.
static func array_to_vector2(value: Variant, fallback: Vector2 = Vector2.ZERO) -> Vector2:
	if not (value is Array):
		return fallback

	var array: Array = value
	if array.size() < 2:
		return fallback
	return Vector2(
		_float_at(array, 0),
		_float_at(array, 1)
	)


## 将 Vector3 转成 JSON 友好的数组，非有限分量使用 Float typed marker。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param value: 待转换的 Vector3。
## [br]
## @return [x, y, z] 数组。
## [br]
## @schema return: Array with three JSON-compatible float values; non-finite components use Float typed markers.
static func vector3_to_array(value: Vector3) -> Array:
	return _float_array_to_json_compatible(
		[
			value.x,
			value.y,
			value.z,
		]
	)


## 从数组读取 Vector3，失败时返回 fallback。
## [br]
## @api public
## [br]
## @param value: 输入值。
## [br]
## @param fallback: 转换失败时返回的值。
## [br]
## @return Vector3 值。
## [br]
## @schema value: Variant expected to be an Array with at least three numeric values.
static func array_to_vector3(value: Variant, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if not (value is Array):
		return fallback

	var array: Array = value
	if array.size() < 3:
		return fallback
	return Vector3(
		_float_at(array, 0),
		_float_at(array, 1),
		_float_at(array, 2)
	)


## 将 Color 转成 JSON 友好的数组，非有限通道使用 Float typed marker。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param value: 待转换的 Color。
## [br]
## @return [r, g, b, a] 数组。
## [br]
## @schema return: Array with four JSON-compatible float values; non-finite components use Float typed markers.
static func color_to_array(value: Color) -> Array:
	return _float_array_to_json_compatible(
		[
			value.r,
			value.g,
			value.b,
			value.a,
		]
	)


## 从数组读取 Color，失败时返回 fallback。
## [br]
## @api public
## [br]
## @param value: 输入值。
## [br]
## @param fallback: 转换失败时返回的值。
## [br]
## @return Color 值。
## [br]
## @schema value: Variant expected to be an Array with at least four numeric values.
static func array_to_color(value: Variant, fallback: Color = Color.WHITE) -> Color:
	if not (value is Array):
		return fallback

	var array: Array = value
	if array.size() < 4:
		return fallback
	return Color(
		_float_at(array, 0),
		_float_at(array, 1),
		_float_at(array, 2),
		_float_at(array, 3)
	)


# --- 框架内部方法 ---

## 将已确认的原生值写入 JSON。普通文本键字典保持可读，类型化键和字面编码标记使用条目包装。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param value: 已通过持久化准入的原生值。
## [br]
## @schema value: 原生 Variant 标量或无环值树。
## [br]
## @return: 有界编码结果。
## [br]
## @schema return: Dictionary，包含 ok 以及 value 或 error。
static func encode_native_json_for_framework(value: Variant) -> Dictionary:
	return variant_to_json_compatible_result(
		value,
		{ "_native_dictionaries": true }
	)


## 展开已校验的 JSON 字典的外层键，保留各字段的原始编码，供属性来源定位和补入默认值使用。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param value: 来自同次完整 JSON 读取的只读节点。
## [br]
## @schema value: 已校验的 JSON 兼容树。
## [br]
## @return: 字典的外层键值映射，输入不适用时返回空结果。
## [br]
## @schema return: 成功时包含 ok 和 value，value 的嵌套子树只读。
static func project_json_dictionary_for_framework(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	var dictionary: Dictionary = value
	if not _has_codec_marker_identity(dictionary):
		return { "ok": true, "value": dictionary }
	var marker: Dictionary = dictionary[JSON_MARKER_KEY]
	var type_name: String = GFVariantData.get_option_string(marker, JSON_TYPE_KEY)
	if type_name.begins_with(_LITERAL_MARKER_PREFIX):
		var literal: Dictionary = marker.duplicate()
		literal[JSON_TYPE_KEY] = type_name.trim_prefix(_LITERAL_MARKER_PREFIX)
		return {
			"ok": true,
			"value": { JSON_MARKER_KEY: literal },
		}
	if type_name != "Dictionary":
		return { "ok": true, "value": dictionary }
	var projected: Dictionary = {}
	for entry_value: Variant in GFVariantData.as_array(marker.get(JSON_VALUE_KEY)):
		var entry: Dictionary = GFVariantData.as_dictionary(entry_value)
		var decoded_key: Dictionary = json_compatible_to_variant_result(entry.get("key"))
		if not GFResultDictionary.is_ok(decoded_key):
			return {}
		projected[decoded_key.get("value")] = entry.get("value")
	return { "ok": true, "value": projected }


## 按 Storage 的交付策略将接近下取整值的有限浮点数转为整数。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param value: JSON 解析器交付的浮点数。
## [br]
## @return: 归一化的 int，或原始 float。
## [br]
## @schema return: Variant，满足归一化条件时为 int，其余值为 float。
static func normalize_json_float_for_framework(value: float) -> Variant:
	if is_finite(value) and is_equal_approx(
		value,
		floorf(value)
	):
		return int(value)
	return value


## 对照完成有界 JSON 解码的值与交付值。数字归一化只作用于值，字典键保留精确类型。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param decoded: 已通过 json_compatible_to_variant_result 的无环值。
## [br]
## @param delivered: 对应的原生值。
## [br]
## @param normalize_numbers: JSON 交付允许值按 Storage 策略归一化。传 false 时精确比较标量表示和容器类型声明。
## [br]
## @schema decoded: 由严格 JSON 解码交付的 Variant 树。
## [br]
## @schema delivered: 同一位置的持久化 Variant 树。
## [br]
## @return: 结构、键和标量均相同或只发生 JSON 数字归一化时为 true。
static func matches_json_delivery_for_framework(
	decoded: Variant,
	delivered: Variant,
	normalize_numbers: bool = true
) -> bool:
	if decoded is Dictionary and delivered is Dictionary:
		var fields: Dictionary = decoded
		var current: Dictionary = delivered
		if (
			fields.size() != current.size()
			or (
				not normalize_numbers
				and not fields.is_same_typed(current)
			)
		):
			return false
		return _matches_dictionary_entries(
			fields,
			current,
			normalize_numbers
		)
	if decoded is Array and delivered is Array:
		var items: Array = decoded
		var current_items: Array = delivered
		if (
			items.size() != current_items.size()
			or (
				not normalize_numbers
				and not items.is_same_typed(current_items)
			)
		):
			return false
		for index: int in range(items.size()):
			if not matches_json_delivery_for_framework(
				items[index],
				current_items[index],
				normalize_numbers
			):
				return false
		return true
	if (
		normalize_numbers
		and decoded is float
		and delivered is int
	):
		var number: float = decoded
		var normalized: Variant = normalize_json_float_for_framework(number)
		return normalized is int and GFVariantData.values_equal(normalized, delivered)
	if typeof(decoded) != typeof(delivered) or not GFVariantData.values_equal(decoded, delivered):
		return false
	return normalize_numbers or var_to_bytes(decoded) == var_to_bytes(delivered)


# --- 私有/辅助方法 ---

## 匹配每个键的实际类型与对应值。容器键内的字典换序可能改变 Godot 哈希，需要在剩余条目中配对。
## [br]
## @api private
static func _matches_dictionary_entries(
	fields: Dictionary,
	current: Dictionary,
	normalize_numbers: bool
) -> bool:
	var remaining: Dictionary = {}
	for key: Variant in current:
		remaining[key] = key
	for key: Variant in fields:
		if remaining.has(key):
			var actual: Variant = remaining[key]
			if matches_json_delivery_for_framework(
				key,
				actual,
				false
			) and matches_json_delivery_for_framework(
				fields[key],
				current[actual],
				normalize_numbers
			):
				var _erased: bool = remaining.erase(actual)
				continue
		if not (key is Dictionary or key is Array):
			return false
		var matched: Variant = null
		for candidate: Variant in remaining:
			if matches_json_delivery_for_framework(
				key,
				candidate,
				false
			) and matches_json_delivery_for_framework(
				fields[key],
				current[candidate],
				normalize_numbers
			):
				matched = candidate
				break
		if matched == null:
			return false
		var _removed: bool = remaining.erase(matched)
	return true


## 递归把 JSON 兼容值还原为 Variant；按选项解码类型标记并检测循环和遍历限制。
## [br]
## @api private
## [br]
static func _json_compatible_to_variant(
	value: Variant,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Variant:
	if not _consume_traversal_node(depth, traversal_state):
		return _make_traversal_limit_fallback(options)
	if value is Array:
		if _visited_contains_reference(visited, value):
			_reject_incomplete_value(traversal_state, "circular_reference")
			return GFVariantData.get_option_value(
				options,
				"circular_reference",
				"<circular_reference>"
			)
		visited.append(value)
		var array: Array = value
		if not _consume_collection_items(
			array.size(),
			traversal_state
		):
			var _removed_limited_array_reference: Variant = visited.pop_back()
			return _make_traversal_limit_fallback(options)
		var result_array: Array = []
		for item: Variant in array:
			result_array.append(
				_json_compatible_to_variant(
					item,
					options,
					visited,
					depth + 1,
					traversal_state
				)
			)
			if _is_traversal_exhausted(traversal_state):
				break
		var _removed_array_reference: Variant = visited.pop_back()
		return result_array

	if value is Dictionary:
		if _visited_contains_reference(visited, value):
			_reject_incomplete_value(traversal_state, "circular_reference")
			return GFVariantData.get_option_value(
				options,
				"circular_reference",
				"<circular_reference>"
			)
		visited.append(value)
		var dictionary: Dictionary = value
		var require_complete: bool = GFVariantData.get_option_bool(traversal_state, "require_complete")
		var complete_marker: bool = (require_complete and _has_codec_marker_identity(dictionary))
		var decode_marker: bool = (
			GFVariantData.get_option_bool(
				options,
				"decode_typed_markers",
				true
			)
			and (
				_is_json_typed_value(dictionary)
				or complete_marker
			)
		)
		if (
			not (
				require_complete
				and decode_marker
			)
			and not _consume_collection_items(
				dictionary.size(),
				traversal_state
			)
		):
			var _removed_limited_dictionary_reference: Variant = visited.pop_back()
			return _make_traversal_limit_fallback(options)
		if decode_marker:
			var typed_value: Variant = _json_typed_value_to_variant(
				dictionary,
				options,
				visited,
				depth,
				traversal_state
			)
			var _removed_typed_reference: Variant = visited.pop_back()
			return typed_value

		var result_dictionary: Dictionary = {}
		for key: Variant in dictionary.keys():
			if not (key is String or key is StringName):
				_reject_incomplete_value(traversal_state, "invalid_json_key")
				if _is_traversal_exhausted(traversal_state):
					break
			result_dictionary[key] = _json_compatible_to_variant(
				dictionary[key],
				options,
				visited,
				depth + 1,
				traversal_state
			)
			if _is_traversal_exhausted(traversal_state):
				break
		var _removed_dictionary_reference: Variant = visited.pop_back()
		return result_dictionary

	if typeof(value) not in [
		TYPE_NIL,
		TYPE_BOOL,
		TYPE_INT,
		TYPE_FLOAT,
		TYPE_STRING,
	]:
		_reject_incomplete_value(traversal_state, "unsupported_json_variant")
	return value


## 把数值、布尔值或 Float 标记转换为浮点数；不匹配时返回备用值。
## [br]
## @api private
## [br]
static func _number_to_float(value: Variant, fallback: float = 0.0) -> float:
	if value is float:
		var float_value: float = value
		return float_value
	if value is int:
		var int_value: int = value
		return float(int_value)
	if value is bool:
		var bool_value: bool = value
		return float(bool_value)
	if value is Dictionary:
		var dictionary_value: Dictionary = value
		return _json_float_marker_to_float(dictionary_value, fallback)
	return fallback


## 把整数、浮点数、布尔值或文本转换为整数；不匹配时返回备用值。
## [br]
## @api private
## [br]
static func _number_to_int(value: Variant, fallback: int = 0) -> int:
	if value is int:
		var int_value: int = value
		return int_value
	if value is float:
		var float_value: float = value
		return int(float_value)
	if value is bool:
		var bool_value: bool = value
		return int(bool_value)
	if value is String or value is StringName:
		return str(value).to_int()
	return fallback


## 将 Variant 转换为 Vector2；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_vector2(value: Variant) -> Vector2:
	if value is Vector2:
		var result: Vector2 = value
		return result
	return Vector2.ZERO


## 将 Variant 转换为 Vector2i；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_vector2i(value: Variant) -> Vector2i:
	if value is Vector2i:
		var result: Vector2i = value
		return result
	return Vector2i.ZERO


## 将 Variant 转换为 Vector3；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_vector3(value: Variant) -> Vector3:
	if value is Vector3:
		var result: Vector3 = value
		return result
	return Vector3.ZERO


## 将 Variant 转换为 Vector3i；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_vector3i(value: Variant) -> Vector3i:
	if value is Vector3i:
		var result: Vector3i = value
		return result
	return Vector3i.ZERO


## 将 Variant 转换为 Vector4；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_vector4(value: Variant) -> Vector4:
	if value is Vector4:
		var result: Vector4 = value
		return result
	return Vector4.ZERO


## 将 Variant 转换为 Vector4i；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_vector4i(value: Variant) -> Vector4i:
	if value is Vector4i:
		var result: Vector4i = value
		return result
	return Vector4i.ZERO


## 将 Variant 转换为 Rect2；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_rect2(value: Variant) -> Rect2:
	if value is Rect2:
		var result: Rect2 = value
		return result
	return Rect2()


## 将 Variant 转换为 Rect2i；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_rect2i(value: Variant) -> Rect2i:
	if value is Rect2i:
		var result: Rect2i = value
		return result
	return Rect2i()


## 将 Variant 转换为 Color；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_color(value: Variant) -> Color:
	if value is Color:
		var result: Color = value
		return result
	return Color.TRANSPARENT


## 将 Variant 转换为 Plane；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_plane(value: Variant) -> Plane:
	if value is Plane:
		var result: Plane = value
		return result
	return Plane()


## 将 Variant 转换为 Quaternion；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_quaternion(value: Variant) -> Quaternion:
	if value is Quaternion:
		var result: Quaternion = value
		return result
	return Quaternion.IDENTITY


## 将 Variant 转换为 AABB；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_aabb(value: Variant) -> AABB:
	if value is AABB:
		var result: AABB = value
		return result
	return AABB()


## 将 Variant 转换为 Basis；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_basis(value: Variant) -> Basis:
	if value is Basis:
		var result: Basis = value
		return result
	return Basis()


## 将 Variant 转换为 Transform2D；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_transform_2d(value: Variant) -> Transform2D:
	if value is Transform2D:
		var result: Transform2D = value
		return result
	return Transform2D()


## 将 Variant 转换为 Transform3D；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_transform_3d(value: Variant) -> Transform3D:
	if value is Transform3D:
		var result: Transform3D = value
		return result
	return Transform3D()


## 将 Variant 转换为 PackedByteArray；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_byte_array(value: Variant) -> PackedByteArray:
	if value is PackedByteArray:
		var result: PackedByteArray = value
		return result
	return PackedByteArray()


## 将 Variant 转换为 PackedInt32Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_int32_array(value: Variant) -> PackedInt32Array:
	if value is PackedInt32Array:
		var result: PackedInt32Array = value
		return result
	return PackedInt32Array()


## 将 Variant 转换为 PackedInt64Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_int64_array(value: Variant) -> PackedInt64Array:
	if value is PackedInt64Array:
		var result: PackedInt64Array = value
		return result
	return PackedInt64Array()


## 将 Variant 转换为 PackedFloat32Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_float32_array(value: Variant) -> PackedFloat32Array:
	if value is PackedFloat32Array:
		var result: PackedFloat32Array = value
		return result
	return PackedFloat32Array()


## 将 Variant 转换为 PackedFloat64Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_float64_array(value: Variant) -> PackedFloat64Array:
	if value is PackedFloat64Array:
		var result: PackedFloat64Array = value
		return result
	return PackedFloat64Array()


## 将 Variant 转换为 PackedStringArray；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_string_array(value: Variant) -> PackedStringArray:
	if value is PackedStringArray:
		var result: PackedStringArray = value
		return result
	return PackedStringArray()


## 将 Variant 转换为 PackedVector2Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_vector2_array(value: Variant) -> PackedVector2Array:
	if value is PackedVector2Array:
		var result: PackedVector2Array = value
		return result
	return PackedVector2Array()


## 将 Variant 转换为 PackedVector3Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_vector3_array(value: Variant) -> PackedVector3Array:
	if value is PackedVector3Array:
		var result: PackedVector3Array = value
		return result
	return PackedVector3Array()


## 将 Variant 转换为 PackedColorArray；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_color_array(value: Variant) -> PackedColorArray:
	if value is PackedColorArray:
		var result: PackedColorArray = value
		return result
	return PackedColorArray()


## 将 Variant 转换为 PackedVector4Array；输入已是目标类型时保留，否则返回该类型的默认值。
## [br]
## @api private
## [br]
static func _variant_to_packed_vector4_array(value: Variant) -> PackedVector4Array:
	if value is PackedVector4Array:
		var result: PackedVector4Array = value
		return result
	return PackedVector4Array()


## 递归把 Variant 转成 JSON 兼容值，处理类型标记、循环引用、不支持值和遍历预算。
## [br]
## @api private
## [br]
static func _variant_to_json_compatible(
	value: Variant,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Variant:
	if not _consume_traversal_node(depth, traversal_state):
		return null
	var collection_size: int = _get_collection_size(value)
	if collection_size >= 0 and not _consume_collection_items(collection_size, traversal_state):
		return null
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_STRING:
			return value
		TYPE_FLOAT:
			var float_value: float = value
			return _float_to_json_compatible(float_value)
		TYPE_INT:
			var int_value: int = _number_to_int(value)
			if (
				GFVariantData.get_option_bool(options, "_compound_key")
				or (
					GFVariantData.get_option_bool(
						options,
						"encode_unsafe_ints",
						true
					)
					and _is_unsafe_json_integer(int_value)
				)
			):
				return _make_json_typed_value(
					"Int64",
					str(int_value)
				)
			return int_value
		TYPE_STRING_NAME:
			return _make_json_typed_value(
				"StringName",
				str(value)
			)
		TYPE_NODE_PATH:
			return _make_json_typed_value(
				"NodePath",
				str(value)
			)
		TYPE_VECTOR2:
			var vector_2: Vector2 = _variant_to_vector2(value)
			return _make_json_typed_value(
				"Vector2",
				vector2_to_array(vector_2)
			)
		TYPE_VECTOR2I:
			var vector_2i: Vector2i = _variant_to_vector2i(value)
			return _make_json_typed_value(
				"Vector2i",
				[vector_2i.x, vector_2i.y]
			)
		TYPE_VECTOR3:
			var vector_3: Vector3 = _variant_to_vector3(value)
			return _make_json_typed_value(
				"Vector3",
				vector3_to_array(vector_3)
			)
		TYPE_VECTOR3I:
			var vector_3i: Vector3i = _variant_to_vector3i(value)
			return _make_json_typed_value(
				"Vector3i",
				[
					vector_3i.x,
					vector_3i.y,
					vector_3i.z,
				]
			)
		TYPE_VECTOR4:
			var vector_4: Vector4 = _variant_to_vector4(value)
			return _make_json_typed_value(
				"Vector4",
				_float_array_to_json_compatible(
					[
						vector_4.x,
						vector_4.y,
						vector_4.z,
						vector_4.w,
					]
				)
			)
		TYPE_VECTOR4I:
			var vector_4i: Vector4i = _variant_to_vector4i(value)
			return _make_json_typed_value(
				"Vector4i",
				[
					vector_4i.x,
					vector_4i.y,
					vector_4i.z,
					vector_4i.w,
				]
			)
		TYPE_RECT2:
			var rect_2: Rect2 = _variant_to_rect2(value)
			return _make_json_typed_value(
				"Rect2",
				_float_array_to_json_compatible(
					[
						rect_2.position.x,
						rect_2.position.y,
						rect_2.size.x,
						rect_2.size.y,
					]
				)
			)
		TYPE_RECT2I:
			var rect_2i: Rect2i = _variant_to_rect2i(value)
			return _make_json_typed_value(
				"Rect2i",
				[
					rect_2i.position.x,
					rect_2i.position.y,
					rect_2i.size.x,
					rect_2i.size.y,
				]
			)
		TYPE_COLOR:
			var color: Color = _variant_to_color(value)
			return _make_json_typed_value(
				"Color",
				color_to_array(color)
			)
		TYPE_PLANE:
			var plane: Plane = _variant_to_plane(value)
			return _make_json_typed_value(
				"Plane",
				_float_array_to_json_compatible(
					[
						plane.normal.x,
						plane.normal.y,
						plane.normal.z,
						plane.d,
					]
				)
			)
		TYPE_QUATERNION:
			var quaternion: Quaternion = _variant_to_quaternion(value)
			return _make_json_typed_value(
				"Quaternion",
				_float_array_to_json_compatible(
					[
						quaternion.x,
						quaternion.y,
						quaternion.z,
						quaternion.w,
					]
				)
			)
		TYPE_AABB:
			var aabb: AABB = _variant_to_aabb(value)
			return _make_json_typed_value(
				"AABB",
				_float_array_to_json_compatible(
					[
						aabb.position.x,
						aabb.position.y,
						aabb.position.z,
						aabb.size.x,
						aabb.size.y,
						aabb.size.z,
					]
				)
			)
		TYPE_BASIS:
			return _make_json_typed_value(
				"Basis",
				_basis_to_array(_variant_to_basis(value))
			)
		TYPE_TRANSFORM2D:
			return _make_json_typed_value(
				"Transform2D",
				_transform_2d_to_array(_variant_to_transform_2d(value))
			)
		TYPE_TRANSFORM3D:
			var transform_3d: Transform3D = _variant_to_transform_3d(value)
			return _make_json_typed_value(
				"Transform3D",
				{ "basis": _basis_to_array(transform_3d.basis), "origin": vector3_to_array(transform_3d.origin), }
			)
		TYPE_ARRAY:
			if _visited_contains_reference(visited, value):
				_reject_incomplete_value(traversal_state, "circular_reference")
				return _make_circular_reference_value(options)
			visited.append(value)
			var array_value: Array = value
			var result_array: Array = []
			for item: Variant in array_value:
				result_array.append(
					_variant_to_json_compatible(
						item,
						options,
						visited,
						depth + 1,
						traversal_state
					)
				)
				if _is_traversal_exhausted(traversal_state):
					break
			var _removed_array_reference: Variant = visited.pop_back()
			return result_array
		TYPE_DICTIONARY:
			if _visited_contains_reference(visited, value):
				_reject_incomplete_value(traversal_state, "circular_reference")
				return _make_circular_reference_value(options)
			visited.append(value)
			var dictionary_value: Dictionary = value
			var result_dictionary: Variant = _dictionary_to_json_compatible(
				dictionary_value,
				options,
				visited,
				depth,
				traversal_state
			)
			var _removed_dictionary_reference: Variant = visited.pop_back()
			return result_dictionary
		TYPE_PACKED_BYTE_ARRAY:
			return _make_json_typed_value(
				"PackedByteArray",
				_packed_byte_array_to_array(_variant_to_packed_byte_array(value))
			)
		TYPE_PACKED_INT32_ARRAY:
			return _make_json_typed_value(
				"PackedInt32Array",
				_packed_int32_array_to_array(_variant_to_packed_int32_array(value))
			)
		TYPE_PACKED_INT64_ARRAY:
			return _make_json_typed_value(
				"PackedInt64Array",
				_packed_int64_array_to_array(_variant_to_packed_int64_array(value))
			)
		TYPE_PACKED_FLOAT32_ARRAY:
			return _make_json_typed_value(
				"PackedFloat32Array",
				_packed_float32_array_to_array(_variant_to_packed_float32_array(value))
			)
		TYPE_PACKED_FLOAT64_ARRAY:
			return _make_json_typed_value(
				"PackedFloat64Array",
				_packed_float64_array_to_array(_variant_to_packed_float64_array(value))
			)
		TYPE_PACKED_STRING_ARRAY:
			return _make_json_typed_value(
				"PackedStringArray",
				_packed_string_array_to_array(_variant_to_packed_string_array(value))
			)
		TYPE_PACKED_VECTOR2_ARRAY:
			return _make_json_typed_value(
				"PackedVector2Array",
				_packed_vector2_array_to_array(_variant_to_packed_vector2_array(value))
			)
		TYPE_PACKED_VECTOR3_ARRAY:
			return _make_json_typed_value(
				"PackedVector3Array",
				_packed_vector3_array_to_array(_variant_to_packed_vector3_array(value))
			)
		TYPE_PACKED_COLOR_ARRAY:
			return _make_json_typed_value(
				"PackedColorArray",
				_packed_color_array_to_array(_variant_to_packed_color_array(value))
			)
		TYPE_PACKED_VECTOR4_ARRAY:
			return _make_json_typed_value(
				"PackedVector4Array",
				_packed_vector4_array_to_array(_variant_to_packed_vector4_array(value))
			)
		_:
			_reject_incomplete_value(traversal_state, "unsupported_variant")
			if GFVariantData.get_option_string(
				options,
				"unsupported",
				"null"
			) == "string":
				return str(value)
	return null


## 按本 codec 的版本与身份包装类型名和值，生成 JSON 类型标记。
## [br]
## @api private
## [br]
static func _make_json_typed_value(type_name: String, typed_value: Variant) -> Dictionary:
	return {
		JSON_MARKER_KEY: {
			JSON_VERSION_KEY: JSON_SCHEMA_VERSION,
			JSON_CODEC_KEY: JSON_CODEC_ID,
			JSON_TYPE_KEY: type_name,
			JSON_VALUE_KEY: typed_value,
		},
	}


## 检查字典是否具有本 codec 身份及有效类型和值字段。
## [br]
## @api private
## [br]
static func _is_json_typed_value(value: Dictionary) -> bool:
	if value.size() != 1 or not value.has(JSON_MARKER_KEY):
		return false
	var marker: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(value, JSON_MARKER_KEY))
	return (
		GFVariantData.get_option_int(
			marker,
			JSON_VERSION_KEY,
			0
		) == JSON_SCHEMA_VERSION
		and GFVariantData.get_option_string(marker, JSON_CODEC_KEY) == JSON_CODEC_ID
		and marker.has(JSON_TYPE_KEY)
		and marker.has(JSON_VALUE_KEY)
	)


## 按选项把字典编码为文本键映射或键值条目列表，并规避标记形状冲突。
## [br]
## @api private
## [br]
static func _dictionary_to_json_compatible(
	value: Dictionary,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Variant:
	var use_entries: bool = GFVariantData.get_option_bool(
		options,
		"encode_dictionary_keys",
		false
	)
	if GFVariantData.get_option_bool(options, "_compound_key"):
		use_entries = true
	elif GFVariantData.get_option_bool(options, "_native_dictionaries"):
		var text_keys: bool = _has_only_string_keys(value)
		var codec_marker: bool = _has_codec_marker_identity(value)
		use_entries = (
			not text_keys
			or codec_marker
			or _has_reserved_marker_shape(value)
		)
		if text_keys and codec_marker:
			var marker: Dictionary = value[JSON_MARKER_KEY]
			if _is_complete_marker_envelope(marker) and _has_only_string_keys(marker):
				var encoded: Variant = _variant_to_json_compatible(
					marker,
					options,
					visited,
					depth + 1,
					traversal_state
				)
				if not encoded is Dictionary:
					return null
				var literal: Dictionary = encoded
				literal[JSON_TYPE_KEY] = _LITERAL_MARKER_PREFIX + GFVariantData.get_option_string(marker, JSON_TYPE_KEY)
				return { JSON_MARKER_KEY: literal }
	if use_entries:
		return _make_json_typed_value(
			"Dictionary",
			_dictionary_entries_to_json_compatible(
				value,
				options,
				visited,
				depth,
				traversal_state
			)
		)

	var result: Dictionary = {}
	var seen_json_keys: Dictionary = {}
	for key: Variant in value.keys():
		var json_key: String = _json_key_to_string(key)
		if seen_json_keys.has(json_key):
			return _make_json_typed_value(
				"Dictionary",
				_dictionary_entries_to_json_compatible(
					value,
					options,
					visited,
					depth,
					traversal_state
				)
			)
		seen_json_keys[json_key] = true
		result[json_key] = _variant_to_json_compatible(
			value[key],
			options,
			visited,
			depth + 1,
			traversal_state
		)
		if _is_traversal_exhausted(traversal_state):
			return null
	if _is_json_typed_value(result):
		return result
	if _has_reserved_marker_shape(result):
		return _make_json_typed_value(
			"Dictionary",
			_dictionary_entries_to_json_compatible(
				value,
				options,
				visited,
				depth,
				traversal_state
			)
		)
	return result


## 判断原生键是否都可以直接作为 JSON 对象成员名。
## [br]
## @api private
static func _has_only_string_keys(value: Dictionary) -> bool:
	for key: Variant in value:
		if not key is String:
			return false
	return true


## 将字典各键值编码成带 key 与 value 字段的条目数组。
## [br]
## @api private
## [br]
static func _dictionary_entries_to_json_compatible(
	value: Dictionary,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for key: Variant in value.keys():
		entries.append(
			{
				"key": _dictionary_key_to_json_compatible(
					key,
					options,
					visited,
					depth + 1,
					traversal_state
				),
				"value": _variant_to_json_compatible(
					value[key],
					options,
					visited,
					depth + 1,
					traversal_state
				),
			}
		)
		if _is_traversal_exhausted(traversal_state):
			break
	return entries


## 将整数键编码为 Int64。复合键内的整数类型和字典条目次序也参与 Godot 查找。
## [br]
## @api private
## [br]
static func _dictionary_key_to_json_compatible(
	key: Variant,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Variant:
	if typeof(key) == TYPE_INT:
		if (GFVariantData.get_option_bool(traversal_state, "require_complete") and not _consume_traversal_node(depth, traversal_state)):
			return null
		return _make_json_typed_value(
			"Int64",
			str(_number_to_int(key))
		)
	if (
		(
			key is Array
			or key is Dictionary
		)
		and not GFVariantData.get_option_bool(options, "_compound_key")
	):
		options = options.duplicate()
		options["_compound_key"] = true
	return _variant_to_json_compatible(
		key,
		options,
		visited,
		depth,
		traversal_state
	)


## 按选项为循环引用生成 CircularReference 标记或配置的回退值。
## [br]
## @api private
## [br]
static func _make_circular_reference_value(options: Dictionary) -> Variant:
	return _make_json_typed_value(
		"CircularReference",
		GFVariantData.get_option_value(
			options,
			"circular_reference",
			"<circular_reference>"
		)
	)


## 检查字典是否呈现类型标记的保留形状，以免普通数据被误解码。
## [br]
## @api private
## [br]
static func _has_reserved_marker_shape(value: Dictionary) -> bool:
	if value.size() != 1 or not value.has(JSON_MARKER_KEY):
		return false
	var marker: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(value, JSON_MARKER_KEY))
	return marker.has(JSON_TYPE_KEY) and marker.has(JSON_VALUE_KEY)


## 按对象身份检查 visited 列表是否已包含给定容器。
## [br]
## @api private
## [br]
static func _visited_contains_reference(visited: Array, value: Variant) -> bool:
	for item: Variant in visited:
		if is_same(item, value):
			return true
	return false


## 根据选项建立深度、节点数和集合项数预算状态。
## [br]
## @api private
## [br]
static func _make_traversal_state(options: Dictionary) -> Dictionary:
	return {
		"max_depth": maxi(
			GFVariantData.get_option_int(
				options,
				"max_depth",
				_DEFAULT_MAX_DEPTH
			),
			0
		),
		"max_nodes": maxi(
			GFVariantData.get_option_int(
				options,
				"max_nodes",
				_DEFAULT_MAX_NODES
			),
			0
		),
		"max_collection_items": maxi(
			GFVariantData.get_option_int(
				options,
				"max_collection_items",
				_DEFAULT_MAX_COLLECTION_ITEMS
			),
			0
		),
		"node_count": 0,
		"collection_item_count": 0,
		"exhausted": false,
		"reason": "",
	}


## 检查遍历是否已耗尽及深度、节点上限，并在允许时消耗一个节点。
## [br]
## @api private
## [br]
static func _consume_traversal_node(depth: int, traversal_state: Dictionary) -> bool:
	if _is_traversal_exhausted(traversal_state):
		return false
	var max_depth: int = GFVariantData.get_option_int(traversal_state, "max_depth")
	if max_depth > 0 and depth > max_depth:
		_exhaust_traversal(traversal_state, "max_depth")
		return false
	var node_count: int = GFVariantData.get_option_int(traversal_state, "node_count") + 1
	var max_nodes: int = GFVariantData.get_option_int(traversal_state, "max_nodes")
	if max_nodes > 0 and node_count > max_nodes:
		_exhaust_traversal(traversal_state, "max_nodes")
		return false
	traversal_state["node_count"] = node_count
	return true


## 累计并检查集合元素预算是否超限。
## [br]
## @api private
## [br]
static func _consume_collection_items(item_count: int, traversal_state: Dictionary) -> bool:
	if _is_traversal_exhausted(traversal_state):
		return false
	var collection_item_count: int = (GFVariantData.get_option_int(traversal_state, "collection_item_count") + maxi(item_count, 0))
	var max_collection_items: int = GFVariantData.get_option_int(traversal_state, "max_collection_items")
	if max_collection_items > 0 and collection_item_count > max_collection_items:
		_exhaust_traversal(traversal_state, "max_collection_items")
		return false
	traversal_state["collection_item_count"] = collection_item_count
	return true


## 首次将遍历状态标记为耗尽，并记录耗尽原因。
## [br]
## @api private
## [br]
static func _exhaust_traversal(traversal_state: Dictionary, reason: String) -> void:
	if _is_traversal_exhausted(traversal_state):
		return
	traversal_state["exhausted"] = true
	traversal_state["reason"] = reason


## 读取遍历状态的耗尽标志。
## [br]
## @api private
## [br]
static func _is_traversal_exhausted(traversal_state: Dictionary) -> bool:
	return GFVariantData.get_option_bool(traversal_state, "exhausted")


## 在要求完整结果时将不完整值记为遍历失败。
## [br]
## @api private
## [br]
static func _reject_incomplete_value(traversal_state: Dictionary, reason: String) -> void:
	if GFVariantData.get_option_bool(traversal_state, "require_complete"):
		_exhaust_traversal(traversal_state, reason)


## 从遍历状态生成完整性结果；成功时带 value，失败时带 error。
## [br]
## @api private
## [br]
static func _make_complete_result(value: Variant, traversal_state: Dictionary) -> Dictionary:
	var complete: bool = not _is_traversal_exhausted(traversal_state)
	return {
		"ok": complete,
		"value": value if complete else null,
		"error": "" if complete else GFVariantData.get_option_string(traversal_state, "reason"),
	}


## 将耗尽原因、已用计数和上限编码为 TraversalLimit 类型标记。
## [br]
## @api private
## [br]
static func _make_traversal_limit_marker(traversal_state: Dictionary) -> Dictionary:
	return _make_json_typed_value(
		_TRAVERSAL_LIMIT_TYPE_NAME,
		{
			"reason": GFVariantData.get_option_string(
				traversal_state,
				"reason",
				"traversal_limit"
			),
			"node_count": GFVariantData.get_option_int(traversal_state, "node_count"),
			"collection_item_count": GFVariantData.get_option_int(traversal_state, "collection_item_count"),
			"max_depth": GFVariantData.get_option_int(traversal_state, "max_depth"),
			"max_nodes": GFVariantData.get_option_int(traversal_state, "max_nodes"),
			"max_collection_items": GFVariantData.get_option_int(traversal_state, "max_collection_items"),
		}
	)


## 返回选项中的 traversal_limit 回退值副本，未配置时返回说明文本。
## [br]
## @api private
## [br]
static func _make_traversal_limit_fallback(options: Dictionary) -> Variant:
	return GFVariantData.duplicate_graph(
		GFVariantData.get_option_value(
			options,
			"traversal_limit",
			"<traversal_limit>"
		)
	)


## 返回支持的数组、字典或 Packed 数组长度，非集合输入返回 -1。
## [br]
## @api private
## [br]
static func _get_collection_size(value: Variant) -> int:
	match typeof(value):
		TYPE_ARRAY:
			var array_value: Array = value
			return array_value.size()
		TYPE_DICTIONARY:
			var dictionary_value: Dictionary = value
			return dictionary_value.size()
		TYPE_PACKED_BYTE_ARRAY:
			var byte_array: PackedByteArray = value
			return byte_array.size()
		TYPE_PACKED_INT32_ARRAY:
			var int32_array: PackedInt32Array = value
			return int32_array.size()
		TYPE_PACKED_INT64_ARRAY:
			var int64_array: PackedInt64Array = value
			return int64_array.size()
		TYPE_PACKED_FLOAT32_ARRAY:
			var float32_array: PackedFloat32Array = value
			return float32_array.size()
		TYPE_PACKED_FLOAT64_ARRAY:
			var float64_array: PackedFloat64Array = value
			return float64_array.size()
		TYPE_PACKED_STRING_ARRAY:
			var string_array: PackedStringArray = value
			return string_array.size()
		TYPE_PACKED_VECTOR2_ARRAY:
			var vector2_array: PackedVector2Array = value
			return vector2_array.size()
		TYPE_PACKED_VECTOR3_ARRAY:
			var vector3_array: PackedVector3Array = value
			return vector3_array.size()
		TYPE_PACKED_COLOR_ARRAY:
			var color_array: PackedColorArray = value
			return color_array.size()
		TYPE_PACKED_VECTOR4_ARRAY:
			var vector4_array: PackedVector4Array = value
			return vector4_array.size()
	return -1


## 按类型名解码类型标记载荷，并在 require_complete 模式验证封套与载荷。
## [br]
## @api private
## [br]
static func _json_typed_value_to_variant(
	value: Dictionary,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Variant:
	var marker: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(value, JSON_MARKER_KEY))
	if marker.is_empty():
		return value
	var require_complete: bool = GFVariantData.get_option_bool(traversal_state, "require_complete")
	if require_complete and not _is_complete_marker_envelope(marker):
		_reject_incomplete_value(traversal_state, "invalid_marker_envelope")
		return null

	var type_name: String = GFVariantData.get_option_string(marker, JSON_TYPE_KEY)
	if type_name.begins_with(_LITERAL_MARKER_PREFIX):
		if require_complete and not _consume_collection_items(
			value.size(),
			traversal_state
		):
			return _make_traversal_limit_fallback(options)
		var restored: Variant = _json_compatible_to_variant(
			marker,
			options,
			visited,
			depth + 1,
			traversal_state
		)
		if not restored is Dictionary:
			return null
		var literal: Dictionary = restored
		literal[JSON_TYPE_KEY] = type_name.trim_prefix(_LITERAL_MARKER_PREFIX)
		return { JSON_MARKER_KEY: literal }
	var raw_value: Variant = GFVariantData.get_option_value(marker, JSON_VALUE_KEY)
	# Fixed component shapes belong to one Variant node. Only original collection
	# entries contribute to the collection budget; their closed shapes are validated below.
	if (
		not require_complete
		or type_name == "Dictionary"
		or type_name.begins_with("Packed")
	):
		var raw_collection_size: int = _get_collection_size(raw_value)
		if raw_collection_size >= 0 and not _consume_collection_items(raw_collection_size, traversal_state):
			return _make_traversal_limit_fallback(options)
	if require_complete and not _is_complete_typed_payload(type_name, raw_value):
		_reject_incomplete_value(traversal_state, "invalid_marker_payload")
		return null
	match type_name:
		_TRAVERSAL_LIMIT_TYPE_NAME:
			_reject_incomplete_value(traversal_state, "traversal_limit_marker")
			return _make_traversal_limit_fallback(options)
		"Int64":
			return int(str(raw_value))
		_FLOAT_TYPE_NAME:
			return _json_float_value_to_float(raw_value)
		"StringName":
			return StringName(str(raw_value))
		"NodePath":
			return NodePath(str(raw_value))
		"Vector2":
			var vector_2: Array = GFVariantData.as_array(raw_value)
			return Vector2(
				_float_at(vector_2, 0),
				_float_at(vector_2, 1)
			)
		"Vector2i":
			var vector_2i: Array = GFVariantData.as_array(raw_value)
			return Vector2i(
				_int_at(vector_2i, 0),
				_int_at(vector_2i, 1)
			)
		"Vector3":
			var vector_3: Array = GFVariantData.as_array(raw_value)
			return Vector3(
				_float_at(vector_3, 0),
				_float_at(vector_3, 1),
				_float_at(vector_3, 2)
			)
		"Vector3i":
			var vector_3i: Array = GFVariantData.as_array(raw_value)
			return Vector3i(
				_int_at(vector_3i, 0),
				_int_at(vector_3i, 1),
				_int_at(vector_3i, 2)
			)
		"Vector4":
			var vector_4: Array = GFVariantData.as_array(raw_value)
			return Vector4(
				_float_at(vector_4, 0),
				_float_at(vector_4, 1),
				_float_at(vector_4, 2),
				_float_at(vector_4, 3)
			)
		"Vector4i":
			var vector_4i: Array = GFVariantData.as_array(raw_value)
			return Vector4i(
				_int_at(vector_4i, 0),
				_int_at(vector_4i, 1),
				_int_at(vector_4i, 2),
				_int_at(vector_4i, 3)
			)
		"Rect2":
			var rect_2: Array = GFVariantData.as_array(raw_value)
			return Rect2(
				_float_at(rect_2, 0),
				_float_at(rect_2, 1),
				_float_at(rect_2, 2),
				_float_at(rect_2, 3)
			)
		"Rect2i":
			var rect_2i: Array = GFVariantData.as_array(raw_value)
			return Rect2i(
				_int_at(rect_2i, 0),
				_int_at(rect_2i, 1),
				_int_at(rect_2i, 2),
				_int_at(rect_2i, 3)
			)
		"Color":
			var color: Array = GFVariantData.as_array(raw_value)
			return Color(
				_float_at(color, 0),
				_float_at(color, 1),
				_float_at(color, 2),
				_float_at(
					color,
					3,
					1.0
				)
			)
		"Plane":
			var plane: Array = GFVariantData.as_array(raw_value)
			return Plane(
				Vector3(
					_float_at(plane, 0),
					_float_at(plane, 1),
					_float_at(plane, 2)
				),
				_float_at(plane, 3)
			)
		"Quaternion":
			var quaternion: Array = GFVariantData.as_array(raw_value)
			return Quaternion(
				_float_at(quaternion, 0),
				_float_at(quaternion, 1),
				_float_at(quaternion, 2),
				_float_at(
					quaternion,
					3,
					1.0
				)
			)
		"AABB":
			var aabb: Array = GFVariantData.as_array(raw_value)
			return AABB(
				Vector3(
					_float_at(aabb, 0),
					_float_at(aabb, 1),
					_float_at(aabb, 2)
				),
				Vector3(
					_float_at(aabb, 3),
					_float_at(aabb, 4),
					_float_at(aabb, 5)
				)
			)
		"Basis":
			return _array_to_basis(GFVariantData.as_array(raw_value))
		"Transform2D":
			return _array_to_transform_2d(GFVariantData.as_array(raw_value))
		"Transform3D":
			return _dictionary_to_transform_3d(raw_value)
		"Dictionary":
			return _entries_to_dictionary(
				GFVariantData.as_array(raw_value),
				options,
				visited,
				depth,
				traversal_state
			)
		"PackedByteArray":
			return _array_to_packed_byte_array(GFVariantData.as_array(raw_value))
		"PackedInt32Array":
			return _array_to_packed_int32_array(GFVariantData.as_array(raw_value))
		"PackedInt64Array":
			return _array_to_packed_int64_array(GFVariantData.as_array(raw_value))
		"PackedFloat32Array":
			return _array_to_packed_float32_array(GFVariantData.as_array(raw_value))
		"PackedFloat64Array":
			return _array_to_packed_float64_array(GFVariantData.as_array(raw_value))
		"PackedStringArray":
			return _array_to_packed_string_array(GFVariantData.as_array(raw_value))
		"PackedVector2Array":
			return _array_to_packed_vector2_array(GFVariantData.as_array(raw_value))
		"PackedVector3Array":
			return _array_to_packed_vector3_array(GFVariantData.as_array(raw_value))
		"PackedColorArray":
			return _array_to_packed_color_array(GFVariantData.as_array(raw_value))
		"PackedVector4Array":
			return _array_to_packed_vector4_array(GFVariantData.as_array(raw_value))
	_reject_incomplete_value(traversal_state, "unsupported_marker")
	return raw_value


## 检查字典标记是否包含本 codec 的身份字段。
## [br]
## @api private
## [br]
static func _has_codec_marker_identity(value: Dictionary) -> bool:
	if value.size() != 1:
		return false
	var marker: Dictionary = GFVariantData.as_dictionary(value.get(JSON_MARKER_KEY))
	var codec: Variant = marker.get(JSON_CODEC_KEY)
	return codec is String and codec == JSON_CODEC_ID


## 验证完整类型标记的精确字段集合、版本、codec、类型名和值字段。
## [br]
## @api private
## [br]
static func _is_complete_marker_envelope(marker: Dictionary) -> bool:
	return (
		marker.size() == 4
		and _is_integer_component(
			marker.get(JSON_VERSION_KEY),
			JSON_SCHEMA_VERSION,
			JSON_SCHEMA_VERSION
		)
		and marker.get(JSON_CODEC_KEY) is String
		and marker.get(JSON_CODEC_KEY) == JSON_CODEC_ID
		and marker.get(JSON_TYPE_KEY) is String
		and marker.has(JSON_VALUE_KEY)
	)


## 按类型名分派检查标记载荷是否完整且结构有效。
## [br]
## @api private
## [br]
static func _is_complete_typed_payload(type_name: String, value: Variant) -> bool:
	match type_name:
		"Int64":
			return _is_int64_text(value)
		_FLOAT_TYPE_NAME:
			return value is String and value in [
				_FLOAT_NAN_TEXT,
				_FLOAT_POSITIVE_INF_TEXT,
				_FLOAT_NEGATIVE_INF_TEXT,
			]
		"StringName", "NodePath":
			return value is String
		"Vector2":
			return _is_numeric_components(value, 2)
		"Vector3":
			return _is_numeric_components(value, 3)
		"Vector4", "Rect2", "Plane", "Quaternion":
			return _is_numeric_components(value, 4)
		"Color":
			return _is_numeric_components(
				value,
				4,
				false,
				_FLOAT32_MAX
			)
		"AABB", "Transform2D":
			return _is_numeric_components(value, 6)
		"Basis":
			return _is_numeric_components(value, 9)
		"Vector2i":
			return _is_integer_components(value, 2)
		"Vector3i":
			return _is_integer_components(value, 3)
		"Vector4i", "Rect2i":
			return _is_integer_components(value, 4)
		"Transform3D":
			if not value is Dictionary:
				return false
			var transform: Dictionary = value
			return (
				transform.size() == 2
				and _is_numeric_components(
					transform.get("basis"),
					9
				)
				and _is_numeric_components(
					transform.get("origin"),
					3
				)
			)
		"Dictionary":
			return value is Array
		"PackedByteArray":
			return _is_integer_components(
				value,
				-1,
				0,
				255
			)
		"PackedInt32Array":
			return _is_integer_components(value)
		"PackedFloat32Array":
			return _is_numeric_components(
				value,
				-1,
				false,
				_FLOAT32_MAX
			)
		"PackedFloat64Array":
			return _is_numeric_components(
				value,
				-1,
				false
			)
		"PackedInt64Array", \
		"PackedStringArray", \
		"PackedVector2Array", \
		"PackedVector3Array", \
		"PackedVector4Array", \
		"PackedColorArray":
			return _is_complete_packed_payload(type_name, value)
		_TRAVERSAL_LIMIT_TYPE_NAME:
			return true
	return false


## 逐项检查 Packed 类型标记载荷中的元素是否满足完整格式。
## [br]
## @api private
## [br]
static func _is_complete_packed_payload(type_name: String, value: Variant) -> bool:
	if not value is Array:
		return false
	var items: Array = value
	for item: Variant in items:
		match type_name:
			"PackedInt64Array":
				if not _is_int64_text(item):
					return false
			"PackedStringArray":
				if not item is String:
					return false
			"PackedVector2Array":
				if not _is_numeric_components(item, 2):
					return false
			"PackedVector3Array":
				if not _is_numeric_components(item, 3):
					return false
			"PackedVector4Array":
				if not _is_numeric_components(item, 4):
					return false
			"PackedColorArray":
				if not _is_numeric_components(
					item,
					4,
					false,
					_FLOAT32_MAX
				):
					return false
	return true


## 验证数值分量数组的长度、数值类型及实数精度范围。
## [br]
## @api private
## [br]
static func _is_numeric_components(
	value: Variant,
	size: int = -1,
	use_real_precision: bool = true,
	max_magnitude: float = INF
) -> bool:
	if not value is Array:
		return false
	var components: Array = value
	if size >= 0 and components.size() != size:
		return false
	for component: Variant in components:
		if not _is_complete_numeric_component(component):
			return false
		var number: float = _number_to_float(component)
		if is_finite(number):
			if absf(number) > max_magnitude:
				return false
			if use_real_precision and not is_finite(Vector2(number, 0.0).x):
				return false
	return true


## 接受普通数值，或载荷有效的 Float 标记作为完整数值分量。
## [br]
## @api private
## [br]
static func _is_complete_numeric_component(value: Variant) -> bool:
	if value is int or value is float:
		return true
	if not value is Dictionary:
		return false
	var encoded: Dictionary = value
	if encoded.size() != 1:
		return false
	var marker_value: Variant = encoded.get(JSON_MARKER_KEY)
	if not marker_value is Dictionary:
		return false
	var marker: Dictionary = marker_value
	return (
		_is_complete_marker_envelope(marker)
		and marker.get(JSON_TYPE_KEY) == _FLOAT_TYPE_NAME
		and _is_complete_typed_payload(
			_FLOAT_TYPE_NAME,
			marker.get(JSON_VALUE_KEY)
		)
	)


## 验证整数分量数组的长度以及每项的目标整数范围。
## [br]
## @api private
## [br]
static func _is_integer_components(
	value: Variant,
	size: int = -1,
	minimum: int = -2147483648,
	maximum: int = 2147483647
) -> bool:
	if not value is Array:
		return false
	var components: Array = value
	if size >= 0 and components.size() != size:
		return false
	for component: Variant in components:
		if not _is_integer_component(
			component,
			minimum,
			maximum
		):
			return false
	return true


## 检查整数或有限整数值是否落在给定最小值与最大值之间。
## [br]
## @api private
## [br]
static func _is_integer_component(
	value: Variant,
	minimum: int,
	maximum: int
) -> bool:
	if value is int:
		var integer: int = value
		return integer >= minimum and integer <= maximum
	if value is float:
		var number: float = value
		return (
			is_finite(number)
			and number == floor(number)
			and number >= minimum
			and number <= maximum
		)
	return false


## 验证文本是否为规范的有符号 64 位整数十进制表示。
## [br]
## @api private
## [br]
static func _is_int64_text(value: Variant) -> bool:
	if not value is String:
		return false
	var number: String = value
	var negative: bool = number.begins_with("-")
	var digits: String = number.substr(1) if negative else number
	var limit: String = "9223372036854775808" if negative else "9223372036854775807"
	if digits.is_empty() or digits.length() > limit.length():
		return false
	if digits.length() == limit.length() and digits > limit:
		return false
	for index: int in digits.length():
		var code: int = digits.unicode_at(index)
		if code < 48 or code > 57:
			return false
	return str(number.to_int()) == number


## 将 StringName 键转为文本，其他键使用 str 转换。
## [br]
## @api private
## [br]
static func _json_key_to_string(key: Variant) -> String:
	if key is StringName:
		return GFVariantData.to_text(key)
	return str(key)


## 判断整数是否超出 JSON/JavaScript 安全整数范围。
## [br]
## @api private
## [br]
static func _is_unsafe_json_integer(value: int) -> bool:
	return value < JSON_SAFE_INTEGER_MIN or value > JSON_SAFE_INTEGER_MAX


## 有限浮点数保留为数值；NaN 与正负无穷编码为 Float 标记。
## [br]
## @api private
## [br]
static func _float_to_json_compatible(value: float) -> Variant:
	if is_nan(value):
		return _make_json_typed_value(_FLOAT_TYPE_NAME, _FLOAT_NAN_TEXT)
	if is_inf(value):
		return _make_json_typed_value(
			_FLOAT_TYPE_NAME,
			_FLOAT_POSITIVE_INF_TEXT if value > 0.0 else _FLOAT_NEGATIVE_INF_TEXT
		)
	return value


## 逐项调用浮点 JSON 转换，得到可保留非有限值的普通数组。
## [br]
## @api private
## [br]
static func _float_array_to_json_compatible(values: Array[float]) -> Array:
	var result: Array = []
	for value: float in values:
		result.append(_float_to_json_compatible(value))
	return result


## 仅从 Float 类型标记读取浮点值，无法解码时返回备用值。
## [br]
## @api private
## [br]
static func _json_float_marker_to_float(value: Dictionary, fallback: float = 0.0) -> float:
	if not _is_json_typed_value(value):
		return fallback
	var marker: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(value, JSON_MARKER_KEY))
	if GFVariantData.get_option_string(marker, JSON_TYPE_KEY) != _FLOAT_TYPE_NAME:
		return fallback
	return _json_float_value_to_float(
		GFVariantData.get_option_value(marker, JSON_VALUE_KEY),
		fallback
	)


## 把数字或 NaN/INF 文本转换为浮点数；无效文本返回备用值。
## [br]
## @api private
## [br]
static func _json_float_value_to_float(value: Variant, fallback: float = 0.0) -> float:
	if value is float:
		var float_value: float = value
		return float_value
	if value is int:
		var int_value: int = value
		return float(int_value)

	var text: String = GFVariantData.to_text(value).strip_edges().to_lower()
	match text:
		"nan":
			return NAN
		"inf", "+inf", "infinity", "+infinity":
			return INF
		"-inf", "-infinity":
			return -INF
	return fallback


## 读取数组指定位置并转换为浮点数；索引无效时返回备用值。
## [br]
## @api private
## [br]
static func _float_at(
	array: Array,
	index: int,
	fallback: float = 0.0
) -> float:
	if index < 0 or index >= array.size():
		return fallback
	return _number_to_float(
		array[index],
		fallback
	)


## 读取数组指定位置并转换为整数；索引无效时返回备用值。
## [br]
## @api private
## [br]
static func _int_at(
	array: Array,
	index: int,
	fallback: int = 0
) -> int:
	if index < 0 or index >= array.size():
		return fallback
	return _number_to_int(
		array[index],
		fallback
	)


## 按 Basis 的三个轴展开为九个浮点分量。
## [br]
## @api private
## [br]
static func _basis_to_array(value: Basis) -> Array:
	return _float_array_to_json_compatible(
		[
			value.x.x,
			value.x.y,
			value.x.z,
			value.y.x,
			value.y.y,
			value.y.z,
			value.z.x,
			value.z.y,
			value.z.z,
		]
	)


## 用数组分量重建 Basis，缺少的分量使用默认轴值。
## [br]
## @api private
## [br]
static func _array_to_basis(value: Array) -> Basis:
	return Basis(
		Vector3(
			_float_at(
				value,
				0,
				1.0
			),
			_float_at(value, 1),
			_float_at(value, 2)
		),
		Vector3(
			_float_at(value, 3),
			_float_at(
				value,
				4,
				1.0
			),
			_float_at(value, 5)
		),
		Vector3(
			_float_at(value, 6),
			_float_at(value, 7),
			_float_at(
				value,
				8,
				1.0
			)
		)
	)


## 按二维变换的轴和原点展开为六个浮点分量。
## [br]
## @api private
## [br]
static func _transform_2d_to_array(value: Transform2D) -> Array:
	return _float_array_to_json_compatible(
		[
			value.x.x,
			value.x.y,
			value.y.x,
			value.y.y,
			value.origin.x,
			value.origin.y,
		]
	)


## 用数组分量重建 Transform2D，缺少分量采用单位变换默认值。
## [br]
## @api private
## [br]
static func _array_to_transform_2d(value: Array) -> Transform2D:
	return Transform2D(
		Vector2(
			_float_at(
				value,
				0,
				1.0
			),
			_float_at(value, 1)
		),
		Vector2(
			_float_at(value, 2),
			_float_at(
				value,
				3,
				1.0
			)
		),
		Vector2(
			_float_at(value, 4),
			_float_at(value, 5)
		)
	)


## 从字典读取 basis 与 origin 并构建 Transform3D，输入不是字典时返回默认变换。
## [br]
## @api private
## [br]
static func _dictionary_to_transform_3d(value: Variant) -> Transform3D:
	if not (value is Dictionary):
		return Transform3D()
	var data: Dictionary = value
	var origin: Array = GFVariantData.as_array(
		GFVariantData.get_option_value(
			data,
			"origin",
			[]
		)
	)
	return Transform3D(
		_array_to_basis(
			GFVariantData.as_array(
				GFVariantData.get_option_value(
					data,
					"basis",
					[]
				)
			)
		),
		Vector3(
			_float_at(origin, 0),
			_float_at(origin, 1),
			_float_at(origin, 2)
		)
	)


## 解码键值条目数组；完整模式校验条目形状、重复键及解码过程。
## [br]
## @api private
## [br]
static func _entries_to_dictionary(
	entries: Array,
	options: Dictionary,
	visited: Array,
	depth: int,
	traversal_state: Dictionary
) -> Dictionary:
	var result: Dictionary = {}
	for entry_value: Variant in entries:
		if not (entry_value is Dictionary):
			_reject_incomplete_value(traversal_state, "invalid_dictionary_entry")
			continue
		var entry: Dictionary = entry_value
		if GFVariantData.get_option_bool(traversal_state, "require_complete") and entry.size() != 2:
			_reject_incomplete_value(traversal_state, "invalid_dictionary_entry")
			break
		if not entry.has("key") or not entry.has("value"):
			_reject_incomplete_value(traversal_state, "invalid_dictionary_entry")
			if _is_traversal_exhausted(traversal_state):
				break
		var key: Variant = _json_compatible_to_variant(
			GFVariantData.get_option_value(entry, "key"),
			options,
			visited,
			depth + 1,
			traversal_state
		)
		if _is_traversal_exhausted(traversal_state):
			break
		if GFVariantData.get_option_bool(traversal_state, "require_complete") and result.has(key):
			_reject_incomplete_value(traversal_state, "duplicate_dictionary_key")
			break
		result[key] = _json_compatible_to_variant(
			GFVariantData.get_option_value(entry, "value"),
			options,
			visited,
			depth + 1,
			traversal_state
		)
		if _is_traversal_exhausted(traversal_state):
			break
	return result


## 把 PackedByteArray 展开为普通数组，以整数形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_byte_array_to_array(value: PackedByteArray) -> Array[int]:
	var result: Array[int] = []
	for item: int in value:
		result.append(item)
	return result


## 把普通数组逐项转换并构造 PackedByteArray，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_byte_array(value: Array) -> PackedByteArray:
	var result: PackedByteArray = PackedByteArray()
	for item: Variant in value:
		var _item_appended: bool = result.append(_number_to_int(item))
	return result


## 把 PackedInt32Array 展开为普通数组，以整数形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_int32_array_to_array(value: PackedInt32Array) -> Array[int]:
	var result: Array[int] = []
	for item: int in value:
		result.append(item)
	return result


## 把普通数组逐项转换并构造 PackedInt32Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_int32_array(value: Array) -> PackedInt32Array:
	var result: PackedInt32Array = PackedInt32Array()
	for item: Variant in value:
		var _item_appended: bool = result.append(_number_to_int(item))
	return result


## 把 PackedInt64Array 展开为普通数组，以十进制文本形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_int64_array_to_array(value: PackedInt64Array) -> Array[String]:
	var result: Array[String] = []
	for item: int in value:
		result.append(str(item))
	return result


## 把普通数组逐项转换并构造 PackedInt64Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_int64_array(value: Array) -> PackedInt64Array:
	var result: PackedInt64Array = PackedInt64Array()
	for item: Variant in value:
		var _item_appended: bool = result.append(_number_to_int(item))
	return result


## 把 PackedFloat32Array 展开为普通数组，以数值形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_float32_array_to_array(value: PackedFloat32Array) -> Array:
	var result: Array = []
	for item: float in value:
		result.append(_float_to_json_compatible(item))
	return result


## 把普通数组逐项转换并构造 PackedFloat32Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_float32_array(value: Array) -> PackedFloat32Array:
	var result: PackedFloat32Array = PackedFloat32Array()
	for item: Variant in value:
		var _item_appended: bool = result.append(_number_to_float(item))
	return result


## 把 PackedFloat64Array 展开为普通数组，以数值形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_float64_array_to_array(value: PackedFloat64Array) -> Array:
	var result: Array = []
	for item: float in value:
		result.append(_float_to_json_compatible(item))
	return result


## 把普通数组逐项转换并构造 PackedFloat64Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_float64_array(value: Array) -> PackedFloat64Array:
	var result: PackedFloat64Array = PackedFloat64Array()
	for item: Variant in value:
		var _item_appended: bool = result.append(_number_to_float(item))
	return result


## 把 PackedStringArray 展开为普通数组，以文本形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_string_array_to_array(value: PackedStringArray) -> Array[String]:
	var result: Array[String] = []
	for item: String in value:
		result.append(item)
	return result


## 把普通数组逐项转换并构造 PackedStringArray，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_string_array(value: Array) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for item: Variant in value:
		var _item_appended: bool = result.append(str(item))
	return result


## 把 PackedVector2Array 展开为普通数组，以二维向量分量形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_vector2_array_to_array(value: PackedVector2Array) -> Array:
	var result: Array = []
	for item: Vector2 in value:
		result.append(vector2_to_array(item))
	return result


## 把普通数组逐项转换并构造 PackedVector2Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_vector2_array(value: Array) -> PackedVector2Array:
	var result: PackedVector2Array = PackedVector2Array()
	for item: Variant in value:
		var data: Array = GFVariantData.as_array(item)
		var _item_appended: bool = result.append(
			Vector2(
				_float_at(data, 0),
				_float_at(data, 1)
			)
		)
	return result


## 把 PackedVector3Array 展开为普通数组，以三维向量分量形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_vector3_array_to_array(value: PackedVector3Array) -> Array:
	var result: Array = []
	for item: Vector3 in value:
		result.append(vector3_to_array(item))
	return result


## 把普通数组逐项转换并构造 PackedVector3Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_vector3_array(value: Array) -> PackedVector3Array:
	var result: PackedVector3Array = PackedVector3Array()
	for item: Variant in value:
		var data: Array = GFVariantData.as_array(item)
		var _item_appended: bool = result.append(
			Vector3(
				_float_at(data, 0),
				_float_at(data, 1),
				_float_at(data, 2)
			)
		)
	return result


## 把 PackedColorArray 展开为普通数组，以颜色分量形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_color_array_to_array(value: PackedColorArray) -> Array:
	var result: Array = []
	for item: Color in value:
		result.append(color_to_array(item))
	return result


## 把普通数组逐项转换并构造 PackedColorArray，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_color_array(value: Array) -> PackedColorArray:
	var result: PackedColorArray = PackedColorArray()
	for item: Variant in value:
		var data: Array = GFVariantData.as_array(item)
		var _item_appended: bool = result.append(
			Color(
				_float_at(data, 0),
				_float_at(data, 1),
				_float_at(data, 2),
				_float_at(
					data,
					3,
					1.0
				)
			)
		)
	return result


## 把 PackedVector4Array 展开为普通数组，以四维向量分量形式供 JSON 编码。
## [br]
## @api private
## [br]
static func _packed_vector4_array_to_array(value: PackedVector4Array) -> Array:
	var result: Array = []
	for item: Vector4 in value:
		result.append(
			_float_array_to_json_compatible(
				[
					item.x,
					item.y,
					item.z,
					item.w,
				]
			)
		)
	return result


## 把普通数组逐项转换并构造 PackedVector4Array，无效或缺失分量按对应转换规则取默认值。
## [br]
## @api private
## [br]
static func _array_to_packed_vector4_array(value: Array) -> PackedVector4Array:
	var result: PackedVector4Array = PackedVector4Array()
	for item: Variant in value:
		var data: Array = GFVariantData.as_array(item)
		var _item_appended: bool = result.append(
			Vector4(
				_float_at(data, 0),
				_float_at(data, 1),
				_float_at(data, 2),
				_float_at(data, 3)
			)
		)
	return result
