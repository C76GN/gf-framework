## 将 Profile 的持久化标识映射到 GFStorageUtility 文件族，保留事务、恢复授权和异步写入结算。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFFileSaveProfileStore
extends GFSaveProfileStore


# --- 常量 ---

## 包装文件读取并保留签发恢复授权所需的原始观察。
## [br]
## @api private
const _FILE_READ = preload("res://addons/gf/extensions/save/document/gf_save_file_read.gd")

## 持有一次物理请求，直至收到其真实结算。
## [br]
## @api private
const _FILE_OPERATION = preload("res://addons/gf/extensions/save/profile/gf_file_save_persistence_operation.gd")


# --- 私有变量 ---

## 绑定的文件仓库，显式注入优先于架构查找。
## [br]
## @api private
var _storage: GFStorageUtility


# --- Godot 生命周期方法 ---

## 为独立用法注入文件仓库。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param storage: 文件存储，留空时由架构装配。
func _init(storage: GFStorageUtility = null) -> void:
	_storage = storage


# --- GF 生命周期方法 ---

## 从当前作用域取得已注册的文件仓库。
## [br]
## @api public
## [br]
## @since unreleased
func ready() -> void:
	if _storage == null:
		var candidate: Object = get_utility(GFStorageUtility)
		if candidate is GFStorageUtility:
			_storage = candidate


## 声明文件适配器的基础设施依赖。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 文件存储类型。
func get_required_utilities() -> Array[Script]:
	return [GFStorageUtility]


# --- 公共方法 ---

## 规范化持久化标识，用于注册时检测同一目标的冲突。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: Profile 配置的非空存储标识。
## [br]
## @return: 规范标识，无效时为空。
func resolve_key(key: String) -> String:
	return _storage.canonicalize_data_file_name(key) if _storage != null else ""


## 接收一份写入材料的独占所有权，重试时保持同一正文。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 已规范化的存储标识。
## [br]
## @param document: 已完成准备、交给后端的文档。
## [br]
## @return: 可重试的写入材料。
## [br]
## @schema document: GFSaveDocument.to_dict() 的序列化数据。
func prepare_write(key: String, document: Dictionary) -> GFSaveProfileWrite:
	if _storage == null:
		return null
	var transfer: GFStoragePayloadTransfer = GFStoragePayloadTransfer.take_ownership(document)
	if transfer == null:
		return null
	return GFSaveProfileWrite.new(
		_submit_file_write.bind(key, transfer),
		transfer.release
	)


## 请求读取指定 Profile 的当前内容。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 已规范化的存储标识。
## [br]
## @return: 后端读取操作。
func read_profile(key: String) -> GFSavePersistenceOperation:
	if _storage == null:
		return null
	return _observe(_storage.load_data_request_async(key))


## 根据特定读取观察签发一次恢复凭据。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 存储标识。
## [br]
## @param observed: 调用方实际收到的损坏观察。
## [br]
## @return: 与后端、目标和观察版本绑定的凭据，不支持恢复时为空。
func authorize_recovery(key: String, observed: GFSaveStoreRead) -> RefCounted:
	if _storage == null or not observed is _FILE_READ:
		return null
	var read: _FILE_READ = observed
	var authorization: GFStorageFamilyResetAuthorization = _storage.create_family_reset_authorization(
		key,
		read.get_file_observation_for_framework()
	)
	return authorization if authorization != null and authorization.is_available() else null


## 在执行恢复前重新核对凭据与当前持久化状态。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 存储标识。
## [br]
## @param authorization: 先前签发的凭据。
## [br]
## @return: 观察仍有效且凭据未消费时为 true。
func can_recover(key: String, authorization: RefCounted) -> bool:
	if _storage == null or not authorization is GFStorageFamilyResetAuthorization:
		return false
	var ticket: GFStorageFamilyResetAuthorization = authorization
	return ticket.is_available() and _storage.validate_family_reset_authorization_for_framework(key, ticket)


## 仅在原观察仍匹配时消费凭据并请求重置。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 存储标识。
## [br]
## @param authorization: 单次恢复凭据。
## [br]
## @return: 恢复操作，was_admitted() 表示是否真正消费凭据。
func recover(key: String, authorization: RefCounted) -> GFSavePersistenceOperation:
	if _storage == null or not authorization is GFStorageFamilyResetAuthorization:
		return null
	var ticket: GFStorageFamilyResetAuthorization = authorization
	if not ticket.is_available():
		return null
	var source: GFStorageAsyncOperation = _storage.reset_file_family_request_async(key, ticket)
	return _observe(
		source,
		ticket.is_claimed()
	)


# --- 私有/辅助方法 ---

## 用原传输所有权重试同一个文件目标。
## [br]
## @api private
func _submit_file_write(key: String, transfer: GFStoragePayloadTransfer) -> GFSavePersistenceOperation:
	return _observe(_storage.save_payload_request_async(key, transfer))


## 同步收取已完成结果，或一次订阅物理完成信号。
## [br]
## @api private
static func _observe(source: GFStorageAsyncOperation, admitted: bool = true) -> GFSavePersistenceOperation:
	if source == null:
		return null
	return _FILE_OPERATION.new(source, admitted)
