# 校验项目传输回调对一次交付的明确回执。
extends RefCounted


# --- 框架内部方法 ---

## 返回有效回执的独立副本，格式错误时返回稳定失败原因。
## [br]
## @api framework_internal
## [br]
## @param value: 接收方提供的回执。
## [br]
## @schema value: Dictionary，必含 ok: bool，可附带项目回执字段。其他值会产生 invalid_transport_result。
## [br]
## @return 带布尔 ok 的交付结果。
## [br]
## @schema return: Dictionary，包含 ok: bool，格式错误时包含 error = invalid_transport_result。
static func read(value: Variant) -> Dictionary:
	if value is Dictionary:
		var receipt: Dictionary = value
		if receipt.get("ok") is bool:
			return receipt.duplicate(true)
	return { "ok": false, "error": "invalid_transport_result" }
