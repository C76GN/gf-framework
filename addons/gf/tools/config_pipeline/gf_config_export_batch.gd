@tool
# 每次批量导出独立创建。只保留实际启用的目标声明，不持有编译器或数据库。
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
var task_index: int = -1


# --- 私有变量 ---

## 批次内所有任务的作者输入和生成目录。
## [br]
## @api private
var _directories: _DIRECTORIES = _DIRECTORIES.new()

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

## 注册当前和磁盘声明，必须先收齐所有任务再预检目标。
## [br]
## @api framework_internal
## [br]
## @param profile: 本次导出的任务。
## [br]
## @param capture: 已通过摘要预算检查的输入凭据。
## [br]
## @schema capture: Dictionary，包含 success 和 files。
## [br]
## @return: 冲突路径，成功时为空。
func admit(profile: GFConfigPipelineProfile, capture: Dictionary) -> String:
	return _directories.admit(profile, capture)


## 预检登记每个目标的路径、类名及实现依赖。正式导出重新取证后只允许匹配已有声明。
## [br]
## @api framework_internal
## [br]
## @param plan: 已由任务实例解析并固定编译器的目标计划。
## [br]
## @schema plan: Dictionary，包含 target、output_path、paths、global_classes、compiler。
## [br]
## @return: 错误说明，成功时为空。
func check_target(plan: Dictionary) -> String:
	var path: String = plan.output_path
	var compiler: GFConfigPipelineArtifactManifest = plan.compiler
	var paths: PackedStringArray = plan.paths
	var names: PackedStringArray = plan.global_classes
	var target: GFConfigPipelineConsumerTarget = plan.get("target")
	var contract: Array = [
		task_index,
		target.target_id if target != null else &"",
		paths,
		names,
		compiler._compiled_fingerprint,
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
	var conflict: String = _directories.admit_dependencies(PackedStringArray(compiler._compiler_files().keys()))
	if not conflict.is_empty():
		return "compiler_dependency_in_generated_root: " + conflict
	_targets[path] = contract.duplicate(true)
	return ""


## 所有预检通过后关闭登记，后续交付只能复核。
## [br]
## @api framework_internal
func seal() -> void:
	_targets.make_read_only()
