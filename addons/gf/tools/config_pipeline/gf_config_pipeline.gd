## GFConfigPipeline: 配置导表工具的资源构建入口。
##
## 负责把 CSV / JSON / ConfigFile / XLSX 文件来源构建为 GFConfigTableResource 与 GFConfigDatabaseResource。
## 该工具只处理通用导入、校验、索引重建和 Resource 保存，不绑定任何项目业务表或发布流程。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 5.2.0
class_name GFConfigPipeline
extends RefCounted


# --- 常量 ---

## 各阶段只合成自己的参数，不借用其他阶段的可变容器。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")

## 按本次任务和已保存声明隔离作者输入与生成物。
## [br]
## @api private
const _DIRECTORIES = preload("gf_config_export_directories.gd")

## 配置快照与来源核验共用同一份有界资源图。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 项目阶段的受控编译及入口解析。
## [br]
## @api private
const _LOADER = preload("gf_config_compiler_loader.gd")

## 所有自动导出的读写边界及跨任务预检凭据。
## [br]
## @api private
const _ADMISSION = preload("gf_config_export_admission.gd")

## 导出与后台交付共享的目标路径计划。
## [br]
## @api private
const _EXPORT_PATHS = preload("gf_config_export_paths.gd")

## 同一制作宿主保留未终结的配置文件事务。
## [br]
## @api private
const _RECOVERY = preload("gf_config_export_recovery.gd")

## 制作作业的独立文件交接协议。
## [br]
## @api private
const _STAGING = preload("gf_config_export_staging.gd")

## 直接保存和后台导出共用的资源身份检查。
## [br]
## @api private
const _DATABASE_UID = preload("gf_config_resource_uid.gd")

## 资源目标的表示能力和交付校验。
## [br]
## @api private
const _RESOURCE_INTEGRITY = preload("gf_config_resource_integrity.gd")

## 默认输入格式选择标记。
## [br]
## @api private
## [br]
const _FORMAT_AUTO: StringName = &"auto"

## 默认输出格式选择标记。
## [br]
## @api private
## [br]
const _OUTPUT_FORMAT_AUTO: StringName = &"auto"

## JSON 输出格式名。
## [br]
## @api private
## [br]
const _OUTPUT_FORMAT_JSON: StringName = &"json"

## Resource 输出格式名。
## [br]
## @api private
## [br]
const _OUTPUT_FORMAT_RESOURCE: StringName = &"resource"

## GF Config Pipeline 产物所有者标识。
## [br]
## @api private
## [br]
const _ARTIFACT_OWNER: String = "gf.tool.config_pipeline"

## JSON 产物中记录所有者标识的字段名。
## [br]
## @api private
## [br]
const _ARTIFACT_OWNER_FIELD: String = "artifact_owner"

## Resource 产物中记录所有者标识的 metadata 键。
## [br]
## @api private
## [br]
const _RESOURCE_ARTIFACT_OWNER_META: StringName = &"_gf_config_pipeline_artifact_owner"

## provider_accessor 允许的最大字符数。
## [br]
## @api private
## [br]
const _MAX_PROVIDER_ACCESSOR_LENGTH: int = 512

## 生成文件并建立产物报告的内部服务。
## [br]
## @api private
## [br]
const _GENERATED_ARTIFACT_REPORT_SCRIPT = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")

## 输出路径策略验证器。
## [br]
## @api private
## [br]
const _OUTPUT_PATH_POLICY_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_output_path_policy.gd")


# --- 私有变量 ---

## 独立制作进程拥有的本次暂存区；命令行与同步 API 不设置。
## [br]
## @api private
var _staging: _STAGING

## 命令报告需要规则位置时，只在校验阶段打开诊断，不将其写入项目选项。
## [br]
## @api private
var _report_rule_source: bool = false

## 只记录项目工厂选定的具体入口。父脚本不匹配子类，编译重绑时按阶段转交。
## [br]
## @api private
var _source_key_scripts: Dictionary[Script, bool] = {}

## 读取配置源并生成 reader 报告的阶段实例。
## [br]
## @api private
## [br]
var _reader_stage: GFConfigPipelineReaderStage = GFConfigPipelineReaderStage.new()

## 解码源表布局的阶段实例。
## [br]
## @api private
## [br]
var _layout_stage: GFConfigPipelineLayoutStage = GFConfigPipelineLayoutStage.new()

## 校验并编译表 IR 的阶段实例。
## [br]
## @api private
## [br]
var _validation_stage: GFConfigPipelineValidationStage = GFConfigPipelineValidationStage.new()

## 将表 IR 物化为目标资源的阶段实例。
## [br]
## @api private
## [br]
var _target_stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()

## 协调产物写入的阶段实例。
## [br]
## @api private
## [br]
var _commit_stage: GFConfigPipelineCommitStage = GFConfigPipelineCommitStage.new()

## 当前实例使用的项目代码生成器。
## [br]
## @api private
var _access_generator: GFConfigAccessGenerator = GFConfigAccessGenerator.new()

## 当前导出调用固定的生成器。嵌套导出退出时恢复外层选择。
## [br]
## @api private
var _planned_generators: Array[GFConfigAccessGenerator] = []

## 本次导出专属的内部类与宿主关联。普通构建和独立查询不保留加载状态。
## [br]
## @api private
var _loader: _LOADER

## 延迟到确实选择访问器的目标再绑定项目生成器。
## [br]
## @api private
var _generator_entry: GFConfigAccessGenerator


# --- 公共方法 ---

## 登记已改用稳定来源键的具体阶段。逐个核对项目 Reader、Layout、Validation 的选表逻辑后，在创建管线时调用。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param implementations: 已按 table_name 或显式业务键选表的实现脚本。子类单独登记，支持内部类。
## [br]
## @schema implementations: Array[Script] containing the exact implementations selected by the project.
## [br]
## @return: 当前 Pipeline，便于链式配置。
func confirm_source_keys(implementations: Array[Script]) -> GFConfigPipeline:
	for implementation: Script in implementations:
		if implementation != null:
			_source_key_scripts[implementation] = true
	return self


## 替换 Pipeline 使用的阶段实现。传入 null 的阶段保持当前实现不变。
##
## 自定义实现应继承对应内置阶段并保持其输入、输出契约；Pipeline 只负责编排，不探测项目业务类型。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param reader_stage: 可选来源读取阶段。
## [br]
## @param layout_stage: 可选布局解析阶段。
## [br]
## @param validation_stage: 可选语义校验阶段。
## [br]
## @param target_stage: 可选目标物化阶段。
## [br]
## @param commit_stage: 可选文件提交事务阶段。
## [br]
## @param access_generator: 可选的项目访问器代码生成器。
## [br]
## @return: 当前 Pipeline，便于链式配置。
func configure_stages(
	reader_stage: GFConfigPipelineReaderStage = null,
	layout_stage: GFConfigPipelineLayoutStage = null,
	validation_stage: GFConfigPipelineValidationStage = null,
	target_stage: GFConfigPipelineTargetStage = null,
	commit_stage: GFConfigPipelineCommitStage = null,
	access_generator: GFConfigAccessGenerator = null
) -> GFConfigPipeline:
	if reader_stage != null:
		_reader_stage = reader_stage
	if layout_stage != null:
		_layout_stage = layout_stage
	if validation_stage != null:
		_validation_stage = validation_stage
	if target_stage != null:
		_target_stage = target_stage
	if commit_stage != null:
		_commit_stage = commit_stage
	if access_generator != null:
		_access_generator = access_generator
	return self


## 获取当前阶段组合的稳定描述。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 按 Reader、Layout、Validation、Target、Commit 排列的阶段描述。
## [br]
## @schema return: Array[Dictionary]，每项包含 stage_id、implementation_version、implementation_path、implementation_dependencies、required_implementation_dependencies 和阶段契约字段。
func get_stage_descriptors() -> Array[Dictionary]:
	return _collect_stage_descriptors(null)


## 声明实际流水线的源码、实现变体和影响产物的实例设置，供本次交付核验。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 可追踪的实现身份。项目子类未声明时，每次重新导出。
## [br]
## @schema return: Dictionary。implementation_path 为实现所在的源码文件，implementation_variant 区分同文件实现，implementation_version 为正整数，configuration_key 稳定表示全部影响产物的设置。implementation_dependencies 列出受保护的额外文件，生成时必须存在的文件列入 required_implementation_dependencies。
func get_implementation_descriptor() -> Dictionary:
	if get_script() != GFConfigPipeline:
		return {}
	return {
		"implementation_path": "res://addons/gf/tools/config_pipeline/gf_config_pipeline.gd",
		"implementation_variant": "builtin",
		"implementation_version": 1,
		"configuration_key": "",
	}


## 从来源文件构建单表资源。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param source: 单表来源声明。
## [br]
## @param options: 可选构建选项，支持 parse_options、rebuild_indexes。
## [br]
## @schema options: Dictionary，可包含 parse_options、rebuild_indexes、work_limits 和 max_validation_cells。work_limits 使用 GFConfigWorkBudget 限额，每次顶层构建新建会话；不接受顶层 work_budget 或解析选项内预算。max_validation_cells 的 -1 只取消附加单元格限额，不取消总预算。
## [br]
## @return: 构建结果。
## [br]
## @schema return: Dictionary，包含 success、table、ir、report、source_path、format、source_receipt、error 和 budget_report；预算失败保留 error_kind，table 和 ir 均为空。
func build_table(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
	var session_options: Dictionary = _make_build_session(options)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(session_options)
	if not budget.is_ok():
		return _make_work_failure(source, budget)
	var compile_result: Dictionary = _compile_table(source, session_options)
	var result: Dictionary = _materialize_table_compile_result(compile_result, session_options)
	if GFVariantData.get_option_dictionary(result, "budget_report").is_empty():
		result["budget_report"] = budget.get_report()
	return result


## 从文本构建单表资源；向 Layout 提供原文 UTF-8 字节数，输入额度由解析阶段计量一次。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param source: 单表来源声明。
## [br]
## @param text: CSV、JSON 或 ConfigFile 文本。
## [br]
## @param options: 可选构建选项，支持 parse_options、rebuild_indexes。
## [br]
## @schema options: Dictionary，可包含 parse_options、rebuild_indexes、work_limits 和 max_validation_cells。work_limits 使用 GFConfigWorkBudget 限额，每次顶层构建新建会话；不接受顶层 work_budget 或解析选项内预算。max_validation_cells 的 -1 只取消附加单元格限额，不取消总预算。
## [br]
## @return: 构建结果。
## [br]
## @schema return: Dictionary，包含 success、table、ir、report、source_path、format、error 和 budget_report；预算失败保留 error_kind，table 和 ir 均为空。
func build_table_from_text(
	source: GFConfigPipelineTableSource,
	text: String,
	options: Dictionary = {}
) -> Dictionary:
	var session_options: Dictionary = _make_build_session(options)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(session_options)
	if not budget.is_ok():
		return _make_work_failure(source, budget)
	if source == null:
		return _make_table_failure(
			&"",
			"invalid_table_source",
			GFDiagnosticMessage.create("config_pipeline.the_table_source_declaration_is_empty", "表来源声明为空。")
		)
	var source_failure: Dictionary = _admit_source_options(source, session_options)
	if not source_failure.is_empty():
		return source_failure
	var size_bytes: int = _measure_text_input_bytes(text, budget)
	if not budget.is_ok():
		return _make_work_failure(source, budget)
	var resolved_format: StringName = source.get_resolved_format()
	var read_result: Dictionary = {
		"success": true,
		"phase": "reader",
		"source_path": source.source_path,
		"format": resolved_format,
		"payload_kind": "text",
		"text": text,
		"size_bytes": size_bytes,
		"error_code": OK,
		"error_kind": "",
		"error": "",
		"context": {},
	}
	var compile_result: Dictionary = _compile_table_from_reader_result(
		source,
		read_result,
		session_options
	)
	var result: Dictionary = _materialize_table_compile_result(compile_result, session_options)
	if GFVariantData.get_option_dictionary(result, "budget_report").is_empty():
		result["budget_report"] = budget.get_report()
	return result


## 从一组来源文件构建配置数据库资源。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param sources: 单表来源声明列表。
## [br]
## @schema sources: Array[GFConfigPipelineTableSource]。
## [br]
## @param options: 可选构建选项，支持 database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes。
## [br]
## @schema options: Dictionary，可包含 database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、work_limits、max_source_file_bytes、max_xlsx_file_bytes 和 max_validation_cells。work_limits 使用 GFConfigWorkBudget 限额，每次构建新建会话且整批共享；不接受顶层 work_budget 或解析选项内预算。其他局部限额的无限值不取消总预算。可另含 consumer_target:GFConfigPipelineConsumerTarget，声明字段和引用闭包投影；非空时目标引用校验不可关闭。
## [br]
## @return: 构建结果。
## [br]
## @schema return: Dictionary，包含 success、database、ir、report、table_results、error 和 budget_report；任一表失败时 database 和 ir 均为空，table_results 只保留诊断和来源收据。预算失败立即终止并保留 error_kind。成功另含 author_ir:GFConfigPipelineIR（完整作者IR），ir为最终消费目标IR；无消费目标时两者相同。
func build_database(sources: Array, options: Dictionary = {}) -> Dictionary:
	var session_options: Dictionary = _make_build_session(options)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(session_options)
	if not budget.is_ok():
		return _make_database_work_failure(budget)
	return _build_database(
		sources,
		session_options,
		options.get("consumer_target")
	)


## 从导表 Profile 构建配置数据库资源。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param profile: 导表 Profile 资源。
## [br]
## @schema profile: GFConfigPipelineProfile resource。
## [br]
## @param options: 本次构建覆盖选项，支持 build_options 以及 build_database() 的直接选项。
## [br]
## @schema options: Dictionary，可包含 build_options、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、work_limits、max_validation_cells、max_source_file_bytes 和 max_xlsx_file_bytes；每次 Profile 构建只有一个整批共享的新预算会话，不接受 work_budget。局部无限值不取消总预算。独立构建不准入或复制 save_options、access_options；这些选项由 export_profile 在同一构建预算中准入。可另含 target:String/StringName，按Profile消费目标及默认目标解析，目标声明在构建开始时隔离捕获。
## [br]
## @return: 构建结果。
## [br]
## @schema return: Dictionary，包含 success、database、ir、report、table_results、profile_id、output_path、error 和 budget_report；失败不交付部分数据库或 IR，table_results 仅保留诊断与来源收据。另含 consumer_target:String、author_ir:GFConfigPipelineIR。
func build_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
	return _build_profile(profile, options)


## 根据实际写入阶段的合成选项判断预检模式，供预检与生成共用。
## [br]
## @api framework_internal
## [br]
## @param options: 本次导出的顶层选项。
## [br]
## @schema options: Dictionary，包含 dry_run、write_manifest、manifest_path、manifest_options。
## [br]
## @param save_options: Profile 合成后的数据库选项。
## [br]
## @schema save_options: Dictionary，可包含 dry_run。
## [br]
## @param access_options: Profile 合成后的访问器选项。
## [br]
## @schema access_options: Dictionary，可包含 dry_run。
## [br]
## @param manifest_path: 本次导出解析后的清单路径。
## [br]
## @return 任一生效的预检开关打开时为 true。
func is_export_preview(
	options: Dictionary,
	save_options: Dictionary,
	access_options: Dictionary,
	manifest_path: String
) -> bool:
	return (
		GFVariantData.get_option_bool(options, "dry_run")
		or GFVariantData.get_option_bool(save_options, "dry_run")
		or GFVariantData.get_option_bool(access_options, "dry_run")
		or (
			_should_write_manifest(options, manifest_path)
			and GFVariantData.get_option_bool(
				_FIELDS.declared_options(options, "manifest_options"),
				"dry_run"
			)
		)
	)


## 使用本次生成器声明的全局符号检查消费目标。
## [br]
## @api framework_internal
## [br]
## @param profile: 包含目标声明的 Profile。
## [br]
## @param options: 本次目标选择与覆盖选项。
## [br]
## @schema options: Dictionary，接受 resolve_consumer 的选项。
## [br]
## @return 带实际符号的目标计划或校验失败。
## [br]
## @schema return: Dictionary，包含 success、error、target、options；成功时包含 global_classes:PackedStringArray。
func resolve_export_consumer(profile: GFConfigPipelineProfile, options: Dictionary) -> Dictionary:
	var fields: _FIELDS = profile._prepare_options(options)
	var consumer: Dictionary = _EXPORT_PATHS.resolve_selected(profile, fields)
	if not GFVariantData.get_option_bool(consumer, "success"):
		return consumer
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var selected: Dictionary = _FIELDS.declared_options(consumer, "options")
	var destination: Dictionary = _EXPORT_PATHS.resolve(
		profile,
		selected,
		helper,
		fields
	)
	if not GFVariantData.get_option_bool(destination, "success"):
		return destination
	consumer.merge(destination, true)
	var effective: Dictionary = consumer.options
	var path: String = consumer.access_output_path
	if not path.is_empty() and _generator_entry != null:
		var loaded: GFConfigAccessGenerator = _loader.instantiate(_generator_entry, GFConfigAccessGenerator) as GFConfigAccessGenerator
		if loaded == null:
			return { "success": false, "error": _binding_error() }
		_access_generator = loaded
		_generator_entry = null
	var generator: GFConfigAccessGenerator = _access_generator
	var class_name_value: String = profile.resolve_access_class_name(effective)
	var provider: String = profile.resolve_access_provider_accessor(effective)
	consumer["generator"] = generator
	consumer["access_class_name"] = class_name_value
	consumer["access_provider_accessor"] = provider
	var names: PackedStringArray = []
	if not path.is_empty():
		names = generator.get_global_class_names(path, class_name_value)
	var seen: Dictionary = {}
	for symbol: String in names:
		if seen.has(symbol) or not GFConfigAccessGenerator.is_valid_global_class_name(symbol):
			consumer.success = false
			GFDiagnosticMessage.set_field(
				consumer,
				"error",
				"invalid_consumer_access_class_name: " + GFVariantData.get_option_string(effective, "target")
			)
			return consumer
		seen[symbol] = true
	consumer["global_classes"] = names.duplicate()
	var session: GFConfigOptionsResult = _make_profile_build_session(
		profile,
		effective,
		true,
		fields
	)
	# 项目扩展可能保留调用参数。只把独立的设置值交给计划，各轮单独创建预算。
	if not session.success:
		return session._failure_report()
	var build: Dictionary = session.options
	var _removed: bool = build.erase("work_budget")
	consumer["build_options"] = build
	if build.has("export_progress"):
		return { "success": false, "error": "reserved_export_progress" }
	# 来源随本目标的有效配置一起封存。发布前继续用原始 Profile 核验磁盘与声明。
	consumer["sources"] = profile.sources
	var tracked: Dictionary = helper._track_consumer(
		profile,
		consumer,
		fields
	)
	if tracked.is_empty():
		return { "success": false, "error": "input_digest_unavailable" }
	consumer["tracked_options"] = tracked
	consumer = _copy_settings(consumer)
	if consumer.is_empty():
		return { "success": false, "error": "invalid_export_snapshot" }
	helper._plan = {
		"output_path": consumer.output_path,
		"access_output_path": path,
		"tracked_options": consumer.tracked_options,
	}
	consumer["compiler"] = helper
	return consumer


## 每个任务只调用一次 create_pipeline()，每个选定目标只解析一次。预检与交付使用同一份字段、路径和生成设置，各自计量工作预算。调用方实例的配置不传给任务。首次写入前跨任务核验当前与已保存目录、作者输入、编译依赖、产物路径及生成器声明的全局类名。各任务仍按原有文件事务依次交付。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param profiles: 待导出的非空任务列表。相同批次内任一输入目录都不能用作生成目录。
## [br]
## @param options: 传给每个任务的公共导出参数。
## [br]
## @schema options: Dictionary，支持 export_profile 的路径、选定目标、工作预算及 dry_run 等选项。
## [br]
## @return: 按调用顺序返回任务报告。预检失败不写入，交付中断时保留先前已完成的任务。
## [br]
## @schema return: Dictionary，包含 success、error、failed_index 和 results（Array[Dictionary]），成功时 failed_index 为 -1。
func export_profiles(profiles: Array[GFConfigPipelineProfile], options: Dictionary = {}) -> Dictionary:
	var loaders: Array[_LOADER] = []
	var result: Dictionary = _export_batch(
		profiles,
		options,
		loaders
	)
	for loader: _LOADER in loaders:
		loader.finish()
	return result


## 为每项任务建立独立入口，成功或提前返回时由调用方统一结束加载会话。
## [br]
## @api private
func _export_batch(
	profiles: Array[GFConfigPipelineProfile],
	options: Dictionary,
	loaders: Array[_LOADER]
) -> Dictionary:
	var results: Array[Dictionary] = []
	var report: Dictionary = {
		"success": false,
		"results": results,
		"failed_index": -1,
		"error": "invalid_export_profiles",
	}
	if profiles.is_empty():
		return report
	var admission: _ADMISSION = _ADMISSION.new()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var jobs: Array[Dictionary] = []
	profiles = profiles.duplicate()
	for index: int in profiles.size():
		report.failed_index = index
		var profile: GFConfigPipelineProfile = profiles[index]
		if profile == null or not _admit_profile_options(
			profile,
			options,
			true
		).is_ok():
			return report
		var capture: Dictionary = helper.capture_inputs(profile, options)
		var digest: String = GFVariantData.get_option_string(capture, "digest")
		var expected: String = GFVariantData.get_option_string(options, "expected_input_digest")
		var stale: bool = not expected.is_empty() and digest != expected
		if digest.is_empty() or stale:
			report.error = "stale_authoring_inputs"
			return report
		admission.task_index = index
		var conflict: String = admission.admit(profile, capture)
		if not conflict.is_empty():
			GFDiagnosticMessage.set_field(
				report,
				"error",
				_DIRECTORIES.diagnostic(conflict)
			)
			return report
		var overrides: Dictionary = _FIELDS.envelope(options)
		overrides["expected_input_digest"] = digest
		jobs.append({ "profile": profile, "options": overrides, })
	# 先固定全部目标及其编译依赖。预检是执行模式，不改变运行时交给项目解析的参数。
	var preview_only: bool = GFVariantData.get_option_bool(options, "dry_run")
	for index: int in jobs.size():
		report.failed_index = index
		admission.task_index = index
		var job: Dictionary = jobs[index]
		var profile: GFConfigPipelineProfile = job.profile
		var pipeline: GFConfigPipeline = profile.create_pipeline()
		if pipeline == null:
			report.error = "invalid_profile_pipeline"
			return report
		var loader: _LOADER = _LOADER.new()
		loaders.append(loader)
		var overrides: Dictionary = job.options
		var plan: Dictionary = pipeline._plan_profile_export(
			profile,
			overrides,
			admission,
			loader
		)
		if not GFVariantData.get_option_bool(plan, "success"):
			results.append(plan)
			report.error = plan.get("error")
			return report
		job["pipeline"] = pipeline
		job["plan"] = plan
		var _removed: bool = job.erase("options")
		job.make_read_only()
	for preview: bool in [true, false]:
		results.clear()
		for index: int in jobs.size():
			report.failed_index = index
			admission.task_index = index
			var job: Dictionary = jobs[index]
			var pipeline: GFConfigPipeline = job.pipeline
			var profile: GFConfigPipelineProfile = job.profile
			var plan: Dictionary = job.plan
			var result: Dictionary = pipeline._execute_export_plan(
				profile,
				plan,
				admission,
				preview
			)
			results.append(result)
			if not GFVariantData.get_option_bool(result, "success"):
				report.error = result.get("error")
				return report
		if preview:
			var path_issue: String = admission.recheck()
			if not path_issue.is_empty():
				report.error = path_issue
				return report
			# 后面的预检回调可改变已经检查过的输入。在首个任务提交前重验整批。
			for index: int in jobs.size():
				var job: Dictionary = jobs[index]
				var pipeline: GFConfigPipeline = job.pipeline
				var profile: GFConfigPipelineProfile = job.profile
				var plan: Dictionary = job.plan
				if pipeline._verified_export_inputs(profile, plan).is_empty():
					report.failed_index = index
					report.error = pipeline._stale_export(profile).error
					return report
			if preview_only:
				break
	report.failed_index = -1
	report.error = ""
	report.success = true
	return report


## 一次解析每个所选目标的字段和交付设置，只在 Profile 的专属生成目录中写入所选产物。dry_run 只预检本次文件写入，每个目标独立读取和校验。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param profile: 导表 Profile 资源。
## [br]
## @schema profile: GFConfigPipelineProfile resource。
## [br]
## @param options: 本次导出覆盖选项，支持 output_path、build_options、save_options、access_output_path、access_options、access_class_name、access_provider_accessor、manifest_path、write_manifest、manifest_options、manifest_metadata、scan_filesystem 以及 build_database() 的直接选项；三个非空产物路径都必须位于 res:// 或 user:// URI 域。
## [br]
## @schema options: Dictionary，可包含 output_path、build_options、save_options、access_output_path、access_options、access_class_name、access_provider_accessor、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、manifest_path、write_manifest、manifest_options、manifest_metadata、scan_filesystem、max_freshness_file_bytes、max_freshness_total_bytes 和 max_freshness_entries；save_options、access_options 与 manifest_options 可分别包含 allow_parent_output_path 和 allowed_roots。规范化后的所有产物必须位于 Profile 声明的 generated_root 内。targets 可指定一个或多个命名目标，不能和 target 同时使用。单目标的文件写入完成后，按 scan_filesystem 选项扫描。dry_run只预览，expected_input_digest必须匹配capture_inputs的凭据。
## [br]
## @return: 导出结果。
## [br]
## @schema return: Dictionary，含 success、error、profile_id。完成预检或写入后，dry_run 表示实际执行模式。单目标含 database、report、table_results、build_result、save_result、access_result、manifest_path、manifest、manifest_result、source_validation_report、output_path 和 transaction_result。多目标含 targets（各目标的 success、dry_run 与产物路径）及 failed_target，report 按 target_id 统计各目标问题。各目标拥有独立的编译上下文、工作预算和文件事务。失败时已成功的目标可以留在暂存目录。来源变化会拒绝或回滚当前目标。recovery_required 为 true 时，在同一宿主调用 recover_export(recovery_transaction) 让原提交阶段重试。
func export_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
	var loader: _LOADER = _LOADER.new()
	var result: Dictionary = _run_export(
		profile,
		options,
		loader
	)
	loader.finish()
	return result


## 以阶段职责关联项目声明与重新加载的执行入口。
## [br]
## @api private
func _source_implementations() -> Dictionary[String, Script]:
	return {
		"reader": _reader_stage.get_script(),
		"layout": _layout_stage.get_script(),
		"validation": _validation_stage.get_script(),
	}


## 直接读取来源的项目阶段必须显式迁移。框架无法从脚本文本推断业务是否按实例身份选列。
## [br]
## @api private
func _source_contract_error() -> String:
	var implementations: Dictionary[String, Script] = _source_implementations()
	for stage_name: String in implementations:
		var script: Script = implementations[stage_name]
		if script in [
			GFConfigPipelineReaderStage,
			GFConfigPipelineLayoutStage,
			GFConfigPipelineValidationStage,
		]:
			continue
		if not _source_key_scripts.has(script):
			return "source_key_migration_required (%s) — use table_name or explicit source keys, then register the concrete script with confirm_source_keys" % stage_name
	return ""


## 构造本次任务独占的执行管线。原实例仅用于提供声明与实例配置。
## [br]
## @api private
func _bind_pipeline(profile: GFConfigPipelineProfile, loader: _LOADER) -> GFConfigPipeline:
	var originals: Dictionary[String, Script] = _source_implementations()
	var _sources: Array[Dictionary] = _collect_stage_descriptors(profile, loader)
	var bound: GFConfigPipeline = loader.instantiate(self, GFConfigPipeline) as GFConfigPipeline
	if bound == null:
		return null
	bound._staging = _staging
	bound._report_rule_source = _report_rule_source
	bound._loader = loader
	bound._reader_stage = loader.instantiate(_reader_stage, GFConfigPipelineReaderStage) as GFConfigPipelineReaderStage
	bound._layout_stage = loader.instantiate(_layout_stage, GFConfigPipelineLayoutStage) as GFConfigPipelineLayoutStage
	bound._validation_stage = loader.instantiate(_validation_stage, GFConfigPipelineValidationStage) as GFConfigPipelineValidationStage
	bound._target_stage = loader.instantiate(_target_stage, GFConfigPipelineTargetStage) as GFConfigPipelineTargetStage
	bound._commit_stage = loader.instantiate(_commit_stage, GFConfigPipelineCommitStage) as GFConfigPipelineCommitStage
	bound._generator_entry = _access_generator
	if (
		bound._reader_stage == null
		or bound._layout_stage == null
		or bound._validation_stage == null
		or bound._target_stage == null
		or bound._commit_stage == null
	):
		return null
	# 新加载的脚本不与工厂中的 Script 共用身份。只把已核对的具体入口转给它自己的编译实例。
	bound._source_key_scripts.clear()
	var compiled: Dictionary[String, Script] = bound._source_implementations()
	for role: String in originals:
		if _source_key_scripts.has(originals[role]):
			bound._source_key_scripts[compiled[role]] = true
	return bound


## 未声明或不能由引擎重新建立的阶段入口不具有发布资格。
## [br]
## @api private
func _binding_error() -> String:
	return "invalid_compiler_entry: implementation_path / required_implementation_dependencies"


## 在已绑定的阶段实例上解析一次并执行。
## [br]
## @api private
func _run_export(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	loader: _LOADER
) -> Dictionary:
	var admission: _ADMISSION = _ADMISSION.new()
	var preview: bool = GFVariantData.get_option_bool(options, "dry_run")
	var plan: Dictionary = _plan_profile_export(
		profile,
		options,
		admission,
		loader
	)
	if not GFVariantData.get_option_bool(plan, "success"):
		return plan
	return _execute_export_plan(
		profile,
		plan,
		admission,
		preview
	)


## 在当前宿主重试配置导出事务。每次按最近的恢复报告调用原提交阶段。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param handle: 原样传入失败报告的 recovery_transaction。
## [br]
## @schema handle: Dictionary，配置导出返回的不透明恢复句柄。
## [br]
## @return 原提交阶段对本次恢复的报告。句柄未知或已终结时返回失败。
## [br]
## @schema return: Dictionary，包含 ok；重试失败时可能包含 recovery_required、recovery_transaction 和 recovery_action。
static func recover_export(handle: Dictionary) -> Dictionary:
	var held: Dictionary = _RECOVERY.transaction_for(handle)
	if held.is_empty() or GFVariantData.get_option_bool(held, "retrying"):
		return { "ok": false, "error": "no_pending_export_recovery" }
	var owner: GFConfigPipelineCommitStage = held.owner
	var prior: Dictionary = held.report
	var action: String = GFVariantData.get_option_string(prior, "recovery_action")
	if action not in ["complete", "rollback"]:
		return { "ok": false, "error": "invalid_export_recovery_action" }
	held["retrying"] = true
	var outcome: Dictionary = owner.complete(handle) if action == "complete" else owner.rollback(handle)
	held["retrying"] = false
	_RECOVERY.update_recovery(
		owner,
		handle,
		outcome
	)
	return outcome


## 创建可保存为 JSON 的配置数据库导出字典。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param database: 要导出的配置数据库资源。
## [br]
## @param options: 可选导出选项，支持 include_schema、include_indexes、max_depth、max_nodes 和 max_output_bytes。
## [br]
## @schema options: Dictionary，可包含 include_schema、include_indexes、max_depth、max_nodes 和 max_output_bytes；调用方值会被框架绝对上限约束。
## [br]
## @return: JSON 兼容导出字典；数据库为空或存在不支持的 Variant 时返回空字典。
## [br]
## @schema return: Dictionary，包含 format、format_version、database_id、version、metadata 和 tables。
func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:
	var export_result: Dictionary = _target_stage.make_database_export(database, options)
	if GFVariantData.get_option_bool(export_result, "success"):
		return GFVariantData.get_option_dictionary(export_result, "data")
	return {}


## 保存配置数据库资源。原生资源预检会检查已知的字符串表示限制。正式保存还会在交付前回读暂存文件并核对数据库字段。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param database: 要保存的配置数据库资源。
## [br]
## @param output_path: res:// 或 user:// 输出 URI；resource 格式必须使用当前 ResourceSaver 为 database 声明的扩展名，JSON 格式不受该扩展名规则约束；成功结果会返回规范化后的 URI。
## [br]
## @param options: 保存选项，支持 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allowed_roots、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run 和 artifact_metadata。
## [br]
## @schema options: Dictionary，所有格式均在分派前检查 allowed_roots，显式提供时须指定非空的有效目录集合。独立保存资源时可用 work_limits 约束校验工作量。可包含 output_format、include_schema、include_indexes、max_depth、max_nodes、max_output_bytes、indent、sort_keys、overwrite_existing、allowed_roots、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run 和 artifact_metadata；allow_parent_output_path 只允许规范化 URI 根内的父级片段，allow_gf_source_output 只放行 res://addons/gf 源码目录保护，三个 JSON 预算会被框架绝对上限约束，allow_unowned_overwrite 仅用于调用方已明确确认现有文件所有权的迁移场景。
## [br]
## @return: 保存结果。
## [br]
## @schema return: Dictionary，包含 success、path、format、error_code、error、artifact_report、status、written、changed 和 dry_run。
func save_database(
	database: GFConfigDatabaseResource,
	output_path: String,
	options: Dictionary = {}
) -> Dictionary:
	if database == null:
		return _make_save_result(
			false,
			output_path,
			_OUTPUT_FORMAT_AUTO,
			ERR_INVALID_PARAMETER,
			GFDiagnosticMessage.create("config_pipeline.the_configuration_database_resource_is_empty", "配置数据库资源为空。")
		)
	if output_path.is_empty():
		return _make_save_result(
			false,
			output_path,
			_OUTPUT_FORMAT_AUTO,
			ERR_INVALID_PARAMETER,
			GFDiagnosticMessage.create("config_pipeline.the_output_path_is_empty", "输出路径为空。")
		)

	var output_format: StringName = _EXPORT_PATHS.database_format(output_path, options)
	var output_path_result: Dictionary = _RECOVERY.resolve_write_path(
		output_path,
		options,
		"配置数据库"
	)
	if not GFVariantData.get_option_bool(output_path_result, "success"):
		var output_path_error: Variant = GFDiagnosticMessage.get_field(output_path_result, "error")
		var path_code: Error = GFVariantData.get_option_int(output_path_result, "error_code") as Error
		var output_path_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			output_format,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			path_code,
			output_path_error,
			options,
			false,
			false
		)
		return _make_save_result(
			false,
			output_path,
			output_format,
			path_code,
			output_path_error,
			output_path_artifact_report
		)
	output_path = GFVariantData.get_option_string(output_path_result, "path")
	output_format = _EXPORT_PATHS.database_format(output_path, options)
	if output_format == _OUTPUT_FORMAT_JSON:
		return _save_database_json(
			database,
			output_path,
			options
		)
	if output_format != _OUTPUT_FORMAT_RESOURCE:
		var custom: Dictionary = _target_stage.write_custom_format(
			database,
			output_path,
			output_format,
			options.duplicate()
		)
		var code: Error = GFVariantData.get_option_int(
			custom,
			"error_code",
			ERR_INVALID_DATA
		) as Error
		return _make_save_result(
			code == OK,
			output_path,
			output_format,
			code,
			GFDiagnosticMessage.get_field(custom, "error"),
			custom
		)
	var resource_extension_error: Variant = _validate_resource_output_extension(database, output_path)
	if not GFDiagnosticMessage.raw_text(resource_extension_error).is_empty():
		var extension_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			output_format,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_FILE_UNRECOGNIZED,
			resource_extension_error,
			options,
			false,
			false
		)
		return _make_save_result(
			false,
			output_path,
			output_format,
			ERR_FILE_UNRECOGNIZED,
			resource_extension_error,
			extension_artifact_report
		)
	var ownership_error: Variant = _validate_existing_artifact_ownership(
		output_path,
		&"database_resource",
		options
	)
	if not GFDiagnosticMessage.raw_text(ownership_error).is_empty():
		var ownership_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			output_format,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_UNAUTHORIZED,
			ownership_error,
			options,
			false,
			false
		)
		return _make_save_result(
			false,
			output_path,
			output_format,
			ERR_UNAUTHORIZED,
			ownership_error,
			ownership_artifact_report
		)

	var resource_artifact_report: Dictionary = _make_pending_resource_artifact_report(
		output_path,
		output_format,
		options
	)
	var pending_error: Error = _GENERATED_ARTIFACT_REPORT_SCRIPT.get_error_code(resource_artifact_report)
	if pending_error != OK:
		return _make_save_result(
			false,
			output_path,
			output_format,
			pending_error,
			GFDiagnosticMessage.get_field(resource_artifact_report, "error"),
			resource_artifact_report
		)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var guard: _RESOURCE_INTEGRITY = _RESOURCE_INTEGRITY.new()
	var native: bool = output_path.get_extension().to_lower() in ["tres", "res"]
	var issue: Variant = guard.check(
		database,
		budget,
		native
	)
	if not GFDiagnosticMessage.raw_text(issue).is_empty():
		return _resource_failure(
			output_path,
			options,
			ERR_INVALID_DATA,
			issue
		)
	if (
		native
		and output_path.begins_with("res://")
		and FileAccess.file_exists(output_path)
	):
		if _DATABASE_UID.read(output_path) == ResourceUID.INVALID_ID:
			return _resource_failure(
				output_path,
				options,
				ERR_INVALID_DATA,
				GFDiagnosticMessage.create(
					"config_pipeline.resource_uid_unknown",
					"无法确认已有配置资源 %s 的 UID，请先在编辑器中核对资源身份。",
					[output_path]
				)
			)
	if GFVariantData.get_option_bool(resource_artifact_report, "dry_run"):
		return _make_save_result(
			true,
			output_path,
			output_format,
			OK,
			"",
			resource_artifact_report
		)
	var directory_error: Error = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output_path.get_base_dir()))
	if directory_error != OK:
		var directory_failure_report: Dictionary = _make_resource_artifact_report(
			output_path,
			output_format,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			directory_error,
			GFDiagnosticMessage.create("config_pipeline.could_not_create_the_output_directory_for_the", "无法创建配置数据库输出目录。"),
			options,
			false,
			GFVariantData.get_option_bool(resource_artifact_report, "changed")
		)
		return _make_save_result(
			false,
			output_path,
			output_format,
			directory_error,
			GFDiagnosticMessage.create("config_pipeline.could_not_create_the_output_directory_for_the", "无法创建配置数据库输出目录。"),
			directory_failure_report
		)

	var owned_database_value: Variant = database.duplicate(true)
	if not (owned_database_value is GFConfigDatabaseResource):
		return _make_save_result(
			false,
			output_path,
			output_format,
			ERR_CANT_CREATE,
			GFDiagnosticMessage.create("config_pipeline.could_not_copy_the_configuration_database_with_its", "无法创建带所有权信息的配置数据库副本。"),
			resource_artifact_report
		)
	var owned_database: GFConfigDatabaseResource = owned_database_value
	owned_database.set_meta(_RESOURCE_ARTIFACT_OWNER_META, _ARTIFACT_OWNER)
	# Godot 以路径生成子资源编号。固定暂存路径以免每次重建都改变编号，拒绝接管已有目录。
	var candidate: String = output_path
	var scratch: String = ""
	if _staging == null:
		scratch = output_path.get_base_dir().path_join(".gf-" + output_path.get_file().sha256_text().left(24))
		var create_error: Error = DirAccess.make_dir_absolute(ProjectSettings.globalize_path(scratch))
		if create_error != OK:
			return _resource_failure(
				output_path,
				options,
				create_error,
				GFDiagnosticMessage.create(
					"config_pipeline.resource_staging_directory",
					"无法独占配置资源暂存目录 %s，请检查并保留已有文件。",
					[scratch]
				)
			)
		candidate = scratch.path_join(output_path.get_file())
	var save_error: Error = ResourceSaver.save(owned_database, candidate)
	if save_error == OK:
		if _staging != null:
			save_error = _staging.bind_resource_uid(GFVariantData.get_option_string(options, "logical_output_path"))
		elif native:
			save_error = _preserve_database_uid(output_path, candidate)
	owned_database = null
	owned_database_value = null
	if save_error == OK:
		var loaded: Resource = ResourceLoader.load(
			candidate,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		if not loaded is GFConfigDatabaseResource or GFVariantData.to_text(loaded.get_meta(_RESOURCE_ARTIFACT_OWNER_META, "")) != _ARTIFACT_OWNER:
			issue = GFDiagnosticMessage.create(
				"config_pipeline.resource_readback_mismatch",
				"配置资源回读内容与原始数据不一致：%s。",
				[output_path]
			)
		else:
			var loaded_database: GFConfigDatabaseResource = loaded
			issue = guard.check(
				database,
				budget,
				native,
				loaded_database
			)
		if not GFDiagnosticMessage.raw_text(issue).is_empty():
			save_error = ERR_INVALID_DATA
	var unchanged: bool = false
	if save_error == OK and _staging == null:
		if not _GENERATED_ARTIFACT_REPORT_SCRIPT.destination_matches(output_path, options):
			save_error = ERR_FILE_NO_PERMISSION
		elif native and FileAccess.file_exists(output_path):
			var previous: String = FileAccess.get_sha256(output_path)
			unchanged = not previous.is_empty() and previous == FileAccess.get_sha256(candidate)
		if save_error == OK and not unchanged:
			save_error = DirAccess.rename_absolute(
				ProjectSettings.globalize_path(candidate),
				ProjectSettings.globalize_path(output_path)
			)
	var discard: bool = save_error != OK or unchanged
	if discard and FileAccess.file_exists(candidate):
		var _cleanup_file: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(candidate))
	if not scratch.is_empty():
		var _cleanup_directory: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(scratch))
	if save_error != OK:
		if GFDiagnosticMessage.raw_text(issue).is_empty():
			issue = GFDiagnosticMessage.create(
				"config_pipeline.could_not_save_the_configuration_database",
				"保存配置数据库失败：%s。",
				[error_string(save_error)]
			)
		return _resource_failure(
			output_path,
			options,
			save_error,
			issue
		)
	var saved_artifact_report: Dictionary = _make_resource_artifact_report(
		output_path,
		output_format,
		_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_UNCHANGED if unchanged else GFVariantData.get_option_string_name(resource_artifact_report, "status"),
		OK,
		"",
		options,
		not unchanged,
		not unchanged and GFVariantData.get_option_bool(resource_artifact_report, "changed")
	)
	return _make_save_result(
		true,
		output_path,
		output_format,
		OK,
		"",
		saved_artifact_report
	)


## 在导出成功后按实际文件行号反查声明。重新核对整批作者输入和访问器字节，拒绝过期映射。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param profile: 同次导出使用的配置。
## [br]
## @param exported: export_profile 单目标成功结果。
## [br]
## @schema exported: Dictionary，含 build_result、access_result、success 与 dry_run。
## [br]
## @param line: 从 1 开始的访问器文件行号。
## [br]
## @return 只在输入和输出都匹配时返回定位。该方法同步读取可信项目文件，适合编辑器按需调用。
## [br]
## @schema return: Dictionary，含 ok、status。成功字段见 trace_source_line，工作表以作者 IR 为准，合并时 sheet_index 为 null，唯一列另含 declaration。
static func trace_access_line(
	profile: GFConfigPipelineProfile,
	exported: Dictionary,
	line: int
) -> Dictionary:
	var batch: Dictionary = trace_access_lines(
		profile,
		exported,
		PackedInt32Array([line])
	)
	if not batch.has("locations"):
		return batch
	return batch.locations[0]


## 批量反查同一访问器，整批只核对一次输入和输出。下次查询重新校验，避免使用过期缓存。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param profile: 生成访问器时使用的配置。
## [br]
## @param exported: 单目标导出结果。
## [br]
## @schema exported: Dictionary，与 trace_access_line 相同。
## [br]
## @param lines: 1 至 256 个一基行号。
## [br]
## @return 所有行都匹配时 ok 为 true。核对失败时不返回任何位置。
## [br]
## @schema return: Dictionary，含 ok 和 status。核对成功时 locations 为输入顺序的 Array[Dictionary]，逐行结果同 trace_access_line。
static func trace_access_lines(
	profile: GFConfigPipelineProfile,
	exported: Dictionary,
	lines: PackedInt32Array
) -> Dictionary:
	if lines.is_empty() or lines.size() > 256:
		return { "ok": false, "status": &"invalid_lines" }
	if (
		profile == null
		or not exported.get("success", false)
		or exported.get("dry_run", false)
		or exported.get("recovery_required", false)
	):
		return { "ok": false, "status": &"unavailable" }
	var build: Dictionary = GFVariantData.get_option_dictionary(exported, "build_result")
	var access: Dictionary = GFVariantData.get_option_dictionary(exported, "access_result")
	var original: Dictionary = GFVariantData.get_option_dictionary(build, "input_capture")
	var ir_value: Variant = build.get("author_ir")
	if not ir_value is GFConfigPipelineIR:
		return { "ok": false, "status": &"unavailable" }
	var ir: GFConfigPipelineIR = ir_value
	var path: String = GFVariantData.get_option_string(access, "path")
	if path.is_empty() or not FileAccess.file_exists(path):
		return { "ok": false, "status": &"unavailable" }
	var current: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
	if not current.get("success", false) or current.digest != original.get("digest"):
		return { "ok": false, "status": &"stale" }
	var version: Dictionary = GFFileVersion.capture(
		path,
		64 << 20,
		64 << 20
	)
	if not version.ok:
		return { "ok": false, "status": &"unavailable" }
	if version.sha256 != access.get("source_sha256"):
		return { "ok": false, "status": &"stale" }
	var bytes: PackedByteArray = version.prefix
	if not GFUtf8.is_decodable_text(bytes):
		return { "ok": false, "status": &"invalid_source" }
	var source: String = bytes.get_string_from_utf8()
	var verified: Dictionary = access.duplicate()
	verified.source = source
	var locations: Array[Dictionary] = []
	var complete: bool = true
	for row: int in lines:
		var mapped: Dictionary = GFConfigAccessGenerator.trace_source_line(
			verified,
			source,
			row,
			profile.sources
		)
		var location: Dictionary = _resolve_trace_location(ir, mapped)
		locations.append(location)
		complete = complete and location.ok
	return {
		"ok": complete,
		"status": &"mapped" if complete else &"partial",
		"locations": locations,
	}


## 根据配置数据库生成静态访问器脚本。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param database: 要生成访问器的配置数据库资源。
## [br]
## @param output_path: res:// 或 user:// 访问器脚本输出 URI；成功结果会返回规范化后的 URI。
## [br]
## @param access_class_name: 生成脚本的 class_name。
## [br]
## @param provider_accessor: 无显式 provider 参数时用于获取 provider 的表达式。
## [br]
## @param options: 访问器生成选项，支持 GFConfigAccessGenerator 选项、overwrite_existing、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run、scan_filesystem 和 metadata。
## [br]
## @schema options: Dictionary，可包含 method_name_style、constant_prefix、record_method_pattern、table_method_pattern、include_schema_comments、include_typed_records、typed_record_method_pattern、typed_record_class_suffix、overwrite_existing、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run、scan_filesystem 和 metadata；allow_parent_output_path 只允许规范化 URI 根内的父级片段，allow_gf_source_output 只放行 res://addons/gf 源码目录保护，allow_unowned_overwrite 仅用于调用方已明确确认现有文件所有权的迁移场景。
## [br]
## @return: 访问器生成结果。
## [br]
## @schema return: Dictionary，包含 success、skipped、path、class_name、schema_count、input_schema_count、emitted_schema_count、skipped_schema_count、issues、error_code、error 和 artifact_report；成功时还含 source_map、source_line_offset 和 source_sha256，行段不含文件头，查询自动应用偏移。schema_count 是 emitted_schema_count 的兼容字段。
func generate_access(
	database: GFConfigDatabaseResource,
	output_path: String,
	access_class_name: String = "GFConfigAccess",
	provider_accessor: String = "null",
	options: Dictionary = {}
) -> Dictionary:
	var generator: GFConfigAccessGenerator = _access_generator if _planned_generators.is_empty() else _planned_generators.back()
	return _generate_access_impl(
		database,
		output_path,
		access_class_name,
		provider_accessor,
		options,
		generator
	)


# --- 私有/辅助方法 ---

## 每个选定目标只解析一次。计划由框架持有，不经项目回调传递或从覆盖选项读回。
## [br]
## @api private
func _plan_profile_export(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	admission: _ADMISSION,
	loader: _LOADER
) -> Dictionary:
	if profile == null:
		return _make_profile_export_result(
			false,
			_build_profile(null, options),
			{},
			{},
			&"",
			"",
			"invalid_pipeline_profile"
		)
	var limits: GFConfigWorkBudget = _admit_profile_options(
		profile,
		options,
		true
	)
	if not limits.is_ok():
		var failure: Dictionary = _make_database_work_failure(limits)
		return _make_profile_export_result(
			false,
			failure,
			{},
			{},
			profile.profile_id,
			"",
			GFDiagnosticMessage.get_field(failure, "error")
		)
	var selection: _EXPORT_PATHS.Selection = _EXPORT_PATHS.Selection.new(profile, options)
	if selection.grouped:
		return _plan_targets(
			profile,
			selection,
			admission,
			loader
		)
	var input_helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var input_capture: Dictionary = input_helper.capture_inputs(profile, options)
	var digest: String = GFVariantData.get_option_string(input_capture, "digest")
	var expected: String = GFVariantData.get_option_string(options, "expected_input_digest")
	var stale: bool = not expected.is_empty() and expected != digest
	if digest.is_empty() or stale:
		return _stale_export(profile)
	var plan: Dictionary = {}
	var conflict_path: String = admission.admit(profile, input_capture)
	if not conflict_path.is_empty():
		plan = { "success": false, "artifact": "destination" }
		GFDiagnosticMessage.set_field(
			plan,
			"error",
			_DIRECTORIES.diagnostic(conflict_path)
		)
	else:
		plan = _plan_consumer(
			profile,
			selection.options_for(),
			loader
		)
	if not GFVariantData.get_option_bool(plan, "success"):
		var reason: Variant = GFDiagnosticMessage.get_field(plan, "error")
		var artifact: String = GFVariantData.get_option_string(plan, "artifact")
		var kind: String = "invalid_output_path" if not artifact.is_empty() else "invalid_consumer_target"
		if plan.get("error_kind") == "invalid_option_composition":
			kind = "invalid_option_composition"
		var invalid: Dictionary = _make_profile_failure(
			profile.profile_id,
			kind,
			reason
		)
		var failed_manifest: Dictionary = {}
		if artifact == "manifest":
			failed_manifest = input_helper.save_manifest(
				GFVariantData.get_option_string(plan, "manifest_path"),
				{},
				_make_dry_run_options(_make_manifest_options(options))
			)
		var issue: Dictionary = {
			"success": false,
			"error_code": ERR_INVALID_PARAMETER,
			"error": reason,
		}
		var failed: Dictionary = _make_profile_export_result(
			false,
			invalid,
			issue if artifact == "database" else {},
			issue if artifact == "access" else {},
			profile.profile_id,
			GFVariantData.get_option_string(plan, "output_path"),
			reason,
			GFVariantData.get_option_string(plan, "manifest_path"),
			failed_manifest
		)
		failed["error_code"] = ERR_INVALID_PARAMETER
		return failed
	var pipeline: GFConfigPipeline = plan.pipeline
	var compiler_scan: Dictionary = pipeline._prepare_export_plan(
		profile,
		plan,
		admission
	)
	if not GFVariantData.get_option_bool(compiler_scan, "success"):
		return _make_profile_export_result(
			false,
			{},
			{},
			{},
			profile.profile_id,
			"",
			GFDiagnosticMessage.get_field(compiler_scan, "error")
		)
	return {
		"success": true,
		"grouped": false,
		"digest": digest,
		"options": _FIELDS.options(options),
		"plans": { "": plan },
		"sessions": {},
	}


## 只复用脚本加载凭据。项目阶段的实例字段、有效参数及后续 IR 都属于当前目标。
## [br]
## @api private
func _plan_consumer(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	loader: _LOADER
) -> Dictionary:
	var pipeline: GFConfigPipeline = _bind_pipeline(profile, loader)
	if pipeline == null:
		return { "success": false, "error": _binding_error() }
	var migration: String = pipeline._source_contract_error()
	if not migration.is_empty():
		return { "success": false, "error": migration }
	var consumer: Dictionary = pipeline.resolve_export_consumer(profile, options)
	if GFVariantData.get_option_bool(consumer, "success"):
		consumer["pipeline"] = pipeline
	return consumer


## 通过资源存储字段复制整张图。直接对 Dictionary 调用 duplicate_deep 会把顶层外部资源也复制成无路径的内嵌资源。
## [br]
## @api private
func _copy_settings(settings: Dictionary, budget: GFConfigWorkBudget = null) -> Dictionary:
	var evidence: _EVIDENCE = _EVIDENCE.parameters_for(settings, budget)
	var snapshot: Resource = evidence.copy_internal()
	if snapshot == null:
		return {}
	var result: Dictionary = snapshot.get_meta(&"settings")
	return result.duplicate(false) if result.is_read_only() else result


## 复核同一份计划登记的作者输入和全部目标依赖，不重新解析项目配置。
## [br]
## @api private
func _verified_export_inputs(profile: GFConfigPipelineProfile, job: Dictionary) -> Dictionary:
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var options: Dictionary = job.options
	var capture: Dictionary = helper.capture_inputs(profile, options)
	if not GFVariantData.get_option_bool(capture, "success") or capture.get("digest") != job.digest:
		return {}
	var plans: Dictionary = job.plans
	for id: String in plans:
		var original: Dictionary = plans[id]
		var compiler: GFConfigPipelineArtifactManifest = original.compiler
		if not compiler._pinned_inputs_match(_FIELDS.declared_options(original, "options")):
			return {}
	return capture


## 一项计划只启动一次。批次预检和交付共享目标的编译结果及预算，交付前复核原始输入。
## [br]
## @api private
func _execute_export_plan(
	profile: GFConfigPipelineProfile,
	job: Dictionary,
	admission: _ADMISSION,
	preview: bool
) -> Dictionary:
	var capture: Dictionary = _verified_export_inputs(profile, job)
	if capture.is_empty():
		return _stale_export(profile)
	var digest: String = job.digest
	var frozen: Dictionary = job.plans
	var sessions: Dictionary = job.sessions
	for id: String in frozen:
		var original: Dictionary = frozen[id]
		if sessions.has(id):
			continue
		var plan: Dictionary = _copy_settings(original)
		if plan.is_empty():
			return { "success": false, "error": "invalid_export_snapshot" }
		var build: Dictionary = plan.build_options
		var effective: Dictionary = plan.options
		build["work_budget"] = _admit_profile_options(
			profile,
			effective,
			true
		)
		sessions[id] = plan
	if GFVariantData.get_option_bool(job, "grouped"):
		return _export_targets(
			profile,
			sessions,
			admission,
			digest,
			preview
		)
	var session: Dictionary = sessions[""]
	var pipeline: GFConfigPipeline = session.pipeline
	return pipeline._export_one(
		profile,
		capture,
		session,
		admission,
		preview
	)


## 输入凭据与本次计划不符。
## [br]
## @api private
func _stale_export(profile: GFConfigPipelineProfile) -> Dictionary:
	var input_failure: Dictionary = _make_profile_failure(
		profile.profile_id,
		"stale_authoring_inputs",
		GFDiagnosticMessage.create("config_pipeline.authoring_input_changed_or_could_not_be_captured", "作者输入已变化或无法完整捕获；请重新预览。")
	)
	return _make_profile_export_result(
		false,
		input_failure,
		{},
		{},
		profile.profile_id,
		"",
		GFDiagnosticMessage.get_field(input_failure, "error")
	)


## 固定实际采用的编译器。所有入口在写入前登记活动依赖，跨任务交付还要复核预检凭据。
## [br]
## @api private
func _prepare_export_plan(
	profile: GFConfigPipelineProfile,
	plan: Dictionary,
	admission: _ADMISSION
) -> Dictionary:
	var compiler: GFConfigPipelineArtifactManifest = plan.compiler
	var options: Dictionary = plan.options
	var scan: Dictionary = compiler._pin_compiler(
		self,
		profile,
		options
	)
	if not GFVariantData.get_option_bool(scan, "success"):
		return scan
	var conflict: String = admission.check_target(plan)
	if conflict.is_empty():
		conflict = _commit_path_error(plan)
	if not conflict.is_empty():
		return { "success": false, "error": conflict }
	plan.make_read_only()
	return scan


## 使用本流水线实际提交阶段的路径约束，独立查询不启动写入事务。
## [br]
## @api framework_internal
## [br]
## @param plan: 已解析的目标计划。
## [br]
## @schema plan: Dictionary with paths and generated_root.
func _commit_path_error(plan: Dictionary) -> String:
	return _commit_stage.get_path_error(
		GFVariantData.get_option_packed_string_array(plan, "paths").duplicate(),
		_commit_options(GFVariantData.get_option_string(plan, "generated_root"))
	)


## 按本次计划持有的生成器构造访问器，预检和交付共享同一实例。
## [br]
## @api private
func _generate_planned_access(
	database: GFConfigDatabaseResource,
	output_path: String,
	access_class_name: String,
	provider_accessor: String,
	options: Dictionary,
	generator: GFConfigAccessGenerator
) -> Dictionary:
	_planned_generators.append(generator)
	var result: Dictionary = generate_access(
		database,
		output_path,
		access_class_name,
		provider_accessor,
		options
	)
	var _released: GFConfigAccessGenerator = _planned_generators.pop_back()
	return result


## 在当前生成器上执行已准入的访问器写入。
## [br]
## @api private
func _generate_access_impl(
	database: GFConfigDatabaseResource,
	output_path: String,
	access_class_name: String,
	provider_accessor: String,
	options: Dictionary,
	generator: GFConfigAccessGenerator
) -> Dictionary:
	if database == null:
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_INVALID_PARAMETER,
			GFDiagnosticMessage.create("config_pipeline.the_configuration_database_resource_is_empty", "配置数据库资源为空。"),
			false,
			0
		)
	if output_path.is_empty():
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_INVALID_PARAMETER,
			GFDiagnosticMessage.create("config_pipeline.the_accessor_output_path_is_empty", "访问器输出路径为空。"),
			false,
			0
		)
	var output_path_result: Dictionary = _RECOVERY.resolve_write_path(
		output_path,
		options,
		"配置访问器"
	)
	if not GFVariantData.get_option_bool(output_path_result, "success"):
		var output_path_error: Variant = GFDiagnosticMessage.get_field(output_path_result, "error")
		var path_code: Error = GFVariantData.get_option_int(output_path_result, "error_code") as Error
		var failure_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			&"gdscript",
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			path_code,
			output_path_error,
			options,
			false,
			false
		)
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			path_code,
			output_path_error,
			false,
			0,
			failure_artifact_report
		)
	output_path = GFVariantData.get_option_string(output_path_result, "path")

	var marker: String = generator.get_artifact_marker(output_path)
	if (
		marker.strip_edges().is_empty()
		or marker.contains("\n")
		or marker.contains("\r")
		or marker.to_utf8_buffer().size() > 65535
	):
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_INVALID_DATA,
			"invalid_generator_marker",
			false,
			0
		)
	var schemas: Array = _collect_access_schemas(database)
	if schemas.is_empty():
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_INVALID_DATA,
			GFDiagnosticMessage.create("config_pipeline.the_configuration_database_contains_no_tables_from_which", "配置数据库没有可生成访问器的表。"),
			false,
			0
		)

	var accessor: String = provider_accessor if not provider_accessor.is_empty() else "null"
	var accessor_error: Variant = _validate_provider_accessor(accessor)
	if not GFDiagnosticMessage.raw_text(accessor_error).is_empty():
		var accessor_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			&"gdscript",
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_INVALID_PARAMETER,
			accessor_error,
			options,
			false,
			false
		)
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_INVALID_PARAMETER,
			accessor_error,
			false,
			0,
			accessor_artifact_report,
			schemas.size(),
			schemas.size(),
			PackedStringArray([GFDiagnosticMessage.raw_text(accessor_error)])
		)
	var overwrite_existing: bool = GFVariantData.get_option_bool(
		options,
		"overwrite_existing",
		true
	)
	var ownership_error: Variant = _validate_existing_artifact_ownership(
		output_path,
		&"access",
		options,
		generator
	)
	if not GFDiagnosticMessage.raw_text(ownership_error).is_empty():
		var ownership_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			&"gdscript",
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_UNAUTHORIZED,
			ownership_error,
			options,
			false,
			false
		)
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_UNAUTHORIZED,
			ownership_error,
			false,
			0,
			ownership_artifact_report,
			schemas.size(),
			schemas.size(),
			PackedStringArray([GFDiagnosticMessage.raw_text(ownership_error)])
		)
	var generation_options: Dictionary = _FIELDS.envelope(options)
	generation_options["overwrite_existing"] = overwrite_existing
	generation_options["output_path"] = output_path
	generation_options["label"] = "GFConfigAccessGenerator"
	generation_options["generator_id"] = _ARTIFACT_OWNER
	var source_result: Dictionary = generator.build_checked_source(
		schemas,
		access_class_name,
		accessor,
		generation_options
	)
	var input_schema_count: int = GFVariantData.get_option_int(source_result, "input_schema_count")
	var emitted_schema_count: int = GFVariantData.get_option_int(source_result, "emitted_schema_count")
	var skipped_schema_count: int = GFVariantData.get_option_int(source_result, "skipped_schema_count")
	var generation_issues: PackedStringArray = GFVariantData.get_option_packed_string_array(source_result, "issues")
	if not GFVariantData.get_option_bool(source_result, "success"):
		var source_error: Variant = GFDiagnosticMessage.get_field(
			source_result,
			"error",
			"访问器生成未覆盖全部 schema。"
		)
		var source_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			&"gdscript",
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_INVALID_DATA,
			source_error,
			options,
			false,
			false
		)
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			ERR_INVALID_DATA,
			source_error,
			false,
			emitted_schema_count,
			source_artifact_report,
			input_schema_count,
			skipped_schema_count,
			generation_issues,
			GFVariantData.get_option_dictionary(source_result, "issues_diagnostics")
		)
	var generated_source: String = (
		"%s\n%s"
		% [marker, GFVariantData.get_option_string(source_result, "source"),]
	)
	# 生成器和所有权检查始终使用最终路径，仅实际写入时选择作业暂存文件。
	var write_path: String = output_path
	if _staging != null and not GFVariantData.get_option_bool(options, "dry_run"):
		write_path = _staging.file_for(output_path)
		generation_options = _staging.write_options(output_path, generation_options)
	var artifact_report: Dictionary = _GENERATED_ARTIFACT_REPORT_SCRIPT.save_text(
		write_path,
		generated_source,
		generation_options
	)
	var generate_error: Error = _GENERATED_ARTIFACT_REPORT_SCRIPT.get_error_code(artifact_report)
	var access_skipped: bool = (GFVariantData.get_option_string_name(artifact_report, "status") == _GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_SKIPPED)
	if generate_error != OK:
		return _make_access_result(
			false,
			output_path,
			access_class_name,
			generate_error,
			GFDiagnosticMessage.create(
				"config_pipeline.could_not_generate_the_configuration_accessor",
				"生成配置访问器失败：%s。",
				[error_string(generate_error)]
			),
			access_skipped,
			emitted_schema_count,
			artifact_report,
			input_schema_count,
			skipped_schema_count,
			generation_issues,
			GFVariantData.get_option_dictionary(source_result, "issues_diagnostics")
		)
	var result: Dictionary = _make_access_result(
		true,
		output_path,
		access_class_name,
		OK,
		"",
		false,
		emitted_schema_count,
		artifact_report,
		input_schema_count,
		skipped_schema_count,
		generation_issues,
		GFVariantData.get_option_dictionary(source_result, "issues_diagnostics")
	)
	# 所有权标记已校验为单行。保留生成器行段，避免复制并改写每一项。
	result["source_map"] = source_result.source_map
	result["source_line_offset"] = 1
	result["source_sha256"] = generated_source.sha256_text()
	return result


## 顶层调用只接受限额，创建新会话并在任何深复制前准入选项；阶段间只传递该句柄。
## [br]
## @api private
func _make_build_session(options: Dictionary) -> Dictionary:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options if not options.has("work_budget") else { "work_budget": null })
	if budget.is_ok() and _has_parse_budget_override(options):
		budget = GFConfigWorkBudget.from_options({ "work_budget": null })
	if not budget.admit_value(options, "pipeline.options"):
		return { "work_budget": budget }
	return _author_session(options, budget)


## 读取、布局和作者校验只接收声明的作者参数。消费目标独立传递，只在最终投影时提供给目标阶段。
## [br]
## @api private
static func _author_session(options: Dictionary, budget: GFConfigWorkBudget) -> Dictionary:
	var session_options: Dictionary = _stage_options(options)
	var _limits_removed: bool = session_options.erase("work_limits")
	session_options["work_budget"] = budget
	return session_options


## 投影由调用方传入。项目阶段即使写回同名选项，也不能改变下一次物化的目标。
## [br]
## @api private
static func _stage_options(settings: Dictionary, projection: Variant = null) -> Dictionary:
	var options: Dictionary = _FIELDS.envelope(settings)
	if projection == null:
		var _target_removed: bool = options.erase("consumer_target")
	else:
		options["consumer_target"] = projection
	return options


## 按 UTF-8 码点宽度分块计算文本大小；只检查输入容量，后续解析器负责实际扣除输入额度。
## [br]
## @api private
func _measure_text_input_bytes(text: String, budget: GFConfigWorkBudget) -> int:
	if not budget.check_input_bytes(
		text.length(),
		"pipeline.text_size"
	):
		return 0
	var size_bytes: int = 0
	for index: int in range(text.length()):
		if index % 1024 == 0 and not budget.consume_work(1, "pipeline.text_size"):
			return 0
		var code: int = text.unicode_at(index)
		if code <= 0x7f:
			size_bytes += 1
		elif code <= 0x7ff:
			size_bytes += 2
		elif code <= 0xffff:
			size_bytes += 3
		else:
			size_bytes += 4
		if index % 1024 == 1023 and not budget.check_input_bytes(size_bytes, "pipeline.text_size"):
			return 0
	if not budget.check_input_bytes(size_bytes, "pipeline.text_size"):
		return 0
	return size_bytes


## 构建与导出共享一个新会话；导出专用选项只在导出路径进入复制前准入。
## [br]
## @api private
func _build_profile(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	include_export_options: bool = false
) -> Dictionary:
	if profile == null:
		return _make_profile_failure(
			&"",
			"invalid_pipeline_profile",
			GFDiagnosticMessage.create("config_pipeline.the_table_import_profile_is_empty", "导表 Profile 为空。")
		)
	var profile_id: StringName = profile.profile_id
	var migration: String = _source_contract_error()
	if not migration.is_empty():
		return _make_profile_failure(
			profile_id,
			"source_key_migration_required",
			migration
		)
	var limits: GFConfigWorkBudget = _admit_profile_options(
		profile,
		options,
		include_export_options
	)
	if not limits.is_ok():
		var failure: Dictionary = _make_database_work_failure(limits)
		failure["profile_id"] = profile_id
		return failure
	var fields: _FIELDS = profile._prepare_options(options, "build_options")
	if fields == null:
		return _make_profile_failure(
			profile_id,
			"invalid_option_composition",
			"invalid_option_composition"
		)
	var consumer: Dictionary = profile.resolve_consumer(fields.declarations.overrides)
	if not GFVariantData.get_option_bool(consumer, "success"):
		return _make_profile_failure(
			profile_id,
			"invalid_consumer_target",
			GFDiagnosticMessage.get_field(consumer, "error")
		)
	var effective: Dictionary = consumer["options"]
	if profile.sources.is_empty():
		return _make_profile_failure(
			profile_id,
			"empty_pipeline_sources",
			GFDiagnosticMessage.create("config_pipeline.the_table_import_profile_has_no_table_sources", "导表 Profile 没有配置表来源。")
		)
	var session: GFConfigOptionsResult = _make_profile_build_session(
		profile,
		effective,
		include_export_options,
		fields
	)
	if not session.success:
		return _make_profile_failure(
			profile_id,
			"invalid_option_composition",
			session.error
		)
	var build_options: Dictionary = session.options
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(build_options)
	var build_result: Dictionary = (
		_build_database(
			profile.sources,
			build_options,
			consumer.get("target")
		)
		if budget.is_ok()
		else _make_database_work_failure(budget)
	)
	build_result["profile_id"] = profile_id
	build_result["output_path"] = profile.resolve_output_path(effective)
	build_result["consumer_target"] = GFVariantData.get_option_string(effective, "target")
	return build_result


## 先解析有限限额并准入本次操作的可复制字段，再合成选项；嵌套构建复用同一会话。
## [br]
## @api private
func _make_profile_build_session(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	include_export_options: bool,
	fields: _FIELDS = null
) -> GFConfigOptionsResult:
	var budget: GFConfigWorkBudget = _admit_profile_options(
		profile,
		options,
		include_export_options
	)
	if not budget.is_ok():
		return GFConfigOptionsResult.accepted({ "work_budget": budget })
	# 先保留回调返回的参数图，外层只负责分离预算。计划在校验参数后统一冻结。
	var resolved: GFConfigOptionsResult = profile._resolve_options(
		fields,
		"build_options",
		options
	)
	if not resolved.success:
		return resolved
	var settings: Dictionary = resolved.options
	return GFConfigOptionsResult.accepted(_author_session(settings, budget))


## 在执行项目回调或复制声明前检查整个输入选项的工作预算。
## [br]
## @api private
func _admit_profile_options(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	include_export_options: bool
) -> GFConfigWorkBudget:
	var limits: Dictionary = {}
	var option_layers: Array[Dictionary] = [
		profile.build_options,
		GFVariantData.as_dictionary(options.get("build_options")),
		options,
	]
	for layer: Dictionary in option_layers:
		if layer.has("work_budget") or _has_parse_budget_override(layer):
			return GFConfigWorkBudget.from_options({ "work_budget": null })
		if layer.has("work_limits"):
			var limit_check: GFConfigWorkBudget = GFConfigWorkBudget.from_options({ "work_limits": layer["work_limits"] })
			if not limit_check.is_ok():
				return limit_check
			limits.merge(
				GFVariantData.get_option_dictionary(layer, "work_limits"),
				true
			)
	# 与 make_build_options 一致：嵌套选项按维合并，直接字段整体替换。
	if options.has("work_limits"):
		limits = GFVariantData.get_option_dictionary(options, "work_limits")
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.new(limits)
	var admitted_options: Dictionary = options
	if not include_export_options:
		if not budget.consume_work(
			options.size(),
			"pipeline.profile_option_filter"
		):
			return budget
		admitted_options = options.duplicate(false)
		var _save_removed: bool = admitted_options.erase("save_options")
		var _access_removed: bool = admitted_options.erase("access_options")
	if not budget.admit_value(
		[
			admitted_options,
			profile.build_options,
			profile.metadata,
		],
		"pipeline.profile_options"
	):
		return budget
	if include_export_options and not budget.admit_value(
		[profile.save_options, profile.access_options],
		"pipeline.profile_export_options"
	):
		return budget
	return budget


## 来源选项不能另起预算；Resource 值仅作为叶引用准入，不读取其中属性。
## [br]
## @api private
func _admit_source_options(source: GFConfigPipelineTableSource, options: Dictionary) -> Dictionary:
	if source == null:
		return _make_table_failure(
			&"",
			"invalid_table_source",
			GFDiagnosticMessage.create("config_pipeline.the_table_source_declaration_is_empty", "表来源声明为空。")
		)
	if source.parse_options.has("work_limits") or source.parse_options.has("work_budget"):
		return _make_work_failure(
			source,
			GFConfigWorkBudget.from_options({ "work_budget": null })
		)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	if not budget.admit_value(
		[
			source.parse_options,
			source.schema_options,
			source.metadata,
			source.schema,
		],
		"pipeline.source_options"
	):
		return _make_work_failure(source, budget)
	return {}


## 解析选项只声明格式行为，不允许覆盖流水线总预算。
## [br]
## @api private
func _has_parse_budget_override(options: Dictionary) -> bool:
	var parse_options: Dictionary = GFVariantData.as_dictionary(options.get("parse_options"))
	return parse_options.has("work_limits") or parse_options.has("work_budget")


## 预算失败只交付固定形状的诊断，不附带尚可消费的表或 IR。
## [br]
## @api private
func _make_work_failure(source: GFConfigPipelineTableSource, budget: GFConfigWorkBudget) -> Dictionary:
	var budget_report: Dictionary = budget.get_report()
	var result: Dictionary = _make_table_failure(
		source.get_table_key() if source != null else &"",
		GFVariantData.get_option_string(budget_report, "error_kind"),
		GFDiagnosticMessage.get_field(budget_report, "error"),
		{ "source": source.source_path if source != null else "", "budget_report": budget_report }
	)
	result["ir"] = null
	result["error_kind"] = GFVariantData.get_option_string(budget_report, "error_kind")
	result["budget_report"] = budget_report
	return result


## 构建开始前的预算失败没有部分数据库或表结果。
## [br]
## @api private
func _make_database_work_failure(budget: GFConfigWorkBudget) -> Dictionary:
	var result: Dictionary = _make_work_failure(null, budget)
	var _table_removed: bool = result.erase("table")
	result["database"] = null
	result["table_results"] = []
	return result


## 同批来源共享一个已准入的构建会话，只在整批成功后交付数据库及 IR。
## [br]
## @api private
func _build_database(
	sources: Array,
	options: Dictionary,
	projection: Variant
) -> Dictionary:
	if options.has("export_progress"):
		return _make_profile_failure(
			&"",
			"reserved_export_progress",
			"reserved_export_progress"
		)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	if not budget.admit_value(sources, "pipeline.sources"):
		return _make_database_work_failure(budget)
	var compilation_ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
		GFVariantData.get_option_string_name(
			options,
			"database_id",
			&""
		),
		GFVariantData.get_option_string(options, "version"),
		_FIELDS.declared_options(options, "metadata")
	)
	var database_id: StringName = compilation_ir.get_database_id()
	var report_builder: GFConfigValidationReport = GFConfigValidationReport.new()
	var report: Dictionary = report_builder.make_report(database_id)
	var table_results: Array[Dictionary] = []
	var registered_table_keys: Dictionary = {}
	var all_tables_succeeded: bool = true
	var validation_budget: Dictionary = {}
	if sources.is_empty():
		var _empty_ir_seal_result: Dictionary = compilation_ir.seal()
		report_builder.add_issue(
			report,
			"error",
			"empty_table_sources",
			database_id,
			null,
			&"sources",
			GFDiagnosticMessage.create("config_pipeline.the_configuration_database_has_no_table_sources", "配置数据库没有表来源。"),
			{}
		)
		report_builder.finalize_report(report)
		return {
			"success": false,
			"database": null,
			"ir": null,
			"report": report,
			"table_results": table_results,
			"error": "配置数据库没有表来源。",
		}

	for source_value: Variant in sources:
		if not (source_value is GFConfigPipelineTableSource):
			var invalid_source_result: Dictionary = _make_table_failure(
				&"",
				"invalid_table_source",
				GFDiagnosticMessage.create("config_pipeline.source.declaration_type_invalid", "表来源声明必须是 GFConfigPipelineTableSource。")
			)
			table_results.append(_duplicate_result_dictionary(invalid_source_result))
			report_builder.merge_report(
				report,
				GFVariantData.get_option_dictionary(invalid_source_result, "report"),
				true
			)
			all_tables_succeeded = false
			continue

		var source: GFConfigPipelineTableSource = source_value
		if _staging != null:
			if _staging.is_cancelled():
				return {
					"success": false,
					"error": "cancelled",
					"report": report,
				}
			_staging.report_progress(
				source.table_name,
				table_results.size(),
				sources.size()
			)
		var table_result: Dictionary = _compile_table(
			source,
			options,
			validation_budget
		)
		table_results.append(_duplicate_result_dictionary(table_result))
		report_builder.merge_report(
			report,
			GFVariantData.get_option_dictionary(table_result, "report"),
			true
		)
		if GFVariantData.get_option_bool(table_result, "success"):
			var table_ir: GFConfigPipelineTableIR = _get_table_ir_from_result(table_result)
			if table_ir == null:
				all_tables_succeeded = false
				continue
			var table_key: StringName = table_ir.get_table_name()
			if registered_table_keys.has(table_key):
				report_builder.add_issue(
					report,
					"error",
					"duplicate_table_source",
					database_id,
					null,
					&"sources",
					GFDiagnosticMessage.create(
						"config_pipeline.database.duplicate_table_source",
						"配置数据库有重复表来源：%s。",
						[String(table_key)]
					),
					{ "table_name": table_key }
				)
				all_tables_succeeded = false
				continue

			registered_table_keys[table_key] = true
			var add_result: Dictionary = compilation_ir.add_table(table_ir)
			if not GFVariantData.get_option_bool(add_result, "success"):
				report_builder.add_issue(
					report,
					"error",
					"table_registration_failed",
					database_id,
					null,
					&"sources",
					GFDiagnosticMessage.get_field(add_result, "error"),
					{ "table_name": table_key }
				)
				all_tables_succeeded = false
		else:
			all_tables_succeeded = false
		if not budget.is_ok() or GFVariantData.get_option_string(table_result, "error_kind").begins_with("config_work_"):
			report_builder.finalize_report(report)
			var budget_failure: Dictionary = {
				"success": false,
				"database": null,
				"ir": null,
				"report": report,
				"table_results": table_results,
				"error_kind": GFVariantData.get_option_string(table_result, "error_kind"),
				"budget_report": table_result.get(
					"budget_report",
					budget.get_report()
				),
			}
			GFDiagnosticMessage.set_field(
				budget_failure,
				"error",
				GFDiagnosticMessage.get_field(table_result, "error")
			)
			return budget_failure

	if not all_tables_succeeded:
		report_builder.finalize_report(report)
		return {
			"success": false,
			"database": null,
			"ir": null,
			"report": report,
			"table_results": table_results,
			"error": "配置数据库有表构建失败。",
			"budget_report": budget.get_report(),
		}

	var seal_result: Dictionary = compilation_ir.seal()
	if not GFVariantData.get_option_bool(seal_result, "success"):
		report_builder.add_issue(
			report,
			"error",
			"pipeline_ir_seal_failed",
			database_id,
			null,
			&"ir",
			GFDiagnosticMessage.get_field(seal_result, "error"),
			{}
		)
		all_tables_succeeded = false
	var policy: Variant = options.get("author_validation_policy", "block")
	if policy not in ["block", "report"]:
		return {
			"success": false,
			"error": "invalid_author_validation_policy",
			"report": report,
		}
	var target_result: Dictionary = _materialize_database(compilation_ir, options)
	if (
		policy == "report"
		and projection != null
		and target_result.get("error_kind") == "database_validation_failed"
	):
		var findings: Dictionary = target_result.report
		for finding: Dictionary in findings.issues:
			if finding.get("severity") == "error":
				finding["severity"] = "warning"
				finding["author_severity"] = "error"
		findings["warning_count"] = GFVariantData.get_option_int(findings, "warning_count") + GFVariantData.get_option_int(findings, "error_count")
		findings["error_count"] = 0
		report_builder.finalize_report(findings)
		target_result["success"] = true
		target_result["error"] = ""
		target_result["error_kind"] = ""
	var report_target: StringName = &""
	if projection != null and GFVariantData.get_option_bool(target_result, "success"):
		report_builder.merge_report(
			report,
			GFVariantData.get_option_dictionary(target_result, "report")
		)
		target_result = _materialize_database(
			compilation_ir,
			options,
			projection
		)
		if projection is GFConfigPipelineConsumerTarget:
			var selected: GFConfigPipelineConsumerTarget = projection
			report_target = selected.target_id
	var database: GFConfigDatabaseResource = _get_database_from_result(target_result)
	if database == null:
		all_tables_succeeded = false
	var database_report: Dictionary = GFVariantData.get_option_dictionary(target_result, "report")
	if not database_report.is_empty():
		_merge_scoped_report(
			report_builder,
			report,
			database_report,
			report_target
		)
	if not GFVariantData.get_option_bool(target_result, "success"):
		all_tables_succeeded = false

	report_builder.finalize_report(report)
	var message_report: Dictionary = {
		"success": all_tables_succeeded and GFVariantData.get_option_bool(report, "ok"),
		"database": database if all_tables_succeeded and GFVariantData.get_option_bool(report, "ok") else null,
		"ir": target_result.get("ir") if all_tables_succeeded and GFVariantData.get_option_bool(report, "ok") else null,
		"author_ir": compilation_ir if all_tables_succeeded and GFVariantData.get_option_bool(report, "ok") else null,
		"report": report,
		"table_results": table_results,
		"budget_report": budget.get_report(),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		GFDiagnosticMessage.get_field(target_result, "error")
	)
	return message_report


## 通过 Reader 读取来源，再把原始读取结果交给统一的布局及校验链路，保持来源收据随编译结果传递。
## [br]
## @api private
func _compile_table(
	source: GFConfigPipelineTableSource,
	options: Dictionary,
	validation_budget: Dictionary = {}
) -> Dictionary:
	var source_failure: Dictionary = _admit_source_options(source, options)
	if not source_failure.is_empty():
		return source_failure
	var read_result: Dictionary = _reader_stage.read_source(source, options)
	var compile_result: Dictionary = _compile_table_from_reader_result(
		source,
		read_result,
		options,
		validation_budget
	)
	var source_receipt: Dictionary = GFVariantData.get_option_dictionary(read_result, "source_receipt")
	if not source_receipt.is_empty():
		compile_result["source_receipt"] = source_receipt.duplicate(true)
	return compile_result


## 交接实际入口，避免同文件的两个内部提交阶段被误判为同一实现。
## [br]
## @api private
func _commit_entry() -> String:
	var script: Script = _commit_stage.get_script()
	return _loader.entry_name(script) if _loader != null else script.resource_path


## 后台任务只在工作进程生成产物。宿主在同一加载边界中独立绑定真正接管文件事务的提交阶段。
## [br]
## @api private
func _delivery_commit(profile: GFConfigPipelineProfile) -> Dictionary:
	var resolver: _LOADER = _LOADER.new()
	var owners: Array[Script] = _script_owners(profile)
	var _source: Dictionary = _describe_stage(
		_commit_stage.get_stage_descriptor(),
		_commit_stage,
		GFConfigPipelineCommitStage,
		owners,
		resolver
	)
	var stage: GFConfigPipelineCommitStage = resolver.instantiate(_commit_stage, GFConfigPipelineCommitStage) as GFConfigPipelineCommitStage
	if stage == null:
		return {}
	var result: Dictionary = _describe_stage(
		stage.get_stage_descriptor(),
		stage,
		GFConfigPipelineCommitStage,
		owners,
		resolver
	)
	if GFVariantData.get_option_bool(result, "unresolved_script_host") or GFVariantData.get_option_bool(result, "invalid_inputs"):
		return {}
	return {
		"owner": stage,
		"entry": result.implementation_entry,
		"hosts": result.script_hosts,
	}


## 仅将当前任务与流水线的实际脚本链用作可能的内部类宿主。
## [br]
## @api private
func _script_owners(profile: GFConfigPipelineProfile) -> Array[Script]:
	var owners: Array[Script] = []
	for component: Object in [profile, self]:
		var owner: Script = component.get_script() if component != null else null
		while owner != null:
			if owner is GDScript and not owner.resource_path.is_empty():
				owners.append(owner)
			owner = owner.get_base_script()
	return owners


## 按阶段顺序记录编译来源、实现和声明。
## [br]
## @api private
func _collect_stage_descriptors(profile: GFConfigPipelineProfile, resolver: _LOADER = null) -> Array[Dictionary]:
	if resolver == null:
		resolver = _loader if _loader != null else _LOADER.new()
	var owners: Array[Script] = _script_owners(profile)
	var descriptors: Array[Dictionary] = [
		_describe_stage(
			_reader_stage.get_stage_descriptor(),
			_reader_stage,
			GFConfigPipelineReaderStage,
			owners,
			resolver
		),
		_describe_stage(
			_layout_stage.get_stage_descriptor(),
			_layout_stage,
			GFConfigPipelineLayoutStage,
			owners,
			resolver
		),
		_describe_stage(
			_validation_stage.get_stage_descriptor(),
			_validation_stage,
			GFConfigPipelineValidationStage,
			owners,
			resolver
		),
		_describe_stage(
			_target_stage.get_stage_descriptor(),
			_target_stage,
			GFConfigPipelineTargetStage,
			owners,
			resolver
		),
		_describe_stage(
			_commit_stage.get_stage_descriptor(),
			_commit_stage,
			GFConfigPipelineCommitStage,
			owners,
			resolver
		),
	]
	var target: Dictionary = descriptors[3]
	target["pipeline"] = _describe_implementation(
		self,
		get_implementation_descriptor(),
		owners,
		resolver,
		&"get_implementation_descriptor"
	)
	target["access_generator"] = _describe_implementation(
		_access_generator,
		_access_generator.get_stage_descriptor(),
		owners,
		resolver
	)
	return descriptors


## 保留阶段契约与已知来源。记录能核对的具体实现和配置。
## [br]
## @api private
func _describe_stage(
	descriptor: Dictionary,
	stage: RefCounted,
	builtin: Script,
	owners: Array[Script],
	resolver: _LOADER
) -> Dictionary:
	var result: Dictionary = descriptor.duplicate(true)
	var script: Script = stage.get_script()
	if not result.has("implementation_path"):
		result["implementation_path"] = script.resource_path.get_slice("::", 0)
	if script == builtin:
		if not result.has("implementation_variant"):
			result["implementation_variant"] = "builtin"
		result["configuration_key"] = ""
		result["required_implementation_dependencies"] = result.get("implementation_dependencies", [])
	result.merge(
		_describe_implementation(
			stage,
			result,
			owners,
			resolver
		),
		true
	)
	return result


## 文件保护来自声明和实际脚本链。实现身份不完整时保留文件清单，只撤销来源证明。
## [br]
## @api private
func _describe_implementation(
	component: RefCounted,
	descriptor: Dictionary,
	owners: Array[Script],
	resolver: _LOADER,
	identity_method: StringName = &"get_stage_descriptor"
) -> Dictionary:
	var concrete: Script = component.get_script()
	var invalid: Dictionary = { "source_declared": false, "invalid_inputs": true }
	var dependencies: PackedStringArray = []
	var required: PackedStringArray = []
	for field: String in ["implementation_dependencies", "required_implementation_dependencies"]:
		var values: Variant = descriptor.get(field, [])
		if not values is Array and not values is PackedStringArray:
			return invalid
		if len(values) > 256:
			return invalid
		for value: Variant in values:
			if not value is String or str(value).is_empty():
				return invalid
			var path: String = value
			if not dependencies.has(path):
				var _added_dependency: bool = dependencies.append(path)
			if field == "required_implementation_dependencies" and not required.has(path):
				var _added_required: bool = required.append(path)

	var source: Variant = descriptor.get("implementation_path", "")
	if not source is String:
		return invalid
	var primary: String = source
	var evidence: Dictionary = {}
	var embedded: Dictionary[Script, bool] = {}
	var script: Script = concrete
	while script != null:
		var path: String = script.resource_path.get_slice("::", 0)
		if path.is_empty():
			embedded[script] = true
		else:
			evidence[path] = resolver.digests(script)
			if primary.is_empty():
				primary = path
			elif primary != path:
				if not dependencies.has(path):
					var _added_dependency: bool = dependencies.append(path)
				if not required.has(path):
					var _added_required: bool = required.append(path)
		script = script.get_base_script()

	if not embedded.is_empty():
		var candidates: Array[Script] = owners.duplicate()
		var hosts: PackedStringArray = GFVariantData.get_option_packed_string_array(descriptor, "required_implementation_dependencies").duplicate()
		if embedded.has(concrete) and not str(source).is_empty():
			var _added_host: bool = hosts.append(primary)
		for path: String in hosts:
			var candidate: Script = ResourceLoader.get_cached_ref(path) as Script
			if candidate != null:
				candidates.append(candidate)
		for inner: Script in embedded.keys():
			var host: Script = resolver.resolve_host(inner, candidates)
			if host != null:
				evidence[host.resource_path] = resolver.digests(host)
				var _resolved: bool = embedded.erase(inner)
		for path: String in evidence:
			if path != primary and not dependencies.has(path):
				var _added_dependency: bool = dependencies.append(path)
			if path != primary and not required.has(path):
				var _added_required: bool = required.append(path)
	var result: Dictionary = {
		"implementation_path": primary,
		"implementation_entry": resolver.entry_name(concrete),
		"implementation_dependencies": dependencies,
		"required_implementation_dependencies": required,
		"source_declared": false,
	}
	if not evidence.is_empty():
		result["script_hosts"] = evidence
	if not embedded.is_empty():
		result["unresolved_script_host"] = true
		return result
	var variant_id: Variant = descriptor.get("implementation_variant")
	var version: Variant = descriptor.get("implementation_version")
	var config: Variant = descriptor.get("configuration_key")
	if (
		concrete == null
		or not concrete.has_script_method(identity_method)
		or not descriptor.has("implementation_path")
		or str(source).is_empty()
		or not variant_id is String
		or not config is String
		or not version is int
		or str(variant_id).strip_edges().is_empty()
		or str(variant_id).length() > 4096
		or str(config).length() > 65536
		or GFVariantData.get_option_int(descriptor, "implementation_version") < 1
	):
		return result
	result["source_declared"] = true
	result["implementation_version"] = version
	result["implementation_variant"] = variant_id
	result["configuration_key"] = config
	return result


## 依次执行布局解码和表校验，由各阶段解释前一阶段失败；来源收据由读取调用方统一附加。
## [br]
## @api private
func _compile_table_from_reader_result(
	source: GFConfigPipelineTableSource,
	read_result: Dictionary,
	options: Dictionary,
	validation_budget: Dictionary = {}
) -> Dictionary:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	if not budget.is_ok():
		return _make_work_failure(source, budget)
	var layout_result: Dictionary = _layout_stage.decode_source(
		source,
		read_result,
		options
	)
	if not budget.is_ok():
		return _make_work_failure(source, budget)
	if GFVariantData.get_option_bool(layout_result, "success"):
		if not budget.admit_value(layout_result, "pipeline.layout"):
			return _make_work_failure(source, budget)
		var budget_failure: Dictionary = _check_validation_cell_budget(
			source,
			layout_result,
			options,
			validation_budget
		)
		if not budget_failure.is_empty():
			return budget_failure
	var stage: GFConfigPipelineValidationStage = _validation_stage
	var previous: bool = stage._report_rule_source
	stage._report_rule_source = _report_rule_source
	var compile_result: Dictionary = stage.compile_table(
		source,
		layout_result,
		options
	)
	stage._report_rule_source = previous
	if not budget.is_ok():
		return _make_work_failure(source, budget)
	return compile_result


## 限定内置诊断的作用域。项目阶段在同步和后台收到相同的参数，嵌套调用结束后恢复上层设置。
## [br]
## @api private
func _materialize_database(
	ir: GFConfigPipelineIR,
	author_options: Dictionary,
	projection: Variant = null
) -> Dictionary:
	var options: Dictionary = _stage_options(author_options, projection)
	var stage: GFConfigPipelineTargetStage = _target_stage
	var previous: bool = stage._report_rule_source
	stage._report_rule_source = _report_rule_source
	var result: Dictionary = stage.materialize_database(ir, options)
	stage._report_rule_source = previous
	return result


## 对实际解析记录计数，先扣除同批来源共享预算，再进入语义校验；缺省 -1 保持原行为。
## [br]
## @api private
func _check_validation_cell_budget(
	source: GFConfigPipelineTableSource,
	layout: Dictionary,
	options: Dictionary,
	budget: Dictionary
) -> Dictionary:
	var raw_limit: Variant = options.get("max_validation_cells", -1)
	if not raw_limit is int or GFVariantData.to_int(raw_limit) < -1:
		return _make_table_failure(
			source.get_table_key(),
			"invalid_validation_cell_budget",
			GFDiagnosticMessage.create("config_pipeline.max_validation_cells_must_be_1_or_a", "max_validation_cells 必须为 -1 或非负整数。"),
			{ "source": source.source_path }
		)
	var limit: int = raw_limit
	if limit == -1:
		return {}
	var data: Variant = layout.get("data")
	var rows: Array = GFVariantData.as_array(data)
	if data is Dictionary:
		var keyed_rows: Dictionary = data
		rows = keyed_rows.values()
	var remaining: int = GFVariantData.get_option_int(
		budget,
		"remaining",
		limit
	)
	var cells: int = 0
	for row_value: Variant in rows:
		if row_value is Dictionary:
			var row: Dictionary = row_value
			cells += row.size()
		if cells > remaining:
			return _make_table_failure(
				source.get_table_key(),
				"validation_cell_budget_exceeded",
				GFDiagnosticMessage.create("config_pipeline.configuration_tables_exceed_the_combined_cell_limit_for", "配置表超过本次累计校验单元格预算。"),
				{
					"source": source.source_path,
					"max_validation_cells": limit,
					"remaining_cells": remaining,
					"table_cells_at_least": cells,
				}
			)
	budget["remaining"] = remaining - cells
	return {}


## 编译失败时保留报告与来源收据；成功必须携带 Table IR，再物化资源并补齐编译上下文，缺少 IR 或目标失败转为统一表错误。
## [br]
## @api private
func _materialize_table_compile_result(compile_result: Dictionary, options: Dictionary) -> Dictionary:
	if not GFVariantData.get_option_bool(compile_result, "success"):
		var message_report: Dictionary = {
			"success": false,
			"table": null,
			"ir": null,
			"report": GFVariantData.get_option_dictionary(compile_result, "report"),
			"source_path": GFVariantData.get_option_string(compile_result, "source_path"),
			"format": GFVariantData.get_option_string_name(
				compile_result,
				"format",
				_FORMAT_AUTO
			),
			"source_receipt": (GFVariantData.get_option_dictionary(compile_result, "source_receipt").duplicate(true)),
			"error_kind": GFVariantData.get_option_string(compile_result, "error_kind"),
			"budget_report": GFVariantData.get_option_dictionary(compile_result, "budget_report"),
		}
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.get_field(compile_result, "error")
		)
		return message_report

	var table_ir: GFConfigPipelineTableIR = _get_table_ir_from_result(compile_result)
	if table_ir == null:
		var missing_ir_result: Dictionary = _make_table_failure(
			&"",
			"missing_table_ir",
			GFDiagnosticMessage.create("config_pipeline.the_validation_stage_succeeded_without_returning_table_ir", "Validation 阶段成功但未返回 Table IR。"),
			{ "source": GFVariantData.get_option_string(compile_result, "source_path") }
		)
		missing_ir_result["source_receipt"] = (GFVariantData.get_option_dictionary(compile_result, "source_receipt").duplicate(true))
		return missing_ir_result
	var target_result: Dictionary = _target_stage.materialize_table(table_ir, options)
	if not GFVariantData.get_option_bool(target_result, "success"):
		var target_failure: Dictionary = _make_table_failure(
			table_ir.get_table_name(),
			GFVariantData.get_option_string(
				target_result,
				"error_kind",
				"table_target_failed"
			),
			GFDiagnosticMessage.get_field(target_result, "error"),
			{ "source": table_ir.get_source_path(), "actual_value": table_ir.get_source_format(), }
		)
		target_failure["source_receipt"] = (GFVariantData.get_option_dictionary(compile_result, "source_receipt").duplicate(true))
		return target_failure
	target_result["report"] = GFVariantData.get_option_dictionary(compile_result, "report")
	target_result["source_path"] = table_ir.get_source_path()
	target_result["format"] = table_ir.get_source_format()
	target_result["source_receipt"] = (GFVariantData.get_option_dictionary(compile_result, "source_receipt").duplicate(true))
	target_result["ir"] = table_ir
	return target_result


## 从结果字段读取 TableIR；值类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_table_ir_from_result(result: Dictionary) -> GFConfigPipelineTableIR:
	var ir_value: Variant = GFVariantData.get_option_value(result, "ir")
	if ir_value is GFConfigPipelineTableIR:
		var table_ir: GFConfigPipelineTableIR = ir_value
		return table_ir
	return null


## 预检和提交使用相同的根与元数据，避免阶段判断依赖入口。
## [br]
## @api private
func _commit_options(root: String) -> Dictionary:
	return {
		"allowed_roots": PackedStringArray([root]),
		"metadata": { "artifact_owner": _ARTIFACT_OWNER },
	}


## 优先使用 error，缺失时用 status；存在 issues 时追加分号分隔的诊断。
## [br]
## @api private
## [br]
func _join_commit_error(result: Dictionary) -> Variant:
	var message: Variant = GFDiagnosticMessage.get_field(result, "error")
	if GFDiagnosticMessage.raw_text(message).is_empty():
		message = GFVariantData.get_option_string(result, "status")
	var issues_value: Variant = GFVariantData.get_option_value(result, "issues")
	if issues_value is PackedStringArray:
		var issues: PackedStringArray = issues_value
		if not issues.is_empty():
			return GFDiagnosticMessage.create(
				"config_pipeline.error_with_details",
				"%s %s",
				[message, "; ".join(issues)]
			)
	return message


## 构造表编译失败结果，并通过 GFConfigValidationReport 创建错误报告。
## [br]
## @api private
## [br]
func _make_table_failure(
	table_name: StringName,
	kind: String,
	message: Variant,
	context: Dictionary = {}
) -> Dictionary:
	var report: Dictionary = GFConfigValidationReport.new().make_error_report(
		table_name,
		kind,
		message,
		context
	)
	var message_report: Dictionary = {
		"success": false,
		"table": null,
		"report": report,
		"source_path": GFVariantData.get_option_string(context, "source"),
		"format": GFVariantData.get_option_string_name(
			context,
			"actual_value",
			_FORMAT_AUTO
		),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 构造保存结果，并从 artifact_report 投影状态、写入、变更和 dry-run 字段。
## [br]
## @api private
## [br]
func _make_save_result(
	success: bool,
	output_path: String,
	output_format: StringName,
	error_code: Error,
	message: Variant,
	artifact_report: Dictionary = {}
) -> Dictionary:
	var message_report: Dictionary = {
		"success": success,
		"path": output_path,
		"format": output_format,
		"error_code": error_code,
		"artifact_report": artifact_report.duplicate(true),
		"status": GFVariantData.get_option_string_name(artifact_report, "status"),
		"written": GFVariantData.get_option_bool(artifact_report, "written"),
		"changed": GFVariantData.get_option_bool(artifact_report, "changed"),
		"dry_run": GFVariantData.get_option_bool(artifact_report, "dry_run"),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 构造 Profile 导出失败结果，数据库为空且 table_results 为空数组。
## [br]
## @api private
## [br]
func _make_profile_failure(
	profile_id: StringName,
	kind: String,
	message: Variant,
	context: Dictionary = {}
) -> Dictionary:
	var report: Dictionary = GFConfigValidationReport.new().make_error_report(
		profile_id,
		kind,
		message,
		context
	)
	var message_report: Dictionary = {
		"success": false,
		"database": null,
		"report": report,
		"table_results": [],
		"profile_id": profile_id,
		"output_path": GFVariantData.get_option_string(context, "output_path"),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 汇集各阶段报告并复制报告容器；恢复要求、动作和恢复事务只取自事务结果，不把导出失败本身等同于可执行恢复。
## [br]
## @api private
func _make_profile_export_result(
	success: bool,
	build_result: Dictionary,
	save_result: Dictionary,
	access_result: Dictionary,
	profile_id: StringName,
	output_path: String,
	message: Variant,
	manifest_path: String = "",
	manifest_result: Dictionary = {},
	manifest: Dictionary = {},
	transaction_result: Dictionary = {},
	source_validation_report: Dictionary = {}
) -> Dictionary:
	var recovery_required: bool = GFVariantData.get_option_bool(transaction_result, "recovery_required")
	var message_report: Dictionary = {
		"success": success,
		"database": _get_database_from_result(build_result),
		"report": GFVariantData.get_option_dictionary(build_result, "report"),
		"table_results": GFVariantData.get_option_array(build_result, "table_results"),
		"build_result": _duplicate_database_result_dictionary(build_result),
		"save_result": save_result.duplicate(true),
		"access_result": access_result.duplicate(true),
		"manifest_path": manifest_path,
		"manifest": manifest.duplicate(true),
		"manifest_result": manifest_result.duplicate(true),
		"profile_id": profile_id,
		"output_path": output_path,
		"transaction_result": transaction_result.duplicate(true),
		"source_validation_report": source_validation_report.duplicate(true),
		"recovery_required": recovery_required,
		"recovery_action": ((GFVariantData.get_option_string_name(transaction_result, "recovery_action")) if recovery_required else &""),
		"recovery_transaction": ((GFVariantData.get_option_dictionary(transaction_result, "recovery_transaction").duplicate(true)) if recovery_required else {}),
	}
	if build_result.has("dry_run"):
		message_report["dry_run"] = build_result["dry_run"]
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 仅在调用方要求且处于 Editor 时请求 EditorFileSystem 扫描。
## [br]
## @api private
## [br]
func _scan_filesystem_if_needed(scan_filesystem: bool) -> void:
	if scan_filesystem:
		preload("gf_config_resource_scan.gd").request()


## manifest 路径非空且 write_manifest 或显式路径至少一项成立时返回 true。
## [br]
## @api private
## [br]
func _should_write_manifest(options: Dictionary, manifest_path: String) -> bool:
	if manifest_path.is_empty():
		return false
	return (GFVariantData.get_option_bool(options, "write_manifest") or not GFVariantData.get_option_string(options, "manifest_path").is_empty())


## 从 manifest_options 副本读取配置，并补入顶层提供但内层缺少的三个输出许可项。
## [br]
## @api private
## [br]
func _make_manifest_options(options: Dictionary) -> Dictionary:
	var result: Dictionary = _FIELDS.envelope(_FIELDS.declared_options(options, "manifest_options"))
	for key: String in PackedStringArray(
		[
			"allow_gf_source_output",
			"allow_parent_output_path",
			"allow_unowned_overwrite",
		]
	):
		if options.has(key) and not result.has(key):
			result[key] = options[key]
	return result


## 构造 access 生成结果，记录输入/输出/跳过 schema 数及产物报告。
## [br]
## @api private
## [br]
func _make_access_result(
	success: bool,
	output_path: String,
	access_class_name: String,
	error_code: Error,
	message: Variant,
	skipped: bool,
	schema_count: int,
	artifact_report: Dictionary = {},
	input_schema_count: int = -1,
	skipped_schema_count: int = 0,
	issues: PackedStringArray = PackedStringArray(),
	bindings: Dictionary = {}
) -> Dictionary:
	var resolved_input_schema_count: int = (schema_count if input_schema_count < 0 else input_schema_count)
	var message_report: Dictionary = {
		"success": success,
		"skipped": skipped,
		"path": output_path,
		"class_name": access_class_name,
		"schema_count": schema_count,
		"input_schema_count": resolved_input_schema_count,
		"emitted_schema_count": schema_count,
		"skipped_schema_count": skipped_schema_count,
		"issues": issues.duplicate(),
		"issues_diagnostics": bindings.duplicate(true),
		"error_code": error_code,
		"artifact_report": artifact_report.duplicate(true),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 按数据库 table ID 顺序收集非空 schema；缺少 schema 时合成 table_name 记录。
## [br]
## @api private
## [br]
func _collect_access_schemas(database: GFConfigDatabaseResource) -> Array:
	var schemas: Array = []
	if database == null:
		return schemas

	var table_ids: PackedStringArray = database.get_table_ids()
	for table_id: String in table_ids:
		var table_resource: GFConfigTableResource = database.get_table_resource(
			StringName(table_id),
			false
		)
		if table_resource == null:
			continue
		if table_resource.schema != null:
			schemas.append(table_resource.schema)
		else:
			schemas.append({ "table_name": table_resource.get_table_key() })
	return schemas


## 从作者 IR 补全已校验脚本的唯一声明位置。
## [br]
## @api private
static func _resolve_trace_location(ir: GFConfigPipelineIR, location: Dictionary) -> Dictionary:
	if not location.ok:
		return location
	var table: GFConfigPipelineTableIR = ir.get_table(GFVariantData.get_option_string_name(location, "table"))
	var source_path: String = location.source_path
	if table == null or table.get_source_path().simplify_path() != source_path.simplify_path():
		return { "ok": false, "status": &"unavailable" }
	var origin: Dictionary = table.get_declaration_location(GFVariantData.get_option_string_name(location, "field"))
	if origin.is_empty():
		return { "ok": false, "status": &"unavailable" }
	# 工作表选择来自本次构建的物理来源，连同空值一起覆盖来源声明中的默认选项。
	location.merge(origin, true)
	return location


## 从结果字段读取数据库资源；值类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_database_from_result(result: Dictionary) -> GFConfigDatabaseResource:
	var database_value: Variant = GFVariantData.get_option_value(result, "database")
	if database_value is GFConfigDatabaseResource:
		var database: GFConfigDatabaseResource = database_value
		return database
	return null


## 复制表结果的报告字段，排除 table 和 ir 资源入口，供汇总报告持有。
## [br]
## @api private
func _duplicate_result_dictionary(result: Dictionary) -> Dictionary:
	return _duplicate_dictionary_without_keys(
		result,
		{ "table": true, "ir": true }
	)


## 复制数据库构建结果的报告字段，排除 database 和 ir 入口；其他字段按通用 Variant 副本规则处理。
## [br]
## @api private
func _duplicate_database_result_dictionary(result: Dictionary) -> Dictionary:
	return _duplicate_dictionary_without_keys(
		result,
		{ "database": true, "ir": true }
	)


## 保留原键并逐值调用 Variant 副本规则，跳过指定键；复制容器不承诺隔离其中的 Object 身份。
## [br]
## @api private
func _duplicate_dictionary_without_keys(result: Dictionary, skipped_keys: Dictionary) -> Dictionary:
	var copy: Dictionary = {}
	for key: Variant in result.keys():
		if skipped_keys.has(key):
			continue
		copy[key] = GFVariantData.duplicate_graph(result[key])
	return copy


## 只在已有文件将被覆盖且未显式允许非受管覆盖时检查 GF 所有权；关闭覆盖时由后续保存策略负责跳过。
## [br]
## @api private
func _validate_existing_artifact_ownership(
	output_path: String,
	artifact_kind: StringName,
	options: Dictionary,
	generator: GFConfigAccessGenerator = null
) -> Variant:
	if not FileAccess.file_exists(output_path):
		return ""
	if not GFVariantData.get_option_bool(
		options,
		"overwrite_existing",
		true
	):
		return ""
	if GFVariantData.get_option_bool(
		options,
		"allow_unowned_overwrite",
		false
	):
		return ""
	if _is_owned_artifact(
		output_path,
		artifact_kind,
		generator
	):
		return ""
	return GFDiagnosticMessage.create(
		"config_pipeline.refusing_to_overwrite_an_existing_output_not_owned",
		"拒绝覆盖不属于 GF Config Pipeline 的已有产物：%s。若已人工确认所有权，请显式传入 allow_unowned_overwrite。",
		[output_path]
	)


## 按产物类型读取资源元数据或最多 64 KiB 文本标记判断所有权；独立读盘，避免覆盖调用方持有的缓存实例。
## [br]
## @api private
func _is_owned_artifact(
	output_path: String,
	artifact_kind: StringName,
	generator: GFConfigAccessGenerator
) -> bool:
	if artifact_kind == &"database_resource":
		# 单文件手动保存仍需独立确认磁盘归属，避免改动编辑中的资源。
		var loaded_value: Variant = ResourceLoader.load(
			output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		if loaded_value is Resource:
			var loaded_resource: Resource = loaded_value
			return GFVariantData.to_text(loaded_resource.get_meta(_RESOURCE_ARTIFACT_OWNER_META, "")) == _ARTIFACT_OWNER
		return false
	var file: FileAccess = FileAccess.open(output_path, FileAccess.READ)
	if file == null:
		return false
	var prefix_size: int = mini(
		file.get_length(),
		64 * 1024
	)
	var prefix: String = file.get_buffer(prefix_size).get_string_from_utf8()
	file.close()
	if artifact_kind == &"access":
		return generator != null and prefix.begins_with(generator.get_artifact_marker(output_path) + "\n")
	if artifact_kind == &"database_json":
		return (
			prefix.contains(
				"\"%s\": \"%s\""
				% [_ARTIFACT_OWNER_FIELD, _ARTIFACT_OWNER]
			)
			or prefix.contains(
				"\"%s\":\"%s\""
				% [_ARTIFACT_OWNER_FIELD, _ARTIFACT_OWNER]
			)
		)
	return false


## 检查有界单行表达式的禁用字符、引号及括号配对；这是生成前的文本约束，不进行 GDScript 语法或执行安全证明。
## [br]
## @api private
func _validate_provider_accessor(accessor: String) -> Variant:
	if accessor.length() > _MAX_PROVIDER_ACCESSOR_LENGTH:
		return GFDiagnosticMessage.create(
			"config_pipeline.provider_accessor_exceeds_the_maximum_length_of",
			"provider_accessor 超过最大长度 %d。",
			[_MAX_PROVIDER_ACCESSOR_LENGTH]
		)
	if accessor.contains("\n") or accessor.contains("\r"):
		return "provider_accessor 必须是单行表达式。"
	for forbidden: String in PackedStringArray(
		[
			";",
			"#",
			"\\",
			"=",
		]
	):
		if accessor.contains(forbidden):
			return GFDiagnosticMessage.create(
				"config_pipeline.provider_accessor_contains_a_disallowed_statement_character",
				"provider_accessor 包含不允许的语句字符：%s。",
				[forbidden]
			)
	var expected_closings: PackedStringArray = PackedStringArray()
	var quote: String = ""
	var escaped: bool = false
	for index: int in range(accessor.length()):
		var character: String = accessor.substr(index, 1)
		if not quote.is_empty():
			if escaped:
				escaped = false
			elif character == "\\":
				escaped = true
			elif character == quote:
				quote = ""
			continue
		if character == "\"" or character == "'":
			quote = character
		elif character == "(":
			var _round_appended: bool = expected_closings.append(")")
		elif character == "[":
			var _square_appended: bool = expected_closings.append("]")
		elif character == "{":
			var _curly_appended: bool = expected_closings.append("}")
		elif (
			character == ")"
			or character == "]"
			or character == "}"
		):
			if expected_closings.is_empty() or expected_closings[expected_closings.size() - 1] != character:
				return "provider_accessor 的括号不匹配。"
			var _closing_removed: String = expected_closings[expected_closings.size() - 1]
			var _resize_result: int = expected_closings.resize(expected_closings.size() - 1)
	if not quote.is_empty() or not expected_closings.is_empty():
		return "provider_accessor 包含未闭合的字符串或括号。"
	return ""


## 保留原生资源已有的 UID，新项目资源按最终路径取得 UID。
## [br]
## @api private
func _preserve_database_uid(output_path: String, candidate: String) -> Error:
	var uid: int = _DATABASE_UID.for_output(output_path)
	if uid == ResourceUID.INVALID_ID and not output_path.begins_with("res://"):
		return OK
	return _DATABASE_UID.bind(candidate, uid)


## 暂存资源验证失败时，交付报告不能把已有目标标记为已写入。
## [br]
## @api private
func _resource_failure(
	output_path: String,
	options: Dictionary,
	code: Error,
	issue: Variant
) -> Dictionary:
	var report: Dictionary = _make_resource_artifact_report(
		output_path,
		_OUTPUT_FORMAT_RESOURCE,
		_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
		code,
		issue,
		options,
		false,
		false
	)
	return _make_save_result(
		false,
		output_path,
		_OUTPUT_FORMAT_RESOURCE,
		code,
		issue,
		report
	)


## 在写入前以文件存在性判定 NEW 或 CHANGED，关闭覆盖时返回 SKIPPED；written 始终为假，changed 表示待处理变化而非已写入。
## [br]
## @api private
func _make_pending_resource_artifact_report(
	output_path: String,
	output_format: StringName,
	options: Dictionary
) -> Dictionary:
	var exists: bool = FileAccess.file_exists(output_path)
	var status: StringName = (_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_CHANGED if exists else _GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_NEW)
	var overwrite_existing: bool = GFVariantData.get_option_bool(
		options,
		"overwrite_existing",
		true
	)
	if exists and not overwrite_existing:
		var skipped_message: String = "The output file already exists and was skipped: %s" % output_path
		push_warning("[GFConfigPipeline][config_pipeline.output_exists] Skipped configuration output (%s)." % skipped_message)
		return _make_resource_artifact_report(
			output_path,
			output_format,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_SKIPPED,
			ERR_ALREADY_EXISTS,
			skipped_message,
			options,
			false,
			true
		)

	return _make_resource_artifact_report(
		output_path,
		output_format,
		status,
		OK,
		"",
		options,
		false,
		true
	)


## 委托 artifact report 服务生成资源产物报告，并附上写入状态与格式 metadata。
## [br]
## @api private
## [br]
func _make_resource_artifact_report(
	output_path: String,
	output_format: StringName,
	status: StringName,
	error_code: Error,
	message: Variant,
	options: Dictionary,
	written: bool,
	changed: bool
) -> Dictionary:
	return _GENERATED_ARTIFACT_REPORT_SCRIPT.make_report(
		output_path,
		status,
		error_code,
		message,
		{
			"written": written,
			"changed": changed,
			"dry_run": GFVariantData.get_option_bool(
				options,
				"dry_run",
				false
			),
			"metadata": _make_artifact_metadata(options, output_format),
		}
	)


## 在独立的参数图中设置 GFConfigPipeline 标签和产物 metadata。
## [br]
## @api private
## [br]
func _make_text_artifact_options(options: Dictionary, output_format: StringName) -> Dictionary:
	var artifact_options: Dictionary = _FIELDS.envelope(options)
	artifact_options["label"] = "GFConfigPipeline"
	artifact_options["metadata"] = _make_artifact_metadata(options, output_format)
	return artifact_options


## 复制 artifact_metadata 并覆盖其中的 format 字段。
## [br]
## @api private
## [br]
func _make_artifact_metadata(options: Dictionary, output_format: StringName) -> Dictionary:
	var metadata: Dictionary = _FIELDS.envelope(_FIELDS.declared_options(options, "artifact_metadata"))
	metadata["format"] = output_format
	return metadata


## 预检已经拥有独立的执行快照，仅在外层设置运行标志。
## [br]
## @api private
## [br]
func _make_dry_run_options(options: Dictionary) -> Dictionary:
	var result: Dictionary = _FIELDS.envelope(options)
	result["dry_run"] = true
	return result


## 扩展名与数据库 ResourceSaver 可识别扩展名不区分大小写匹配时通过。
## [br]
## @api private
## [br]
func _validate_resource_output_extension(database: GFConfigDatabaseResource, output_path: String) -> Variant:
	var output_extension: String = output_path.get_extension()
	for recognized_extension: String in ResourceSaver.get_recognized_extensions(database):
		if output_extension.nocasecmp_to(recognized_extension) == 0:
			return ""
	return GFDiagnosticMessage.create(
		"config_pipeline.resourcesaver_does_not_recognize_the_extension_of_the",
		"配置数据库资源输出路径的扩展名未被当前 ResourceSaver 识别：%s。",
		[output_path]
	)


## 先核对已有产物所有权，再完成数据库 JSON 投影，最后委托文本产物保存；各失败阶段保留其错误码与可用产物报告。
## [br]
## @api private
func _save_database_json(
	database: GFConfigDatabaseResource,
	output_path: String,
	options: Dictionary
) -> Dictionary:
	var ownership_error: Variant = _validate_existing_artifact_ownership(
		output_path,
		&"database_json",
		options
	)
	if not GFDiagnosticMessage.raw_text(ownership_error).is_empty():
		var ownership_artifact_report: Dictionary = _make_resource_artifact_report(
			output_path,
			_OUTPUT_FORMAT_JSON,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_UNAUTHORIZED,
			ownership_error,
			options,
			false,
			false
		)
		return _make_save_result(
			false,
			output_path,
			_OUTPUT_FORMAT_JSON,
			ERR_UNAUTHORIZED,
			ownership_error,
			ownership_artifact_report
		)
	var export_result: Dictionary = _target_stage.make_database_json(database, options)
	if not GFVariantData.get_option_bool(export_result, "success"):
		return _make_save_result(
			false,
			output_path,
			_OUTPUT_FORMAT_JSON,
			ERR_INVALID_DATA,
			GFDiagnosticMessage.get_field(export_result, "error")
		)

	var json_text: String = GFVariantData.get_option_string(export_result, "text")
	var artifact_options: Dictionary = _make_text_artifact_options(options, _OUTPUT_FORMAT_JSON)
	var artifact_report: Dictionary = _GENERATED_ARTIFACT_REPORT_SCRIPT.save_text(
		output_path,
		json_text,
		artifact_options
	)
	var save_error: Error = _GENERATED_ARTIFACT_REPORT_SCRIPT.get_error_code(artifact_report)
	if save_error != OK:
		return _make_save_result(
			false,
			output_path,
			_OUTPUT_FORMAT_JSON,
			save_error,
			GFDiagnosticMessage.get_field(artifact_report, "error"),
			artifact_report
		)
	return _make_save_result(
		true,
		output_path,
		_OUTPUT_FORMAT_JSON,
		OK,
		"",
		artifact_report
	)


## 将当前目标编译预算的首次失败同时反馈给只显示顶层错误的 CLI 和编辑器。
## [br]
## @api private
func _snapshot_limit_error(report: Dictionary) -> String:
	var kind: String = GFVariantData.get_option_string(report, "error_kind")
	var metric: String = ""
	match kind:
		"config_work_limit_exceeded":
			metric = "max_work_units"
		"config_work_value_bytes_exceeded":
			metric = "max_value_bytes"
		"config_work_depth_exceeded":
			metric = "max_depth"
	if metric.is_empty():
		return "pipeline.preview_snapshot: " + kind
	var limits: Dictionary = GFVariantData.get_option_dictionary(report, "limits")
	return (
		"pipeline.preview_snapshot: %s (%s=%d)"
		% [
			kind,
			metric,
			GFVariantData.get_option_int(limits, metric),
		]
	)


## 所有入口按目标编译一次。批次通过全部预检后，沿用本目标已验证的交付输入。
## [br]
## @api private
func _export_one(
	profile: GFConfigPipelineProfile,
	input_capture: Dictionary,
	plan: Dictionary,
	admission: _ADMISSION,
	preview_only: bool
) -> Dictionary:
	var input_helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var effective_options: Dictionary = plan.options
	var manifest_helper: GFConfigPipelineArtifactManifest = plan.compiler
	var build_options: Dictionary = plan.build_options
	var build_result: Dictionary = plan.get("compiled", {})
	if build_result.is_empty():
		var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(build_options)
		var sources: Array = plan.sources
		if sources.is_empty():
			build_result = _make_profile_failure(
				profile.profile_id,
				"empty_pipeline_sources",
				GFDiagnosticMessage.create("config_pipeline.the_table_import_profile_has_no_table_sources", "导表 Profile 没有配置表来源。")
			)
		else:
			build_result = (
				_build_database(
					sources,
					build_options,
					plan.target
				)
				if budget.is_ok()
				else _make_database_work_failure(budget)
			)
		build_result["profile_id"] = profile.profile_id
		build_result["output_path"] = plan.output_path
		build_result["consumer_target"] = GFVariantData.get_option_string(effective_options, "target")
		plan["compiled"] = build_result
	var profile_id: StringName = GFVariantData.get_option_string_name(build_result, "profile_id")
	var output_path: String = GFVariantData.get_option_string(build_result, "output_path")
	if not GFVariantData.get_option_bool(build_result, "success"):
		return _make_profile_export_result(
			false,
			build_result,
			{},
			{},
			profile_id,
			output_path,
			GFDiagnosticMessage.get_field(build_result, "error")
		)

	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")
	if (
		GFVariantData.get_option_bool(effective_options, "strict")
		and (
			GFVariantData.get_option_int(report, "warning_count") > 0
			or not GFVariantData.get_option_array(report, "warnings").is_empty()
		)
	):
		var blocked: Dictionary = _make_profile_export_result(
			false,
			build_result,
			{},
			{},
			profile_id,
			output_path,
			GFDiagnosticMessage.create("config_pipeline.the_table_import_report_contains_warnings_under_strict", "严格模式下导表报告存在 warning。")
		)
		blocked["strict_blocked"] = true
		return blocked
	var database: GFConfigDatabaseResource = _get_database_from_result(build_result)
	build_result["input_capture"] = input_capture
	# 整项计划已取得独立执行快照。运行设置只写外层，不重新分别复制嵌套参数。
	var save_options: Dictionary = _FIELDS.envelope(_FIELDS.declared_options(plan, "save_options"))
	var access_output_path: String = plan.access_output_path
	var access_options: Dictionary = _FIELDS.envelope(_FIELDS.declared_options(plan, "access_options"))
	var access_class: String = GFVariantData.get_option_string(plan, "access_class_name")
	var provider: String = GFVariantData.get_option_string(plan, "access_provider_accessor")
	var generator: GFConfigAccessGenerator = plan.generator
	var manifest_options: Dictionary = _make_manifest_options(effective_options)
	var scan_filesystem: bool = GFVariantData.get_option_bool(
		effective_options,
		"scan_filesystem",
		true
	)
	# 已独立核验全部目标和作者输入。仅授权本次计划内的文件，保留调用方更窄的限制。
	var generated_root: String = plan.generated_root
	for write_options: Dictionary in [
		save_options,
		access_options,
		manifest_options,
	]:
		write_options["scan_filesystem"] = false
		write_options["allow_unowned_overwrite"] = true
		if not write_options.has("allowed_roots"):
			write_options["allowed_roots"] = PackedStringArray([generated_root])

	var manifest_path: String = plan.manifest_path
	var should_write_manifest: bool = _should_write_manifest(effective_options, manifest_path)
	var dry_run: bool = preview_only or is_export_preview(
		effective_options,
		save_options,
		access_options,
		manifest_path
	)
	build_result["dry_run"] = dry_run
	var manifest_result: Dictionary = plan.get("manifest_preview_result", {})
	var commit_paths: PackedStringArray = PackedStringArray([output_path])
	if not access_output_path.is_empty():
		var _access_path_appended: bool = commit_paths.append(access_output_path)
	if should_write_manifest:
		var _manifest_path_appended: bool = commit_paths.append(manifest_path)
	var conflict: Dictionary = _RECOVERY.conflict(commit_paths)
	if not dry_run and not conflict.is_empty():
		return _make_profile_export_result(
			false,
			build_result,
			{},
			{},
			profile_id,
			output_path,
			"export_recovery_required",
			"",
			{},
			{},
			GFVariantData.get_option_dictionary(conflict, "transaction_result")
		)
	var publication_budget: GFConfigWorkBudget
	if _EXPORT_PATHS.database_format(output_path, save_options) == _OUTPUT_FORMAT_RESOURCE:
		publication_budget = GFConfigWorkBudget.from_options(build_options)
	var save_preflight_result: Dictionary = plan.get("save_preview", {})
	var access_result: Dictionary = plan.get("access_preview", {})
	var manifest: Dictionary = plan.get("manifest_preview", {})
	if not plan.has("save_preview"):
		var inputs: Dictionary = { "save": save_options, "access": access_options }
		var preview_database: GFConfigDatabaseResource = database
		var custom_access: bool = not access_output_path.is_empty() and generator.get_script() != GFConfigAccessGenerator
		var custom_preview: bool = (
			get_script() != GFConfigPipeline
			or _target_stage.get_script() != GFConfigPipelineTargetStage
			or custom_access
		)
		var snapshot_budget: GFConfigWorkBudget
		if custom_preview:
			snapshot_budget = GFConfigWorkBudget.from_options(build_options)
			inputs["database"] = database
		var preflight: Dictionary = _copy_settings(inputs, snapshot_budget)
		if custom_preview:
			preview_database = preflight.get("database")
			build_result["budget_report"] = snapshot_budget.get_report()
			if not snapshot_budget.is_ok():
				var failure: Dictionary = _make_database_work_failure(snapshot_budget)
				return _make_profile_export_result(
					false,
					failure,
					{},
					{},
					profile_id,
					output_path,
					_snapshot_limit_error(snapshot_budget.get_report())
				)
		if preflight.is_empty() or preview_database == null:
			return _make_profile_export_result(
				false,
				build_result,
				{},
				{},
				profile_id,
				output_path,
				"invalid_export_snapshot"
			)
		# 运行预算属于会话，在构造联合副本之后注入，避免把它当作可持久化的参数。
		var preview_save: Dictionary = _make_dry_run_options(_FIELDS.declared_options(preflight, "save"))
		if publication_budget != null:
			preview_save["work_budget"] = publication_budget
		save_preflight_result = save_database(
			preview_database,
			output_path,
			preview_save
		)
		if publication_budget != null:
			build_result["budget_report"] = publication_budget.get_report()
		if not GFVariantData.get_option_bool(save_preflight_result, "success"):
			return _make_profile_export_result(
				false,
				build_result,
				save_preflight_result,
				{},
				profile_id,
				output_path,
				GFDiagnosticMessage.get_field(save_preflight_result, "error")
			)
		access_result = _make_access_result(
			true,
			"",
			"",
			OK,
			"",
			true,
			0
		)
		if not access_output_path.is_empty() and profile != null:
			var access_preflight_result: Dictionary = _generate_planned_access(
				preview_database,
				access_output_path,
				access_class,
				provider,
				_make_dry_run_options(_FIELDS.declared_options(preflight, "access")),
				generator
			)
			if not GFVariantData.get_option_bool(
				access_preflight_result,
				"success",
				true
			):
				return _make_profile_export_result(
					false,
					build_result,
					save_preflight_result,
					access_preflight_result,
					profile_id,
					output_path,
					GFDiagnosticMessage.get_field(access_preflight_result, "error")
				)
			access_result = access_preflight_result

		if should_write_manifest:
			var preflight_run_result: Dictionary = _make_profile_export_result(
				true,
				build_result,
				save_preflight_result,
				access_result,
				profile_id,
				output_path,
				"",
				manifest_path
			)
			manifest = (
				manifest_helper.make_manifest(
					profile.resource_path if profile != null else "",
					profile,
					effective_options,
					preflight_run_result
				)
			)
			manifest_result = manifest_helper.save_manifest(
				manifest_path,
				manifest,
				_make_dry_run_options(manifest_options)
			)
			if not GFVariantData.get_option_bool(manifest_result, "success"):
				return _make_profile_export_result(
					false,
					build_result,
					save_preflight_result,
					access_result,
					profile_id,
					output_path,
					GFDiagnosticMessage.get_field(manifest_result, "error"),
					manifest_path,
					manifest_result,
					manifest
				)
		plan["save_preview"] = save_preflight_result
		plan["access_preview"] = access_result
		plan["manifest_preview"] = manifest
		plan["manifest_preview_result"] = manifest_result
	if publication_budget != null:
		save_options["work_budget"] = publication_budget
	if not manifest_helper._compiler_matches(
		self,
		profile,
		effective_options
	):
		return _make_profile_export_result(
			false,
			build_result,
			{},
			{},
			profile_id,
			output_path,
			"compiler_changed_during_export"
		)
	if dry_run:
		var preview_capture: Dictionary = input_helper.capture_inputs(profile, effective_options)
		if not GFVariantData.get_option_bool(preview_capture, "success") or preview_capture.get("digest") != input_capture.get("digest"):
			return _make_profile_export_result(
				false,
				build_result,
				{},
				{},
				profile_id,
				output_path,
				GFDiagnosticMessage.create("config_pipeline.authoring_input_changed_during_preview_preview_again", "作者输入在预览期间变化；请重新预览。")
			)
		var preview_issue: String = admission.recheck(commit_paths)
		if not preview_issue.is_empty():
			return _make_profile_export_result(
				false,
				build_result,
				{},
				{},
				profile_id,
				output_path,
				preview_issue
			)
		var preview: Dictionary = _make_profile_export_result(
			true,
			build_result,
			save_preflight_result,
			access_result,
			profile_id,
			output_path,
			"",
			manifest_path,
			manifest_result,
			manifest
		)
		preview["artifact_paths"] = GFVariantData.get_option_packed_string_array(plan, "paths")
		return preview

	var before_commit: Dictionary = input_helper.capture_inputs(profile, effective_options)
	if (not GFVariantData.get_option_bool(before_commit, "success") or before_commit.get("digest") != input_capture.get("digest")):
		return _make_profile_export_result(
			false,
			build_result,
			{},
			{},
			profile_id,
			output_path,
			GFDiagnosticMessage.create("config_pipeline.authoring_input_changed_during_the_build_no_output", "作者输入在构建期间变化；未写入产物。")
		)
	var path_issue: String = admission.recheck(commit_paths)
	if not path_issue.is_empty():
		return _make_profile_export_result(
			false,
			build_result,
			{},
			{},
			profile_id,
			output_path,
			path_issue
		)
	var transaction_snapshot: Dictionary = {} if _staging != null else _commit_stage.begin(
		commit_paths,
		_commit_options(generated_root)
	)
	if _staging == null and not GFVariantData.get_option_bool(transaction_snapshot, "ok"):
		_RECOVERY.retain(
			commit_paths,
			_commit_stage,
			transaction_snapshot
		)
		return _make_profile_export_result(
			false,
			build_result,
			save_preflight_result,
			access_result,
			profile_id,
			output_path,
			_join_commit_error(transaction_snapshot),
			manifest_path,
			manifest_result,
			manifest,
			transaction_snapshot
		)

	var database_file: String = output_path
	var manifest_file: String = manifest_path
	if _staging != null:
		database_file = _staging.file_for(output_path)
		manifest_file = _staging.file_for(manifest_path)
		save_options = _staging.write_options(output_path, save_options)
		save_options["logical_output_path"] = output_path
		if should_write_manifest:
			manifest_options = _staging.write_options(manifest_path, manifest_options)
		manifest_helper._staged_outputs = { output_path: database_file, access_output_path: _staging.file_for(access_output_path) }
		for path: String in commit_paths:
			if DirAccess.make_dir_recursive_absolute(_staging.file_for(path).get_base_dir()) != OK:
				return _make_profile_export_result(
					false,
					build_result,
					{},
					{},
					profile_id,
					output_path,
					"staging_directory_unavailable"
				)

	# 项目的 begin 可以同步触发其他制作工作。在调用写入器前复核原有准入，失败仍走统一回滚。
	var save_result: Dictionary = {}
	if _staging == null and _commit_stage.get_script() != GFConfigPipelineCommitStage:
		if not manifest_helper._compiler_matches(
			self,
			profile,
			effective_options
		):
			path_issue = "compiler_changed_during_export"
		else:
			path_issue = admission.recheck(commit_paths)
	if path_issue.is_empty():
		save_result = save_database(
			database,
			database_file,
			save_options
		)
	else:
		save_result = { "success": false, "error": path_issue }
	if publication_budget != null:
		build_result["budget_report"] = publication_budget.get_report()
	if (
		GFVariantData.get_option_bool(save_result, "success")
		and not access_output_path.is_empty()
		and profile != null
	):
		access_result = _generate_planned_access(
			database,
			access_output_path,
			access_class,
			provider,
			access_options,
			generator
		)

	var artifacts_success: bool = (
		GFVariantData.get_option_bool(save_result, "success")
		and GFVariantData.get_option_bool(
			access_result,
			"success",
			true
		)
	)
	if _staging != null:
		save_result["path"] = output_path
		access_result["output_path"] = access_output_path
	if artifacts_success and should_write_manifest:
		var committed_run_result: Dictionary = _make_profile_export_result(
			true,
			build_result,
			save_result,
			access_result,
			profile_id,
			output_path,
			"",
			manifest_path
		)
		manifest = (
			manifest_helper.make_manifest(
				profile.resource_path if profile != null else "",
				profile,
				effective_options,
				committed_run_result
			)
		)
		manifest_result = manifest_helper.save_manifest(
			manifest_file,
			manifest,
			manifest_options
		)
	var export_success: bool = (
		artifacts_success
		and (
			not should_write_manifest
			or GFVariantData.get_option_bool(manifest_result, "success")
		)
	)
	var export_error: Variant = GFDiagnosticMessage.get_field(save_result, "error")
	if GFDiagnosticMessage.raw_text(export_error).is_empty() and not GFVariantData.get_option_bool(
		access_result,
		"success",
		true
	):
		export_error = GFDiagnosticMessage.get_field(access_result, "error")
	if (
		GFDiagnosticMessage.raw_text(export_error).is_empty()
		and should_write_manifest
		and not GFVariantData.get_option_bool(manifest_result, "success")
	):
		export_error = GFDiagnosticMessage.get_field(manifest_result, "error")
	var source_validation_report: Dictionary = {}
	if export_success and should_write_manifest:
		var validation_run_result: Dictionary = _make_profile_export_result(
			true,
			build_result,
			save_result,
			access_result,
			profile_id,
			output_path,
			"",
			manifest_path,
			manifest_result,
			manifest
		)
		source_validation_report = manifest_helper.make_source_receipt_validation_report(
			profile,
			validation_run_result,
			effective_options
		)
		if (not GFVariantData.get_option_bool(source_validation_report, "success") or not GFVariantData.get_option_bool(source_validation_report, "stable")):
			export_success = false
			export_error = GFDiagnosticMessage.get_field(
				source_validation_report,
				"error",
				"配置表来源在导出事务期间发生变化。"
			)
	var transaction_result: Dictionary = {}
	var after_inputs: Dictionary = input_helper.capture_inputs(profile, effective_options)
	if (
		not GFVariantData.get_option_bool(after_inputs, "success")
		or after_inputs.get("profile_digest") != input_capture.get("profile_digest")
		or after_inputs.get("source_digest") != input_capture.get("source_digest")
	):
		export_success = false
		export_error = "作者输入在导出事务期间变化；回滚整批产物。"
	if export_success and not manifest_helper._compiler_matches(
		self,
		profile,
		effective_options
	):
		export_success = false
		export_error = "compiler_changed_during_export"
	if export_success:
		export_error = admission.recheck(commit_paths)
		export_success = GFDiagnosticMessage.raw_text(export_error).is_empty()
	if _staging != null:
		if export_success:
			export_success = _staging.record_target(
				plan,
				GFVariantData.get_option_string(input_capture, "digest"),
				_commit_entry(),
				manifest_helper._compiled_files
			)
			if not export_success:
				export_error = "invalid_staged_output"
	elif export_success:
		transaction_result = _commit_stage.complete(transaction_snapshot)
		if not GFVariantData.get_option_bool(transaction_result, "ok"):
			export_success = false
			export_error = _join_commit_error(transaction_result)
		else:
			_scan_filesystem_if_needed(scan_filesystem)
	else:
		transaction_result = _commit_stage.rollback(transaction_snapshot)
		if not GFVariantData.get_option_bool(transaction_result, "ok"):
			var rollback_error: Variant = _join_commit_error(transaction_result)
			export_error = GFDiagnosticMessage.create(
				"config_pipeline.could_not_roll_back",
				"%s 回滚失败：%s",
				[export_error, rollback_error]
			)
	_RECOVERY.retain(
		commit_paths,
		_commit_stage,
		transaction_result,
		scan_filesystem and GFVariantData.get_option_string(transaction_result, "recovery_action") == "complete"
	)
	return _make_profile_export_result(
		export_success,
		build_result,
		save_result,
		access_result,
		profile_id,
		output_path,
		export_error,
		manifest_path,
		manifest_result,
		manifest,
		transaction_result,
		source_validation_report
	)


## 在构建前固定目标集合和顺序，预检、交付不再读取选择器。
## [br]
## @api private
func _plan_targets(
	profile: GFConfigPipelineProfile,
	selection: _EXPORT_PATHS.Selection,
	admission: _ADMISSION,
	loader: _LOADER
) -> Dictionary:
	var result: Dictionary = {
		"success": false,
		"error": selection.error,
		"targets": {},
		"failed_target": "",
		"profile_id": profile.profile_id,
	}
	if not selection.error.is_empty():
		return result
	var shared: Dictionary = selection.shared
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var captured: Dictionary = helper.capture_inputs(profile, shared)
	if not GFVariantData.get_option_bool(captured, "success"):
		result.error = captured.get("error")
		return result
	var digest: String = GFVariantData.get_option_string(captured, "digest")
	if shared.has("expected_input_digest") and shared.get("expected_input_digest") != digest:
		result.error = "stale_authoring_inputs"
		return result
	var _removed: bool = shared.erase("expected_input_digest")
	var conflict_path: String = admission.admit(profile, captured)
	if not conflict_path.is_empty():
		GFDiagnosticMessage.set_field(
			result,
			"error",
			_DIRECTORIES.diagnostic(conflict_path)
		)
		return result
	var plans: Dictionary = {}
	for target_id: String in selection.ids:
		var consumer: Dictionary = _plan_consumer(
			profile,
			selection.options_for(target_id),
			loader
		)
		if not GFVariantData.get_option_bool(consumer, "success"):
			result.failed_target = target_id
			result.error = consumer.get("error")
			return result
		var effective: Dictionary = consumer.options
		var paths: PackedStringArray = consumer.paths
		var manifest_path: String = consumer.manifest_path
		var conflict: Dictionary = _RECOVERY.conflict(paths)
		if not conflict.is_empty() and not is_export_preview(
			effective,
			_FIELDS.declared_options(consumer, "save_options"),
			_FIELDS.declared_options(consumer, "access_options"),
			manifest_path
		):
			result.merge(conflict, true)
			result.failed_target = target_id
			return result
		plans[target_id] = consumer
		var pipeline: GFConfigPipeline = consumer.pipeline
		var scan: Dictionary = pipeline._prepare_export_plan(
			profile,
			consumer,
			admission
		)
		if not GFVariantData.get_option_bool(scan, "success"):
			result.error = GFDiagnosticMessage.get_field(scan, "error")
			result.failed_target = target_id
			return result
	plans.make_read_only()
	return {
		"success": true,
		"grouped": true,
		"digest": digest,
		"options": _FIELDS.options(shared),
		"plans": plans,
		"sessions": {},
	}


## 调度各目标并汇总诊断。每个目标走与单独导出相同的读表、校验、投影及交付路径。
## [br]
## @api private
func _export_targets(
	profile: GFConfigPipelineProfile,
	plans: Dictionary,
	admission: _ADMISSION,
	digest: String,
	preview: bool
) -> Dictionary:
	var result: Dictionary = {
		"success": false,
		"error": "invalid_export_targets",
		"targets": {},
		"failed_target": "",
		"profile_id": profile.profile_id,
	}
	var ids: Array = plans.keys()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var reporter: GFConfigValidationReport = GFConfigValidationReport.new()
	var aggregate: Dictionary = reporter.make_report()
	result.report = aggregate
	for target_id: String in ids:
		var consumer: Dictionary = plans[target_id]
		var pipeline: GFConfigPipeline = consumer.pipeline
		if _staging != null and _staging.is_cancelled():
			result.error = "cancelled"
			result.failed_target = target_id
			return result
		var effective: Dictionary = consumer.options
		var capture: Dictionary = helper.capture_inputs(profile, effective)
		if not GFVariantData.get_option_bool(capture, "success") or capture.get("digest") != digest:
			result.failed_target = target_id
			result.error = "stale_authoring_inputs"
			return result
		var delivery: Dictionary = pipeline._export_one(
			profile,
			capture,
			consumer,
			admission,
			preview
		)
		var built: Dictionary = consumer.compiled
		var findings: Dictionary = GFVariantData.get_option_dictionary(delivery, "report")
		var database_id: StringName = GFVariantData.get_option_string_name(findings, "table_name")
		if target_id == ids[0]:
			aggregate.table_name = database_id
		elif aggregate.table_name != database_id:
			aggregate.table_name = &""
		_merge_scoped_report(
			reporter,
			aggregate,
			findings,
			StringName(target_id),
			true
		)
		var successful: bool = GFVariantData.get_option_bool(delivery, "success")
		result.targets[target_id] = {
			"success": successful,
			"dry_run": GFVariantData.get_option_bool(delivery, "dry_run"),
			"output_path": consumer.output_path,
			"access_output_path": consumer.access_output_path,
			"manifest_path": GFVariantData.get_option_string(delivery, "manifest_path"),
			"budget_report": GFVariantData.get_option_dictionary(built, "budget_report"),
			"error": delivery.get("error", ""),
		}
		if not successful:
			for field: String in [
				"strict_blocked",
				"recovery_required",
				"recovery_transaction",
				"recovery_action",
			]:
				if delivery.has(field):
					result[field] = delivery[field]
			result.error = delivery.get("error")
			result.failed_target = target_id
			return result
	var artifacts: PackedStringArray = []
	for id: String in ids:
		artifacts.append_array(
			GFVariantData.get_option_packed_string_array(
				GFVariantData.as_dictionary(plans[id]),
				"paths"
			)
		)
	result["artifact_paths"] = artifacts
	result["dry_run"] = _all_targets_preview(GFVariantData.get_option_dictionary(result, "targets"))
	result["success"] = true
	result["error"] = ""
	return result


## 聚合实际目标结果；混合批次保留各目标的执行模式。
## [br]
## @api private
func _all_targets_preview(targets: Dictionary) -> bool:
	for id: String in targets:
		if not GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(targets, id),
			"dry_run"
		):
			return false
	return not targets.is_empty()


## 合并校验诊断，只给本次复制的问题附加所属目标。
## [br]
## @api private
func _merge_scoped_report(
	reporter: GFConfigValidationReport,
	into: Dictionary,
	incoming: Dictionary,
	target_id: StringName,
	include_rows: bool = false
) -> void:
	var start: int = GFVariantData.as_array(into.get("issues")).size()
	reporter.merge_report(
		into,
		incoming,
		include_rows
	)
	if target_id != &"":
		var issues: Array = GFVariantData.as_array(into.get("issues"))
		for index: int in range(
			start,
			issues.size()
		):
			var issue: Dictionary = issues[index]
			issue["target_id"] = String(target_id)
	reporter.finalize_report(into)
