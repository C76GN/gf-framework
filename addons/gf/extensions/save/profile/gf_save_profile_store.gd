## Profile 持久化端口，由 Save 安装器或项目注册具体实现。请求标识在同一后端会话内唯一。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since unreleased
class_name GFSaveProfileStore
extends GFUtility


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
	return key if key == key.strip_edges() else ""


## 接收一份写入材料的独占所有权，重试时保持同一正文。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _key: 已规范化的存储标识。
## [br]
## @param _document: 已完成准备、交给后端的文档。
## [br]
## @return: 可重试的写入材料。
## [br]
## @schema _document: GFSaveDocument.to_dict() 的序列化数据。
func prepare_write(_key: String, _document: Dictionary) -> GFSaveProfileWrite:
	return null


## 请求读取指定 Profile 的当前内容。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _key: 已规范化的存储标识。
## [br]
## @return: 后端读取操作。
func read_profile(_key: String) -> GFSavePersistenceOperation:
	return null


## 根据特定读取观察签发一次恢复凭据。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _key: 存储标识。
## [br]
## @param _observed: 调用方实际收到的损坏观察。
## [br]
## @return: 与后端、目标和观察版本绑定的凭据，不支持恢复时为空。
func authorize_recovery(_key: String, _observed: GFSaveStoreRead) -> RefCounted:
	return null


## 在执行恢复前重新核对凭据与当前持久化状态。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _key: 存储标识。
## [br]
## @param _authorization: 先前签发的凭据。
## [br]
## @return: 观察仍有效且凭据未消费时为 true。
func can_recover(_key: String, _authorization: RefCounted) -> bool:
	return false


## 仅在原观察仍匹配时消费凭据并请求重置。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _key: 存储标识。
## [br]
## @param _authorization: 单次恢复凭据。
## [br]
## @return: 恢复操作，was_admitted() 表示是否真正消费凭据。
func recover(_key: String, _authorization: RefCounted) -> GFSavePersistenceOperation:
	return null
