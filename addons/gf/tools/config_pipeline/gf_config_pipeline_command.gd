## GFConfigPipelineCommand: 配置导表工具的 Godot 命令参数适配器。
##
## 解析 Godot `--` 之后的用户参数，调用 GFConfigPipelineRunner，并返回适合 CI、
## 编辑器按钮或项目脚本消费的结构化报告。该类只封装 Godot 原生命令入口，不调用
## 外部进程，不绑定项目目录、表语义或发布策略。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 8.0.0
class_name GFConfigPipelineCommand
extends RefCounted


# --- 常量 ---

## 构建但不导出的命令操作名。
## [br]
## @api private
## [br]
const _OPERATION_BUILD: StringName = &"build"

## 默认 Profile 导出操作名。
## [br]
## @api private
## [br]
const _OPERATION_EXPORT: StringName = &"export"

## 加载 Profile 并报告状态的操作名。
## [br]
## @api private
## [br]
const _OPERATION_LOAD: StringName = &"load"

## 完整校验并报告生效结构和实际来源，不导出产物。
## [br]
## @api private
const _OPERATION_INSPECT: StringName = &"inspect"

## 未指定 operation 时使用导出操作。
## [br]
## @api private
## [br]
const _DEFAULT_OPERATION: StringName = _OPERATION_EXPORT


# --- 公共方法 ---

## 执行一次导表命令。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param arguments: Godot `--` 之后的用户参数。
## [br]
## @param base_options: 调用方直接注入的默认选项，命令行参数会覆盖同名字段。
## [br]
## @schema base_options: Dictionary，可包含 GFConfigPipelineRunner 选项，以及 max_validation_cells、max_source_file_bytes、max_xlsx_file_bytes、output_path、access_output_path、access_class_name、access_provider_accessor、dry_run、changed_only、manifest_path、write_manifest、manifest_options、max_freshness_file_bytes、max_freshness_total_bytes 和 max_freshness_entries；三个非空产物路径都必须位于 res:// 或 user://，各产物 options 可包含 allow_parent_output_path、allow_gf_source_output 和 allow_unowned_overwrite。批次操作为 compile、preview、publish，可指定 targets、candidate_batch、expected_input_digest 和 expected_release_base。publish 可用 --register-ids 批准登记。diff 比较作者 Profile，register-ids 操作用于单目标直接导出。
## [br]
## @return: 命令报告。
## [br]
## @schema return: Dictionary，包含 success、exit_code、operation、profile_path、options、runner_result、json_report、pretty_output、usage_requested、strict、dry_run、changed_only、manifest_path 和 error。
func run(arguments: PackedStringArray = PackedStringArray(), base_options: Dictionary = {}) -> Dictionary:
	var parse_result: Dictionary = _parse_arguments(arguments, base_options)
	if not GFVariantData.get_option_bool(parse_result, "success"):
		return _make_command_result(
			false,
			GFVariantData.get_option_int(
				parse_result,
				"exit_code",
				2
			),
			GFVariantData.get_option_string_name(
				parse_result,
				"operation",
				_DEFAULT_OPERATION
			),
			GFVariantData.get_option_string(parse_result, "profile_path"),
			GFVariantData.get_option_dictionary(parse_result, "options"),
			{},
			GFVariantData.get_option_bool(parse_result, "json_report"),
			GFVariantData.get_option_bool(
				parse_result,
				"pretty_output",
				true
			),
			GFVariantData.get_option_bool(parse_result, "usage_requested"),
			GFVariantData.get_option_bool(parse_result, "strict"),
			GFDiagnosticMessage.get_field(parse_result, "error")
		)

	if GFVariantData.get_option_bool(parse_result, "usage_requested"):
		return _make_command_result(
			true,
			0,
			GFVariantData.get_option_string_name(
				parse_result,
				"operation",
				_DEFAULT_OPERATION
			),
			GFVariantData.get_option_string(parse_result, "profile_path"),
			GFVariantData.get_option_dictionary(parse_result, "options"),
			{},
			GFVariantData.get_option_bool(parse_result, "json_report"),
			GFVariantData.get_option_bool(
				parse_result,
				"pretty_output",
				true
			),
			true,
			GFVariantData.get_option_bool(parse_result, "strict"),
			""
		)

	var operation: StringName = GFVariantData.get_option_string_name(
		parse_result,
		"operation",
		_DEFAULT_OPERATION
	)
	var profile_path: String = GFVariantData.get_option_string(parse_result, "profile_path")
	var options: Dictionary = GFVariantData.get_option_dictionary(parse_result, "options").duplicate(true)
	var include_source: bool = GFVariantData.get_option_bool(options, "report_rule_source")
	var _removed: bool = options.erase("report_rule_source")
	if include_source and not options.has("candidate_batch"):
		var build: Dictionary = GFVariantData.get_option_dictionary(options, "build_options").duplicate()
		build["include_rule_source"] = true
		options["build_options"] = build
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	var runner_result: Dictionary = _run_operation(
		runner,
		operation,
		profile_path,
		options
	)
	var command_success: bool = GFVariantData.get_option_bool(runner_result, "success")
	var command_error: Variant = GFDiagnosticMessage.get_field(runner_result, "error")
	if (
		command_success
		and GFVariantData.get_option_bool(parse_result, "strict")
		and _runner_result_has_warnings(runner_result)
	):
		command_success = false
		command_error = "严格模式下导表报告存在 warning。"

	return _make_command_result(
		command_success,
		0 if command_success else 1,
		operation,
		profile_path,
		options,
		runner_result,
		GFVariantData.get_option_bool(parse_result, "json_report"),
		GFVariantData.get_option_bool(
			parse_result,
			"pretty_output",
			true
		),
		false,
		GFVariantData.get_option_bool(parse_result, "strict"),
		command_error
	)


## 把命令报告格式化为可打印文本。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param result: run() 返回的命令报告。
## [br]
## @schema result: Dictionary，包含 success、exit_code、operation、profile_path、runner_result、json_report、pretty_output、usage_requested 和 error。
## [br]
## @param pretty: JSON 输出是否使用缩进。
## [br]
## @return: 可打印文本；json_report 为 true 时返回 JSON 字符串。
func make_output_text(result: Dictionary, pretty: bool = true) -> String:
	if GFVariantData.get_option_bool(result, "usage_requested"):
		return get_usage()
	if GFVariantData.get_option_bool(result, "json_report"):
		var indent: String = "\t" if pretty else ""
		var runner: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
		if runner.has("release_action"):
			const Protocol = preload("res://addons/gf/tools/config_pipeline/gf_config_job_protocol.gd")
			return JSON.stringify(
				Protocol.make_command_report(result),
				indent,
				true,
				true
			)
		return GFReportValueCodec.stringify_json_compatible(
			result,
			indent,
			true,
			_make_report_codec_options()
		)
	return _make_summary_text(result)


## 返回 Godot 命令行用法说明。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return: 用法说明文本。
func get_usage() -> String:
	var lines: PackedStringArray = PackedStringArray()
	_append_line(lines, "GF Config Pipeline Command")
	_append_line(lines, "")
	_append_line(lines, "Usage:")
	_append_line(lines, "  godot --headless --path <project> -s res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd -- --profile res://path/to/profile.tres [options]")
	_append_line(lines, "")
	_append_line(lines, "Options:")
	_append_line(lines, "  --profile <path>             GFConfigPipelineProfile resource path.")
	_append_line(lines, "  --operation <compile|preview|publish|export|build|load|inspect>")
	_append_line(lines, "              <diff|register-ids> register-ids registers IDs with a direct export.")
	_append_line(lines, "  --register-ids               Approve pending ID changes with --operation publish.")
	_append_line(lines, "  --target <id>                Select one target for direct export, inspection or build.")
	_append_line(lines, "  --targets <id,id,...>        Publish a complete batch for this target group (default: all).")
	_append_line(lines, "  --candidate-batch <id>       Preview or publish the exact bytes of a compiled candidate.")
	_append_line(lines, "  --expected-release-base <sha256|missing> Require the release preview baseline.")
	_append_line(lines, "  --baseline-profile <path>    Author Profile used as the read-only diff baseline.")
	_append_line(lines, "  --expected-input-digest <sha256>  Require the exact inputs captured by a preview.")
	_append_line(lines, "  inspect validates all inputs and reports effective schemas without writing artifacts.")
	_append_line(lines, "  --output <res://|user://>    Override profile output URI.")
	_append_line(lines, "  --access-output <URI>        Override profile access output URI.")
	_append_line(lines, "  --class-name <name>          Override generated access class_name.")
	_append_line(lines, "  --provider-accessor <expr>   Override generated access provider expression.")
	_append_line(lines, "  --dry-run                    Preflight without writing generated artifacts.")
	_append_line(lines, "  --changed-only               Skip export when the artifact manifest is fresh.")
	_append_line(lines, "  --manifest <URI>             Override res:// or user:// manifest URI.")
	_append_line(lines, "  --write-manifest             Write a manifest after export even without --changed-only.")
	_append_line(lines, "  --strict                     Treat validation warnings as command failure.")
	_append_line(lines, "  --max-validation-cells <n>    Bound cumulative parsed cells before validation (non-negative).")
	_append_line(lines, "  --max-source-bytes <n>        Bound each source read, including XLSX (non-negative).")
	_append_line(lines, "  --json                       Print JSON report.")
	_append_line(lines, "  --compact                    Print compact JSON when --json is enabled.")
	_append_line(lines, "  --help                       Print this help.")
	return "\n".join(lines)


# --- 私有/辅助方法 ---

## 复制基础选项后从左到右处理参数和别名，重复赋值以后者为准；未知参数、缺值和不支持操作立即失败，help 只免除 profile 必填检查。
## [br]
## @api private
func _parse_arguments(arguments: PackedStringArray, base_options: Dictionary) -> Dictionary:
	var profile_path: String = ""
	var operation: StringName = _DEFAULT_OPERATION
	var options: Dictionary = base_options.duplicate(true)
	var json_report: bool = false
	var pretty_output: bool = true
	var strict: bool = GFVariantData.get_option_bool(options, "strict")
	var usage_requested: bool = false
	var index: int = 0

	while index < arguments.size():
		var raw_token: String = arguments[index]
		var split_token: Dictionary = _split_option_token(raw_token)
		var option_name: String = GFVariantData.get_option_string(split_token, "name")
		var inline_value: String = GFVariantData.get_option_string(split_token, "value")
		var has_inline_value: bool = GFVariantData.get_option_bool(split_token, "has_value")

		if option_name == "--help" or option_name == "-h":
			usage_requested = true
			index += 1
			continue
		if option_name == "--json":
			json_report = true
			index += 1
			continue
		if option_name == "--pretty":
			pretty_output = true
			index += 1
			continue
		if option_name == "--compact":
			pretty_output = false
			index += 1
			continue
		if option_name == "--strict":
			strict = true
			options["strict"] = true
			index += 1
			continue
		if option_name == "--register-ids":
			options["register_ids"] = true
			index += 1
			continue
		if option_name == "--dry-run":
			options["dry_run"] = true
			index += 1
			continue
		if option_name == "--changed-only":
			options["changed_only"] = true
			index += 1
			continue
		if option_name == "--write-manifest":
			options["write_manifest"] = true
			index += 1
			continue

		var value_result: Dictionary = {}
		if option_name in [
			"--target",
			"--targets",
			"--expected-release-base",
			"--candidate-batch",
			"--baseline-profile",
			"--expected-input-digest",
		]:
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			options[option_name.trim_prefix("--").replace("-", "_")] = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name in ["--max-validation-cells", "--max-source-bytes"]:
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			var budget_text: String = GFVariantData.get_option_string(value_result, "value")
			if (
				not GFVariantData.get_option_bool(value_result, "success")
				or not budget_text.is_valid_int()
				or budget_text.to_int() < 0
			):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.create(
						"config_pipeline.requires_a_nonnegative_integer",
						"%s 需要非负整数。",
						[option_name]
					)
				)
			if option_name == "--max-validation-cells":
				options["max_validation_cells"] = budget_text.to_int()
			else:
				options["max_source_file_bytes"] = budget_text.to_int()
				options["max_xlsx_file_bytes"] = budget_text.to_int()
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--profile" or option_name == "-p":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			profile_path = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--operation" or option_name == "-o":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			operation = StringName(GFVariantData.get_option_string(value_result, "value").to_lower())
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--output":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			options["output_path"] = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--access-output":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			options["access_output_path"] = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--class-name":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			options["access_class_name"] = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--provider-accessor":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			options["access_provider_accessor"] = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue
		if option_name == "--manifest":
			value_result = _read_option_value(
				arguments,
				index,
				option_name,
				inline_value,
				has_inline_value
			)
			if not GFVariantData.get_option_bool(value_result, "success"):
				return _make_parse_failure(
					operation,
					profile_path,
					options,
					json_report,
					pretty_output,
					usage_requested,
					strict,
					GFDiagnosticMessage.get_field(value_result, "error")
				)
			options["manifest_path"] = GFVariantData.get_option_string(value_result, "value")
			index = GFVariantData.get_option_int(value_result, "next_index")
			continue

		return _make_parse_failure(
			operation,
			profile_path,
			options,
			json_report,
			pretty_output,
			usage_requested,
			strict,
			GFDiagnosticMessage.create(
				"config_pipeline.unknown_table_import_command_argument",
				"未知导表命令参数：%s。",
				[raw_token]
			)
		)

	if not usage_requested and profile_path.is_empty():
		return _make_parse_failure(
			operation,
			profile_path,
			options,
			json_report,
			pretty_output,
			usage_requested,
			strict,
			GFDiagnosticMessage.create("config_pipeline.missing_profile_argument", "缺少 --profile 参数。")
		)
	if not _is_supported_operation(operation):
		return _make_parse_failure(
			operation,
			profile_path,
			options,
			json_report,
			pretty_output,
			usage_requested,
			strict,
			GFDiagnosticMessage.create(
				"config_pipeline.unsupported_table_import_operation",
				"不支持的导表操作：%s。",
				[String(operation)]
			)
		)

	return {
		"success": true,
		"exit_code": 0,
		"operation": operation,
		"profile_path": profile_path,
		"options": options,
		"json_report": json_report,
		"pretty_output": pretty_output,
		"usage_requested": usage_requested,
		"strict": strict,
		"error": "",
	}


## 仅按第一个等号拆分选项；保留后续等号及空内联值，并用 has_value 区分未提供等号的 token。
## [br]
## @api private
func _split_option_token(raw_token: String) -> Dictionary:
	var equal_index: int = raw_token.find("=")
	if equal_index < 0:
		return {
			"name": raw_token,
			"value": "",
			"has_value": false,
		}
	return {
		"name": raw_token.substr(0, equal_index),
		"value": raw_token.substr(equal_index + 1),
		"has_value": true,
	}


## 优先接收内联值，包括空串；否则消费下一 token，但拒绝缺项和以减号开头的 token，并返回下一次解析索引。
## [br]
## @api private
func _read_option_value(
	arguments: PackedStringArray,
	index: int,
	option_name: String,
	inline_value: String,
	has_inline_value: bool
) -> Dictionary:
	if has_inline_value:
		return {
			"success": true,
			"value": inline_value,
			"next_index": index + 1,
			"error": "",
		}
	if index + 1 >= arguments.size():
		var message_report: Dictionary = {
			"success": false,
			"value": "",
			"next_index": index + 1,
		}
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.requires_an_argument",
				"%s 缺少参数值。",
				[option_name]
			)
		)
		return message_report
	var next_token: String = arguments[index + 1]
	if next_token.begins_with("-"):
		var message_report: Dictionary = {
			"success": false,
			"value": "",
			"next_index": index + 1,
		}
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.requires_an_argument_the_following_token_is_another",
				"%s 缺少参数值；后续 token 是另一个 option：%s。",
				[option_name, next_token]
			)
		)
		return message_report
	return {
		"success": true,
		"value": next_token,
		"next_index": index + 2,
		"error": "",
	}


## 按已准入的操作名委托给 Runner；inspect 使用不写产物的完整校验入口。
## [br]
## @api private
## [br]
func _run_operation(
	runner: GFConfigPipelineRunner,
	operation: StringName,
	profile_path: String,
	options: Dictionary
) -> Dictionary:
	if operation == &"diff":
		return runner.diff_profile_path(profile_path, options)
	if operation in [
		&"compile",
		&"preview",
		&"publish",
	]:
		var release_options: Dictionary = options.duplicate()
		release_options["release_action"] = operation
		return runner.export_profile_path(profile_path, release_options)
	if operation == &"register-ids":
		var registration_options: Dictionary = options.duplicate(false)
		registration_options["register_ids"] = true
		registration_options["release_action"] = &"register-ids"
		registration_options["changed_only"] = false
		return runner.export_profile_path(profile_path, registration_options)
	if operation == _OPERATION_LOAD:
		return runner.load_profile(profile_path, options)
	if operation == _OPERATION_INSPECT:
		return runner.inspect_profile_path(profile_path, options)
	if operation == _OPERATION_BUILD:
		return runner.build_profile_path(profile_path, options)
	return runner.export_profile_path(profile_path, options)


## 只接受有明确执行边界的导出、构建、加载和只读结构检查操作。
## [br]
## @api private
## [br]
func _is_supported_operation(operation: StringName) -> bool:
	return (
		operation == _OPERATION_EXPORT
		or operation == _OPERATION_BUILD
		or operation == _OPERATION_LOAD
		or operation == _OPERATION_INSPECT
		or operation == &"diff"
		or operation in [
			&"register-ids",
			&"compile",
			&"preview",
			&"publish",
		]
	)


## 报告包含正 warning_count 或非空 warnings 数组时返回 true。
## [br]
## @api private
## [br]
func _runner_result_has_warnings(result: Dictionary) -> bool:
	var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
	if GFVariantData.get_option_int(report, "warning_count") > 0:
		return true
	var warnings: Array = GFVariantData.get_option_array(report, "warnings")
	return not warnings.is_empty()


## 构造参数解析失败结果，固定 exit_code 为 2 并保留解析状态。
## [br]
## @api private
## [br]
func _make_parse_failure(
	operation: StringName,
	profile_path: String,
	options: Dictionary,
	json_report: bool,
	pretty_output: bool,
	usage_requested: bool,
	strict: bool,
	message: Variant
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"exit_code": 2,
		"operation": operation,
		"profile_path": profile_path,
		"options": options,
		"json_report": json_report,
		"pretty_output": pretty_output,
		"usage_requested": usage_requested,
		"strict": strict,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 构造 CLI 最终结果，并附加 options、runner_result 与常用输出标志。
## [br]
## @api private
## [br]
func _make_command_result(
	success: bool,
	exit_code: int,
	operation: StringName,
	profile_path: String,
	options: Dictionary,
	runner_result: Dictionary,
	json_report: bool,
	pretty_output: bool,
	usage_requested: bool,
	strict: bool,
	message: Variant
) -> Dictionary:
	var message_report: Dictionary = {
		"success": success,
		"exit_code": exit_code,
		"operation": operation,
		"profile_path": profile_path,
		"options": options.duplicate(true),
		"runner_result": runner_result.duplicate(true),
		"json_report": json_report,
		"pretty_output": pretty_output,
		"usage_requested": usage_requested,
		"strict": strict,
		"dry_run": GFVariantData.get_option_bool(options, "dry_run"),
		"changed_only": GFVariantData.get_option_bool(options, "changed_only"),
		"manifest_path": GFVariantData.get_option_string(options, "manifest_path"),
	}
	if runner_result.has("publication_status"):
		message_report["publication_status"] = runner_result.publication_status
		message_report["published"] = runner_result.get("published")
		message_report["manifest_path"] = runner_result.get("manifest_path", "")
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 生成人类可读的多行状态摘要，包含操作、Profile、退出码及可用清单/错误信息。
## [br]
## @api private
## [br]
func _make_summary_text(result: Dictionary) -> String:
	var lines: PackedStringArray = PackedStringArray()
	var operation: String = String(GFVariantData.get_option_string_name(result, "operation"))
	var status_text: String = "ok" if GFVariantData.get_option_bool(result, "success") else "failed"
	_append_line(
		lines,
		"GF Config Pipeline: %s" % status_text
	)
	_append_line(
		lines,
		"operation: %s" % operation
	)
	_append_line(
		lines,
		"profile: %s" % GFVariantData.get_option_string(result, "profile_path")
	)
	_append_line(
		lines,
		"exit_code: %d" % GFVariantData.get_option_int(result, "exit_code")
	)
	var runner_result: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	if GFVariantData.get_option_bool(runner_result, "skipped"):
		_append_line(lines, "skipped: true")
	if runner_result.has("publication_status"):
		_append_line(
			lines,
			"publication_status: %s" % runner_result.publication_status
		)
		var identity: Dictionary = GFVariantData.get_option_dictionary(runner_result, "manifest")
		if identity.has("batch_id"):
			_append_line(
				lines,
				"batch: %s" % identity.batch_id
			)
		if runner_result.get("commit_exit_code") != null:
			_append_line(
				lines,
				"commit_exit_code: %s" % runner_result.commit_exit_code
			)
	var manifest_path: String = GFVariantData.get_option_string(runner_result, "manifest_path")
	if not manifest_path.is_empty():
		_append_line(
			lines,
			"manifest: %s" % manifest_path
		)
	var error: String = GFVariantData.get_option_string(result, "error")
	if not error.is_empty():
		_append_line(
			lines,
			"error: %s" % error
		)
	return "\n".join(lines)


## 将单行文本追加到摘要行数组。
## [br]
## @api private
## [br]
func _append_line(lines: PackedStringArray, text: String) -> void:
	var _append_result: bool = lines.append(text)


## 为命令行 JSON 报告配置 DEBUG 脱敏及深度、文本、集合和总节点预算，并保持字典键原样编码。
## [br]
## @api private
func _make_report_codec_options() -> Dictionary:
	return GFReportValueCodec.make_redaction_options(
		GFReportValueCodec.REDACTION_PROFILE_DEBUG,
		{
			"max_depth": 64,
			"max_string_length": 65536,
			"max_collection_items": 4096,
			"max_total_nodes": 32768,
			"encode_dictionary_keys": false,
		}
	)
