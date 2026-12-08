@tool
# 比较实际写出的目标产物。只有同一目标的已提交版本可以充当基线。
extends RefCounted


# --- 框架内部方法 ---

## 分别核对数据库与访问器的身份。缺失或不可读的基线有独立状态。
## [br]
## @api framework_internal
## [br]
## @param root: 发布根。
## [br]
## @param previous: 从当前目录固定的上一次目标批次。
## [br]
## @schema previous: 不可变批次清单；首次导出为空。
## [br]
## @param target: 消费方名称。
## [br]
## @param artifacts: 候选产物凭据。
## [br]
## @schema artifacts: database 与可选 accessor，包含 path、sha256 与 destination。
## [br]
## @param candidate: 候选目录。
## [br]
## @param budget: 差异遍历预算。
## [br]
## @return: 该目标的差异和比较精度。
## [br]
## @schema return: status、precision、reason、change_count、changes、truncated。
static func compare_target(
	root: String,
	previous: Dictionary,
	target: String,
	artifacts: Dictionary,
	candidate: String,
	budget: GFConfigWorkBudget
) -> Dictionary:
	var report: Dictionary = {
		"status": "unchanged",
		"precision": "fields",
		"reason": "",
		"change_count": 0,
		"changes": [],
		"truncated": false,
	}
	if previous.is_empty():
		report.merge(
			{
				"status": "no_baseline",
				"change_count": null,
				"reason": "no_published_target",
			},
			true
		)
		return report
	var before: Dictionary = GFVariantData.get_option_dictionary(
		GFVariantData.get_option_dictionary(previous, "targets"),
		target
	)
	if before.is_empty():
		return _unavailable(report, "invalid_target_receipt")
	var directory: String = root.path_join("batches").path_join(GFVariantData.get_option_string(previous, "batch_id"))
	for role: String in ["database", "accessor"]:
		var old: Dictionary = GFVariantData.get_option_dictionary(before, role)
		var fresh: Dictionary = GFVariantData.get_option_dictionary(artifacts, role)
		if old.is_empty() and fresh.is_empty():
			continue
		var old_path: String = ""
		if not old.is_empty():
			old_path = _verified_path(
				directory,
				target,
				role,
				old
			)
			if old_path.is_empty():
				return _unavailable(report, "baseline_artifact_unreadable")
		if old.is_empty() or fresh.is_empty():
			_add(
				report,
				{ "kind": "artifact_added" if old.is_empty() else "artifact_removed", "role": role }
			)
			continue
		if old.get("destination") != fresh.get("destination"):
			_add(
				report,
				{
					"kind": "destination_changed",
					"role": role,
					"old": old.get("destination"),
					"new": fresh.get("destination"),
				}
			)
		if old.get("sha256") == fresh.get("sha256") and old.get("format") == fresh.get("format"):
			continue
		if role == "accessor" or old.get("format") != fresh.get("format"):
			_add(
				report,
				{
					"kind": "artifact_changed",
					"role": role,
					"old": old.get("sha256"),
					"new": fresh.get("sha256"),
				}
			)
			continue
		var old_data: Dictionary = _read_database(old_path)
		var new_data: Dictionary = _read_database(candidate.path_join(GFVariantData.get_option_string(fresh, "path")))
		if old_data.is_empty() or new_data.is_empty():
			return _unavailable(report, "database_comparison_unavailable")
		var count_before: int = report.change_count
		if not _compare_database(
			old_data,
			new_data,
			budget,
			report
		):
			return _unavailable(report, "diff_budget")
		if report.change_count == count_before:
			report.precision = "artifact"
			_add(
				report,
				{
					"kind": "artifact_bytes_changed",
					"role": role,
					"old": old.sha256,
					"new": fresh.sha256,
				}
			)
	if report.change_count > 0:
		report.status = "changed"
	return report


## 在复用候选前校验目标的每份原始文件。
## [br]
## @api framework_internal
## [br]
## @param directory: 候选所在目录。
## [br]
## @param target: 消费方名称。
## [br]
## @param artifacts: 目标清单中的产物。
## [br]
## @schema artifacts: database 和可选 accessor 的文件名、分发路径与摘要。
## [br]
## @return: 全部凭据与文件匹配时返回 true。
static func verify_target_files(
	directory: String,
	target: String,
	artifacts: Dictionary
) -> bool:
	if not artifacts.has("database"):
		return false
	for role: String in artifacts:
		if role not in ["database", "accessor"] or _verified_path(
			directory,
			target,
			role,
			GFVariantData.get_option_dictionary(artifacts, role)
		).is_empty():
			return false
	return true


# --- 私有/辅助方法 ---

## 保留已知变更，并明确标记本目标的总数无法确定。
## [br]
## @api private
static func _unavailable(report: Dictionary, reason: String) -> Dictionary:
	report.merge(
		{
			"status": "unavailable",
			"precision": "artifact",
			"reason": reason,
			"change_count": null,
		},
		true
	)
	return report


## 仅打开指定目标名下经摘要验证的不可变文件。
## [br]
## @api private
static func _verified_path(
	directory: String,
	target: String,
	role: String,
	receipt: Dictionary
) -> String:
	var relative: String = GFVariantData.get_option_string(receipt, "path")
	var folder: String = "t-" + target.sha256_text().left(16)
	var names: Array = ["access.gd"] if role == "accessor" else [
		"database.json",
		"database.tres",
		"database.res",
	]
	if relative.get_base_dir() != folder or relative.get_file() not in names:
		return ""
	var path: String = directory.path_join(relative)
	var digest: String = GFVariantData.get_option_string(receipt, "sha256")
	return path if (
		digest.length() == 64
		and FileAccess.file_exists(path)
		and FileAccess.get_sha256(path) == digest
	) else ""


## 按写出器的实际格式读取数据库；Resource 保留自身的 Variant 值域。
## [br]
## @api private
static func _read_database(path: String) -> Dictionary:
	if path.get_extension() == "json":
		var read: Dictionary = GFJsonDocumentReader.read_file(
			path,
			GFJsonDocumentReader.Root.OBJECT,
			{
				"exact_integers": true,
				"max_bytes": 67108864,
				"max_nodes": 4194304,
			}
		)
		return read.data if read.ok else {}
	var loaded: Resource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	if not loaded is GFConfigDatabaseResource:
		return {}
	var database: GFConfigDatabaseResource = loaded
	var tables: Array[Dictionary] = []
	for table: GFConfigTableResource in database.tables:
		if table == null:
			return {}
		tables.append(
			{
				"table_name": String(table.table_name),
				"metadata": table.metadata,
				"schema": table.schema.describe() if table.schema != null else {},
				"records": table.records,
			}
		)
	return {
		"database_id": database.database_id,
		"version": database.version,
		"metadata": database.metadata,
		"tables": tables,
	}


## 比较目标数据库中实际存在的表、字段、元数据及记录。
## [br]
## @api private
static func _compare_database(
	before: Dictionary,
	after: Dictionary,
	budget: GFConfigWorkBudget,
	report: Dictionary
) -> bool:
	for key: String in [
		"database_id",
		"version",
		"metadata",
	]:
		if before.get(key) != after.get(key):
			_add(
				report,
				{
					"kind": "database_property_changed",
					"field": key,
					"old": before.get(key),
					"new": after.get(key),
				}
			)
	if not budget.consume_work(
		GFVariantData.get_option_array(before, "tables").size() + GFVariantData.get_option_array(after, "tables").size(),
		"release.diff.tables"
	):
		return false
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
		if old_table.get("metadata") != new_table.get("metadata"):
			_add(
				report,
				{ "kind": "table_metadata_changed", "table": table }
			)
		var a: Dictionary = old_table.get("schema", {})
		var b: Dictionary = new_table.get("schema", {})
		for property: Variant in _keys(a, b):
			if (
				property != "columns"
				and (
					a.has(property) != b.has(property)
					or typeof(a.get(property)) != typeof(b.get(property))
					or a.get(property) != b.get(property)
				)
			):
				_add(
					report,
					{
						"kind": "schema_property_changed",
						"table": table,
						"field": property,
						"old": a.get(property),
						"new": b.get(property),
					}
				)
		if not budget.consume_work(
			GFVariantData.get_option_array(a, "columns").size() + GFVariantData.get_option_array(b, "columns").size(),
			"release.diff.columns"
		):
			return false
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
		var old_records: Array = GFVariantData.get_option_array(old_table, "records")
		var new_records: Array = GFVariantData.get_option_array(new_table, "records")
		if not budget.consume_work(
			old_records.size() + new_records.size(),
			"release.diff.records"
		):
			return false
		var old_rows: Dictionary = _index(
			old_records,
			str(a.get("id_field", "id"))
		)
		var new_rows: Dictionary = _index(
			new_records,
			str(b.get("id_field", "id"))
		)
		if old_rows.size() != old_records.size() or new_rows.size() != new_records.size():
			if old_records != new_records:
				report.precision = "artifact"
				_add(
					report,
					{
						"kind": "table_changed",
						"table": table,
						"reason": "non_unique_or_missing_id",
					}
				)
			continue
		if (
			old_rows.size() == new_rows.size()
			and old_rows.has_all(new_rows.keys())
			and old_rows.keys() != new_rows.keys()
		):
			_add(
				report,
				{ "kind": "row_order_changed", "table": table }
			)
		for id: Variant in _keys(old_rows, new_rows):
			var old: Dictionary = old_rows.get(id, {})
			var new: Dictionary = new_rows.get(id, {})
			if not budget.consume_work(
				1 + old.size() + new.size(),
				"release.diff"
			):
				return false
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
	return true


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
		if record.has(field):
			result[record[field]] = record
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
