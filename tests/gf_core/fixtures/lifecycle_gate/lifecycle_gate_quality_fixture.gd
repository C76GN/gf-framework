# 故障注入。只有 GUT 能确认当前选中的继承方法是否实际执行了断言。
extends GutTest

const Suite = preload("res://addons/gut/test.gd")


class Shared extends Suite:
	var visits: int = 0


	func test_empty_observation() -> void:
		visits += 1


class TestBudget extends Shared:
	func test_debit() -> void:
		var remaining: int = 7
		remaining -= 3
		assert_eq(remaining, 4)
