@tool
# 对比两份通过同一 JSON writer 编码的作者快照。字段缺失独立于 null。
extends RefCounted


# --- 框架内部方法 ---

## 按表、记录标识和字段比较两代作者快照。
## [br]
## @api framework_internal
## [br]
## @param before: 上次成功发布的作者快照。
## [br]
## @schema before: 含 tables、逐表 schema 和 records 的数据库导出。
## [br]
## @param after: 候选作者快照。
## [br]
## @schema after: 与 before 相同的数据库结构。
## [br]
## @param budget: 差异遍历共享的操作预算。
## [br]
## @return: 变更计数与有界明细。
## [br]
## @schema return: success、change_count、changes 和 truncated。
static func compare(
	before: Dictionary,
	after: Dictionary,
	budget: GFConfigWorkBudget
) -> Dictionary:
	var report: Dictionary = {
		"success": true,
		"change_count": 0,
		"changes": [],
		"truncated": false,
	}
	var old_tables: Dictionary = _index(
		GFVariantData.get_option_array(before, "tables"),
		"table_name"
	)
	var new_tables: Dictionary = _index(
		GFVariantData.get_option_array(after, "tables"),
		"table_name"
	)
	for table: Variant in _keys(old_tables, new_tables):
		var old_table: Dictionary = old_tables.get(table, {})
		var new_table: Dictionary = new_tables.get(table, {})
		if old_table.is_empty() or new_table.is_empty():
			_add(
				report,
				{ "kind": "table_added" if old_table.is_empty() else "table_removed", "table": table }
			)
			continue
		var a: Dictionary = old_table.get("schema", {})
		var b: Dictionary = new_table.get("schema", {})
		var old_columns: Dictionary = _index(
			GFVariantData.get_option_array(a, "columns"),
			"field_name"
		)
		var new_columns: Dictionary = _index(
			GFVariantData.get_option_array(b, "columns"),
			"field_name"
		)
		for field: Variant in _keys(old_columns, new_columns):
			var old: Dictionary = old_columns.get(field, {})
			var new: Dictionary = new_columns.get(field, {})
			if old != new:
				var kind: String = "column_changed"
				if old.is_empty():
					kind = "column_added"
				elif new.is_empty():
					kind = "column_removed"
				elif old.get("value_type") != new.get("value_type") or old.get("type_definition") != new.get("type_definition"):
					kind = "column_type_changed"
				_add(
					report,
					{
						"kind": kind,
						"table": table,
						"field": field,
						"old": old,
						"new": new,
					}
				)
		var old_rows: Dictionary = _index(
			GFVariantData.get_option_array(old_table, "records"),
			str(a.get("id_field", "id"))
		)
		var new_rows: Dictionary = _index(
			GFVariantData.get_option_array(new_table, "records"),
			str(b.get("id_field", "id"))
		)
		for id: Variant in _keys(old_rows, new_rows):
			var old: Dictionary = old_rows.get(id, {})
			var new: Dictionary = new_rows.get(id, {})
			if not budget.consume_work(
				1 + old.size() + new.size(),
				"release.diff"
			):
				return { "success": false }
			if old.is_empty() or new.is_empty():
				_add(
					report,
					{
						"kind": "row_added" if old.is_empty() else "row_removed",
						"table": table,
						"id": id,
						"old": old,
						"new": new,
					}
				)
				continue
			for field: Variant in _keys(old, new):
				if (
					old.has(field) != new.has(field)
					or typeof(old.get(field)) != typeof(new.get(field))
					or old.get(field) != new.get(field)
				):
					_add(
						report,
						{
							"kind": "field_changed",
							"table": table,
							"id": id,
							"field": field,
							"had_old": old.has(field),
							"has_new": new.has(field),
							"old": old.get(field),
							"new": new.get(field),
						}
					)
	return report


# --- 私有/辅助方法 ---

## 累计变更总数，并限制对工作台保留的明细数量。
## [br]
## @api private
static func _add(report: Dictionary, change: Dictionary) -> void:
	report.change_count += 1
	var changes: Array = report.changes
	if changes.size() < 2048:
		changes.append(change)
	else:
		report.truncated = true


## 按指定身份字段索引快照数组中的记录。
## [br]
## @api private
static func _index(rows: Array, field: String) -> Dictionary:
	var result: Dictionary = {}
	for i: int in rows.size():
		var record: Dictionary = rows[i]
		result[record.get(field, i)] = record
	return result


## 返回两个字典键的有序并集。
## [br]
## @api private
static func _keys(a: Dictionary, b: Dictionary) -> Array:
	var result: Array = a.keys()
	for key: Variant in b:
		if not a.has(key):
			result.append(key)
	return result
