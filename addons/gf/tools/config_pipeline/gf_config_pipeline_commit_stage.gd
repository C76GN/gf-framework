## GFConfigPipelineCommitStage: Config Pipeline 的文件提交事务阶段。
##
## 将 Config Pipeline 的 ResourceSaver 等专用写入器接到框架级
## GFArtifactWriteTransaction。该阶段不复制事务实现、不解释产物内容，
## 也不决定输出路径策略。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 9.0.0
class_name GFConfigPipelineCommitStage
extends RefCounted


# --- 常量 ---

## 同一制作宿主保留未终结的配置文件事务。
## [br]
## @api private
const _RECOVERY = preload("gf_config_export_recovery.gd")

## Commit 阶段的稳定实现标识。
## [br]
## @api public
## [br]
## @since 9.0.0
const STAGE_ID: String = "gf.config.commit.filesystem"

## Commit 阶段的实现版本；改变事务或回滚语义时递增。
## [br]
## @api public
## [br]
## @since 9.0.0
const IMPLEMENTATION_VERSION: int = 4

## artifact write transaction 报告的格式标识。
## [br]
## @api private
## [br]
const _TRANSACTION_FORMAT: String = "gf.artifact_write.transaction"

## artifact write transaction 当前报告版本。
## [br]
## @api private
## [br]
const _TRANSACTION_VERSION: int = 1

## 执行多文件产物事务写入的内部脚本。
## [br]
## @api private
## [br]
const _GF_ARTIFACT_WRITE_TRANSACTION_SCRIPT = preload("res://addons/gf/kernel/core/gf_artifact_write_transaction.gd")

## 沿用配置产物路径域与框架源保护。
## [br]
## @api private
const _OUTPUT_PATH_POLICY_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_output_path_policy.gd")


# --- 公共方法 ---

## 检查最终产物路径，全程不创建文件。使用不同路径规则的提交阶段需同步覆盖此方法。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param paths: 本次事务的规范化路径集合。
## [br]
## @param options: 即将传给 begin 的事务选项。
## [br]
## @schema options: Dictionary，包含 allowed_roots 和可选 metadata。
## [br]
## @return: 首个不符合事务路径规则的原因，通过时为空。
func get_path_error(paths: PackedStringArray, options: Dictionary) -> String:
	for path: String in paths:
		var issue: String = _GF_ARTIFACT_WRITE_TRANSACTION_SCRIPT._get_target_path_error(path, options)
		if not issue.is_empty():
			return issue
	return ""


## 捕获待写入路径的事务前状态。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param paths: 本次事务可能创建或覆盖的完整路径集合。
## [br]
## @param options: 框架级事务预算与允许根选项。
## [br]
## @return: 只能原样交给 complete() 或 rollback() 的 GFArtifactWriteTransaction 事务。
## [br]
## @schema options: Dictionary，必须包含非空 allowed_roots；可包含 max_file_count、max_backup_bytes 和 metadata。
## [br]
## @schema return: closed Dictionary，符合 gf.artifact_write.transaction@1，仅包含 ok、format、format_version、state、transaction_id、transaction_token、entry_count、backup_bytes、issues、recovery_required、recovery_action、recovery_transaction 和 metadata；事务身份及 recovery_transaction 均为不可改写的 opaque handle，不暴露目标或 sidecar 路径。失败且 recovery_required=true 时，按 recovery_action 终结 recovery_transaction。
func begin(paths: PackedStringArray, options: Dictionary = {}) -> Dictionary:
	return _GF_ARTIFACT_WRITE_TRANSACTION_SCRIPT.begin(paths, options)


## 逆序恢复事务前状态；已存在文件恢复快照，事务中新建文件被删除。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param transaction: begin() 返回且仍处于 open 状态的原始事务字典。
## [br]
## @schema transaction: Dictionary，符合 gf.artifact_write.transaction@1。
## [br]
## @return: 回滚结果。
## [br]
## @schema return: Dictionary，包含 ok、status、restored_paths、failed_paths、issues、recovery_required、recovery_action 和 recovery_transaction。
func rollback(transaction: Dictionary) -> Dictionary:
	var report: Dictionary = _GF_ARTIFACT_WRITE_TRANSACTION_SCRIPT.rollback(transaction)
	_RECOVERY.update_recovery(
		self,
		transaction,
		report
	)
	return report


## 完成事务并删除全部回滚快照。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param transaction: begin() 返回且仍处于 open 状态的原始事务字典。
## [br]
## @schema transaction: Dictionary，符合 gf.artifact_write.transaction@1。
## [br]
## @return: 提交完成结果。
## [br]
## @schema return: Dictionary，包含 ok、status、restored_paths、failed_paths、issues、recovery_required、recovery_action 和 recovery_transaction。
func complete(transaction: Dictionary) -> Dictionary:
	var report: Dictionary = _GF_ARTIFACT_WRITE_TRANSACTION_SCRIPT.complete(transaction)
	_RECOVERY.update_recovery(
		self,
		transaction,
		report
	)
	return report


## 返回阶段实现的稳定描述，用于流水线诊断和编译指纹。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 阶段描述。
## [br]
## @schema return: Dictionary，包含 stage_id、implementation_version、implementation_dependencies、input_contract 和 output_contract。
func get_stage_descriptor() -> Dictionary:
	return {
		"stage_id": STAGE_ID,
		"implementation_version": IMPLEMENTATION_VERSION,
		"implementation_dependencies": [
			"res://addons/gf/kernel/core/gf_artifact_write_transaction.gd",
			"res://addons/gf/kernel/core/gf_file_operations.gd",
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_output_path_policy.gd",
		],
		"input_contract": "PackedStringArray",
		"output_contract": "%s@%d"
		% [_TRANSACTION_FORMAT, _TRANSACTION_VERSION],
	}


# --- 私有/辅助方法 ---

## 摘要绑定实际读取或写入的字节，避免另一次读取形成不同收据。
## [br]
## @api private
static func _digest_bytes(bytes: PackedByteArray) -> String:
	var hashing: HashingContext = HashingContext.new()
	if hashing.start(HashingContext.HASH_SHA256) != OK or hashing.update(bytes) != OK:
		return ""
	return hashing.finish().hex_encode()
