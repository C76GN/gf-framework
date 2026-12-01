## 持有某一代存档的写入材料。各次重试提交同一份数据，释放后禁止发起新尝试。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFSaveProfileWrite
extends RefCounted


# --- 私有变量 ---

## 开始新的写入尝试，释放后清空以防重入。
## [br]
## @api private
var _submit: Callable

## 让后端在已接纳的尝试结束后释放正文。
## [br]
## @api private
var _release: Callable


# --- Godot 生命周期方法 ---

## 绑定一次可重试的存档写入及其释放动作。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param submit_attempt: 无参回调，每次返回新的 GFSavePersistenceOperation。
## [br]
## @param release_payload: 可选，无参回调，释放所有权时只调用一次。
func _init(submit_attempt: Callable, release_payload: Callable = Callable()) -> void:
	_submit = submit_attempt
	_release = release_payload


# --- 公共方法 ---

## 对同一份材料发起一次后端写入。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 新请求，已释放或后端拒绝接纳时为空。
func submit() -> GFSavePersistenceOperation:
	if not _submit.is_valid():
		return null
	var value: Variant = _submit.call()
	if value is GFSavePersistenceOperation:
		return value
	return null


## 关闭新尝试并释放持有的数据，正在处理的请求由后端结算。
## [br]
## @api public
## [br]
## @since unreleased
func release() -> void:
	var callback: Callable = _release
	_submit = Callable()
	_release = Callable()
	if callback.is_valid():
		var _released: Variant = callback.call()
