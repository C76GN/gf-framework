# GUT adapter for the shared cleanup scope.
extends "res://tests/gf_core/support/gf_cleanup_scope.gd"


# --- 框架内部方法 ---

func assert_clean(test_case: GutTest, settle_frame_count: int = DEFAULT_SETTLE_FRAME_COUNT) -> Dictionary:
	var report: Dictionary = await cleanup(settle_frame_count)
	# 共享清理器决定是否通过，完整报告保留各项失败原因。
	var clean: bool = report.get("ok", false)
	test_case.assert_true(
		clean,
		"生命周期清理报告应通过所有已启用的检查。%s" % report
	)
	test_case.assert_no_new_orphans("生命周期 scope 清理后仍存在 GUT 记录的孤儿节点。")
	return report
