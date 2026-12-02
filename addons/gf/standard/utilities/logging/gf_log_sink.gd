## GFLogSink: 日志输出 sink 基类。
##
## 项目可以继承该类，把 GFLogUtility 的结构化日志条目写入 JSONL、
## 远端采集、编辑器面板或其他自定义目标。Sink 不拥有日志工具生命周期，
## 通过 init、write、flush_pending 和 release_resources 管理接收和关闭。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 3.17.0
class_name GFLogSink
extends RefCounted


# --- 公共方法 ---

## 获取该输出边界使用的报告脱敏 profile。
## 默认采用 privacy。本地受控的诊断 sink 可覆盖为 debug。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return GFReportValueCodec REDACTION_PROFILE_* 常量之一。
## [br]
## @schema return: String naming one GFReportValueCodec redaction profile.
func get_report_redaction_profile() -> String:
	return GFReportValueCodec.REDACTION_PROFILE_PRIVACY


## 初始化 sink。
## [br]
## @api public
## [br]
## @param _owner: 持有该 sink 的日志工具。
func init(_owner: Object) -> void:
	pass


## 写入一条结构化日志。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param _entry: 日志条目字典。
## [br]
## @schema _entry: Dictionary log entry produced by GFLogUtility.
## [br]
## @param _source_grant: 来源按用途核准的授权。缓冲、重试期间保留原授权，实际交付前复核。null 表示来源未附加授权条件。
func write(_entry: Dictionary, _source_grant: GFReportDeliveryGrant = null) -> void:
	pass


## 推进依赖时间的 sink 行为。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param _delta: 本帧时间增量（秒）。
func tick(_delta: float) -> void:
	pass


## 刷新尚未写出的缓冲。
## [br]
## @api public
func flush() -> void:
	pass


## 撤权时释放尚未交付的记录，不调用发送方。有缓冲的接收器应实现此操作。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _source_grant: 只清除此授权下的待发记录。null 清空整个接收器。
func discard_pending(_source_grant: GFReportDeliveryGrant = null) -> void:
	pass


## 排空可交付的数据。分批输出的实现必须在每次调用接收方前重新检查授权。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param can_deliver: 可选的无参数授权检查，返回 bool。空 Callable 使用接收器自身的授权。
func flush_pending(can_deliver: Callable = Callable()) -> void:
	if _can_flush(can_deliver):
		flush()
	else:
		discard_pending()


## 释放由所有者托管的文件和回调。实现此钩子时不得向接收方投递数据。
## [br]
## @api public
## [br]
## @since unreleased
func release_resources() -> void:
	pass


## 排空待交付数据后释放内部资源。
## [br]
## @api public
func shutdown() -> void:
	flush_pending()
	release_resources()


# --- 可重写钩子 / 虚方法 ---

## 接收器排空前验证调用方提供的授权，只接受布尔真值。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param can_deliver: 返回 bool 的无参数授权回调。空 Callable 使用接收器自身授权。
## [br]
## @return 当前是否允许继续投递。
func _can_flush(can_deliver: Callable) -> bool:
	if can_deliver.is_null():
		return true
	if not can_deliver.is_valid():
		return false
	var allowed: Variant = can_deliver.call()
	return allowed is bool and allowed == true
