@tool

## GFConfigPipelineProfile: 配置导表工具的批量构建声明。
##
## 描述一组表来源、数据库标识、输出路径和构建选项，供编辑器工具、CI 或项目脚本复用。
## 该资源属于可选 tool package，只表达制作期或 CI 期通用导表任务，不规定项目目录结构、业务字段语义或发布流程。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 5.2.0
class_name GFConfigPipelineProfile
extends Resource


# --- 常量 ---

## 每个目标的一组声明共用一次合成。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")

## 在提供首份可变选项前核验并隔离声明。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 纯构建只为目标路径检查读取这两项导出权限。
## [br]
## @api private
const _PATH_FLAGS: PackedStringArray = ["allow_parent_output_path", "allow_gf_source_output"]

## 作业控制和清单管理参数不参与构建或产物语义摘要。项目自定义键仍属于有效参数。
## [br]
## @api framework_internal
const _RUN_OPTION_KEYS: PackedStringArray = [
	"cache_mode",
	"dry_run",
	"json_report",
	"manifest_metadata",
	"manifest_options",
	"manifest_path",
	"pretty_output",
	"type_hint",
	"usage_requested",
	"write_manifest",
	"scan_filesystem",
	"expected_input_digest",
]

## 仅在访问器生成或文件核验阶段使用的参数。目标解析仍需核对数据库和访问器路径。
## [br]
## @api private
const _DELIVERY_OPTION_KEYS: PackedStringArray = [
	"access_class_name",
	"access_provider_accessor",
	"max_freshness_file_bytes",
	"max_freshness_total_bytes",
	"max_freshness_entries",
]

## 允许从 Profile 构建选项顶层覆盖的键名清单。
## [br]
## @api private
## [br]
const _BUILD_OPTION_KEYS: PackedStringArray = [
	"strict",
	"database_id",
	"version",
	"metadata",
	"validate_database",
	"author_validation_policy",
	"validate_schema",
	"parse_options",
	"rebuild_indexes",
	"max_validation_cells",
	"max_source_file_bytes",
	"max_xlsx_file_bytes",
	"work_limits",
]


# --- 导出变量 ---

## Profile 稳定标识。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var profile_id: StringName = &""

## 生成数据库资源的标识。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var database_id: StringName = &""

## 写入数据库资源的版本字符串。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var version: String = ""

## 仅供其他任务复用配置的模板。模板可纯构建，不能直接发布或出具产物清单，也不保留输出路径。声明的作者输入仍受保护。
## [br]
## @api public
## [br]
## @since unreleased
@export var template_only: bool = false

## 自动导表可读取的作者数据目录。声明所有原表、外置 Schema 和其他数据资源所在的 res:// 或 user:// 子目录。各项均须与生成目录互斥。
## [br]
## @api public
## [br]
## @since unreleased
@export var input_roots: PackedStringArray = []

## 自动导表独占的输出目录。必须显式指定 res:// 或 user:// 子目录，作者输入和手写文件应放在目录外。纯构建无需指定。
## [br]
## @api public
## [br]
## @since unreleased
@export_dir var generated_root: String = ""

## 导出目标 URI。导出时必须位于 res:// 或 user://，通常以 .tres、.res 或 .json 结尾。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var output_path: String = ""

## 可选访问器脚本输出 URI。非空时必须位于 res:// 或 user://；为空时不生成访问器。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var access_output_path: String = ""

## 可选访问器脚本 class_name。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var access_class_name: String = "GFConfigAccess"

## 可选访问器脚本默认 provider 获取表达式。
## [br]
## @api public
## [br]
## @since 5.2.0
@export var access_provider_accessor: String = "null"

## 单表来源列表。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @schema sources: Array[GFConfigPipelineTableSource]。
@export var sources: Array[GFConfigPipelineTableSource] = []

## 传给 GFConfigPipeline.build_database() 的构建选项。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @schema build_options: Dictionary，可包含 database_id、version、metadata、validate_database、author_validation_policy（block 或 report）、validate_schema、parse_options、rebuild_indexes 和 work_limits。work_limits 是 GFConfigWorkBudget 的有限限额；Profile 不持有 work_budget，每次构建创建新会话。
@export var build_options: Dictionary = {}

## 传给 GFConfigPipeline.save_database() 的保存选项。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @schema save_options: Dictionary，可包含 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run；目标须在 generated_root 内，allowed_roots 只能缩小范围。
@export var save_options: Dictionary = {}

## 传给 GFConfigAccessGenerator 的访问器生成选项。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @schema access_options: Dictionary，可包含 method_name_style、constant_prefix、record_method_pattern、table_method_pattern、include_schema_comments、include_typed_records、typed_record_method_pattern、typed_record_class_suffix、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run；目标须在 generated_root 内，allowed_roots 只能缩小范围。
@export var access_options: Dictionary = {}

## 附加到生成数据库资源的元数据。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @schema metadata: Dictionary，保存项目工具、编辑器或 CI 附加的构建信息。
@export var metadata: Dictionary = {}

## 可选消费目标；声明后每次构建必须选中一个目标。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @schema consumer_targets: Array[GFConfigPipelineConsumerTarget]，最多64项，ID唯一；每个目标需要独立的非空输出路径。
@export var consumer_targets: Array[GFConfigPipelineConsumerTarget] = []

## 没有显式 target 选项时使用的消费目标；不自动选中第一项。
## [br]
## @api public
## [br]
## @since 12.0.0
@export var default_consumer_target: StringName = &""


# --- 私有变量 ---

## 只在同步调用项目覆盖方法时绑定本次合成。嵌套解析返回后恢复外层，业务选项中不注入框架对象。
## [br]
## @api private
var _composition: _FIELDS


# --- 公共方法 ---

## 创建该 Profile 的导表实例。项目可重写此方法安装读取、校验、投影和生成阶段。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 完成项目扩展注册的独立导表实例。
func create_pipeline() -> GFConfigPipeline:
	return GFConfigPipeline.new()


## 解析消费目标并冻结声明；无目标声明的 Profile 沿用完整数据库构建。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param options: 本次选项；target 选择目标，显式输出路径覆盖目标默认路径。
## [br]
## @schema options: Dictionary，可含 target:String/StringName、output_path:String 和 access_output_path:String；其他选项原样转交既有构建链。
## [br]
## @return 解析结果；失败时不提供可执行选项。
## [br]
## @schema return: 封闭 Dictionary，success:bool、target:GFConfigPipelineConsumerTarget/null、options:Dictionary、error:String，失败时包含 error_diagnostic:Dictionary；成功目标是声明的独立副本。
func resolve_consumer(options: Dictionary = {}) -> Dictionary:
	var failure: Dictionary = {
		"success": false,
		"target": null,
		"options": {},
	}
	GFDiagnosticMessage.set_field(
		failure,
		"error",
		GFDiagnosticMessage.create("config_pipeline.invalid_consumer_target_declaration_or_selection", "消费目标声明或选择无效。")
	)
	var selected: Variant = options.get("target", default_consumer_target)
	if not selected is String and not selected is StringName:
		return failure
	var selected_id: StringName = GFVariantData.to_string_name(selected)
	if consumer_targets.size() > 64:
		return failure
	if consumer_targets.is_empty():
		if selected_id != &"":
			return failure
		return {
			"success": true,
			"target": null,
			"options": _FIELDS.envelope(options),
			"error": "",
		}
	var ids: Dictionary = {}
	var paths: Dictionary = {}
	var target: GFConfigPipelineConsumerTarget
	for declaration: GFConfigPipelineConsumerTarget in consumer_targets:
		if declaration == null or ids.has(declaration.target_id):
			return failure
		var captured: Dictionary = declaration.capture()
		if not GFVariantData.get_option_bool(captured, "success") or declaration.output_path.is_empty():
			return failure
		ids[declaration.target_id] = true
		for role: String in ["output_path", "access_output_path"]:
			var path: String = declaration.output_path if role == "output_path" else declaration.access_output_path
			if path.is_empty():
				continue
			var resolved_path: Dictionary = _resolve_consumer_path(
				path,
				role,
				options
			)
			if not GFVariantData.get_option_bool(resolved_path, "success"):
				return failure
			var canonical: String = GFVariantData.get_option_string(resolved_path, "path").to_lower()
			if paths.has(canonical):
				return failure
			paths[canonical] = [declaration.target_id, role]
		if declaration.target_id == selected_id:
			target = declaration.duplicate_target()
	if target == null:
		return failure
	var effective: Dictionary = _target_options(target, options)
	var effective_paths: Dictionary = {}
	for role: String in ["output_path", "access_output_path"]:
		if not effective[role] is String:
			return failure
		var path: String = effective[role]
		if path.is_empty() and role == "access_output_path":
			continue
		var resolved_path: Dictionary = _resolve_consumer_path(
			path,
			role,
			options
		)
		if not GFVariantData.get_option_bool(resolved_path, "success"):
			return failure
		var canonical: String = GFVariantData.get_option_string(resolved_path, "path")
		var identity: String = canonical.to_lower()
		if (
			effective_paths.has(identity)
			or (
				paths.has(identity)
				and paths[identity] != [selected_id, role]
			)
		):
			return failure
		effective_paths[identity] = true
		effective[role] = canonical
	return {
		"success": true,
		"target": target,
		"options": effective,
		"error": "",
	}


## 纯构建的预算与快照使用相同范围。只读路径权限，不能遍历或把未准入的交付数据交给回调。
## [br]
## @api framework_internal
static func _build_overrides(options: Dictionary, budget: GFConfigWorkBudget = null) -> Dictionary:
	# 先在有限的框架字段内确定投影大小，再准入和复制顶层。交付值即使循环引用也不展开。
	var omitted: PackedStringArray = []
	for key: String in _RUN_OPTION_KEYS + _DELIVERY_OPTION_KEYS:
		if options.has(key):
			var _added: bool = omitted.append(key)
	var permissions: Dictionary = {}
	for layer: String in ["save_options", "access_options"]:
		if not options.has(layer):
			continue
		var declared: Dictionary = _FIELDS.declared_options(options, layer)
		var flags: Dictionary = {}
		for key: String in _PATH_FLAGS:
			if declared.has(key):
				flags[key] = GFVariantData.get_option_bool(declared, key)
		if flags.is_empty():
			var _added: bool = omitted.append(layer)
		else:
			permissions[layer] = flags
	if budget != null and not budget.consume_work(
		options.size() - omitted.size(),
		"pipeline.profile_option_filter"
	):
		return {}
	if omitted.is_empty() and permissions.is_empty():
		return options
	var result: Dictionary = options.duplicate(false)
	for key: String in omitted:
		var _removed: bool = result.erase(key)
	result.merge(permissions, true)
	return result


## 各层可能通过资源的存储字段共享容器。先一次性取得独占图，再向目标选择和合成回调开放写入。
## [br]
## @api framework_internal
func _prepare_options(
	overrides: Dictionary,
	only: String = "",
	for_callback: bool = true
) -> _FIELDS:
	if only == "build_options":
		overrides = _build_overrides(overrides)
	var layers: Dictionary[String, Dictionary] = { "overrides": overrides }
	if only.is_empty() or only == "build_options":
		layers["metadata"] = metadata
		layers["build_options"] = build_options
	if only.is_empty() or only == "save_options":
		layers["save_options"] = save_options
	if only.is_empty() or only == "access_options":
		layers["access_options"] = access_options
	# 直接合成普通容器时，合成器本身就能建立独占副本并重定向回边，无需创建中间副本。
	# 交给业务回调的入参则必须在首次调用前隔离。资源需要额外核对 setter 和外部路径。
	var fields: _FIELDS = _FIELDS.new()
	if not for_callback:
		fields.prepare(layers)
		if not fields.has_resources():
			fields.declarations = layers
			return fields
		fields = _FIELDS.new()
	var evidence: _EVIDENCE = _EVIDENCE.parameters_for(layers)
	var snapshot: Resource = evidence.copy_internal(true, fields.file_origins)
	if snapshot == null:
		return null
	var owned: Dictionary[String, Dictionary] = snapshot.get_meta(&"settings")
	fields.own_declarations(owned)
	return fields


## 回调返回的结果与业务字典分离。嵌套解析离开时恢复外层的字段图。
## [br]
## @api framework_internal
func _resolve_options(
	fields: _FIELDS,
	key: String,
	overrides: Dictionary
) -> GFConfigOptionsResult:
	# 项目可以自行实现某一层。声明的入参契约仍由框架把关。
	var layer: GFConfigOptionsResult = _FIELDS.option_layer(overrides, key)
	if not layer.success:
		return layer
	var previous: _FIELDS = _composition
	var current: _FIELDS = fields
	if current == null:
		current = _prepare_options(overrides, key)
		if current == null:
			return GFConfigOptionsResult.rejected()
		overrides = current.declarations.overrides
	_composition = current
	var resolved: GFConfigOptionsResult
	match key:
		"build_options":
			resolved = make_build_options(overrides)
		"save_options":
			resolved = make_save_options(overrides)
		"access_options":
			resolved = make_access_options(overrides)
	_composition = previous
	if resolved == null:
		return GFConfigOptionsResult.rejected()
	if current._failed and resolved.success:
		return GFConfigOptionsResult.rejected()
	return resolved


## 合成构建选项。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次构建的覆盖选项；build_options 子字典和直接字段都会覆盖 Profile 默认值。
## [br]
## @schema overrides: Dictionary，可包含 build_options、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、max_validation_cells、max_source_file_bytes、max_xlsx_file_bytes 和 work_limits；直接字段覆盖 Profile 同名选项。work_limits 由 Pipeline 在复制前解析为本次新会话，parse_options 不得设置预算。
## [br]
## @return: 合成结果。先检查 success，只有成功时 options 才是可用字典。项目扩展须原样返回父类失败。
func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var fields: _FIELDS = _option_fields(overrides, "build_options")
	if fields == null:
		return GFConfigOptionsResult.rejected()
	if _composition == null:
		overrides = fields.declarations.overrides
	var profile_layer: Dictionary = {}
	if database_id != &"":
		profile_layer["database_id"] = database_id
	if not version.is_empty():
		profile_layer["version"] = version
	var defaults: Dictionary = fields.declarations.metadata
	if not defaults.is_empty():
		profile_layer["metadata"] = defaults
	var replacements: Dictionary = {}
	for key: String in _BUILD_OPTION_KEYS:
		if overrides.has(key):
			replacements[key] = overrides[key]
	return fields.compose(
		fields.declarations.build_options,
		overrides,
		"build_options",
		profile_layer,
		replacements
	)


## 合成保存选项。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次导出的覆盖选项。
## [br]
## @schema overrides: Dictionary，可包含 save_options；save_options 可包含 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run。
## [br]
## @return: 合成结果。先检查 success，只有成功时 options 才是可用字典。项目扩展须原样返回父类失败。
func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var fields: _FIELDS = _option_fields(overrides, "save_options")
	if fields == null:
		return GFConfigOptionsResult.rejected()
	if _composition == null:
		overrides = fields.declarations.overrides
	return fields.compose(
		fields.declarations.save_options,
		overrides,
		"save_options"
	)


## 合成访问器生成选项。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次访问器生成的覆盖选项。
## [br]
## @schema overrides: Dictionary，可包含 access_options；access_options 可包含生成器选项、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run。
## [br]
## @return: 合成结果。先检查 success，只有成功时 options 才是可用字典。项目扩展须原样返回父类失败。
func make_access_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var fields: _FIELDS = _option_fields(overrides, "access_options")
	if fields == null:
		return GFConfigOptionsResult.rejected()
	if _composition == null:
		overrides = fields.declarations.overrides
	return fields.compose(
		fields.declarations.access_options,
		overrides,
		"access_options"
	)


## 获取本次导出的输出路径。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次导出的覆盖选项。
## [br]
## @schema overrides: Dictionary，可包含 output_path。
## [br]
## @return: 覆盖后的输出路径；未覆盖时返回 output_path。
func resolve_output_path(overrides: Dictionary = {}) -> String:
	var override_path: String = GFVariantData.get_option_string(overrides, "output_path")
	if not override_path.is_empty():
		return override_path
	return output_path


## 获取本次访问器生成的输出路径。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次访问器生成的覆盖选项。
## [br]
## @schema overrides: Dictionary，可包含 access_output_path。
## [br]
## @return: 覆盖后的访问器输出路径；未配置时返回空字符串。
func resolve_access_output_path(overrides: Dictionary = {}) -> String:
	return GFVariantData.get_option_string(
		overrides,
		"access_output_path",
		access_output_path
	)


## 获取本次访问器生成的 class_name。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次访问器生成的覆盖选项。
## [br]
## @schema overrides: Dictionary，可包含 access_class_name。
## [br]
## @return: 调用覆盖优先，其次是目标声明。具名 GDScript 目标未声明时为空；未分目标时使用 Profile 默认值。
func resolve_access_class_name(overrides: Dictionary = {}) -> String:
	var override_class_name: String = GFVariantData.get_option_string(overrides, "access_class_name")
	if overrides.has("access_class_name"):
		return override_class_name
	var selected: StringName = GFVariantData.get_option_string_name(
		overrides,
		"target",
		default_consumer_target
	)
	if selected != &"":
		for target: GFConfigPipelineConsumerTarget in consumer_targets:
			if target != null and target.target_id == selected:
				if not target.access_class_name.is_empty() or GFVariantData.get_option_string(
					overrides,
					"access_output_path",
					target.access_output_path
				).get_extension().to_lower() == "gd":
					return target.access_class_name
				break
	return access_class_name if not access_class_name.is_empty() else "GFConfigAccess"


## 获取本次访问器生成的默认 provider 获取表达式。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param overrides: 本次访问器生成的覆盖选项。
## [br]
## @schema overrides: Dictionary，可包含 access_provider_accessor。
## [br]
## @return: 覆盖后的 provider 获取表达式。
func resolve_access_provider_accessor(overrides: Dictionary = {}) -> String:
	var override_accessor: String = GFVariantData.get_option_string(overrides, "access_provider_accessor")
	if not override_accessor.is_empty():
		return override_accessor
	return access_provider_accessor if not access_provider_accessor.is_empty() else "null"


## 创建同内容拷贝；逐来源确认显式 Schema 可复制后，才采用完整 Profile 副本。
## 来源委托 duplicate_source()，嵌套声明遵循各自领域复制方法的扩展契约。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @return: 新 Profile 资源；任一非空来源或 Profile 无法复制时返回 null，不交付部分来源列表。
func duplicate_profile() -> GFConfigPipelineProfile:
	var copied_sources: Array[GFConfigPipelineTableSource] = []
	for source: GFConfigPipelineTableSource in sources:
		if source == null:
			copied_sources.append(null)
			continue
		var copied_source: GFConfigPipelineTableSource = source.duplicate_source()
		if copied_source == null:
			return null
		copied_sources.append(copied_source)
	# 保留 Profile 子类导出字段的深复制语义；受控来源副本只在全部成功后替换。
	var duplicated: Variant = duplicate(true)
	if duplicated is GFConfigPipelineProfile:
		var profile: GFConfigPipelineProfile = duplicated
		profile.sources = copied_sources
		return profile
	return null


## 导出 Profile 摘要。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return: Profile 摘要字典。
## [br]
## @schema return: Dictionary，包含 profile_id、template_only、database_id、version、input_roots、generated_root、output_path、access_output_path、access_class_name、access_provider_accessor、source_count、sources、build_options、save_options、access_options 和 metadata。另含consumer_targets:Array[Dictionary]（各目标capture结果）、default_consumer_target:String。
func describe() -> Dictionary:
	return {
		"profile_id": profile_id,
		"template_only": template_only,
		"database_id": database_id,
		"version": version,
		"input_roots": input_roots.duplicate(),
		"generated_root": generated_root,
		"output_path": output_path,
		"access_output_path": access_output_path,
		"access_class_name": access_class_name,
		"access_provider_accessor": access_provider_accessor,
		"source_count": sources.size(),
		"sources": _describe_sources(),
		"build_options": build_options.duplicate(true),
		"save_options": save_options.duplicate(true),
		"access_options": access_options.duplicate(true),
		"metadata": metadata.duplicate(true),
		"consumer_targets": _describe_consumers(),
		"default_consumer_target": String(default_consumer_target),
	}


# --- 私有/辅助方法 ---

## 单独合成一组参数时不与其他任务共享上下文。
## [br]
## @api private
func _option_fields(overrides: Dictionary, key: String) -> _FIELDS:
	return _composition if _composition != null else _prepare_options(
		overrides,
		key,
		false
	)


## 只合成声明指定的产物选项。后台宿主也按此规则授权路径，不参与字段投影。
## [br]
## @api private
static func _target_options(target: GFConfigPipelineConsumerTarget, options: Dictionary) -> Dictionary:
	var effective: Dictionary = _FIELDS.envelope(options)
	effective["target"] = String(target.target_id)
	var save_layer: GFConfigOptionsResult = _FIELDS.option_layer(effective, "save_options")
	if target.output_format != &"" and save_layer.success:
		var values: Dictionary = save_layer.options
		var save_overrides: Dictionary = _FIELDS.envelope(values)
		if not save_overrides.has("output_format"):
			save_overrides["output_format"] = target.output_format
		effective["save_options"] = save_overrides
	if not effective.has("output_path"):
		effective["output_path"] = target.output_path
	if not effective.has("access_output_path"):
		effective["access_output_path"] = target.access_output_path
	if not effective.has("access_class_name") and not target.access_class_name.is_empty():
		effective["access_class_name"] = target.access_class_name
	return effective


## 与 writer 共用路径策略；只读取两项权限，不复制尚未准入的导出数据图。
## [br]
## @api private
func _resolve_consumer_path(
	path: String,
	role: String,
	options: Dictionary
) -> Dictionary:
	const OUTPUT_PATH_POLICY_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_output_path_policy.gd")
	var option_key: String = "save_options" if role == "output_path" else "access_options"
	var profile_options: Dictionary = save_options if role == "output_path" else access_options
	var raw_overrides: Variant = options.get(option_key)
	var overrides: Dictionary = {}
	if raw_overrides is Dictionary:
		overrides = raw_overrides
	var path_options: Dictionary = {}
	for key: String in _PATH_FLAGS:
		var selected: Dictionary = overrides if overrides.has(key) else profile_options
		path_options[key] = GFVariantData.get_option_bool(selected, key)
	return OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		path,
		path_options,
		"消费目标"
	)


## 声明摘要包含失败状态，不把无效目标当作可用空目标。
## [br]
## @api private
func _describe_consumers() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for target: GFConfigPipelineConsumerTarget in consumer_targets:
		result.append(target.capture() if target != null else { "success": false })
	return result


## 按来源列表顺序生成摘要；空引用转换为 valid=false 标记。
## [br]
## @api private
## [br]
func _describe_sources() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for source: GFConfigPipelineTableSource in sources:
		if source == null:
			result.append({ "valid": false })
			continue
		result.append(source.describe())
	return result
