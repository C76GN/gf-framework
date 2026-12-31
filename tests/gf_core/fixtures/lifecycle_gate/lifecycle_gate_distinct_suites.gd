# 不同的收集套件可以复用同一基类。两次参数调用仍属于同一个测试方法。
extends GutTest


class Base extends GutTest:
	func test_debit() -> void:
		var balance: int = 7
		assert_eq(
			balance - 3,
			4
		)


class TestClient extends Base:
	func test_cost(value: int = use_parameters([7, 8])) -> void:
		if value == 7:
			assert_gt(value, 0)


class TestServer extends Base:
	func test_balance() -> void:
		var balance: int = 7
		assert_eq(balance, 7)
