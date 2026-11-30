## 音频 Bank 注册表，负责当前可见的库、临时挂载及卸载时的恢复。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
class_name GFAudioBankRegistry
extends RefCounted


# --- 常量 ---

## 限制标识和解析所需的最大字符数。
## [br]
## @api framework_internal
const MAX_IDENTIFIER_CHARACTERS: int = 1024

## 包括可见和仍可恢复的 Bank 标识上限。
## [br]
## @api private
const _MAX_BANKS: int = 1024

## 所有标识共享的临时挂载上限。
## [br]
## @api private
const _MAX_MOUNTS: int = 1024


# --- 私有变量 ---

## 每个占用容量的标识有一个槽位，暂时隐藏且仍可恢复的 Bank 也占一席。
## [br]
## @api private
var _slots: Dictionary[StringName, _BankSlot] = {}

## 此注册表仍然保留的挂载数量。
## [br]
## @api private
var _retained_count: int = 0

## 此实例最后发放的令牌，清空内容后继续递增。
## [br]
## @api private
var _last_token: int = 0


# --- 框架内部方法 ---

## 判断标识能否用于注册或查找。
## [br]
## @api framework_internal
## [br]
## @param value: 要验证的 Bank 或音频标识。
## [br]
## @return: 标识是否非空且处于字符数限制内。
static func is_valid_identifier(value: StringName) -> bool:
	return value != &"" and String(value).length() <= MAX_IDENTIFIER_CHARACTERS


## 读取可见的 Bank 数。
## [br]
## @api framework_internal
## [br]
## @return: 当前可见的 Bank 数。
func size() -> int:
	var visible: int = 0
	for slot: _BankSlot in _slots.values():
		if slot._current != null:
			visible += 1
	return visible


## 以固定字典序返回所有可见 Bank 的标识。
## [br]
## @api framework_internal
## [br]
## @return: 按字典序排列的可见 Bank 标识。
func get_sorted_ids() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for bank_id: StringName in _slots:
		if _slots[bank_id]._current != null:
			var _added: bool = ids.append(String(bank_id))
	ids.sort()
	return ids


## 查找当前可见的 Bank。
## [br]
## @api framework_internal
## [br]
## @param bank_id: Bank 标识。
## [br]
## @return: 当前可见的 Bank，缺失或隐藏时返回 null。
func get_bank(bank_id: StringName) -> GFAudioBank:
	var slot: _BankSlot = _slots.get(bank_id)
	return slot._current if slot != null else null


## 替换基础 Bank 并撤销该标识的临时挂载。
## [br]
## @api framework_internal
## [br]
## @param bank_id: 要注册的标识。
## [br]
## @param bank: 基础音频库，null 表示注销。
func register_bank(bank_id: StringName, bank: GFAudioBank) -> void:
	if not is_valid_identifier(bank_id):
		push_error("[GFAudioUtility][audio_utility.register_bank_id_invalid] Cannot register_audio_bank: bank_id is invalid or exceeds the limit.")
		return
	if bank == null:
		unregister_bank(bank_id)
		return
	var previous: _BankSlot = _slots.get(bank_id)
	if previous == null and _slots.size() >= _MAX_BANKS:
		push_error("[GFAudioUtility][audio_utility.register_bank_capacity_limit] Cannot register_audio_bank: registry capacity limit reached.")
		return
	# 保留旧槽到替换完成，旧 Bank 的释放回调会看到已提交的新槽和计数。
	if previous != null:
		_retained_count -= previous._entries.size()
	var slot: _BankSlot = _BankSlot.new()
	slot._current = bank
	_slots[bank_id] = slot


## 释放该标识的基础值与临时挂载。
## [br]
## @api framework_internal
## [br]
## @param bank_id: 要注销的标识。
func unregister_bank(bank_id: StringName) -> void:
	var slot: _BankSlot = _slots.get(bank_id)
	if slot != null:
		_retained_count -= slot._entries.size()
		var _removed: bool = _slots.erase(bank_id)


## 清空所有 Bank 和挂载，旧令牌失效。
## [br]
## @api framework_internal
func clear() -> void:
	var previous: Dictionary[StringName, _BankSlot] = _slots
	_slots = {}
	_retained_count = 0
	previous.clear()


## 临时挂载一个 Bank，返回本实例唯一的令牌。
## [br]
## @api framework_internal
## [br]
## @param bank_id: 要临时覆盖的标识。
## [br]
## @param bank: 临时音频库。
## [br]
## @param restore_previous: 卸载栈顶时是否恢复先前的库。
## [br]
## @return: 正整数挂载令牌，拒绝挂载时返回零。
func mount(
	bank_id: StringName,
	bank: GFAudioBank,
	restore_previous: bool = true
) -> int:
	if not is_valid_identifier(bank_id):
		push_error("[GFAudioUtility][audio_utility.mount_bank_id_invalid] Cannot mount_audio_bank: bank_id is invalid or exceeds the limit.")
		return 0
	if bank == null:
		push_error("[GFAudioUtility][audio_utility.mount_bank_null] Cannot mount_audio_bank: bank is null.")
		return 0
	if not _slots.has(bank_id) and _slots.size() >= _MAX_BANKS:
		push_error("[GFAudioUtility][audio_utility.mount_bank_capacity_limit] Cannot mount_audio_bank: registry capacity limit reached.")
		return 0
	if _retained_count >= _MAX_MOUNTS:
		push_error("[GFAudioUtility][audio_utility.mount_reservation_limit] Cannot mount_audio_bank: mount reservation capacity limit reached.")
		return 0
	var slot: _BankSlot = _slots.get(bank_id)
	if slot == null:
		slot = _BankSlot.new()
		_slots[bank_id] = slot
	if slot._entries.is_empty():
		slot._base = slot._current
	_last_token += 1
	var entry: _Mount = _Mount.new()
	entry._token = _last_token
	entry._bank = bank
	entry._restore_previous = restore_previous
	slot._entries.append(entry)
	_retained_count += 1
	slot._current = bank
	return entry._token


## 卸载指定令牌，只在移除栈顶时重算可见 Bank。
## [br]
## @api framework_internal
## [br]
## @param bank_id: 原挂载的标识。
## [br]
## @param token: 挂载时发放的唯一令牌。
## [br]
## @return: 是否成功卸载了这次挂载。
func unmount(bank_id: StringName, token: int) -> bool:
	var slot: _BankSlot = _slots.get(bank_id)
	if slot == null or token <= 0:
		return false
	for index: int in range(
		slot._entries.size() - 1,
		-1,
		-1
	):
		var entry: _Mount = slot._entries[index]
		if entry._token != token:
			continue
		slot._entries.remove_at(index)
		_retained_count -= 1
		if index == slot._entries.size():
			slot._current = null
			if entry._restore_previous:
				slot._current = slot._base if slot._entries.is_empty() else slot._entries[-1]._bank
		if slot._entries.is_empty():
			if slot._current == null:
				var _removed: bool = _slots.erase(bank_id)
			slot._base = null
		return true
	return false


# --- 内部类 ---

## 一次临时挂载的身份、实例与恢复选择。
## [br]
## @api private
class _Mount:


	# --- 私有变量 ---

	## 注册表分配的唯一令牌。
	## [br]
	## @api private
	var _token: int

	## 当前挂载的库。
	## [br]
	## @api private
	var _bank: GFAudioBank

	## 卸载栈顶时是否恢复上一个 Bank。
	## [br]
	## @api private
	var _restore_previous: bool


## 一个标识下的初始可见值及有序挂载。
## [br]
## @api private
class _BankSlot:


	# --- 私有变量 ---

	## 当前查询可见的 Bank，临时隐藏时为空。
	## [br]
	## @api private
	var _current: GFAudioBank

	## 首次临时挂载前的 Bank。
	## [br]
	## @api private
	var _base: GFAudioBank

	## 按发放令牌的顺序保留仍然有效的挂载。
	## [br]
	## @api private
	var _entries: Array[_Mount] = []
