@tool
# 一次导出共用一份读写声明。单任务、跨任务与后台交付使用相同的目录及依赖边界。
extends RefCounted


# --- 私有常量 ---

## 输入、输出及编译依赖共用一组目录约束。
## [br]
## @api private
const _DIRECTORIES = preload("gf_config_export_directories.gd")

## 与单任务导出共用产物冲突规则。
## [br]
## @api private
const _PATHS = preload("gf_config_export_paths.gd")


# --- 公开变量 ---

## 当前任务在批次内的序号。预检与交付均由同一调度器指定。
## [br]
## @api framework_internal
var task_index: int = 0


# --- 私有变量 ---

## 批次内所有任务的作者输入和生成目录。
## [br]
## @api private
var _directories: _DIRECTORIES = _DIRECTORIES.new()

## 各任务唯一获准的输出目录。不能借用批次中另一任务的权限。
## [br]
## @api private
var _roots: Dictionary[int, String] = {}

## 任务选择前保留全部声明。登记未选目标不执行其构建、生成或提交阶段。
## [br]
## @api private
var _declared: Dictionary[int, Dictionary] = {}

## 本次实际交付的路径所属任务、目标和角色，供封口前复核文件别名。
## [br]
## @api private
var _owners: Dictionary[String, Array] = {}

## 批次内独占的文件路径。
## [br]
## @api private
var _destinations: Array[String] = []

## 生成器声明的全局类名到产物路径。
## [br]
## @api private
var _symbols: Dictionary = {}

## 按数据库路径记录独占该路径的任务、消费目标和编译器指纹。
## [br]
## @api private
var _targets: Dictionary = {}


# --- 框架内部方法 ---

## 注册当前和磁盘声明。任意目录和文件的冲突都在本次导出首次写入前拒绝。
## [br]
## @api framework_internal
## [br]
## @param profile: 本次导出的任务。
## [br]
## @param capture: 已通过摘要预算检查的输入凭据。
## [br]
## @schema capture: Dictionary，包含 success、files 和 directory_declaration。
## [br]
## @return: 冲突路径，成功时为空。
func admit(profile: GFConfigPipelineProfile, capture: Dictionary) -> String:
	var outputs: Array[Dictionary] = []
	var conflict: String = _directories.admit(
		profile,
		capture,
		outputs
	)
	if not conflict.is_empty():
		return conflict
	var root: String = _DIRECTORIES.captured_root(capture)
	if root.is_empty():
		return "generated_root"
	if _roots.has(task_index) and not accepts_root(root):
		return "generated_root"
	if not _declared.has(task_index):
		var declared: Dictionary = {}
		for output: Dictionary in outputs:
			for role: String in ["output_path", "access_output_path"]:
				var path: String = _PATHS.reserved_path(GFVariantData.get_option_string(output, role))
				if path.is_empty():
					continue
				var identity: Array = [
					task_index,
					GFVariantData.get_option_string_name(output, "target_id"),
					role,
				]
				if declared.has(path) and declared[path] != identity:
					return path
				declared[path] = identity
		_declared[task_index] = declared
	_roots[task_index] = root
	return ""


## 检查目标解析后的规范根是否由当前任务的声明授权。
## [br]
## @api framework_internal
## [br]
## @param root: 输出计划实际使用的生成目录。
## [br]
## @return: 只有已登记且一致的根返回 true。
func accepts_root(root: String) -> bool:
	return not root.is_empty() and _roots.get(task_index) == root


## 将实际启用的编译器及其模板视为只读输入。后台宿主对工作进程返回的同一份凭据复核。
## [br]
## @api framework_internal
## [br]
## @param files: 本目标实际使用的编译依赖。
## [br]
## @schema files: Dictionary，路径映射到内容摘要或缺失标记。
## [br]
## @return: 错误说明，成功时为空。
func admit_compiler(files: Dictionary) -> String:
	var conflict: String = _directories.admit_dependencies(PackedStringArray(files.keys()))
	if not conflict.is_empty():
		return "compiler_dependency_in_generated_root: " + conflict
	return ""


## 写入前登记每个目标的路径、类名及实现依赖。跨任务预检后只允许交付匹配原凭据的目标。
## [br]
## @api framework_internal
## [br]
## @param plan: 已由任务实例解析并固定编译器的目标计划。
## [br]
## @schema plan: Dictionary，包含 target、generated_root、output_path、artifacts、paths、global_classes、compiler。
## [br]
## @return: 错误说明，成功时为空。
func check_target(plan: Dictionary) -> String:
	if not accepts_root(GFVariantData.get_option_string(plan, "generated_root")):
		return "unapproved_generated_root"
	var path: String = plan.output_path
	var compiler: GFConfigPipelineArtifactManifest = plan.compiler
	var paths: PackedStringArray = plan.paths
	var names: PackedStringArray = plan.global_classes
	var target: GFConfigPipelineConsumerTarget = plan.get("target")
	var target_id: StringName = target.target_id if target != null else &""
	var artifacts: Dictionary = plan.artifacts
	var contract: Array = [
		task_index,
		target_id,
		artifacts,
		paths,
		names,
		compiler._compiled_fingerprint,
		compiler._compiled_files,
	]
	if _targets.is_read_only():
		if not _targets.has(path) or _targets[path] != contract:
			return "export_plan_changed_during_batch: " + path
		return ""
	for destination: String in paths:
		if not _PATHS.reserve(_destinations, destination):
			return "duplicate_export_destination"
	for symbol: String in names:
		if _symbols.has(symbol):
			return (
				"duplicate_access_class_name: %s (%s, %s)"
				% [
					symbol,
					_symbols[symbol],
					path,
				]
			)
		_symbols[symbol] = path
	_targets[path] = contract.duplicate(true)
	var conflict: String = admit_destinations(
		GFVariantData.get_option_string(plan, "generated_root"),
		target_id,
		artifacts
	)
	if not conflict.is_empty():
		return conflict
	return admit_compiler(compiler._compiled_files)


## 记录当前任务授权范围内要替换的具体文件。
## [br]
## @api framework_internal
## [br]
## @param root: 已批准的生成根。
## [br]
## @param target_id: 本次实际选择的目标。
## [br]
## @param artifacts: 本目标的产物角色与最终规范路径。
## [br]
## @schema artifacts: Dictionary with output_path and optional access_output_path and manifest_path.
## [br]
## @return: 冲突说明，成功时为空。
func admit_destinations(
	root: String,
	target_id: StringName,
	artifacts: Dictionary
) -> String:
	if not accepts_root(root):
		return "unapproved_generated_root"
	var parents: Dictionary = {}
	for role: String in artifacts:
		var path: String = artifacts[role]
		var identity: Array = [
			task_index,
			target_id,
			role,
		]
		if _owners.has(path) or not _owns_path(
			path,
			identity,
			parents
		):
			return "duplicate_export_destination"
		_owners[path] = identity
	var conflict: String = _directories.admit_destinations(
		root,
		PackedStringArray(artifacts.values())
	)
	return "" if conflict.is_empty() else "export_destination_conflict: " + conflict


## 发布前从磁盘重新验证目录和交付文件的物理隔离。
## [br]
## @api framework_internal
## [br]
## @param paths: 当前交付的全部文件，省略时复核整批声明。
## [br]
## @return: 冲突说明，成功时为空。
func recheck(paths: PackedStringArray = []) -> String:
	var selected: PackedStringArray = PackedStringArray(_owners.keys()) if paths.is_empty() else paths
	var parents: Dictionary = {}
	for path: String in selected:
		if not _owners.has(path) or not _owns_path(
			path,
			_owners[path],
			parents
		):
			return "duplicate_export_destination"
	var conflict: String = _directories.recheck(paths)
	return "" if conflict.is_empty() else "export_path_identity_changed: " + conflict


## 所有预检通过后关闭登记，后续交付只能复核。
## [br]
## @api framework_internal
func seal() -> void:
	_targets.make_read_only()


# --- 私有/辅助方法 ---

## 选中目标只能重建自身同一角色的产物。其他目标、角色及任务的声明继续生效。
## [br]
## @api private
func _owns_path(
	path: String,
	identity: Array,
	parents: Dictionary
) -> bool:
	for declarations: Dictionary in _declared.values():
		for other: String in declarations:
			if declarations[other] == identity:
				continue
			if not _directories.separate_files(
				path,
				other,
				parents
			):
				return false
	return true
