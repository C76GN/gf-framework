## 测试通用 Dictionary schema primitives。
extends GutTest


# --- 测试方法 ---

func test_dictionary_schema_reports_missing_invalid_and_extra_fields() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"profile"
	schema.allow_extra_fields = false
	var id_field: GFSchemaField = _make_field(
		&"id",
		GFSchemaField.ValueType.STRING,
		{ "required": true, "allow_null": false, }
	)
	var score_field: GFSchemaField = _make_field(&"score", GFSchemaField.ValueType.INT)
	var _id_added: bool = schema.add_field(id_field)
	var _score_added: bool = schema.add_field(score_field)

	var report: GFValidationReport = schema.validate_dictionary(
		{ "score": "bad", "extra": true, },
		{ "path": "profile", }
	)

	assert_false(
		report.is_ok(),
		"缺必填、类型错误和额外字段应让 schema 校验失败。"
	)
	assert_eq(
		report.get_error_count(),
		3,
		"应报告三个错误。"
	)
	assert_eq(
		_find_issue_path(report, "missing_required"),
		"profile/id",
		"缺必填字段应带稳定路径。"
	)
	assert_eq(
		_find_issue_path(report, "invalid_type"),
		"profile/score",
		"类型错误应带稳定路径。"
	)
	assert_eq(
		_find_issue_path(report, "extra_field"),
		"profile/extra",
		"额外字段应带稳定路径。"
	)


func test_dictionary_schema_applies_defaults_and_coerces_values() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"settings"
	schema.coerce_values = true
	var active_field: GFSchemaField = _make_field(
		&"active",
		GFSchemaField.ValueType.BOOL,
		{ "default_value": false, }
	)
	var count_field: GFSchemaField = _make_field(
		&"count",
		GFSchemaField.ValueType.INT,
		{ "default_value": 3, }
	)
	var _active_added: bool = schema.add_field(active_field)
	var _count_added: bool = schema.add_field(count_field)

	var coerced: Dictionary = schema.coerce_dictionary({ "active": "true", })
	var report: GFValidationReport = schema.validate_dictionary({ "active": "true", })

	assert_true(
		report.is_ok(),
		"可转换值在开启 coerce_values 后应通过校验。"
	)
	assert_eq(
		GFVariantData.get_option_bool(coerced, "active"),
		true,
		"bool 字段应被转换。"
	)
	assert_eq(
		GFVariantData.get_option_int(coerced, "count"),
		3,
		"缺失字段应补默认值。"
	)


func test_dictionary_schema_does_not_inject_invalid_null_defaults() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var optional_field: GFSchemaField = _make_field(
		&"optional_count",
		GFSchemaField.ValueType.INT,
		{ "allow_null": false, }
	)
	var required_field: GFSchemaField = _make_field(
		&"required_count",
		GFSchemaField.ValueType.INT,
		{ "required": true, "allow_null": false, }
	)
	var nullable_field: GFSchemaField = _make_field(
		&"nullable_count",
		GFSchemaField.ValueType.INT,
		{ "allow_null": true, }
	)
	var _optional_added: bool = schema.add_field(optional_field)
	var _required_added: bool = schema.add_field(required_field)
	var _nullable_added: bool = schema.add_field(nullable_field)

	var defaults: Dictionary = schema.build_defaults()
	var applied: Dictionary = schema.apply_defaults({})

	assert_false(
		defaults.has(&"optional_count"),
		"non-nullable optional 字段没有默认值时应保持 missing。"
	)
	assert_false(
		defaults.has(&"required_count"),
		"non-nullable required 字段没有默认值时也不能注入非法 null。"
	)
	assert_true(
		defaults.has(&"nullable_count"),
		"允许 null 的字段可继续把 null 作为当前合法默认值。"
	)
	assert_false(
		applied.has(&"optional_count"),
		"apply_defaults 应与 build_defaults 使用同一默认值判定。"
	)
	assert_false(
		applied.has(&"required_count"),
		"apply_defaults 不应把 missing required 改写成 null。"
	)
	assert_true(
		applied.has(&"nullable_count"),
		"apply_defaults 应保留合法 nullable 默认值。"
	)


func test_dictionary_schema_rejects_non_finite_numeric_components() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var _float_added: bool = schema.add_field(_make_field(&"weight", GFSchemaField.ValueType.FLOAT))
	var _vector_added: bool = schema.add_field(_make_field(&"position", GFSchemaField.ValueType.VECTOR2))
	var _color_added: bool = schema.add_field(_make_field(&"tint", GFSchemaField.ValueType.COLOR))

	var report: GFValidationReport = schema.validate_dictionary(
		{
			"weight": NAN,
			"position": Vector2(INF, 0.0),
			"tint": Color(
				0.0,
				NAN,
				0.0,
				1.0
			),
		}
	)

	assert_false(
		report.is_ok(),
		"非有限数不应通过 schema 数据契约。"
	)
	assert_eq(
		report.get_error_count(),
		3,
		"每个非有限字段都应产生独立错误。"
	)
	assert_eq(
		_find_issue_kind(report, "non_finite_value"),
		"non_finite_value",
		"非有限数应使用稳定 issue kind。"
	)


func test_schema_field_coerce_value_preserves_invalid_source_value() -> void:
	var id_field: GFSchemaField = _make_field(&"id", GFSchemaField.ValueType.INT)
	var color_field: GFSchemaField = _make_field(&"color", GFSchemaField.ValueType.COLOR)
	var vector_field: GFSchemaField = _make_field(&"position", GFSchemaField.ValueType.VECTOR2)
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.fields = [id_field]
	var coerced: Dictionary = schema.coerce_dictionary(
		{ "id": "bad", },
		false
	)

	assert_eq(
		GFVariantData.get_option_string(
			{ "value": id_field.coerce_value("bad") },
			"value"
		),
		"bad",
		"失败的 int coercion 不应返回 0。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			{ "value": color_field.coerce_value("bad") },
			"value"
		),
		"bad",
		"失败的 color coercion 不应返回黑色或白色。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			{ "value": vector_field.coerce_value("bad") },
			"value"
		),
		"bad",
		"失败的 vector coercion 不应返回零向量。"
	)
	assert_eq(
		GFVariantData.get_option_string(coerced, "id"),
		"bad",
		"schema 无报告 coercion 不应把非法字段值替换为 fallback。"
	)


func test_dictionary_schema_can_warn_on_coerce_failures() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"settings"
	schema.coerce_values = true
	schema.fail_on_coerce_error = false
	var active_field: GFSchemaField = _make_field(&"active", GFSchemaField.ValueType.BOOL)
	var _active_added: bool = schema.add_field(active_field)

	var report: GFValidationReport = schema.validate_dictionary({ "active": "maybe", })

	assert_true(
		report.is_ok(),
		"fail_on_coerce_error=false 时转换失败应作为 warning。"
	)
	assert_eq(
		report.get_warning_count(),
		1,
		"转换失败 warning 应保留。"
	)
	assert_eq(
		_find_issue_kind(report, "coerce_failed"),
		"coerce_failed",
		"转换失败应有稳定 issue kind。"
	)


func test_dictionary_schema_validates_nested_dictionaries_and_array_items() -> void:
	var stats_schema: GFDictionarySchema = GFDictionarySchema.new()
	stats_schema.schema_id = &"stats"
	var power_field: GFSchemaField = _make_field(
		&"power",
		GFSchemaField.ValueType.INT,
		{ "required": true, }
	)
	var _power_added: bool = stats_schema.add_field(power_field)

	var tag_item_schema: GFSchemaField = _make_field(
		&"",
		GFSchemaField.ValueType.STRING,
		{ "allow_null": false, }
	)
	var root_schema: GFDictionarySchema = GFDictionarySchema.new()
	root_schema.schema_id = &"character"
	var stats_field: GFSchemaField = _make_field(
		&"stats",
		GFSchemaField.ValueType.DICTIONARY,
		{ "dictionary_schema": stats_schema, }
	)
	var tags_field: GFSchemaField = _make_field(
		&"tags",
		GFSchemaField.ValueType.ARRAY,
		{ "array_item_schema": tag_item_schema, }
	)
	var _stats_added: bool = root_schema.add_field(stats_field)
	var _tags_added: bool = root_schema.add_field(tags_field)

	var report: GFValidationReport = root_schema.validate_dictionary(
		{
			"stats": { "power": "bad", },
			"tags": ["safe", 2],
		}
	)

	assert_false(
		report.is_ok(),
		"嵌套字段和数组元素类型错误应被报告。"
	)
	assert_eq(
		report.get_error_count(),
		2,
		"应报告嵌套字段和数组元素两个错误。"
	)
	assert_true(
		_has_issue_path(report, "stats/power"),
		"嵌套字典字段应带路径。"
	)
	assert_true(
		_has_issue_path(report, "tags[1]"),
		"数组元素应带路径。"
	)


func test_dictionary_schema_definition_reports_empty_and_duplicate_fields() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.fields = [
		_make_field(&"", GFSchemaField.ValueType.STRING),
		_make_field(&"id", GFSchemaField.ValueType.STRING),
		_make_field(&"id", GFSchemaField.ValueType.INT),
	]

	var report: GFValidationReport = schema.validate_definition()

	assert_false(
		report.is_ok(),
		"空字段名和重复字段名应让定义自检失败。"
	)
	assert_eq(
		_find_issue_kind(report, "empty_field_name"),
		"empty_field_name"
	)
	assert_eq(
		_find_issue_kind(report, "duplicate_field_name"),
		"duplicate_field_name"
	)


func test_dictionary_schema_field_lookup_refreshes_after_direct_field_array_mutation() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var id_field: GFSchemaField = _make_field(&"id", GFSchemaField.ValueType.STRING)
	var _id_added: bool = schema.add_field(id_field)
	var first_lookup: GFSchemaField = schema.get_field(&"id")

	schema.fields.append(_make_field(&"level", GFSchemaField.ValueType.INT))
	var level_lookup: GFSchemaField = schema.get_field(&"level")

	assert_eq(
		first_lookup,
		id_field,
		"字段索引应返回已注册字段。"
	)
	assert_not_null(level_lookup, "直接修改 fields 后字段索引应刷新。")
	assert_true(
		schema.has_field(&"level"),
		"has_field 应使用刷新后的字段索引。"
	)


func test_dictionary_schema_reports_equivalent_source_key_collisions() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"profile"
	var score_field: GFSchemaField = _make_field(&"score", GFSchemaField.ValueType.INT)
	var _score_added: bool = schema.add_field(score_field)

	var values: Dictionary = {}
	values[&"score"] = "bad"
	values[NodePath("score")] = 10
	var report: GFValidationReport = schema.validate_dictionary(
		values,
		{ "path": "profile", }
	)

	assert_false(
		report.is_ok(),
		"等价字段 key 冲突不应被静默覆盖。"
	)
	assert_eq(
		_find_issue_kind(report, "duplicate_field_key"),
		"duplicate_field_key",
		"冲突类别应稳定。"
	)
	assert_eq(
		_find_issue_path(report, "duplicate_field_key"),
		"profile/score",
		"冲突路径应指向归一化字段。"
	)


func test_dictionary_schema_definition_preserves_nested_paths() -> void:
	var nested_schema: GFDictionarySchema = GFDictionarySchema.new()
	nested_schema.fields = [_make_field(&"id", GFSchemaField.ValueType.STRING), _make_field(&"id", GFSchemaField.ValueType.INT),]

	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var stats_field: GFSchemaField = _make_field(
		&"stats",
		GFSchemaField.ValueType.DICTIONARY,
		{ "dictionary_schema": nested_schema, }
	)
	var _stats_added: bool = schema.add_field(stats_field)

	var report: GFValidationReport = schema.validate_definition()

	assert_false(
		report.is_ok(),
		"嵌套 schema 定义错误应被父 schema 汇总。"
	)
	assert_eq(
		_find_issue_path(report, "duplicate_field_name"),
		"stats/id",
		"嵌套定义问题应保留父字段路径。"
	)


func test_dictionary_schema_definition_detects_circular_schema() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var child_field: GFSchemaField = _make_field(
		&"child",
		GFSchemaField.ValueType.DICTIONARY,
		{ "dictionary_schema": schema, }
	)
	var _child_added: bool = schema.add_field(child_field)

	var report: GFValidationReport = schema.validate_definition()

	assert_false(
		report.is_ok(),
		"循环 schema 定义应被报告而不是无限递归。"
	)
	assert_eq(
		_find_issue_kind(report, "circular_schema"),
		"circular_schema",
		"循环 schema 应有稳定 issue kind。"
	)
	child_field.dictionary_schema = null


func test_dictionary_schema_required_default_still_requires_source_value() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.coerce_values = true
	var name_field: GFSchemaField = _make_field(
		&"name",
		GFSchemaField.ValueType.STRING,
		{ "required": true, "default_value": "Guest", }
	)
	var _name_added: bool = schema.add_field(name_field)

	var report: GFValidationReport = schema.validate_dictionary({})

	assert_false(
		report.is_ok(),
		"required 字段不能被 default_value 隐式满足。"
	)
	assert_eq(
		_find_issue_kind(report, "missing_required"),
		"missing_required",
		"缺失 required 字段应被稳定报告。"
	)


func test_dictionary_schema_duplicate_preserves_circular_schema_references() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var child_field: GFSchemaField = _make_field(
		&"child",
		GFSchemaField.ValueType.DICTIONARY,
		{ "dictionary_schema": schema, }
	)
	var _child_added: bool = schema.add_field(child_field)

	var copied_schema: GFDictionarySchema = schema.duplicate_schema()
	var copied_child: GFSchemaField = copied_schema.get_field(&"child")

	assert_not_null(copied_child, "循环 schema 副本应保留字段。")
	assert_same(
		copied_child.dictionary_schema,
		copied_schema,
		"循环 schema 副本应指向副本自身。"
	)
	child_field.dictionary_schema = null
	copied_child.dictionary_schema = null


func test_schema_field_duplicate_preserves_self_referential_array_item() -> void:
	var field: GFSchemaField = _make_field(&"node", GFSchemaField.ValueType.ARRAY)
	field.array_item_schema = field

	var copied_field: GFSchemaField = field.duplicate_field()

	assert_same(
		copied_field.array_item_schema,
		copied_field,
		"字段自引用副本应指向字段副本自身。"
	)
	field.array_item_schema = null
	copied_field.array_item_schema = null


func test_dictionary_schema_configure_applies_options_without_fields() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var configured_schema: GFDictionarySchema = schema.configure(
		&"profile",
		[],
		{
			"allow_extra_fields": false,
			"coerce_values": true,
			"fail_on_coerce_error": false,
			"metadata": { "owner": "tools", },
		}
	)
	var description: Dictionary = schema.describe()
	var copied_schema: GFDictionarySchema = schema.duplicate_schema()

	assert_true(
		configured_schema == schema,
		"configure() 应返回当前 schema。"
	)
	assert_false(schema.allow_extra_fields, "空字段 schema 也应应用 allow_extra_fields。")
	assert_true(schema.coerce_values, "空字段 schema 也应应用 coerce_values。")
	assert_false(schema.fail_on_coerce_error, "空字段 schema 也应应用 fail_on_coerce_error。")
	assert_eq(
		GFVariantData.get_option_string(schema.metadata, "owner"),
		"tools",
		"空字段 schema 也应应用 metadata。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			description,
			"allow_extra_fields",
			true
		),
		"describe() 应反映 configure options。"
	)
	assert_true(
		GFVariantData.get_option_bool(description, "coerce_values"),
		"describe() 应反映 coerce_values。"
	)
	assert_false(copied_schema.allow_extra_fields, "duplicate_schema() 应保留 configure options。")
	assert_true(copied_schema.coerce_values, "duplicate_schema() 应保留 coerce_values。")
	assert_false(copied_schema.fail_on_coerce_error, "duplicate_schema() 应保留 fail_on_coerce_error。")
	assert_eq(
		GFVariantData.get_option_string(copied_schema.metadata, "owner"),
		"tools",
		"duplicate_schema() 应保留 metadata。"
	)


func test_dictionary_schema_normalizes_dictionary_arrays() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"items"
	schema.allow_extra_fields = false
	var id_field: GFSchemaField = _make_field(
		&"id",
		GFSchemaField.ValueType.INT,
		{ "required": true, "allow_null": false, }
	)
	var name_field: GFSchemaField = _make_field(
		&"name",
		GFSchemaField.ValueType.STRING,
		{ "default_value": "Unnamed", "allow_null": false, }
	)
	var _id_added: bool = schema.add_field(id_field)
	var _name_added: bool = schema.add_field(name_field)

	var result: Dictionary = schema.normalize_dictionary_array(
		[
			{ "id": "7", "extra": true, },
			{ "name": "Broken", },
			"bad row",
		],
		{ "path": "items", "keep_invalid_rows": false, }
	)
	var rows: Array = GFVariantData.get_option_array(result, "rows")
	var first_row: Dictionary = GFVariantData.as_dictionary(rows[0])
	var report: GFValidationReport = _as_report(GFVariantData.get_option_value(result, "report"))

	assert_false(
		GFVariantData.get_option_bool(result, "ok"),
		"跳过无效行后仍应保留源数据错误状态。"
	)
	assert_eq(
		rows.size(),
		1,
		"keep_invalid_rows=false 时应只保留通过校验的行。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_row, "id"),
		7,
		"字符串 ID 应按 schema 转为 int。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_row, "name"),
		"Unnamed",
		"缺失字段应补默认值。"
	)
	assert_false(
		first_row.has(&"extra"),
		"allow_extra_fields=false 时默认应剔除未声明字段。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "invalid_row_count"),
		2,
		"缺必填和非 Dictionary 行应计入无效行。"
	)
	assert_true(
		report != null and report.get_error_count() == 2,
		"报告应汇总被跳过行的问题。"
	)
	assert_eq(
		_find_issue_path(report, "missing_required"),
		"items[1]/id",
		"行内问题应保留数组路径。"
	)
	assert_eq(
		_find_issue_path(report, "invalid_row"),
		"items[2]",
		"非 Dictionary 行应报告行路径。"
	)


func test_dictionary_schema_can_keep_invalid_normalized_rows() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"items"
	schema.allow_extra_fields = true
	var id_field: GFSchemaField = _make_field(
		&"id",
		GFSchemaField.ValueType.INT,
		{ "required": true, }
	)
	var _id_added: bool = schema.add_field(id_field)

	var result: Dictionary = schema.normalize_dictionary_array(
		[
			{ "name": "Draft", },
		],
		{ "path": "items", "keep_invalid_rows": true, }
	)
	var rows: Array = GFVariantData.get_option_array(result, "rows")

	assert_false(
		GFVariantData.get_option_bool(result, "ok"),
		"保留无效行时 ok 应反映报告错误。"
	)
	assert_eq(
		rows.size(),
		1,
		"默认应保留可编辑的无效行。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "invalid_row_count"),
		1,
		"无效行统计应保留。"
	)


func test_dictionary_schema_reports_failed_row_coercion_without_fallback_success() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"items"
	var id_field: GFSchemaField = _make_field(
		&"id",
		GFSchemaField.ValueType.INT,
		{ "required": true, "allow_null": false, }
	)
	var _id_added: bool = schema.add_field(id_field)

	var result: Dictionary = schema.normalize_dictionary_array(
		[
			{ "id": "bad", },
		],
		{ "path": "items", "keep_invalid_rows": false, }
	)
	var report: GFValidationReport = _as_report(GFVariantData.get_option_value(result, "report"))

	assert_false(
		GFVariantData.get_option_bool(result, "ok"),
		"转换失败的行不应被 fallback 值伪装为有效。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "invalid_row_count"),
		1,
		"转换失败应计入无效行。"
	)
	assert_eq(
		GFVariantData.get_option_array(result, "rows").size(),
		0,
		"keep_invalid_rows=false 时应跳过转换失败行。"
	)
	assert_eq(
		_find_issue_kind(report, "coerce_failed"),
		"coerce_failed",
		"转换失败应有稳定 issue kind。"
	)
	assert_eq(
		_find_issue_path(report, "coerce_failed"),
		"items[0]/id",
		"转换失败应保留行内字段路径。"
	)


func test_dictionary_schema_validate_dictionary_short_circuits_recursive_schema() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.schema_id = &"node"
	var child_field: GFSchemaField = _make_field(
		&"child",
		GFSchemaField.ValueType.DICTIONARY,
		{ "dictionary_schema": schema, }
	)
	var _child_added: bool = schema.add_field(child_field)
	var values: Dictionary = {}
	values["child"] = values

	var report: GFValidationReport = schema.validate_dictionary(values)

	assert_false(
		report.is_ok(),
		"循环 schema 数据校验应返回报告而不是递归挂起。"
	)
	assert_eq(
		_find_issue_kind(report, "circular_schema"),
		"circular_schema",
		"循环 schema 应由定义自检稳定报告。"
	)
	child_field.dictionary_schema = null


func test_batch_normalization_rejects_recursive_definition_before_normalizing_rows() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
	field.array_item_schema = field
	var _field_added: bool = schema.add_field(field)
	var result: Dictionary = schema.normalize_dictionary_array(
		[
			{
				"items": [[]],
			},
		],
		{ "coerce": false }
	)
	field.array_item_schema = null
	var report: GFValidationReport = _as_report(result.get("report"))
	assert_false(GFVariantData.get_option_bool(result, "ok"))
	assert_eq(
		_find_issue_kind(report, "circular_field_schema"),
		"circular_field_schema"
	)
	assert_eq(
		GFVariantData.get_option_array(result, "rows").size(),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(result, "normalized_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(result, "skipped_row_count"),
		1
	)


func test_batch_normalization_skips_cyclic_values_even_when_row_validation_is_disabled() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
	field.array_item_schema = field
	var _field_added: bool = schema.add_field(field)
	var items: Array = []
	items.append(items)
	var result: Dictionary = schema.normalize_dictionary_array(
		[
			{ "items": items },
		],
		{ "validate_rows": false }
	)
	field.array_item_schema = null
	items.clear()
	var report: GFValidationReport = _as_report(result.get("report"))
	assert_false(GFVariantData.get_option_bool(result, "ok"))
	assert_eq(
		_find_issue_kind(report, "circular_field_schema"),
		"circular_field_schema"
	)
	assert_eq(
		GFVariantData.get_option_array(result, "rows").size(),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(result, "skipped_row_count"),
		1
	)


func test_batch_normalization_keeps_row_shape_diagnostics_when_definition_is_invalid() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
	field.array_item_schema = field
	var _field_added: bool = schema.add_field(field)
	var result: Dictionary = schema.normalize_dictionary_array(
		[
			{ "items": [] },
			"invalid",
		],
		{ "keep_invalid_rows": false }
	)
	field.array_item_schema = null
	var report: GFValidationReport = _as_report(result.get("report"))
	assert_eq(
		_find_issue_kind(report, "circular_field_schema"),
		"circular_field_schema"
	)
	assert_eq(
		_find_issue_kind(report, "invalid_row"),
		"invalid_row"
	)
	assert_eq(
		GFVariantData.get_option_array(result, "rows").size(),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(result, "invalid_row_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(result, "skipped_row_count"),
		2
	)


func test_direct_array_field_validation_rejects_recursive_definition() -> void:
	var field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
	field.array_item_schema = field
	var values: Array = []
	values.append(values)
	var report: GFValidationReport = field.validate_value(values)
	field.array_item_schema = null
	values.clear()
	assert_false(
		report.is_ok(),
		"单字段入口也必须先拒绝循环 schema。"
	)
	assert_eq(
		_find_issue_kind(report, "circular_field_schema"),
		"circular_field_schema"
	)


func test_direct_array_field_validation_rejects_deep_acyclic_definition() -> void:
	var definitions: Array[GFSchemaField] = []
	for index: int in 2000:
		var field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
		if index > 0:
			definitions[index - 1].array_item_schema = field
		definitions.append(field)
	var report: GFValidationReport = definitions[0].validate_value([])
	for field: GFSchemaField in definitions:
		field.array_item_schema = null
	assert_false(
		report.is_ok(),
		"空数组也应有界拒绝过深但无环的定义。"
	)
	assert_eq(
		_find_issue_kind(report, "schema_depth_exceeded"),
		"schema_depth_exceeded"
	)


func test_definition_depth_boundary_preserves_cycle_diagnostics() -> void:
	var definitions: Array[GFSchemaField] = []
	for index: int in 64:
		var field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
		if index > 0:
			definitions[index - 1].array_item_schema = field
		definitions.append(field)
	var at_limit: GFValidationReport = definitions[0].validate_value([])
	definitions[-1].array_item_schema = _make_field(&"", GFSchemaField.ValueType.INT)
	var exceeded: GFValidationReport = definitions[0].validate_value([])
	definitions[-1].array_item_schema = definitions[0]
	var cyclic: GFValidationReport = definitions[0].validate_value([])
	for field: GFSchemaField in definitions:
		field.array_item_schema = null
	assert_true(
		at_limit.is_ok(),
		"64 个活动定义实例仍应允许。"
	)
	assert_eq(
		exceeded.get_error_count(),
		1
	)
	assert_eq(
		_find_issue_kind(exceeded, "schema_depth_exceeded"),
		"schema_depth_exceeded"
	)
	assert_eq(
		_find_issue_kind(cyclic, "circular_field_schema"),
		"circular_field_schema"
	)
	assert_eq(
		_find_issue_kind(cyclic, "schema_depth_exceeded"),
		"",
		"已识别的循环应保留原诊断。"
	)


func test_definition_depth_limit_combines_dictionary_and_field_instances() -> void:
	var schemas: Array[GFDictionarySchema] = []
	var definitions: Array[GFSchemaField] = []
	for index: int in 32:
		var schema: GFDictionarySchema = GFDictionarySchema.new()
		var field: GFSchemaField = _make_field(&"child", GFSchemaField.ValueType.DICTIONARY)
		schema.fields = [field]
		if index > 0:
			definitions[index - 1].dictionary_schema = schema
		schemas.append(schema)
		definitions.append(field)
	definitions[-1].value_type = GFSchemaField.ValueType.ARRAY
	var at_limit: GFValidationReport = schemas[0].validate_definition()
	definitions[-1].array_item_schema = _make_field(&"", GFSchemaField.ValueType.INT)
	var exceeded: GFValidationReport = schemas[0].validate_dictionary({})
	for field: GFSchemaField in definitions:
		field.dictionary_schema = null
		field.array_item_schema = null
	assert_true(
		at_limit.is_ok(),
		"32 个 schema 加 32 个 field 恰好达到深度上限。"
	)
	assert_false(
		exceeded.is_ok(),
		"Dictionary 的公开校验也应在递归值校验前拒绝超深定义。"
	)
	assert_eq(
		_find_issue_kind(exceeded, "schema_depth_exceeded"),
		"schema_depth_exceeded"
	)


func test_definition_depth_tracking_allows_shared_acyclic_item_schema() -> void:
	var shared_item: GFSchemaField = _make_field(&"", GFSchemaField.ValueType.INT)
	var left: GFSchemaField = _make_field(&"left", GFSchemaField.ValueType.ARRAY)
	var right: GFSchemaField = _make_field(&"right", GFSchemaField.ValueType.ARRAY)
	left.array_item_schema = shared_item
	right.array_item_schema = shared_item
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.fields = [left, right]
	var report: GFValidationReport = schema.validate_dictionary(
		{
			"left": [1],
			"right": [2],
		}
	)
	assert_true(
		report.is_ok(),
		"兄弟分支共享的无环定义不能计成循环或累计深度。"
	)


func test_schema_field_validation_rules_inherit_field_context() -> void:
	var positive_rule: GFValidationRule = GFValidationRule.new().configure(
		&"positive_value",
		func(
			value: Variant,
			_report: GFValidationReport,
			_context: Dictionary
		) -> String:
			return "" if GFVariantData.to_int(value, 0) > 0 else "Value must be positive."
	)
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	var score_field: GFSchemaField = _make_field(
		&"score",
		GFSchemaField.ValueType.INT,
		{
			"validation_rules": [positive_rule],
		}
	)
	var _score_added: bool = schema.add_field(score_field)

	var report: GFValidationReport = schema.validate_dictionary(
		{ "score": 0, },
		{ "path": "profile", }
	)

	assert_false(
		report.is_ok(),
		"字段级规则返回错误时应让 schema 校验失败。"
	)
	assert_eq(
		_find_issue_kind(report, "positive_value"),
		"positive_value",
		"规则 ID 应成为稳定 issue kind。"
	)
	assert_eq(
		_find_issue_path(report, "positive_value"),
		"profile/score",
		"规则 issue 应继承字段路径。"
	)


func test_field_rules_require_valid_nested_data_but_ignore_other_field_errors() -> void:
	var calls: Array[String] = []
	var rule: GFValidationRule = GFValidationRule.new().configure(
		&"after_nested",
		func(
			_value: Variant,
			_report: GFValidationReport,
			context: Dictionary
		) -> String:
			calls.append(GFVariantData.get_option_string(context, "path"))
			return ""
	)
	var nested: GFDictionarySchema = GFDictionarySchema.new()
	nested.fields = [_make_field(&"count", GFSchemaField.ValueType.INT)]
	var dictionary_field: GFSchemaField = _make_field(&"record", GFSchemaField.ValueType.DICTIONARY)
	dictionary_field.dictionary_schema = nested
	dictionary_field.validation_rules = [rule]
	var array_field: GFSchemaField = _make_field(&"items", GFSchemaField.ValueType.ARRAY)
	array_field.array_item_schema = _make_field(&"", GFSchemaField.ValueType.INT)
	array_field.validation_rules = [rule]
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.fields = [dictionary_field, array_field]
	assert_false(
		schema.validate_dictionary(
			{
				"record": { "count": "bad" },
				"items": ["bad"],
			}
		).is_ok()
	)
	assert_eq(
		calls.size(),
		0,
		"嵌套错误必须阻止父字段附加规则。"
	)
	assert_false(
		schema.validate_dictionary(
			{
				"record": { "count": "bad" },
				"items": [1],
			}
		).is_ok()
	)
	assert_eq(
		calls,
		["items"],
		"其他字段的错误不得阻止有效字段的规则。"
	)


func test_schema_field_duplicates_validation_rules() -> void:
	var rule: GFValidationRule = GFValidationRule.new().configure(&"not_empty")
	rule.metadata = { "owner": "schema", }
	var field: GFSchemaField = _make_field(&"name", GFSchemaField.ValueType.STRING)
	var _rule_added: bool = field.add_validation_rule(rule)

	var copied_field: GFSchemaField = field.duplicate_field()
	var description: Dictionary = copied_field.describe()
	var rule_descriptions: Array = GFVariantData.get_option_array(description, "validation_rules")
	var first_rule_description: Dictionary = {}
	if not rule_descriptions.is_empty():
		first_rule_description = GFVariantData.as_dictionary(rule_descriptions[0])

	assert_eq(
		copied_field.get_enabled_validation_rules().size(),
		1,
		"字段副本应保留启用的校验规则。"
	)
	assert_eq(
		copied_field.validation_rules[0].rule_id,
		&"not_empty",
		"字段副本应复制规则配置。"
	)
	assert_eq(
		rule_descriptions.size(),
		1,
		"describe() 应包含字段级规则摘要。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_rule_description, "rule_id"),
		"not_empty",
		"规则摘要应包含 rule_id。"
	)


# --- 私有/辅助方法 ---

func _make_field(
	field_name: StringName,
	value_type: GFSchemaField.ValueType,
	options: Dictionary = {}
) -> GFSchemaField:
	var field: GFSchemaField = GFSchemaField.new()
	var _configured_field: GFSchemaField = field.configure(
		field_name,
		value_type,
		options
	)
	return field


func _find_issue_kind(report: GFValidationReport, kind: String) -> String:
	for issue_ref: RefCounted in report.issues:
		var issue: GFValidationIssue = _as_issue(issue_ref)
		if issue != null and issue.get_kind_key() == kind:
			return issue.get_kind_key()
	return ""


func _find_issue_path(report: GFValidationReport, kind: String) -> String:
	for issue_ref: RefCounted in report.issues:
		var issue: GFValidationIssue = _as_issue(issue_ref)
		if issue != null and issue.get_kind_key() == kind:
			return issue.path
	return ""


func _has_issue_path(report: GFValidationReport, path: String) -> bool:
	for issue_ref: RefCounted in report.issues:
		var issue: GFValidationIssue = _as_issue(issue_ref)
		if issue != null and issue.path == path:
			return true
	return false


func _as_issue(value: Variant) -> GFValidationIssue:
	if value is GFValidationIssue:
		var issue: GFValidationIssue = value
		return issue
	return null


func _as_report(value: Variant) -> GFValidationReport:
	if value is GFValidationReport:
		var report: GFValidationReport = value
		return report
	return null


func test_json_schema_preserves_nested_nullability_and_reports_unsupported_types() -> void:
	var schema: GFDictionarySchema = GFDictionarySchema.new()
	schema.allow_extra_fields = false
	var field: GFSchemaField = GFSchemaField.new()
	field.field_name = &"counts"
	field.required = true
	field.value_type = GFSchemaField.ValueType.ARRAY
	field.array_item_schema = GFSchemaField.new()
	field.array_item_schema.value_type = GFSchemaField.ValueType.INT
	field.array_item_schema.allow_null = false
	schema.fields.append(field)
	var report: Dictionary = schema.to_json_schema()
	var exported: bool = report.ok
	assert_true(exported)
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(report.schema))
	var extras: bool = parsed.additionalProperties
	var required: Array = parsed.required
	var counts: Dictionary = parsed.properties.counts
	var types: Array = counts.type
	var item_type: String = counts.items.type
	assert_false(extras)
	assert_eq(
		required,
		["counts"]
	)
	assert_eq(
		types,
		["array", "null"]
	)
	assert_eq(item_type, "integer")
	field.array_item_schema.value_type = GFSchemaField.ValueType.OBJECT
	var omitted: Array = schema.to_json_schema().omitted
	assert_false(omitted.is_empty())
	schema.fields.append(field)
	var duplicate_ok: bool = schema.to_json_schema().ok
	assert_false(duplicate_ok)


func test_json_schema_reuses_stable_named_definitions() -> void:
	var child: GFDictionarySchema = GFDictionarySchema.new()
	var parent: GFDictionarySchema = GFDictionarySchema.new()
	for key: String in ["home", "away"]:
		var field: GFSchemaField = GFSchemaField.new()
		field.field_name = StringName(key)
		field.value_type = GFSchemaField.ValueType.DICTIONARY
		field.dictionary_schema = child
		field.allow_null = key == "away"
		parent.fields.append(field)
	var report: Dictionary = parent.to_json_schema()
	var exported: bool = report.ok
	assert_true(exported)
	var document: Dictionary = report.schema
	var definitions: Dictionary = document["$defs"]
	var home: Dictionary = document.properties.home
	var home_ref: String = home["$ref"]
	var away_schema: Dictionary = document.properties.away.anyOf[0]
	var copied: Dictionary = parent.duplicate_schema().to_json_schema().schema
	assert_eq(
		definitions.size(),
		1
	)
	assert_eq(home_ref, "#/$defs/nested_0")
	assert_eq(away_schema, home)
	assert_eq(document, copied)
