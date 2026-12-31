# 仅限制作进程。暂存文件和最终目标通过字节摘要配对。
extends RefCounted


# --- 常量 ---

## 运行期标志使用可容纳异构字段的外层选项。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")

## 直接保存和后台导出共用的资源身份检查。
## [br]
## @api private
const _DATABASE_UID = preload("gf_config_resource_uid.gd")


# --- 公共变量 ---

## 各个已完成目标的文件凭据。
## [br]
## @api framework_internal
## [br]
## @schema groups: Array[Dictionary]；每项含 id、artifacts、options_digest、files（最终路径到 SHA-256）、inputs 、compiler_files 和 commit_script。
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

## 只有工作进程的暂存上下文可以写入进度，路径和作业身份不经过业务选项。
## [br]
## @api framework_internal
## [br]
## @param table: 正在编译的表。
## [br]
## @param completed: 已完成的表数。
## [br]
## @param total: 本次构建的表数。
func report_progress(
	table: StringName,
	completed: int,
	total: int
) -> void:
	var file: FileAccess = FileAccess.open(
		_directory.path_join("progress.json"),
		FileAccess.WRITE
	)
	if file == null:
		return
	var _stored: bool = file.store_string(
		JSON.stringify(
			{
				"stage": "compile",
				"job_id": _directory.get_file(),
				"table": table,
				"completed": completed,
				"total": total,
			}
		)
	)
	file.close()


## 查询宿主写给当前作业的取消请求。
## [br]
## @api framework_internal
## [br]
## @return: 存在取消标记时返回 true。
func is_cancelled() -> bool:
	return FileAccess.file_exists(_directory.path_join("cancel"))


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
	# 只替换文件系统约束。业务参数已经属于本次执行，与同步写入传递同一份图。
	var staged: Dictionary = _FIELDS.envelope(options)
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
## @param plan: 本次执行的有效目标计划。
## [br]
## @schema plan: target、artifacts 与 compiler。
## [br]
## @param digest: 已验证的作者输入摘要。
## [br]
## @param commit_entry: 工作进程核实的提交阶段入口，包含宿主文件和内部类路径。
## [br]
## @param compiler_files: 生成时核验的实现及依赖文件摘要。
## [br]
## @schema compiler_files: Dictionary，文件 URI 映射到 SHA-256 或缺失标记。
## [br]
## @return: 仅在所有文件均有可读摘要时成功。
func record_target(
	plan: Dictionary,
	digest: String,
	commit_entry: String,
	compiler_files: Dictionary
) -> bool:
	var target: GFConfigPipelineConsumerTarget = plan.target
	var compiler: GFConfigPipelineArtifactManifest = plan.compiler
	var artifacts: Dictionary = plan.artifacts
	if compiler._settings_digest.is_empty():
		return false
	var files: Dictionary = {}
	for path: String in artifacts.values():
		var hash_value: String = FileAccess.get_sha256(file_for(path))
		if hash_value.is_empty():
			return false
		files[path] = hash_value
	groups.append(
		{
			"id": String(target.target_id) if target != null else "",
			"artifacts": artifacts.duplicate(),
			"options_digest": compiler._settings_digest,
			"files": files,
			"inputs": digest,
			"commit_script": commit_entry,
			"compiler_files": compiler_files,
		}
	)
	return true


## 宿主核对执行方交回的产物角色和计划摘要。写清单时再将清单中的选项及文件摘要与同一计划绑定。
## [br]
## @api framework_internal
## [br]
## @param group: 作业交接的目标凭据。
## [br]
## @schema group: record_target 写入的 groups 单项。
## [br]
## @param artifacts: 宿主按声明授权的落盘路径。
## [br]
## @schema artifacts: output_path、可选 access_output_path 和 manifest_path。
## [br]
## @return: 所有已声明角色与执行结果相符时返回 true。
func matches_plan(group: Dictionary, artifacts: Dictionary) -> bool:
	var digest: String = GFVariantData.get_option_string(group, "options_digest")
	if (
		digest.length() != 64
		or not digest.is_valid_hex_number(false)
		or group.get("artifacts") != artifacts
	):
		return false
	if not artifacts.has("manifest_path"):
		return true
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var loaded: Dictionary = helper.load_manifest(file_for(GFVariantData.get_option_string(artifacts, "manifest_path")))
	var manifest: Dictionary = GFVariantData.get_option_dictionary(loaded, "manifest")
	if not GFVariantData.get_option_bool(loaded, "success") or manifest.get("options_digest") != digest:
		return false
	var files: Dictionary = GFVariantData.get_option_dictionary(group, "files")
	var roles: Dictionary = { "database": artifacts.output_path }
	if artifacts.has("access_output_path"):
		roles["access"] = artifacts.access_output_path
	for item: Variant in GFVariantData.get_option_array(manifest, "output_entries"):
		var entry: Dictionary = GFVariantData.as_dictionary(item)
		var kind: String = GFVariantData.get_option_string(entry, "kind")
		var path: String = GFVariantData.get_option_string(entry, "path")
		if (
			not roles.has(kind)
			or roles[kind] != path
			or files.get(path) != entry.get("sha256")
		):
			return false
		var _removed: bool = roles.erase(kind)
	return roles.is_empty()
