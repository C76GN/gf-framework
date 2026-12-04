## GFRequestEnvelope: 通用可重放请求描述。
##
## 只保存请求方法、地址、载荷、Header、重试与元数据，不绑定具体服务端、
## 账号、鉴权或业务协议。
## [br]
## @api public
## [br]
## @category event_contract
## [br]
## @since 3.17.0
class_name GFRequestEnvelope
extends RefCounted


# --- 公共变量 ---

## 请求稳定标识；为空时由 Outbox 入队时生成。
## [br]
## @api public
var request_id: StringName = &""

## HTTPClient.Method 数值。即使传输层不是 HTTP，也可把它当作通用动作类型使用。
## [br]
## @api public
var method: int = HTTPClient.METHOD_GET

## 请求目标地址或项目自定义端点。
## [br]
## @api public
var url: String = ""

## 请求载荷。框架不解释字段含义。
## [br]
## @api public
## [br]
## @schema body: Dictionary，项目传输层持有的请求载荷。
var body: Dictionary = {}

## 请求 Header，使用 Godot HTTPRequest 兼容的 `Name: Value` 字符串格式。
## [br]
## @api public
var headers: PackedStringArray = PackedStringArray()

## 幂等键；直接创建时可为空，进入 GFRequestOutboxUtility 时会用 request_id 补齐。
## [br]
## @api public
## [br]
## @since 3.17.0
var idempotency_key: String = ""

## 项目定义的路由分类，供消费者匹配信封。用途和授权由独立字段声明。
## [br]
## @api public
## [br]
## @since unreleased
var request_kind: StringName = &""

## 非空时，交付前必须核验此用途的接收方授权。
## [br]
## @api public
## [br]
## @since unreleased
var delivery_purpose: StringName = &""

## 授权所绑定内容的稳定标识。可与传输请求编号不同。
## [br]
## @api public
## [br]
## @since unreleased
var delivery_id: String = ""

## 创建时间，Unix 秒。
## [br]
## @api public
var created_at_unix: int = 0

## 已尝试次数。
## [br]
## @api public
var attempt_count: int = 0

## 最大尝试次数；小于等于 0 表示不限制。
## [br]
## @api public
var max_attempts: int = 3

## 下一次允许重试的 Unix 毫秒时间戳；可跨进程重启持久化。
## [br]
## @api public
## [br]
## @since 9.0.0
var next_attempt_at_unix_msec: int = 0

## 最近一次失败原因。
## [br]
## @api public
var last_error: String = ""

## 项目自定义元数据。框架不解释该字段。
## [br]
## @api public
## [br]
## @schema metadata: Dictionary，随请求持久化的项目侧元数据。
var metadata: Dictionary = {}


# --- Godot 生命周期方法 ---

func _init(
	p_method: int = HTTPClient.METHOD_GET,
	p_url: String = "",
	p_body: Dictionary = {},
	p_headers: PackedStringArray = PackedStringArray(),
	p_metadata: Dictionary = {}
) -> void:
	var _configure_result_91: Variant = configure(
		p_method,
		p_url,
		p_body,
		p_headers,
		p_metadata
	)


# --- 公共方法 ---

## 配置请求并返回自身。
## [br]
## @api public
## [br]
## @param p_method: HTTPClient.Method 数值。
## [br]
## @param p_url: 请求目标地址或项目自定义端点。
## [br]
## @param p_body: 请求载荷。
## [br]
## @param p_headers: 请求 Header。
## [br]
## @param p_metadata: 项目自定义元数据。
## [br]
## @return 当前请求描述。
## [br]
## @schema p_body: Dictionary，项目传输层持有的请求载荷。
## [br]
## @schema p_metadata: Dictionary，随请求持久化的项目侧元数据。
func configure(
	p_method: int,
	p_url: String,
	p_body: Dictionary = {},
	p_headers: PackedStringArray = PackedStringArray(),
	p_metadata: Dictionary = {}
) -> GFRequestEnvelope:
	method = p_method
	url = p_url
	body = p_body.duplicate(true)
	headers = p_headers.duplicate()
	metadata = p_metadata.duplicate(true)
	if created_at_unix <= 0:
		created_at_unix = int(Time.get_unix_time_from_system())
	return self


## 核验 URL 和交付约束。指定 delivery_id 时需要声明 delivery_purpose，请把用途写入信封字段。
## [br]
## @api public
## [br]
## @since 2.6.0
## [br]
## @return 有效时返回 true。
func is_valid() -> bool:
	return (
		not url.is_empty()
		and (
			delivery_id.is_empty()
			or delivery_purpose != &""
		)
		and not metadata.has("request_kind")
		and not metadata.has("delivery_purpose")
	)


## 检查当前时刻是否允许再次尝试。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param now_unix_msec: 当前 Unix 毫秒时间戳；小于 0 时自动读取系统时间。
## [br]
## @return 可尝试时返回 true。
func can_attempt(now_unix_msec: int = -1) -> bool:
	if not is_valid() or is_exhausted():
		return false
	var effective_now: int = _get_unix_time_msec() if now_unix_msec < 0 else now_unix_msec
	return next_attempt_at_unix_msec <= 0 or effective_now >= next_attempt_at_unix_msec


## 检查是否已耗尽尝试次数。
## [br]
## @api public
## [br]
## @return 已耗尽时返回 true。
func is_exhausted() -> bool:
	return max_attempts > 0 and attempt_count >= max_attempts


## 记录一次发送尝试。
## [br]
## @api public
func mark_attempt() -> void:
	attempt_count += 1


## 记录失败并安排下一次重试。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param error: 失败原因。
## [br]
## @param retry_delay_msec: 从现在起等待多少毫秒后可重试。
## [br]
## @param now_unix_msec: 当前 Unix 毫秒时间戳；小于 0 时自动读取系统时间。
func mark_failure(
	error: String,
	retry_delay_msec: int = 0,
	now_unix_msec: int = -1
) -> void:
	last_error = error
	if retry_delay_msec <= 0:
		next_attempt_at_unix_msec = 0
		return
	var effective_now: int = _get_unix_time_msec() if now_unix_msec < 0 else now_unix_msec
	next_attempt_at_unix_msec = maxi(effective_now, 0) + retry_delay_msec


## 记录成功状态。
## [br]
## @api public
func mark_success() -> void:
	last_error = ""
	next_attempt_at_unix_msec = 0


## 复制请求描述。
## [br]
## @api public
## [br]
## @return 新请求描述。
func duplicate_request() -> GFRequestEnvelope:
	var duplicated: GFRequestEnvelope = _new_envelope_instance()
	borrow_fields(self, duplicated)
	duplicated.detach_payload()
	return duplicated


## 转为字典。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param json_compatible: 为 true 时会把载荷与元数据转换为 JSON 兼容值。
## [br]
## @return 请求字典。
## [br]
## @schema return: Dictionary，包含 request_id、method、method_name、url、body、headers、idempotency_key、request_kind、delivery_purpose、delivery_id、created_at_unix、attempt_count、max_attempts、next_attempt_at_unix_msec、last_error 和 metadata。
func to_dict(json_compatible: bool = false) -> Dictionary:
	return {
		"request_id": String(request_id),
		"method": method,
		"method_name": get_method_name(),
		"url": url,
		"body": GFVariantJsonCodec.variant_to_json_compatible(body) if json_compatible else body.duplicate(true),
		"headers": _headers_to_array(),
		"idempotency_key": idempotency_key,
		"request_kind": String(request_kind),
		"delivery_purpose": String(delivery_purpose),
		"delivery_id": delivery_id,
		"created_at_unix": created_at_unix,
		"attempt_count": attempt_count,
		"max_attempts": max_attempts,
		"next_attempt_at_unix_msec": next_attempt_at_unix_msec,
		"last_error": last_error,
		"metadata": GFVariantJsonCodec.variant_to_json_compatible(metadata) if json_compatible else metadata.duplicate(true),
	}


## 从字典恢复。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param data: 请求字典。
## [br]
## @param json_compatible: 为 true 时会先恢复类型化 JSON 值。
## [br]
## @schema data: Dictionary，包含 request_id、method、url、body、headers、idempotency_key、request_kind、delivery_purpose、delivery_id、created_at_unix、attempt_count、max_attempts、next_attempt_at_unix_msec、last_error 和 metadata。
func apply_dict(data: Dictionary, json_compatible: bool = false) -> void:
	request_id = GFVariantData.get_option_string_name(data, "request_id")
	method = GFVariantData.get_option_int(
		data,
		"method",
		HTTPClient.METHOD_GET
	)
	url = GFVariantData.get_option_string(data, "url")
	var raw_body: Variant = GFVariantData.get_option_value(
		data,
		"body",
		{}
	)
	var body_value: Variant = (GFVariantJsonCodec.json_compatible_to_variant(raw_body) if json_compatible else GFVariantData.duplicate_graph(raw_body))
	body = GFVariantData.as_dictionary(body_value)
	headers = _headers_from_variant(
		GFVariantData.get_option_value(
			data,
			"headers",
			[]
		)
	)
	idempotency_key = GFVariantData.get_option_string(data, "idempotency_key")
	request_kind = GFVariantData.get_option_string_name(data, "request_kind")
	delivery_purpose = GFVariantData.get_option_string_name(data, "delivery_purpose")
	delivery_id = GFVariantData.get_option_string(data, "delivery_id")
	created_at_unix = GFVariantData.get_option_int(data, "created_at_unix")
	attempt_count = GFVariantData.get_option_int(data, "attempt_count")
	max_attempts = GFVariantData.get_option_int(
		data,
		"max_attempts",
		3
	)
	next_attempt_at_unix_msec = GFVariantData.get_option_int(data, "next_attempt_at_unix_msec")
	last_error = GFVariantData.get_option_string(data, "last_error")
	var raw_metadata: Variant = GFVariantData.get_option_value(
		data,
		"metadata",
		{}
	)
	var metadata_value: Variant = (GFVariantJsonCodec.json_compatible_to_variant(raw_metadata) if json_compatible else GFVariantData.duplicate_graph(raw_metadata))
	metadata = GFVariantData.as_dictionary(metadata_value)


## 获取方法名称。
## [br]
## @api public
## [br]
## @return 方法名称。
func get_method_name() -> String:
	match method:
		HTTPClient.METHOD_GET:
			return "GET"
		HTTPClient.METHOD_HEAD:
			return "HEAD"
		HTTPClient.METHOD_POST:
			return "POST"
		HTTPClient.METHOD_PUT:
			return "PUT"
		HTTPClient.METHOD_DELETE:
			return "DELETE"
		HTTPClient.METHOD_OPTIONS:
			return "OPTIONS"
		HTTPClient.METHOD_TRACE:
			return "TRACE"
		HTTPClient.METHOD_CONNECT:
			return "CONNECT"
		HTTPClient.METHOD_PATCH:
			return "PATCH"
	return "METHOD_%d" % method


## 从字典创建请求描述。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param data: 请求字典。
## [br]
## @param json_compatible: 为 true 时会先恢复类型化 JSON 值。
## [br]
## @return 请求描述。
## [br]
## @schema data: Dictionary，包含 request_id、method、url、body、headers、idempotency_key、request_kind、delivery_purpose、delivery_id、created_at_unix、attempt_count、max_attempts、next_attempt_at_unix_msec、last_error 和 metadata。
static func from_dict(data: Dictionary, json_compatible: bool = false) -> GFRequestEnvelope:
	var envelope: GFRequestEnvelope = GFRequestEnvelope.new()
	envelope.apply_dict(data, json_compatible)
	return envelope


# --- 框架内部方法 ---

## 捕获标准字段，暂时借用三个容器，供准入先校验完整候选。
## [br]
## @api framework_internal
## [br]
## @param source: 提供字段的信封。
## [br]
## @param destination: 接收字段、在发布前负责隔离载荷的信封。
static func borrow_fields(source: GFRequestEnvelope, destination: GFRequestEnvelope) -> void:
	destination.request_id = source.request_id
	destination.method = source.method
	destination.url = source.url
	destination.body = source.body
	destination.headers = source.headers
	destination.metadata = source.metadata
	destination.idempotency_key = source.idempotency_key
	destination.request_kind = source.request_kind
	destination.delivery_purpose = source.delivery_purpose
	destination.delivery_id = source.delivery_id
	destination.created_at_unix = source.created_at_unix
	destination.attempt_count = source.attempt_count
	destination.max_attempts = source.max_attempts
	destination.next_attempt_at_unix_msec = source.next_attempt_at_unix_msec
	destination.last_error = source.last_error


## 发布快照前隔离三个载荷容器。
## [br]
## @api framework_internal
func detach_payload() -> void:
	body = body.duplicate(true)
	headers = headers.duplicate()
	metadata = metadata.duplicate(true)


# --- 私有/辅助方法 ---

## 优先用当前脚本动态创建同类请求描述；失败或类型不符时回退到基类实例。
## [br]
## @api private
## [br]
func _new_envelope_instance() -> GFRequestEnvelope:
	var envelope_script: Script = _variant_to_script(get_script())
	if envelope_script != null:
		var envelope: GFRequestEnvelope = _variant_to_envelope(envelope_script.call("new"))
		if envelope != null:
			return envelope
	return GFRequestEnvelope.new()


## 仅当 Variant 实际为 Script 时返回其强类型引用。
## [br]
## @api private
## [br]
func _variant_to_script(value: Variant) -> Script:
	if value is Script:
		var script: Script = value
		return script
	return null


## 仅当 Variant 实际为 GFRequestEnvelope 时返回其强类型引用。
## [br]
## @api private
## [br]
func _variant_to_envelope(value: Variant) -> GFRequestEnvelope:
	if value is GFRequestEnvelope:
		var envelope: GFRequestEnvelope = value
		return envelope
	return null


## 将 PackedStringArray 中的请求头按原顺序复制到普通字符串数组。
## [br]
## @api private
## [br]
func _headers_to_array() -> Array[String]:
	var result: Array[String] = []
	for header: String in headers:
		result.append(header)
	return result


## 从 PackedStringArray 复制请求头，或将普通数组元素转为文本后收集。
## [br]
## @api private
## [br]
func _headers_from_variant(value: Variant) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if value is PackedStringArray:
		var packed_headers: PackedStringArray = value
		return packed_headers.duplicate()
	if value is Array:
		var header_values: Array = value
		for header: Variant in header_values:
			var _append_result_353: Variant = result.append(GFVariantData.to_text(header))
	return result


## 返回系统 Unix 时间的毫秒整数值。
## [br]
## @api private
## [br]
func _get_unix_time_msec() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)
