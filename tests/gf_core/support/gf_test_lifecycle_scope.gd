# GUT adapter for the shared cleanup scope.
extends "res://tests/gf_core/support/gf_cleanup_scope.gd"


# --- 框架内部方法 ---

func assert_clean(test_case: GutTest, settle_frame_count: int = DEFAULT_SETTLE_FRAME_COUNT) -> Dictionary:
	var report: Dictionary = await cleanup(settle_frame_count)
	var cleanup_failures: Array[String] = _dictionary_string_array(report, "cleanup_failures")
	var unreleased: Array[Dictionary] = _dictionary_array(report, "unreleased")
	var new_orphans: Array[Dictionary] = _dictionary_array(report, "new_orphans")

	test_case.assert_eq(
		cleanup_failures,
		[],
		"生命周期清理回调必须全部可执行。"
	)
	test_case.assert_eq(
		unreleased,
		[],
		"生命周期 scope 登记的对象必须完成释放。"
	)
	test_case.assert_eq(
		new_orphans,
		[],
		"生命周期 scope 内不得新增孤儿节点。"
	)
	test_case.assert_no_new_orphans("生命周期 scope 清理后仍存在 GUT 记录的孤儿节点。")
	return report


# --- 私有/辅助方法 ---

func _dictionary_array(source: Dictionary, key: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var raw_value: Variant = source.get(key)
	if not raw_value is Array:
		return result

	var values: Array = raw_value
	for raw_entry: Variant in values:
		if raw_entry is Dictionary:
			var entry: Dictionary = raw_entry
			result.append(entry)
	return result


func _dictionary_string_array(source: Dictionary, key: String) -> Array[String]:
	var result: Array[String] = []
	var raw_value: Variant = source.get(key)
	if not raw_value is Array:
		return result

	var values: Array = raw_value
	for raw_entry: Variant in values:
		if raw_entry is String:
			result.append(raw_entry)
	return result
