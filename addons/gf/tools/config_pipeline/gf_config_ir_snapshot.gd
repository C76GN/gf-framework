@tool

## 将 IR 分区编译为带类型的值声明。只在导入时访问作者对象，读取时从声明生成独立视图。
## 业务引用由表名和主键表达。局部共享编号只在一次适配内有效，不能作为业务键。
## [br]
## @api framework_internal
extends "res://addons/gf/standard/utilities/config/gf_config_value_snapshot.gd"


# --- 框架内部方法 ---

## 一次编译全部分区，包括跨记录、表结构和元数据的引用。只在本次调用内持有输入。
## [br]
## @api framework_internal
static func compile_fields(fields: Dictionary) -> GFConfigIRReadResult:
	var compiler: _TableCompiler = _TableCompiler.new()
	var declarations: Dictionary = {}
	for key: String in fields:
		declarations[key] = compiler.declare(
			fields[key],
			0,
			_Slot.SCHEMA if key == "schema" else _Slot.DATA
		)
		if compiler.failed:
			if key == "schema" and compiler.error == "invalid_ir_metadata":
				return GFConfigIRReadResult.rejected("schema_copy_failed")
			return GFConfigIRReadResult.rejected(compiler.error)
	# 在首次交付前验证资源适配器。普通记录不用再物化一次。
	var check: _Reader = _Reader.new()
	check.inputs = compiler.containers
	for value: _Value in compiler.bindings.values():
		var _restored: Variant = check.materialize(value)
		if check.failed:
			return GFConfigIRReadResult.rejected("invalid_ir_metadata")
	if not check.verify():
		return GFConfigIRReadResult.rejected("invalid_ir_metadata")
	# 在框架自有声明上检查原有类型深度与工作预算，不再复制作者的校验程序。
	var schema: GFConfigTableSchema = check.materialize(declarations.get("schema"))
	if schema != null and schema.duplicate_schema() == null:
		return GFConfigIRReadResult.rejected("schema_copy_failed")
	declarations.make_read_only()
	return GFConfigIRReadResult.accepted(declarations)


## 仅还原请求的字段。失败时不向扩展交出部分结果。
## [br]
## @api framework_internal
static func read(value: Variant, reason: String = "invalid_ir_metadata") -> GFConfigIRReadResult:
	var reader: _Reader = _Reader.new()
	var result: Variant = reader.materialize(value)
	if not reader.verify():
		return GFConfigIRReadResult.rejected(reason)
	return GFConfigIRReadResult.accepted(result)


## 为同一次生成取出多个分区，所有分区共用一个局部绑定表。
## [br]
## @api framework_internal
static func read_fields(fields: Dictionary, names: Array[String]) -> GFConfigIRReadResult:
	var reader: _Reader = _Reader.new()
	var result: Dictionary = {}
	for key: String in names:
		result[key] = reader.materialize(fields[key])
		if reader.failed:
			return GFConfigIRReadResult.rejected("invalid_ir_metadata")
	if not reader.verify():
		return GFConfigIRReadResult.rejected("invalid_ir_metadata")
	return GFConfigIRReadResult.accepted(result)


## 编译期仅增加 Schema 与声明式校验规则的槽位。普通参数沿用运行时的值边界。
class _TableCompiler extends _Compiler:
	# 业务脚本必须由 Reader 在边界外转成声明。Schema 仅接受框架的实际声明类型，
	# 项目校验程序仅在规则槽绑定，不允许把子类或任意脚本伪装成数据。
	func _accepts(source: Resource, slot: _Slot) -> bool:
		var implementation: Script = source.get_script()
		if slot == _Slot.RULES:
			return source is GFConfigValidationRule
		if implementation == null:
			return super(source, slot)
		return slot == _Slot.SCHEMA and implementation in [
			GFConfigTableSchema,
			GFConfigTableColumn,
			GFConfigTableReference,
			GFConfigTableIndexDefinition,
			GFConfigTypeDefinition,
		]


	func _slot(resource: Resource, key: StringName) -> _Slot:
		if resource is GFConfigTableSchema:
			if key in [&"record_validation_rules", &"table_validation_rules"]:
				return _Slot.RULES
			if key in [
				&"columns",
				&"indexes",
				&"references",
			]:
				return _Slot.SCHEMA
		if resource is GFConfigTableColumn:
			if key in [&"validation_rules", &"element_validation_rules"]:
				return _Slot.RULES
			if key == &"type_definition":
				return _Slot.SCHEMA
		if resource is GFConfigTypeDefinition and key in [
			&"fields",
			&"base_type",
			&"element_type",
			&"map_value_type",
			&"variants",
		]:
			return _Slot.SCHEMA
		return _Slot.DATA


	# 只读取一次作者的声明属性。通用字段与业务参数都进入同一次编译。
	func _rule(resource: Resource) -> Resource:
		var source: GFConfigValidationRule = resource as GFConfigValidationRule
		var script: GDScript = source.get_script()
		if script == GFConfigRuleDeclaration:
			var saved: GFConfigRuleDeclaration = source as GFConfigRuleDeclaration
			return saved if saved.program_id != &"" else null
		if script == null or not _FIELDS.can_construct(script):
			return null
		var rule: GFConfigRuleDeclaration = GFConfigRuleDeclaration.new()
		rule.program_id = GFConfigRuleDeclaration.identify(script)
		if rule.program_id == &"":
			return null
		rule.rule_id = source.get_rule_id()
		rule.severity = source.severity
		rule.enabled = source.enabled
		rule.allow_null = source.allow_null
		rule.metadata = source.metadata
		rule.resource_name = source.resource_name
		rule.resource_local_to_scene = source.resource_local_to_scene
		for name: StringName in source.get_meta_list():
			rule.set_meta(
				name,
				source.get_meta(name)
			)
		for info: Dictionary in GFConfigRuleDeclaration.parameter_definitions(source):
			var key: StringName = info.name
			rule.parameters[key] = source.get(key)
		return rule
