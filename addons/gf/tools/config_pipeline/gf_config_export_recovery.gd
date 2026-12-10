@tool
# 制作宿主内的导出恢复记录。事务保留实际提交阶段和涉及的物理路径。
extends RefCounted


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _CONFIG_EXPORT_RECOVERY_UNIT: Array[StringName] = []


# --- 私有变量 ---

## 同一制作宿主中未终结的文件事务。关闭页面不会放开与之冲突的路径。
## [br]
## @api private
static var _pending: Dictionary = {}


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_CONFIG_EXPORT_RECOVERY_UNIT")


# --- 框架内部方法 ---

## 查找与待恢复事务相同或有父子关系的目的地。
## [br]
## @api framework_internal
## [br]
## @param paths: 本次计划写入的路径。
## [br]
## @return 跨会话保留的原始事务，空表示可以写入。
## [br]
## @schema return: Dictionary，冲突时包含 owner、report 和 scan_after_recovery。
static func find(paths: PackedStringArray) -> Dictionary:
	if _pending.is_empty():
		return {}
	for path: String in paths:
		if path.is_empty():
			continue
		var key: String = _identity(path)
		for held: String in _pending:
			if (
				held == key
				or held.begins_with(key + "/")
				or key.begins_with(held + "/")
			):
				return _pending[held]
	return {}


## 按预计写入范围生成可交给另一会话的恢复报告。每份报告独立于宿主登记。
## [br]
## @api framework_internal
## [br]
## @param paths: 请求写入的完整路径。
## [br]
## @return 可传入 recover_export() 的冲突报告。
## [br]
## @schema return: Dictionary，空表示可用，冲突含 error、error_code、transaction_result、recovery_required、recovery_action、recovery_transaction。
static func conflict(paths: PackedStringArray) -> Dictionary:
	var held: Dictionary = find(paths)
	if held.is_empty():
		return {}
	var receipt: Dictionary = GFVariantData.get_option_dictionary(held, "report").duplicate(true)
	return {
		"success": false,
		"error": "export_recovery_required",
		"error_code": ERR_BUSY,
		"transaction_result": receipt,
		"recovery_required": true,
		"recovery_action": receipt.recovery_action,
		"recovery_transaction": receipt.recovery_transaction,
	}


## 对即将执行的单文件写入同时核对路径策略与恢复占用。只读预检保持可用。
## [br]
## @api framework_internal
## [br]
## @param path: 待写入的配置产物。
## [br]
## @param options: 写入与路径选项。
## [br]
## @schema options: Dictionary，接受 dry_run 和常规输出路径选项。
## [br]
## @param label: 用于诊断的产物标签。
## [br]
## @return 路径检查结果。
## [br]
## @schema return: Dictionary，包含 success、path、error 和 error_code。
static func resolve_write_path(
	path: String,
	options: Dictionary,
	label: String
) -> Dictionary:
	var result: Dictionary = preload("gf_config_pipeline_output_path_policy.gd").resolve_output_path(
		path,
		options,
		label
	)
	if (
		GFVariantData.get_option_bool(result, "success")
		and not GFVariantData.get_option_bool(options, "dry_run")
		and not find([GFVariantData.get_option_string(result, "path")]).is_empty()
	):
		result["success"] = false
		result["error_code"] = ERR_BUSY
		result["error"] = "export_recovery_required"
	return result


## 将要求重试的终态绑定到事务全部目标和实际执行的阶段。
## [br]
## @api framework_internal
## [br]
## @param paths: 原事务可能修改的全部目标。
## [br]
## @param owner: 负责重试的原始提交阶段。
## [br]
## @param report: 原事务的终结结果。
## [br]
## @schema report: Dictionary，包含 recovery_required、recovery_transaction 和 recovery_action。
## [br]
## @param scan: 是否在清理成功后请求编辑器扫描。
static func retain(
	paths: PackedStringArray,
	owner: RefCounted,
	report: Dictionary,
	scan: bool = false
) -> void:
	if not GFVariantData.get_option_bool(report, "recovery_required") or GFVariantData.get_option_dictionary(report, "recovery_transaction").is_empty():
		return
	var entry: Dictionary = {
		"owner": owner,
		"report": report.duplicate(true),
		"scan_after_recovery": scan,
	}
	for path: String in paths:
		_pending[_identity(path)] = entry


## 由恢复句柄找回原始提交阶段。
## [br]
## @api framework_internal
## [br]
## @param handle: 原事务的不透明句柄。
## [br]
## @schema handle: Dictionary，GFArtifactWriteTransaction 的恢复句柄。
## [br]
## @return 登记的提交阶段与最近一次恢复动作，找不到时为空。
## [br]
## @schema return: Dictionary，已登记时包含 owner、report 和 scan_after_recovery。
static func transaction_for(handle: Dictionary) -> Dictionary:
	for entry: Dictionary in _pending.values():
		var report: Dictionary = entry.report
		if GFVariantData.get_option_dictionary(report, "recovery_transaction") == handle:
			return entry
	return {}


## 更新一次恢复对应的全部路径登记，完成后立即释放。
## [br]
## @api framework_internal
## [br]
## @param owner: 实际执行恢复的提交阶段。
## [br]
## @param handle: 重试之前的原事务句柄。
## [br]
## @schema handle: GFArtifactWriteTransaction 的恢复句柄。
## [br]
## @param outcome: 同一拥有者执行重试的结果。
## [br]
## @schema outcome: ok、recovery_required 及恢复动作。
static func update_recovery(
	owner: RefCounted,
	handle: Dictionary,
	outcome: Dictionary
) -> void:
	var held: Dictionary = transaction_for(handle)
	if (
		held.is_empty()
		or held.owner != owner
		or GFVariantData.get_option_bool(held, "retrying")
	):
		return
	if not GFVariantData.get_option_bool(outcome, "ok"):
		if GFVariantData.get_option_bool(outcome, "recovery_required"):
			held.report = outcome.duplicate(true)
		return
	for path: String in _pending.keys():
		if is_same(
			_pending[path],
			held
		):
			var _removed: bool = _pending.erase(path)
	if GFVariantData.get_option_bool(held, "scan_after_recovery"):
		preload("gf_config_resource_scan.gd").request()


# --- 私有/辅助方法 ---

## 统一物理文件身份，与多目标输出的冲突判断一致。
## [br]
## @api private
static func _identity(path: String) -> String:
	return ProjectSettings.globalize_path(path.strip_edges().replace("\\", "/")).simplify_path().to_lower()
