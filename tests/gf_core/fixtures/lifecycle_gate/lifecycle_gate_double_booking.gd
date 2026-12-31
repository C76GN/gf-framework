# GUT 收集基类和派生类中的同名测试，实际两次执行派生实现。
extends GutTest


const Fixtures = preload("res://tests/gf_core/fixtures/lifecycle_gate/lifecycle_gate_distinct_suites.gd")


class TestLedger extends Fixtures.Base:
	func test_debit() -> void:
		var balance: int = 10
		assert_eq(
			balance - 6,
			4
		)
