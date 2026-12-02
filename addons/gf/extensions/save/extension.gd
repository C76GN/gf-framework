# GF Save 扩展安装器。
extends GFInstaller


# --- 常量 ---

## Save 图谱工具脚本资源。
## [br]
## @api private
## [br]
const _GF_SAVE_GRAPH_UTILITY_SCRIPT = preload("res://addons/gf/extensions/save/graph/gf_save_graph_utility.gd")

## Save profile 读写工具脚本资源。
## [br]
## @api private
## [br]
const _GF_SAVE_PROFILE_UTILITY_SCRIPT = preload("res://addons/gf/extensions/save/profile/gf_save_profile_utility.gd")

## 协调 profile 事务的运行时服务脚本资源。
## [br]
## @api private
## [br]
const _GF_SAVE_PROFILE_TRANSACTION_COORDINATOR_SCRIPT = preload("res://addons/gf/extensions/save/profile/gf_save_profile_transaction_coordinator.gd")

## 存储工具脚本资源。
## [br]
## @api private
## [br]
const _GF_STORAGE_UTILITY_SCRIPT = preload("res://addons/gf/standard/utilities/storage/gf_storage_utility.gd")


# --- 框架内部方法 ---

## 注册 Save 扩展的运行时服务。
## [br]
## @api framework_internal
## [br]
## @param architecture: 要装配的架构实例。
## [br]
## @param _scope: 本轮安装的取消作用域。
func install(architecture: GFArchitecture, _scope: GFAsyncScope) -> void:
	if architecture == null:
		return
	if architecture.get_local_utility(_GF_STORAGE_UTILITY_SCRIPT) == null:
		var registered_storage: bool = await (architecture.register_utility_instance(_GF_STORAGE_UTILITY_SCRIPT.new()))
		if not registered_storage:
			push_error("[GFSaveExtension][save_extension.storage_registration_failed] GFStorageUtility registration failed.")
	if architecture.get_local_utility(GFSaveProfileStore) == null:
		var registered_store: bool = await architecture.register_utility_instance_as(
			GFFileSaveProfileStore.new(),
			GFSaveProfileStore
		)
		if not registered_store:
			push_error("[GFSaveExtension][save_extension.store_registration_failed] Profile store registration failed.")
			return
	if architecture.get_local_utility(_GF_SAVE_GRAPH_UTILITY_SCRIPT) == null:
		var registered_save_graph: bool = await (architecture.register_utility_instance(_GF_SAVE_GRAPH_UTILITY_SCRIPT.new()))
		if not registered_save_graph:
			push_error("[GFSaveExtension][save_extension.graph_registration_failed] GFSaveGraphUtility registration failed.")
	if architecture.get_local_utility(_GF_SAVE_PROFILE_UTILITY_SCRIPT) == null:
		var registered_save_profile: bool = await (architecture.register_utility_instance(_GF_SAVE_PROFILE_UTILITY_SCRIPT.new()))
		if not registered_save_profile:
			push_error("[GFSaveExtension][save_extension.profile_registration_failed] GFSaveProfileUtility registration failed.")
	if ((architecture.get_local_utility(_GF_SAVE_PROFILE_TRANSACTION_COORDINATOR_SCRIPT)) == null):
		var registered_profile_transactions: bool = (await (architecture.register_utility_instance(_GF_SAVE_PROFILE_TRANSACTION_COORDINATOR_SCRIPT.new())))
		if not registered_profile_transactions:
			push_error("[GFSaveExtension][save_extension.coordinator_registration_failed] GFSaveProfileTransactionCoordinator registration failed.")
