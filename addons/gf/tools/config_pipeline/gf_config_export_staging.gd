# 仅限制作进程。暂存文件和最终目标通过字节摘要配对。
extends RefCounted


# --- 常量 ---

## 直接保存和后台导出共用的资源身份检查。
## [br]
## @api private
const _DATABASE_UID = preload("gf_config_resource_uid.gd")


# --- 公共变量 ---

## 各个已完成目标的文件凭据。
## [br]
## @api framework_internal
## [br]
## @schema groups: Array[Dictionary]；每项含 id、files（最终路径到 SHA-256）、inputs 、compiler_files 和 commit_script。
var groups: Array[Dictionary] = []


# --- 私有变量 ---

## 本次编辑器作业的私有目录。
## [br]
## @api private
var _directory: String

## 由工作进程一次性读取的最终资源 UID 计划。
## [br]
## @api private
var _resource_uids: Dictionary = {}


# --- Godot 生命周期方法 ---

func _init(job_directory: String) -> void:
	_directory = job_directory


# --- 框架内部方法 ---

## 为最终路径派生唯一暂存文件，保留基本名及扩展名。
## [br]
## @api framework_internal
## [br]
## @param destination: 规范化的交付路径。
## [br]
## @return: 当前作业中的文件路径。
func file_for(destination: String) -> String:
	if destination.is_empty():
		return ""
	return _directory.path_join("files").path_join(destination.sha256_text()).path_join(destination.get_file())


## 为全新的暂存文件复制生成选项。最终文件的读取基线只在最终路径上验证。
## [br]
## @api framework_internal
## [br]
## @param destination: 已准入的最终文件，用于定位作业私有目录。
## [br]
## @param options: 针对最终文件准备的写入器选项。
## [br]
## @schema options: 保留编码、生成器、格式和预算等设置。
## [br]
## @return: 写入对应暂存文件时使用的独立选项。
## [br]
## @schema return: allowed_roots 仅含此产物的暂存目录，不含 expected_previous_sha256。
func write_options(destination: String, options: Dictionary) -> Dictionary:
	var staged: Dictionary = options.duplicate(true)
	staged["allowed_roots"] = PackedStringArray([file_for(destination).get_base_dir()])
	var _removed: bool = staged.erase("expected_previous_sha256")
	return staged


## 读取作业启动前写入的资源 UID，供所有目标共用。
## [br]
## @api framework_internal
## [br]
## @return: 计划可用或本次没有资源 UID 时返回 true。
func read_resource_uids() -> bool:
	var plan: String = _directory.path_join("resource-uids.json")
	if not FileAccess.file_exists(plan):
		return true
	var report: Dictionary = GFJsonDocumentReader.read_file(plan, GFJsonDocumentReader.Root.OBJECT)
	if not GFVariantData.get_option_bool(report, "ok"):
		return false
	_resource_uids = GFVariantData.get_option_dictionary(report, "data")
	return true


## 在保存数据库后应用宿主为最终路径确定的 UID。Godot 的 UID 写入器需要物理路径来替换临时文件。
## [br]
## @api framework_internal
## [br]
## @param destination: 数据库最终交付路径。
## [br]
## @return: 不需要 UID 或 UID 写入成功时返回 OK。
func bind_resource_uid(destination: String) -> Error:
	if not _resource_uids.has(destination):
		return OK
	var uid: int = ResourceUID.text_to_id(GFVariantData.get_option_string(_resource_uids, destination))
	return _DATABASE_UID.bind(
		file_for(destination),
		uid
	)


## 记录本次生成的字节、输入摘要和实际提交阶段。事务句柄从不跨进程。
## [br]
## @api framework_internal
## [br]
## @param target: 目标 ID。
## [br]
## @param paths: 生成的最终路径。
## [br]
## @param digest: 已验证的作者输入摘要。
## [br]
## @param stage: 项目选择的提交阶段。
## [br]
## @param compiler_files: 生成时核验的实现及依赖文件摘要。
## [br]
## @schema compiler_files: Dictionary，文件 URI 映射到 SHA-256 或缺失标记。
## [br]
## @return: 仅在所有文件均有可读摘要时成功。
func record_target(
	target: String,
	paths: PackedStringArray,
	digest: String,
	stage: GFConfigPipelineCommitStage,
	compiler_files: Dictionary
) -> bool:
	var files: Dictionary = {}
	for path: String in paths:
		var hash_value: String = FileAccess.get_sha256(file_for(path))
		if hash_value.is_empty():
			return false
		files[path] = hash_value
	var implementation: Script = stage.get_script()
	groups.append(
		{
			"id": target,
			"files": files,
			"inputs": digest,
			"commit_script": implementation.resource_path,
			"compiler_files": compiler_files,
		}
	)
	return true
