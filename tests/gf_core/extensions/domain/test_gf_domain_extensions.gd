## 测试通用领域扩展中的特征、库存与槽位集合。
extends GutTest


# --- 常量 ---

const GFDerivedAttributeRuleBase = preload("res://addons/gf/extensions/domain/attributes/gf_derived_attribute_rule.gd")
const GF_DOMAIN_EXTENSION_INSTALLER = preload("res://addons/gf/extensions/domain/extension.gd")


# --- 辅助类型 ---

class DomainInstallerProbeArchitecture extends GFArchitecture:
	var registration_call_count: int = 0
	var fail_registration_call: int = 0
	var cancel_scope_on_registration_call: int = 0
	var install_scope: GFAsyncScope = null

	func register_utility_instance(instance: Object) -> bool:
		registration_call_count += 1
		if registration_call_count == fail_registration_call:
			return false
		var registered: bool = await super.register_utility_instance(instance)
		if (
			registered
			and registration_call_count == cancel_scope_on_registration_call
			and install_scope != null
		):
			var _cancelled: bool = install_scope.cancel("test_domain_installer_cancelled")
		return registered


class InventoryRuleProbe extends RefCounted:
	var inventory: GFSlotInventoryModel = null
	var attempted_clear: bool = false

	func accept_unbroken(
		_item_id: StringName,
		_definition: GFInventoryItemDefinition,
		instance_data: Dictionary,
		_slot_index: int,
		_inventory: Object
	) -> bool:
		return not GFVariantData.get_option_bool(instance_data, "broken")


	func match_variant(
		left: Dictionary,
		right: Dictionary,
		_definition: GFInventoryItemDefinition
	) -> bool:
		return (
			GFVariantData.get_option_string(
				left,
				"variant",
				"base"
			)
			== GFVariantData.get_option_string(
				right,
				"variant",
				"base"
			)
		)


	func accept_and_clear(
		_item_id: StringName,
		_definition: GFInventoryItemDefinition,
		_instance_data: Dictionary,
		_slot_index: int,
		_inventory: Object
	) -> bool:
		if not attempted_clear:
			attempted_clear = true
			inventory.clear()
		return true


# --- 测试方法 ---

## 验证特征集合按优先级合并数值。
func test_trait_set_calculates_number() -> void:
	var trait_set: GFTraitSet = GFTraitSet.new()

	var add_trait: GFTrait = GFTrait.new()
	add_trait.target_id = &"power"
	add_trait.value = 5.0
	add_trait.combine_mode = GFTrait.CombineMode.ADD
	add_trait.priority = 0

	var multiply_trait: GFTrait = GFTrait.new()
	multiply_trait.target_id = &"power"
	multiply_trait.value = 2.0
	multiply_trait.combine_mode = GFTrait.CombineMode.MULTIPLY
	multiply_trait.priority = 1

	trait_set.add_trait(multiply_trait)
	trait_set.add_trait(add_trait)

	assert_eq(
		trait_set.calculate_number(&"power", 10.0),
		30.0,
		"应先加值再乘值。"
	)


func test_trait_set_direct_resource_list_honors_current_priorities() -> void:
	var addition: GFTrait = GFTrait.new()
	addition.target_id = &"power"
	addition.value = 5.0
	addition.combine_mode = GFTrait.CombineMode.ADD
	var multiplication: GFTrait = GFTrait.new()
	multiplication.target_id = &"power"
	multiplication.value = 2.0
	multiplication.combine_mode = GFTrait.CombineMode.MULTIPLY
	multiplication.priority = 1
	var trait_set: GFTraitSet = GFTraitSet.new()
	trait_set.traits = [multiplication, addition]
	assert_eq(
		trait_set.calculate_number(&"power", 10.0),
		30.0
	)
	multiplication.priority = -1
	assert_eq(
		trait_set.calculate_number(&"power", 10.0),
		25.0
	)


class SortingBag extends GFInventoryModel:
	func get_save_key() -> StringName:
		return &"bag"


	func get_snapshot_source() -> Dictionary:
		return super.get_snapshot_source()


class ExtendedBag extends SortingBag:
	var gold: int = 42:
		set(value):
			gold = value
			_snapshot_revision += 1


	func _inventory_state(items: Dictionary) -> Dictionary:
		var fields: Dictionary = super._inventory_state(items)
		fields["gold"] = gold
		return fields


	func from_dict(data: Dictionary) -> void:
		super.from_dict(data)
		gold = data.get("gold", 0)


class DeclaredBag extends ExtendedBag:
	func get_snapshot_source() -> Dictionary:
		return super.get_snapshot_source()


class ImplicitBag extends SortingBag:
	pass


func test_concrete_snapshot_sources_round_trip_the_same_fields_as_sync_saves() -> void:
	for bag: GFInventoryModel in [
		GFInventoryModel.new(),
		SortingBag.new(),
		DeclaredBag.new(),
	]:
		var architecture: GFArchitecture = GFArchitecture.new()
		assert_true(await architecture.register_model_instance(bag))
		bag.add_item(&"apple", 7)
		var sync: Dictionary = architecture.get_global_snapshot()["snapshot"]
		var options: Dictionary = { "model_steps_per_frame": 2 }
		var local: Dictionary = await architecture.get_all_models_state_async(options)
		var saved: Dictionary = await architecture.get_global_snapshot_async(options)
		assert_true(
			is_same(
				local.get("ok"),
				true
			)
		)
		assert_true(
			is_same(
				saved.get("ok"),
				true
			)
		)
		assert_eq(
			GFVariantData.get_option_dictionary(local, "snapshot"),
			GFVariantData.get_option_dictionary(sync, "models")
		)
		assert_eq(
			GFVariantData.get_option_dictionary(saved, "snapshot"),
			sync
		)
		var path: String = "user://gf_model_round_trip_%d.bin" % bag.get_instance_id()
		var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		assert_true(file.store_var(saved["snapshot"]))
		file.close()
		bag.clear()
		var extended: DeclaredBag = bag as DeclaredBag
		if extended != null:
			extended.gold = 95
		file = FileAccess.open(path, FileAccess.READ)
		var disk: Dictionary = file.get_var()
		file.close()
		assert_eq(
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
			OK
		)
		var restored: Dictionary = await architecture.restore_global_snapshot_async(disk)
		assert_true(
			is_same(
				restored.get("ok"),
				true
			),
			str(restored)
		)
		assert_eq(
			GFVariantData.get_option_dictionary(
				architecture.get_global_snapshot(),
				"snapshot"
			),
			sync
		)
		assert_eq(
			bag.get_item_amount(&"apple"),
			7
		)
		if extended != null:
			assert_eq(extended.gold, 42)
		architecture.dispose()


func test_inherited_view_requires_an_explicit_declaration_even_for_helper_overrides() -> void:
	for bag: GFInventoryModel in [ImplicitBag.new(), ExtendedBag.new()]:
		var architecture: GFArchitecture = GFArchitecture.new()
		assert_true(await architecture.register_model_instance(bag))
		for result: Dictionary in [await architecture.get_all_models_state_async(), await architecture.get_global_snapshot_async(),]:
			assert_eq(
				GFVariantData.get_option_string_name(result, "phase"),
				&"model_source_required"
			)
			assert_false(result.has("snapshot"))
		var sync: Dictionary = architecture.get_global_snapshot()
		assert_true(
			is_same(
				sync.get("ok"),
				true
			)
		)
		if bag is ExtendedBag:
			assert_true(
				is_same(
					sync["snapshot"]["models"]["bag"]["gold"],
					42
				)
			)
		architecture.dispose()


func test_domain_models_save_separately_and_together_with_default_async_entries() -> void:
	for selected: int in 4:
		var architecture: GFArchitecture = GFArchitecture.new()
		var inventory: GFInventoryModel = GFInventoryModel.new()
		var progress: GFLevelProgressModel = GFLevelProgressModel.new()
		var slots: GFSlotInventoryModel = GFSlotInventoryModel.new()
		var models: Array[GFModel] = [
			inventory,
			progress,
			slots,
		]
		for index: int in models.size():
			if selected == index or selected == 3:
				assert_true(await architecture.register_model_instance(models[index]))
		var metadata: Dictionary = {
			"stats": [
				{
					"cells": PackedInt32Array([10]),
				},
			],
		}
		inventory.add_item(
			&"ore",
			4,
			metadata
		)
		progress.complete_level(&"start", metadata)
		slots.set_slot_count(3)
		assert_true(
			slots.set_stack(
				1,
				GFInventoryStack.new(
					&"ore",
					4,
					metadata
				)
			)
		)
		var baseline: Dictionary = architecture.get_global_snapshot()
		assert_true(GFVariantData.get_option_bool(baseline, "ok"))
		metadata["stats"][0]["cells"][0] = 42
		inventory.get_item_metadata(&"ore")["stats"][0]["cells"][0] = 43
		progress.get_level_result(&"start")["stats"][0]["cells"][0] = 44
		slots.get_stack(1).instance_data["stats"][0]["cells"][0] = 45
		var model_result: Dictionary = await architecture.get_all_models_state_async()
		var global_result: Dictionary = await architecture.get_global_snapshot_async()
		assert_true(GFVariantData.get_option_bool(model_result, "ok"))
		assert_true(GFVariantData.get_option_bool(global_result, "ok"))
		assert_eq(
			GFVariantData.as_dictionary(model_result.get("snapshot")),
			GFVariantData.as_dictionary(baseline["snapshot"]["models"])
		)
		assert_eq(
			GFVariantData.as_dictionary(global_result.get("snapshot")),
			GFVariantData.as_dictionary(baseline["snapshot"])
		)
		if selected == 3:
			inventory.clear()
			progress.clear_progress()
			slots.clear()
			var restored: Dictionary = await architecture.restore_global_snapshot_async(GFVariantData.as_dictionary(global_result["snapshot"]))
			assert_true(
				GFVariantData.get_option_bool(restored, "ok"),
				str(restored)
			)
			var saved: Dictionary = await architecture.get_global_snapshot_async({ "history_steps_per_frame": 1 })
			assert_eq(
				GFVariantData.as_dictionary(saved.get("snapshot")),
				GFVariantData.as_dictionary(baseline["snapshot"])
			)
		architecture.dispose()


func test_domain_revisions_detect_nested_writes_and_aba_across_capture_frames() -> void:
	for instance: GFModel in [
		GFInventoryModel.new(),
		GFLevelProgressModel.new(),
		GFSlotInventoryModel.new(),
	]:
		var architecture: GFArchitecture = GFArchitecture.new()
		assert_true(await architecture.register_model_instance(instance))
		for global: bool in [false, true]:
			for back: bool in [false, true]:
				_set_domain_value(instance, 10)
				var store: Dictionary = architecture.get_all_models_state()
				var revision: int = instance.get_snapshot_source()["revision"]
				_set_domain_value.call_deferred(instance, 11)
				if back:
					_set_domain_value.call_deferred(instance, 10)
				var options: Dictionary = { "model_steps_per_frame": 2 }
				var result: Dictionary = await architecture.get_global_snapshot_async(options) if global else await architecture.get_all_models_state_async(options)
				assert_eq(
					GFVariantData.get_option_string_name(result, "phase"),
					&"source_changed",
					str(result)
				)
				assert_false(result.has("snapshot"))
				assert_gt(
					GFVariantData.get_option_int(
						instance.get_snapshot_source(),
						"revision"
					),
					revision
				)
				var stable: Dictionary = await architecture.get_all_models_state_async()
				assert_eq(
					GFVariantData.as_dictionary(stable["snapshot"]) == GFVariantData.as_dictionary(store["snapshot"]),
					back
				)
				assert_eq(
					GFVariantData.as_dictionary(stable["snapshot"]),
					GFVariantData.as_dictionary(architecture.get_all_models_state()["snapshot"])
				)
		architecture.dispose()


func _set_domain_value(model: GFModel, amount: int) -> void:
	var fields: Dictionary = {
		"stage": [
			{ "score": amount },
		],
	}
	if model is GFInventoryModel:
		var inventory: GFInventoryModel = model
		inventory.set_item_amount(&"ore", amount)
	elif model is GFLevelProgressModel:
		var progress: GFLevelProgressModel = model
		progress.set_level_result(&"start", fields)
	elif model is GFSlotInventoryModel:
		var slots: GFSlotInventoryModel = model
		if slots.get_slot_count() == 0:
			slots.set_slot_count(1)
		assert_true(
			slots.set_stack(
				0,
				GFInventoryStack.new(
					&"ore",
					1,
					fields
				)
			)
		)


func test_slot_source_publishes_resizes_and_changed_stacks_before_notification() -> void:
	var slots: GFSlotInventoryModel = GFSlotInventoryModel.new()
	var checked: Array[bool] = []
	var observe: Callable = func() -> void:
		var source: Dictionary = slots.get_snapshot_source()
		checked.append(source.get("view") == slots.to_dict() and source.get("revision") == slots.get_revision())
	var _connected: int = slots.inventory_changed.connect(observe)
	slots.set_slot_count(2)
	slots.set_allow_growth(true)
	assert_true(
		slots.set_stack(
			0,
			GFInventoryStack.new(&"ore", 4)
		)
	)
	assert_true(slots.swap_slots(0, 1))
	var previous: Dictionary = slots.to_dict()
	slots.set_slot_count(1)
	slots.from_dict(previous)
	var _removed: GFInventoryOperationResult = slots.remove_item_from_slot(1, 1)
	slots.clear()
	slots.inventory_changed.disconnect(observe)
	assert_gte(
		checked.size(),
		7
	)
	assert_false(checked.has(false))


func test_inventory_add_overflow_preserves_previous_amount() -> void:
	var inventory: GFInventoryModel = GFInventoryModel.new()
	inventory.add_item(&"item", 9223372036854775807)
	inventory.add_item(&"item", 1)
	assert_eq(
		inventory.get_item_amount(&"item"),
		9223372036854775807
	)
	assert_true(inventory.remove_item(&"item", 1))
	assert_eq(
		inventory.get_item_amount(&"item"),
		9223372036854775806
	)


func test_slot_inventory_wildcard_removal_matches_preflight() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(5)
	var _added_default: GFInventoryOperationResult = inventory.add_item(&"item", 2)
	var _added_variant: GFInventoryOperationResult = inventory.add_item(
		&"item",
		3,
		{ "variant": "rare" }
	)
	var result: GFInventoryOperationResult = inventory.remove_item(
		&"item",
		4,
		{},
		-1,
		false
	)
	assert_true(result.ok)
	assert_eq(result.accepted_amount, 4)
	assert_eq(
		inventory.get_item_total(&"item"),
		1
	)
	var before: Dictionary = inventory.to_dict()
	var rejected: GFInventoryOperationResult = inventory.remove_item(
		&"item",
		2,
		{ "variant": "rare" },
		-1,
		false
	)
	assert_false(rejected.ok)
	assert_eq(
		inventory.to_dict(),
		before
	)


func test_slot_inventory_explicit_default_filter_is_not_a_wildcard() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item"
	definition.default_instance_data = { "variant": "normal" }
	definition.max_stack_amount = 10
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(2)
	var _normal: GFInventoryOperationResult = inventory.add_item(&"item", 2)
	var _rare: GFInventoryOperationResult = inventory.add_item(
		&"item",
		3,
		{ "variant": "rare" }
	)
	var before: Dictionary = inventory.to_dict()
	var result: GFInventoryOperationResult = inventory.remove_item(
		&"item",
		4,
		{ "variant": "normal" },
		-1,
		false
	)
	assert_false(result.ok)
	assert_eq(result.accepted_amount, 0)
	assert_eq(
		inventory.to_dict(),
		before
	)


func test_trait_set_ignores_non_finite_traits_and_results() -> void:
	var trait_set: GFTraitSet = GFTraitSet.new()
	var invalid_trait: GFTrait = GFTrait.new()
	invalid_trait.target_id = &"power"
	invalid_trait.value = NAN
	invalid_trait.combine_mode = GFTrait.CombineMode.SET
	var overflow_trait: GFTrait = GFTrait.new()
	overflow_trait.target_id = &"power"
	overflow_trait.value = 1.0e308
	overflow_trait.combine_mode = GFTrait.CombineMode.MULTIPLY
	trait_set.add_trait(invalid_trait)
	trait_set.add_trait(overflow_trait)

	var result: float = trait_set.calculate_number(&"power", 1.0e308)

	assert_false(
		is_nan(result),
		"Trait 计算结果不应传播 NaN。"
	)
	assert_false(
		is_inf(result),
		"Trait 计算结果不应传播 Infinity。"
	)
	assert_eq(
		result,
		1.0e308,
		"无效 trait 或溢出结果应保持最后一个有限值。"
	)


## 验证库存模型可增减、序列化和恢复。
func test_inventory_model_serializes_items() -> void:
	var inventory: GFInventoryModel = GFInventoryModel.new()
	inventory.add_item(
		&"item_a",
		2,
		{ "tag": "test" }
	)
	inventory.add_item(&"item_a", 3)

	assert_eq(
		inventory.get_item_amount(&"item_a"),
		5,
		"同一 item_id 应堆叠数量。"
	)
	assert_true(
		inventory.remove_item(&"item_a", 4),
		"数量足够时应允许移除。"
	)
	assert_eq(
		inventory.get_item_amount(&"item_a"),
		1,
		"移除后数量应更新。"
	)

	var restored: GFInventoryModel = GFInventoryModel.new()
	restored.from_dict(inventory.to_dict())

	assert_eq(
		restored.get_item_amount(&"item_a"),
		1,
		"恢复后数量应一致。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			restored.get_item_metadata(&"item_a"),
			"tag"
		),
		"test",
		"恢复后元数据应一致。"
	)


func test_inventory_model_from_dict_rejects_invalid_stacks() -> void:
	var inventory: GFInventoryModel = GFInventoryModel.new()

	inventory.from_dict(
		{
			"items": {
				"": { "amount": 5, "metadata": {} },
				"zero": { "amount": 0, "metadata": {} },
				"negative": { "amount": -2, "metadata": {} },
				"valid": {
					"amount": 3,
					"metadata": { "tag": "kept" },
				},
			},
		}
	)

	assert_eq(
		inventory.get_item_amount(&""),
		0,
		"空 item_id 不应从存档恢复。"
	)
	assert_eq(
		inventory.get_item_amount(&"zero"),
		0,
		"非正数量不应从存档恢复。"
	)
	assert_eq(
		inventory.get_item_amount(&"negative"),
		0,
		"负数数量不应从存档恢复。"
	)
	assert_eq(
		inventory.get_item_amount(&"valid"),
		3,
		"合法堆叠应正常恢复。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			inventory.get_item_metadata(&"valid"),
			"tag"
		),
		"kept",
		"合法堆叠元数据应保留。"
	)


## 验证槽位库存遵守堆叠容量、堆叠数量上限与序列化。
func test_slot_inventory_respects_stack_rules_and_serializes() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.max_stack_amount = 5
	definition.max_stack_count = 2
	definition.stack_key_fields = PackedStringArray(["grade"])

	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)

	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(3)

	var result: GFInventoryOperationResult = inventory.add_item(
		&"item_a",
		12,
		{ "grade": "basic" }
	)

	assert_false(result.ok, "容量不足时应返回部分成功。")
	assert_eq(
		result.accepted_amount,
		10,
		"两个堆叠最多应接受 10 个。"
	)
	assert_eq(
		result.remaining_amount,
		2,
		"剩余数量应写入操作结果。"
	)
	assert_eq(
		inventory.get_item_total(&"item_a"),
		10,
		"库存总数应统计全部兼容堆叠。"
	)
	assert_eq(
		inventory.get_occupied_slot_indices().size(),
		2,
		"应占用两个槽位。"
	)

	var restored: GFSlotInventoryModel = GFSlotInventoryModel.new()
	restored.registry = registry
	restored.from_dict(inventory.to_dict())

	assert_eq(
		restored.get_slot_count(),
		3,
		"恢复后槽位数量应一致。"
	)
	assert_eq(
		restored.get_item_total(&"item_a"),
		10,
		"恢复后物品总数应一致。"
	)


func test_inventory_instance_normalization_preserves_non_stack_fields() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.default_instance_data = { "grade": "basic" }
	definition.stack_key_fields = PackedStringArray(["grade"])
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(1)

	var result: GFInventoryOperationResult = inventory.add_item(
		&"item_a",
		1,
		{ "grade": "basic", "durability": 5 }
	)
	var stack_data: Dictionary = inventory.get_stack_data(0)
	var instance_data: Dictionary = GFVariantData.get_option_dictionary(stack_data, "instance_data")
	var restored: GFSlotInventoryModel = GFSlotInventoryModel.new()
	restored.registry = registry
	restored.from_dict(inventory.to_dict())
	var restored_instance_data: Dictionary = GFVariantData.get_option_dictionary(
		restored.get_stack_data(0),
		"instance_data"
	)

	assert_true(result.ok, "合法实例数据应能加入库存。")
	assert_eq(
		GFVariantData.get_option_int(
			instance_data,
			"durability",
			-1
		),
		5,
		"非堆叠键实例字段不得因堆叠兼容而被丢弃。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			restored_instance_data,
			"durability",
			-1
		),
		5,
		"非堆叠键实例字段必须通过库存快照往返保留。"
	)
	assert_true(
		definition.normalize_instance_data({ "grade": "basic" }).is_empty(),
		"与完整默认实例数据等价的输入仍应规范化为空字典。"
	)


func test_slot_inventory_shrink_removes_dropped_slots_from_index_and_signals() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(2)
	var _add_first_result: Variant = inventory.add_item_to_slot(
		0,
		&"item_a",
		1
	)
	var _add_second_result: Variant = inventory.add_item_to_slot(
		1,
		&"item_b",
		2
	)
	var emptied_events: Array[Dictionary] = []
	var _connect_emptied_result: Variant = inventory.slot_emptied.connect(
		func(slot_index: int, previous_stack_data: Dictionary) -> void:
			emptied_events.append({ "slot_index": slot_index, "stack": previous_stack_data.duplicate(true), })
	)

	inventory.set_slot_count(1)

	assert_eq(
		inventory.get_slot_count(),
		1,
		"缩容后槽位数量应更新。"
	)
	assert_eq(
		inventory.get_item_total(&"item_b"),
		0,
		"被删除槽位中的物品不应继续进入总数。"
	)
	assert_eq(
		inventory.get_slots_for_item(&"item_b"),
		PackedInt32Array(),
		"被删除槽位不应残留在索引中。"
	)
	assert_eq(
		emptied_events.size(),
		1,
		"缩容删除非空槽位应发出 slot_emptied。"
	)
	if emptied_events.is_empty():
		return
	var emptied_event: Dictionary = emptied_events[0]
	assert_eq(
		GFVariantData.get_option_int(emptied_event, "slot_index"),
		1,
		"事件应指向被删除的槽位索引。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(emptied_event, "stack"),
			"item_id"
		),
		"item_b",
		"事件应携带被删除槽位的堆叠快照。"
	)


func test_slot_inventory_from_dict_shrink_removes_dropped_slots_from_index_and_signals() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(2)
	var _add_first_result: Variant = inventory.add_item_to_slot(
		0,
		&"item_a",
		1
	)
	var _add_second_result: Variant = inventory.add_item_to_slot(
		1,
		&"item_b",
		2
	)
	var emptied_events: Array[Dictionary] = []
	var _connect_emptied_result: Variant = inventory.slot_emptied.connect(
		func(slot_index: int, previous_stack_data: Dictionary) -> void:
			emptied_events.append({ "slot_index": slot_index, "stack": previous_stack_data.duplicate(true), })
	)

	inventory.from_dict(
		{
			"slot_count": 1,
			"allow_growth": false,
			"slots": [
				{
					"item_id": "item_a",
					"amount": 4,
					"instance_data": {},
				},
			],
		}
	)

	assert_eq(
		inventory.get_slot_count(),
		1,
		"恢复较小存档后槽位数量应收缩。"
	)
	assert_eq(
		inventory.get_item_total(&"item_b"),
		0,
		"恢复较小存档后旧槽位物品不应残留。"
	)
	assert_eq(
		inventory.get_slots_for_item(&"item_b"),
		PackedInt32Array(),
		"恢复较小存档后旧槽位索引应失效。"
	)
	assert_eq(
		inventory.get_item_total(&"item_a"),
		4,
		"恢复后保留槽位应使用新存档内容。"
	)
	assert_eq(
		emptied_events.size(),
		1,
		"恢复较小存档删除非空旧槽位应发出 slot_emptied。"
	)


func test_slot_inventory_from_dict_rejects_malformed_schema_atomically() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(1)
	var _add_result: GFInventoryOperationResult = inventory.add_item_to_slot(
		0,
		&"item_a",
		2
	)

	inventory.from_dict(
		{
			"allow_growth": true,
			"slots": [
				{
					"item_id": "item_b",
					"amount": 3,
					"instance_data": {},
				},
			],
		}
	)

	assert_eq(
		inventory.get_slot_count(),
		1,
		"缺少 slot_count 的快照不应改变槽位数量。"
	)
	assert_eq(
		inventory.get_item_total(&"item_a"),
		2,
		"畸形快照不应清空既有库存。"
	)
	assert_eq(
		inventory.get_item_total(&"item_b"),
		0,
		"畸形快照不应部分写入新堆叠。"
	)
	assert_false(inventory.allow_growth, "畸形快照不应提前写入其他字段。")
	assert_push_error("[GFSlotInventoryModel][slot_inventory_model.invalid_snapshot_slots] from_dict failed: the snapshot must contain a nonnegative integer slot_count and a matching number of slots.")


## 验证 0 槽位库存默认不会隐式新增槽位。
func test_slot_inventory_zero_slots_require_explicit_capacity() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()

	var result: GFInventoryOperationResult = inventory.add_item(&"item_a")

	assert_false(result.ok, "未配置槽位且未启用增长时不应接受新物品。")
	assert_eq(
		result.reason,
		&"not_enough_space",
		"失败原因应说明容量不足。"
	)
	assert_eq(
		result.accepted_amount,
		0,
		"不应部分接受物品。"
	)
	assert_eq(
		inventory.get_slot_count(),
		0,
		"默认 0 槽位库存不应隐式增长。"
	)


## 验证可增长槽位会按有限堆叠数量上限计算容量。
func test_slot_inventory_growth_counts_finite_stack_capacity() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.max_stack_amount = 5
	definition.max_stack_count = 2

	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)

	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.allow_growth = true

	var remaining_capacity: int = inventory.get_remaining_capacity_for_item(&"item_a")
	var result: GFInventoryOperationResult = inventory.add_item(
		&"item_a",
		10,
		{},
		-1,
		false
	)

	assert_eq(
		remaining_capacity,
		10,
		"可增长库存应把有限堆叠上限计入剩余容量。"
	)
	assert_true(result.ok, "非部分加入应在增长容量足够时成功。")
	assert_eq(
		inventory.get_slot_count(),
		2,
		"应只增长到需要的堆叠数量。"
	)
	assert_eq(
		inventory.get_item_total(&"item_a"),
		10,
		"新增槽位中的物品数量应完整写入。"
	)


## 验证可增长槽位达到堆叠数量上限时不会多创建空槽。
func test_slot_inventory_growth_does_not_create_spare_slot_after_stack_limit() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.max_stack_amount = 5
	definition.max_stack_count = 2

	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)

	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.allow_growth = true

	var result: GFInventoryOperationResult = inventory.add_item(&"item_a", 12)

	assert_false(result.ok, "超过有限增长容量时应返回部分成功。")
	assert_eq(
		result.accepted_amount,
		10,
		"只应接受两个堆叠的容量。"
	)
	assert_eq(
		result.remaining_amount,
		2,
		"超出堆叠数量上限的部分应保留为剩余数量。"
	)
	assert_eq(
		inventory.get_slot_count(),
		2,
		"达到堆叠数量上限后不应额外创建空槽。"
	)


func test_inventory_partial_result_normalizes_ok_reason() -> void:
	var partial: GFInventoryOperationResult = GFInventoryOperationResult.partial(
		&"item_a",
		5,
		2,
		&"ok"
	)
	var failed: GFInventoryOperationResult = GFInventoryOperationResult.partial(
		&"item_a",
		5,
		0,
		&"ok"
	)
	var invalid: GFInventoryOperationResult = GFInventoryOperationResult.partial(
		&"item_a",
		0,
		0,
		&"invalid_request"
	)

	assert_false(partial.ok, "未处理完整请求时 ok 应为 false。")
	assert_eq(
		partial.reason,
		&"partial",
		"部分成功不应继续报告 ok 原因。"
	)
	assert_eq(
		partial.remaining_amount,
		3,
		"部分成功应保留剩余数量。"
	)
	assert_eq(
		failed.reason,
		&"failed",
		"完全未处理且未提供失败原因时应归一化为 failed。"
	)
	assert_false(invalid.ok, "请求数量为 0 的结果不应被误判为成功。")
	assert_eq(
		invalid.reason,
		&"invalid_request",
		"显式失败原因应保留。"
	)


func test_inventory_success_result_rejects_non_positive_amounts() -> void:
	var negative: GFInventoryOperationResult = GFInventoryOperationResult.success(
		&"item_a",
		-1,
		2,
		3
	)
	var zero: GFInventoryOperationResult = GFInventoryOperationResult.success(&"item_a", 0)
	var positive: GFInventoryOperationResult = GFInventoryOperationResult.success(&"item_a", 1)

	for invalid_result: GFInventoryOperationResult in [negative, zero]:
		assert_false(invalid_result.ok, "非正数量不得构造矛盾的成功结果。")
		assert_eq(
			invalid_result.requested_amount,
			0,
			"无效请求数量应归一化为零。"
		)
		assert_eq(
			invalid_result.accepted_amount,
			0,
			"无效接受数量应归一化为零。"
		)
		assert_eq(
			invalid_result.remaining_amount,
			0,
			"归一化结果必须保持数量恒等式。"
		)
		assert_eq(
			invalid_result.reason,
			&"failed",
			"无效成功工厂调用应显式降级为失败。"
		)
	assert_eq(
		negative.source_slot,
		2,
		"归一化失败仍应保留源槽位诊断。"
	)
	assert_eq(
		negative.target_slot,
		3,
		"归一化失败仍应保留目标槽位诊断。"
	)
	assert_true(positive.ok, "正数量仍应构造成功结果。")
	assert_eq(
		positive.requested_amount,
		positive.accepted_amount + positive.remaining_amount,
		"成功结果必须保持 requested=accepted+remaining。"
	)


## 验证槽位拆分不会绕过最大堆叠数量上限。
func test_slot_inventory_split_respects_stack_count_limit() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.max_stack_amount = 10
	definition.max_stack_count = 1

	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)

	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(2)
	var _add_item_to_slot_result_165: Variant = inventory.add_item_to_slot(
		0,
		&"item_a",
		5
	)

	var result: GFInventoryOperationResult = inventory.move_between_slots(
		0,
		1,
		2
	)

	assert_false(result.ok, "拆分会增加堆叠数量时应失败。")
	assert_eq(
		result.reason,
		&"stack_count_limit",
		"失败原因应说明堆叠数量上限。"
	)
	assert_true(
		inventory.is_slot_empty(1),
		"失败后目标槽位应保持为空。"
	)


func test_slot_inventory_rejects_same_slot_move_without_mutation() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(1)
	var _add_result: GFInventoryOperationResult = inventory.add_item_to_slot(
		0,
		&"item_a",
		3
	)
	var before_stack_data: Dictionary = inventory.get_stack_data(0)

	var result: GFInventoryOperationResult = inventory.move_between_slots(
		0,
		0,
		2
	)

	assert_false(result.ok, "源槽位和目标槽位相同时应显式拒绝，而不是伪装成成功移动。")
	assert_eq(
		result.reason,
		&"same_slot",
		"失败原因应明确 same_slot。"
	)
	assert_eq(
		inventory.get_stack_data(0),
		before_stack_data,
		"同槽移动失败后槽位内容不应变化。"
	)


func test_inventory_registry_removes_string_and_string_name_aliases() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"potion"
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.definitions["potion"] = definition

	registry.remove_definition(&"potion")

	assert_false(
		registry.has_definition(&"potion"),
		"移除定义时应同时清理 String 与 StringName 键。"
	)


func test_inventory_registry_rekeys_mutated_definition_without_stale_alias() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"old_id"
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)

	definition.item_id = &"new_id"
	registry.set_definition(definition)
	var serialized_definitions: Dictionary = GFVariantData.get_option_dictionary(
		registry.to_dict(),
		"definitions"
	)

	assert_false(
		registry.has_definition(&"old_id"),
		"重新注册改名定义后旧 ID 不得继续命中。"
	)
	assert_null(
		registry.get_definition(&"old_id"),
		"旧键不得路由到已改名的定义。"
	)
	assert_same(
		registry.get_definition(&"new_id"),
		definition,
		"新 ID 应返回同一物品定义。"
	)
	assert_eq(
		registry.definitions.size(),
		1,
		"同一资源改名后注册表只应保留一个规范键。"
	)
	assert_eq(
		serialized_definitions.keys(),
		["new_id"],
		"序列化不得保留旧持久化键。"
	)


func test_trait_set_discards_null_entries_before_sorting() -> void:
	var slow_trait: GFTrait = GFTrait.new()
	slow_trait.target_id = &"speed"
	slow_trait.value = 1.0
	slow_trait.priority = 10
	var fast_trait: GFTrait = GFTrait.new()
	fast_trait.target_id = &"speed"
	fast_trait.value = 2.0
	fast_trait.priority = 1
	var trait_set: GFTraitSet = GFTraitSet.new()
	trait_set.traits = [null, slow_trait]

	trait_set.add_trait(fast_trait)

	assert_eq(
		trait_set.traits.size(),
		2,
		"排序前应剔除导出数组中的空特征。"
	)
	assert_eq(
		trait_set.traits[0],
		fast_trait,
		"剩余特征应继续按 priority 稳定排序。"
	)


func test_inventory_slot_definition_accepts_ids_categories_and_callback() -> void:
	var weapon: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	weapon.item_id = &"bow"
	weapon.categories = [&"weapon", &"ranged"]
	var potion: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	potion.item_id = &"potion"
	potion.categories = [&"consumable"]
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(weapon)
	registry.set_definition(potion)

	var rule_probe: InventoryRuleProbe = InventoryRuleProbe.new()
	var slot_definition: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	slot_definition.accepted_categories = [&"weapon"]
	slot_definition.acceptance_checker = Callable(rule_probe, &"accept_unbroken")

	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(1)
	var _set_slot_definition_result_193: Variant = inventory.set_slot_definition(0, slot_definition)

	assert_false(
		inventory.can_accept_item_at_slot(0, &"potion"),
		"缺少必需分类的物品不应被槽位接收。"
	)
	assert_true(
		inventory.can_accept_item_at_slot(0, &"bow"),
		"满足分类规则的物品应被槽位接收。"
	)
	assert_false(
		inventory.can_accept_item_at_slot(
			0,
			&"bow",
			{ "broken": true }
		),
		"自定义回调可拒绝指定实例。"
	)
	slot_definition.acceptance_checker = Callable()


func test_slot_inventory_add_item_skips_restricted_empty_slots() -> void:
	var weapon: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	weapon.item_id = &"bow"
	weapon.categories = [&"weapon"]
	var potion: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	potion.item_id = &"potion"
	potion.categories = [&"consumable"]
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(weapon)
	registry.set_definition(potion)

	var weapon_slot: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	weapon_slot.accepted_categories = [&"weapon"]
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(2)
	var _set_slot_definition_result_216: Variant = inventory.set_slot_definition(0, weapon_slot)

	var result: GFInventoryOperationResult = inventory.add_item(&"potion", 1)

	assert_true(result.ok, "存在可接受空槽时应能加入物品。")
	assert_true(
		inventory.is_slot_empty(0),
		"不接受该物品的空槽应被跳过。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			inventory.get_stack_data(1),
			"item_id"
		),
		"potion",
		"物品应落到可接收的槽位。"
	)


func test_slot_inventory_rejects_move_to_disallowed_slot_and_reports_validation() -> void:
	var weapon: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	weapon.item_id = &"bow"
	weapon.categories = [&"weapon"]
	var potion: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	potion.item_id = &"potion"
	potion.categories = [&"consumable"]
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(weapon)
	registry.set_definition(potion)

	var weapon_slot: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	weapon_slot.accepted_categories = [&"weapon"]
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(2)
	var _set_slot_definition_result_241: Variant = inventory.set_slot_definition(1, weapon_slot)
	var _add_item_to_slot_result_242: Variant = inventory.add_item_to_slot(
		0,
		&"potion",
		1
	)

	var move_result: GFInventoryOperationResult = inventory.move_between_slots(0, 1)
	var _set_stack_result_245: Variant = inventory.set_stack(
		1,
		GFInventoryStack.new(&"potion", 1)
	)
	var report: Dictionary = inventory.validate_inventory()
	var repair_report: Dictionary = inventory.apply_registry_constraints(true)

	assert_false(move_result.ok, "移动到不接受该物品的槽位应失败。")
	assert_eq(
		move_result.reason,
		&"slot_rejects_item",
		"失败原因应说明槽位规则拒绝物品。"
	)
	assert_true(
		_has_domain_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"slot_rejects_item"
		),
		"校验报告应识别被槽位规则拒绝的堆叠。"
	)
	assert_false(
		GFVariantData.get_option_bool(repair_report, "ok"),
		"修复前报告仍应反映原始非法状态。"
	)
	assert_true(
		inventory.is_slot_empty(1),
		"启用 repair 时应清除违反槽位规则的堆叠。"
	)


func test_slot_inventory_validation_report_matches_public_schema() -> void:
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.max_stack_amount = 1
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(1)
	assert_true(
		inventory.set_stack(
			0,
			GFInventoryStack.new(&"item_a", 2)
		)
	)

	var report: Dictionary = inventory.validate_inventory()
	var report_keys: PackedStringArray = _sorted_string_keys(report)
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	var first_issue: Dictionary = GFVariantData.as_dictionary(issues[0]) if not issues.is_empty() else {}

	assert_eq(
		report_keys,
		PackedStringArray(
			[
				"error_count",
				"issues",
				"ok",
				"warning_count",
			]
		),
		"校验报告键集合必须与公开 schema 精确一致。"
	)
	assert_eq(
		typeof(report["ok"]),
		TYPE_BOOL,
		"ok 必须是 bool。"
	)
	assert_eq(
		typeof(report["error_count"]),
		TYPE_INT,
		"error_count 必须是 int。"
	)
	assert_eq(
		typeof(report["warning_count"]),
		TYPE_INT,
		"warning_count 必须是 int。"
	)
	assert_eq(
		typeof(report["issues"]),
		TYPE_ARRAY,
		"issues 必须是 Array。"
	)
	assert_eq(
		_sorted_string_keys(first_issue),
		PackedStringArray(
			[
				"item_id",
				"kind",
				"message",
				"severity",
				"slot_index",
			]
		),
		"issue 子项键集合必须与公开 schema 精确一致。"
	)
	assert_eq(
		typeof(first_issue["item_id"]),
		TYPE_STRING_NAME,
		"issue.item_id 必须是 StringName。"
	)


func test_inventory_slot_definition_dictionary_roundtrip() -> void:
	var definition: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	definition.display_name = "Weapon Slot"
	definition.accepted_item_ids = [&"bow"]
	definition.rejected_item_ids = [&"broken_bow"]
	definition.accepted_categories = [&"weapon", &"ranged"]
	definition.require_all_categories = true
	definition.metadata = { "ui": "hotbar" }

	var restored: GFInventorySlotDefinition = GFInventorySlotDefinition.from_dict(definition.to_dict())

	assert_eq(
		restored.display_name,
		"Weapon Slot",
		"槽位定义应恢复显示名称。"
	)
	assert_eq(
		restored.accepted_item_ids,
		[&"bow"],
		"槽位定义应恢复允许物品 ID。"
	)
	assert_eq(
		restored.rejected_item_ids,
		[&"broken_bow"],
		"槽位定义应恢复拒绝物品 ID。"
	)
	assert_eq(
		restored.accepted_categories,
		[&"weapon", &"ranged"],
		"槽位定义应恢复分类规则。"
	)
	assert_true(restored.require_all_categories, "槽位定义应恢复分类匹配模式。")
	assert_eq(
		GFVariantData.get_option_string(restored.metadata, "ui"),
		"hotbar",
		"槽位定义应恢复元数据。"
	)


## 验证槽位库存索引与约束报告。
func test_slot_inventory_index_and_constraint_report() -> void:
	var rule_probe: InventoryRuleProbe = InventoryRuleProbe.new()
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.item_id = &"item_a"
	definition.max_stack_amount = 5
	definition.max_stack_count = 1
	definition.compatibility_checker = Callable(rule_probe, &"match_variant")

	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	registry.set_definition(definition)

	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(3)
	var _set_stack_result_290: Variant = inventory.set_stack(
		0,
		GFInventoryStack.new(
			&"item_a",
			5,
			{ "variant": "base" }
		)
	)
	var _set_stack_result_291: Variant = inventory.set_stack(
		1,
		GFInventoryStack.new(
			&"item_a",
			2,
			{ "variant": "rare" }
		)
	)
	var _set_stack_result_292: Variant = inventory.set_stack(
		2,
		GFInventoryStack.new(
			&"item_a",
			8,
			{ "variant": "base" }
		)
	)

	var base_slots: PackedInt32Array = inventory.get_slots_for_item(
		&"item_a",
		{ "variant": "base" }
	)
	var report: Dictionary = inventory.validate_inventory()
	var index_snapshot: Dictionary = inventory.get_index_debug_snapshot()
	var stack_count_by_item: Dictionary = GFVariantData.get_option_dictionary(index_snapshot, "stack_count_by_item")
	var slot_indices_by_item: Dictionary = GFVariantData.get_option_dictionary(index_snapshot, "slot_indices_by_item")
	assert_eq(
		base_slots,
		PackedInt32Array([0, 2]),
		"索引查询应支持实例数据兼容筛选。"
	)
	assert_false(
		index_snapshot.has("items"),
		"索引调试快照不应使用容易误读的 items 字段。"
	)
	assert_eq(
		GFVariantData.get_option_int(stack_count_by_item, "item_a"),
		3,
		"索引调试快照应明确报告每个物品占用的堆叠数量。"
	)
	assert_eq(
		_packed_int32_array(GFVariantData.get_option_value(slot_indices_by_item, "item_a")),
		PackedInt32Array(
			[
				0,
				1,
				2,
			]
		),
		"索引调试快照应明确报告物品所在槽位。"
	)
	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"违反注册表约束时应返回失败报告。"
	)
	assert_true(
		_has_domain_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"stack_amount_exceeds_limit"
		),
		"报告应包含单堆叠超限。"
	)
	assert_true(
		_has_domain_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"stack_count_exceeds_limit"
		),
		"报告应包含堆叠数量超限。"
	)
	definition.compatibility_checker = Callable()


func test_anonymous_compatibility_checker_fails_closed_without_engine_error() -> void:
	var callback_called: Array[bool] = [false]
	var definition: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	definition.compatibility_checker = func(
		_left: Dictionary,
		_right: Dictionary,
		_definition: GFInventoryItemDefinition
	) -> bool:
		callback_called[0] = true
		return true

	var compatible: bool = definition.are_instance_data_compatible({}, {})

	assert_false(compatible, "无法反射签名的匿名兼容回调必须失败关闭。")
	assert_false(
		callback_called[0],
		"无法反射签名的匿名兼容回调不得被调用。"
	)
	assert_engine_error_count(0, "匿名兼容回调必须在调用前静默失败关闭。")
	definition.compatibility_checker = Callable()


## 验证槽位变化信号携带稳定快照，并能区分空槽和有内容的切换。
func test_slot_inventory_emits_stable_slot_snapshots_and_occupancy_events() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(1)
	var state_events: Array = []
	var filled_events: Array = []
	var emptied_events: Array = []
	var _connect_result_315: Variant = inventory.slot_state_changed.connect(
		func(
			slot_index: int,
			before_stack_data: Dictionary,
			after_stack_data: Dictionary
		) -> void:
			state_events.append(
				{
					"slot_index": slot_index,
					"before": before_stack_data.duplicate(true),
					"after": after_stack_data.duplicate(true),
				}
			)
	)
	var _connect_result_322: Variant = inventory.slot_filled.connect(
		func(slot_index: int, stack_data: Dictionary) -> void:
			filled_events.append({ "slot_index": slot_index, "stack": stack_data.duplicate(true), })
	)
	var _connect_result_328: Variant = inventory.slot_emptied.connect(
		func(slot_index: int, previous_stack_data: Dictionary) -> void:
			emptied_events.append({ "slot_index": slot_index, "stack": previous_stack_data.duplicate(true), })
	)

	var _add_item_to_slot_result_335: Variant = inventory.add_item_to_slot(
		0,
		&"HealthPotion",
		2
	)
	var _remove_item_from_slot_result_336: Variant = inventory.remove_item_from_slot(0, 2)

	assert_eq(
		state_events.size(),
		2,
		"加入和移除应各产生一次槽位状态变化。"
	)
	assert_eq(
		filled_events.size(),
		1,
		"空槽变为有内容时应发出 slot_filled。"
	)
	assert_eq(
		emptied_events.size(),
		1,
		"有内容变为空槽时应发出 slot_emptied。"
	)
	if (
		state_events.size() != 2
		or filled_events.size() != 1
		or emptied_events.size() != 1
	):
		return
	var first_event: Dictionary = GFVariantData.as_dictionary(state_events[0])
	var second_event: Dictionary = GFVariantData.as_dictionary(state_events[1])
	var filled_event: Dictionary = GFVariantData.as_dictionary(filled_events[0])
	var emptied_event: Dictionary = GFVariantData.as_dictionary(emptied_events[0])
	var first_after: Dictionary = GFVariantData.get_option_dictionary(first_event, "after")
	var second_before: Dictionary = GFVariantData.get_option_dictionary(second_event, "before")
	var second_after: Dictionary = GFVariantData.get_option_dictionary(second_event, "after")
	var filled_stack: Dictionary = GFVariantData.get_option_dictionary(filled_event, "stack")
	var emptied_stack: Dictionary = GFVariantData.get_option_dictionary(emptied_event, "stack")
	assert_eq(
		GFVariantData.get_option_dictionary(first_event, "before"),
		{},
		"空槽加入物品前应给出空快照。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_after, "item_id"),
		"HealthPotion",
		"加入后的快照应描述新堆叠。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_after, "amount"),
		2,
		"加入后的快照应保留数量。"
	)
	assert_eq(
		GFVariantData.get_option_string(second_before, "item_id"),
		"HealthPotion",
		"清空前快照应描述被移除的堆叠。"
	)
	assert_eq(
		second_after,
		{},
		"清空后快照应为空字典。"
	)
	assert_eq(
		GFVariantData.get_option_string(filled_stack, "item_id"),
		"HealthPotion",
		"slot_filled 应携带新堆叠快照。"
	)
	assert_eq(
		GFVariantData.get_option_string(emptied_stack, "item_id"),
		"HealthPotion",
		"slot_emptied 应携带原堆叠快照。"
	)


## 验证通知派发中同步排序会被拒绝，避免后续监听器看到被重入改写的数据。
func test_slot_inventory_rejects_reentrant_sort_during_change_signal() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(2)
	var _add_item_to_slot_result_361: Variant = inventory.add_item_to_slot(
		0,
		&"HealthPotion",
		1
	)
	var sort_results: Array = []
	var listener_snapshots: Array = []
	var sort_callback: Callable = func(
		_slot_index: int,
		_before_stack_data: Dictionary,
		_after_stack_data: Dictionary
	) -> void:
		sort_results.append(inventory.sort_slots())
	var snapshot_callback: Callable = func(
		_slot_index: int,
		_before_stack_data: Dictionary,
		after_stack_data: Dictionary
	) -> void:
		listener_snapshots.append(after_stack_data.duplicate(true))
	var _connect_result_364: Variant = inventory.slot_state_changed.connect(sort_callback)
	var _connect_result_367: Variant = inventory.slot_state_changed.connect(snapshot_callback)

	var _remove_item_from_slot_result_371: Variant = inventory.remove_item_from_slot(0, 1)
	inventory.slot_state_changed.disconnect(sort_callback)
	inventory.slot_state_changed.disconnect(snapshot_callback)

	assert_push_error("[GFSlotInventoryModel][slot_inventory_model.mutation_during_notification] sort_slots failed: inventory cannot be modified synchronously while change notifications are being dispatched. Use call_deferred() or wait until the current notification finishes.")
	assert_eq(
		sort_results,
		[false],
		"通知派发中的同步排序应失败。"
	)
	assert_eq(
		listener_snapshots.size(),
		1,
		"后续监听器仍应收到原始变化通知。"
	)
	if listener_snapshots.size() != 1:
		return
	assert_eq(
		GFVariantData.as_dictionary(listener_snapshots[0]),
		{},
		"后续监听器看到的 after 快照不应被前一个监听器改写。"
	)


## 验证需要由信号触发的排序可以延迟到当前通知结束后执行。
func test_slot_inventory_deferred_sort_after_signal_is_safe() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(3)
	var _add_item_to_slot_result_385: Variant = inventory.add_item_to_slot(
		0,
		&"z_item",
		1
	)
	var _add_item_to_slot_result_386: Variant = inventory.add_item_to_slot(
		1,
		&"a_item",
		1
	)
	var emptied_callback: Callable = func(_slot_index: int, _previous_stack_data: Dictionary) -> void:
		inventory.call_deferred("sort_slots")
	var _connect_result_387: Variant = inventory.slot_emptied.connect(emptied_callback)

	var _remove_item_from_slot_result_391: Variant = inventory.remove_item_from_slot(0, 1)
	await get_tree().process_frame
	inventory.slot_emptied.disconnect(emptied_callback)

	assert_eq(
		GFVariantData.get_option_string(
			inventory.get_stack_data(0),
			"item_id"
		),
		"a_item",
		"延迟排序应在通知结束后把非空槽位前移。"
	)
	assert_true(
		inventory.is_slot_empty(1),
		"排序后原第二槽位应变为空。"
	)


## 验证槽位排序支持调用方传入一次性的比较规则。
func test_slot_inventory_sort_slots_uses_custom_resolver() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(3)
	var _add_item_to_slot_result_402: Variant = inventory.add_item_to_slot(
		0,
		&"z_item",
		1
	)
	var _add_item_to_slot_result_403: Variant = inventory.add_item_to_slot(
		1,
		&"a_item",
		3
	)
	var _add_item_to_slot_result_404: Variant = inventory.add_item_to_slot(
		2,
		&"b_item",
		2
	)

	var changed: bool = inventory.sort_slots(
		func(
			left_slot_index: int,
			left_stack_data: Dictionary,
			right_slot_index: int,
			right_stack_data: Dictionary
		) -> bool:
			var left_empty: bool = left_stack_data.is_empty()
			var right_empty: bool = right_stack_data.is_empty()
			if left_empty != right_empty:
				return not left_empty
			var left_amount: int = GFVariantData.get_option_int(left_stack_data, "amount")
			var right_amount: int = GFVariantData.get_option_int(right_stack_data, "amount")
			if left_amount != right_amount:
				return left_amount > right_amount
			return left_slot_index < right_slot_index
	)

	assert_true(changed, "自定义比较规则应能改变槽位顺序。")
	assert_eq(
		GFVariantData.get_option_string(
			inventory.get_stack_data(0),
			"item_id"
		),
		"a_item",
		"数量最多的堆叠应排到最前。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			inventory.get_stack_data(1),
			"item_id"
		),
		"b_item",
		"第二多的堆叠应排在第二位。"
	)


func test_slot_inventory_swap_rejects_disallowed_target_layout_atomically() -> void:
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	var weapon: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	weapon.item_id = &"weapon"
	weapon.categories = [&"weapon"]
	registry.set_definition(weapon)
	var potion: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	potion.item_id = &"potion"
	potion.categories = [&"consumable"]
	registry.set_definition(potion)
	var weapon_slot: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	weapon_slot.accepted_categories = [&"weapon"]
	var potion_slot: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	potion_slot.accepted_categories = [&"consumable"]
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(2)
	assert_true(inventory.set_slot_definition(0, weapon_slot))
	assert_true(inventory.set_slot_definition(1, potion_slot))
	assert_true(
		inventory.add_item_to_slot(
			0,
			&"weapon",
			1
		).ok
	)
	assert_true(
		inventory.add_item_to_slot(
			1,
			&"potion",
			1
		).ok
	)
	var before: Dictionary = inventory.to_dict()

	var swapped: bool = inventory.swap_slots(0, 1)

	assert_false(swapped, "交换结果违反目标槽位规则时应拒绝。")
	assert_eq(
		inventory.to_dict(),
		before,
		"交换失败必须保持整个布局原子不变。"
	)


func test_slot_inventory_sort_rejects_disallowed_target_layout_atomically() -> void:
	var registry: GFInventoryItemRegistry = GFInventoryItemRegistry.new()
	var weapon: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	weapon.item_id = &"z_weapon"
	weapon.categories = [&"weapon"]
	registry.set_definition(weapon)
	var potion: GFInventoryItemDefinition = GFInventoryItemDefinition.new()
	potion.item_id = &"a_potion"
	potion.categories = [&"consumable"]
	registry.set_definition(potion)
	var weapon_slot: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	weapon_slot.accepted_categories = [&"weapon"]
	var potion_slot: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	potion_slot.accepted_categories = [&"consumable"]
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.registry = registry
	inventory.set_slot_count(2)
	assert_true(inventory.set_slot_definition(0, weapon_slot))
	assert_true(inventory.set_slot_definition(1, potion_slot))
	assert_true(
		inventory.add_item_to_slot(
			0,
			&"z_weapon",
			1
		).ok
	)
	assert_true(
		inventory.add_item_to_slot(
			1,
			&"a_potion",
			1
		).ok
	)
	var before: Dictionary = inventory.to_dict()

	var sorted: bool = inventory.sort_slots()

	assert_false(sorted, "排序结果违反目标槽位规则时应拒绝。")
	assert_eq(
		inventory.to_dict(),
		before,
		"排序失败必须保持整个布局原子不变。"
	)


func test_domain_installer_fails_and_rolls_back_when_second_registration_fails() -> void:
	var architecture: DomainInstallerProbeArchitecture = DomainInstallerProbeArchitecture.new()
	architecture.fail_registration_call = 2
	var scope: GFAsyncScope = GFAsyncScope.new()
	var installer: GF_DOMAIN_EXTENSION_INSTALLER = GF_DOMAIN_EXTENSION_INSTALLER.new()

	await installer.install(architecture, scope)

	assert_eq(
		architecture.registration_call_count,
		2,
		"安装器应尝试注册两个 Domain Utility。"
	)
	assert_true(
		architecture.has_initialization_failed(),
		"Utility 注册失败必须传播为架构初始化失败。"
	)
	assert_null(
		architecture.get_local_utility(GFLevelUtility),
		"初始化失败必须回滚本轮已注册的 Level Utility。"
	)
	assert_push_error("[GFDomainExtension][domain_extension.quest_registration_failed] GFQuestUtility registration failed.")
	architecture.dispose()


func test_domain_installer_stops_after_scope_cancellation() -> void:
	var architecture: DomainInstallerProbeArchitecture = DomainInstallerProbeArchitecture.new()
	var scope: GFAsyncScope = GFAsyncScope.new()
	architecture.install_scope = scope
	architecture.cancel_scope_on_registration_call = 1
	var installer: GF_DOMAIN_EXTENSION_INSTALLER = GF_DOMAIN_EXTENSION_INSTALLER.new()

	await installer.install(architecture, scope)

	assert_eq(
		architecture.registration_call_count,
		1,
		"scope 取消后不得继续注册 Quest Utility。"
	)
	assert_not_null(
		architecture.get_local_utility(GFLevelUtility),
		"取消前成功的注册由外层初始化事务接管。"
	)
	assert_null(
		architecture.get_local_utility(GFQuestUtility),
		"取消检查必须阻止后续注册。"
	)
	architecture.dispose()


func test_slot_inventory_rejects_mutation_from_sort_resolver() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(2)
	var _first_add: GFInventoryOperationResult = inventory.add_item_to_slot(
		0,
		&"b_item",
		1
	)
	var _second_add: GFInventoryOperationResult = inventory.add_item_to_slot(
		1,
		&"a_item",
		1
	)
	var nested_result: Array[bool] = [true]
	var attempted: Array[bool] = [false]

	var _changed: bool = inventory.sort_slots(
		func(
			_left_slot_index: int,
			_left_stack_data: Dictionary,
			_right_slot_index: int,
			_right_stack_data: Dictionary
		) -> bool:
			if not attempted[0]:
				attempted[0] = true
				nested_result[0] = inventory.set_slot_definition(
					0,
					GFInventorySlotDefinition.new()
				)
			return false
	)

	assert_false(
		nested_result[0],
		"排序回调不应同步修改同一个库存。"
	)
	assert_null(
		inventory.get_slot_definition(0),
		"被拒绝的回调写入不应留下部分状态。"
	)
	assert_push_error("[GFSlotInventoryModel][slot_inventory_model.mutation_during_change] set_slot_definition failed: inventory cannot be modified synchronously while a change is being processed. Wait until the current operation finishes.")


func test_slot_inventory_rejects_mutation_from_acceptance_checker() -> void:
	var inventory: GFSlotInventoryModel = GFSlotInventoryModel.new()
	inventory.set_slot_count(1)
	var rule_probe: InventoryRuleProbe = InventoryRuleProbe.new()
	rule_probe.inventory = inventory
	var slot_definition: GFInventorySlotDefinition = GFInventorySlotDefinition.new()
	slot_definition.acceptance_checker = Callable(rule_probe, &"accept_and_clear")
	assert_true(inventory.set_slot_definition(0, slot_definition))

	var result: GFInventoryOperationResult = inventory.add_item_to_slot(
		0,
		&"item_a",
		1
	)
	slot_definition.acceptance_checker = Callable()

	assert_true(result.ok, "只读接收回调仍应能返回接收结果。")
	assert_true(rule_probe.attempted_clear, "测试回调应尝试一次嵌套 clear。")
	assert_eq(
		inventory.get_item_total(&"item_a"),
		1,
		"被拒绝的嵌套 clear 不应干扰外层加入事务。"
	)
	assert_push_error("[GFSlotInventoryModel][slot_inventory_model.mutation_during_change] clear failed: inventory cannot be modified synchronously while a change is being processed. Wait until the current operation finishes.")


## 验证槽位集合按标签规则挂载物品。
func test_equipment_set_checks_slot_tags() -> void:
	var slot: GFEquipmentSlot = GFEquipmentSlot.new()
	slot.slot_id = &"slot_a"
	slot.accepted_tags = [&"usable", &"rare"]
	slot.require_all_tags = true

	var equipment: GFEquipmentSet = GFEquipmentSet.new()
	equipment.set_slot(slot)

	var incomplete_tags: Array[StringName] = [&"usable"]
	var complete_tags: Array[StringName] = [&"usable", &"rare"]

	assert_false(
		equipment.equip(
			&"slot_a",
			&"item_a",
			incomplete_tags
		),
		"缺少任一必需标签时不应挂载。"
	)
	assert_true(
		equipment.equip(
			&"slot_a",
			&"item_a",
			complete_tags
		),
		"满足全部标签时应挂载。"
	)
	assert_eq(
		equipment.get_equipped_item(&"slot_a"),
		&"item_a",
		"挂载后应能读取 item_id。"
	)

	equipment.unequip(&"slot_a")

	assert_eq(
		equipment.get_equipped_item(&"slot_a"),
		&"",
		"卸载后槽位应为空。"
	)


## 验证通用属性集合可限制范围、序列化并接入 Trait 计算。
func test_attribute_set_clamps_serializes_and_applies_traits() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(
		&"stamina",
		10.0,
		8.0,
		0.0,
		12.0,
		{ "group": "core" }
	)
	var _adjust_value_result_449: Variant = attributes.adjust_value(&"stamina", 10.0)

	assert_eq(
		attributes.get_value(&"stamina"),
		12.0,
		"属性当前值应被范围限制。"
	)

	var stamina_trait: GFTrait = GFTrait.new()
	stamina_trait.target_id = &"stamina"
	stamina_trait.value = 3.0
	stamina_trait.combine_mode = GFTrait.CombineMode.ADD
	var traits: GFTraitSet = GFTraitSet.new()
	traits.add_trait(stamina_trait)

	assert_eq(
		attributes.get_value_with_traits(&"stamina", traits),
		15.0,
		"Trait 应能在属性当前值上计算。"
	)

	var restored: GFAttributeSet = GFAttributeSet.new()
	restored.from_dict(attributes.to_dict())

	assert_eq(
		restored.get_value(&"stamina"),
		12.0,
		"恢复后当前值应一致。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			restored.get_metadata(&"stamina"),
			"group"
		),
		"core",
		"恢复后元数据应一致。"
	)


func test_attribute_set_rejects_non_finite_runtime_values() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(
		&"heat",
		INF,
		NAN,
		-INF,
		INF
	)
	var snapshot: Dictionary = attributes.get_snapshot()
	var heat_snapshot: Dictionary = GFVariantData.as_dictionary(
		snapshot.get(
			String(&"heat"),
			{}
		)
	)

	assert_eq(
		attributes.get_base_value(&"heat"),
		0.0,
		"定义属性时非有限 base 应回落为有限默认值。"
	)
	assert_eq(
		attributes.get_value(&"heat"),
		0.0,
		"定义属性时非有限 current 应回落为有限默认值。"
	)
	assert_eq(
		GFVariantData.get_option_float(heat_snapshot, "min"),
		GFAttributeSet.DEFAULT_MIN_VALUE,
		"非有限 min 应回落为框架默认边界。"
	)
	assert_eq(
		GFVariantData.get_option_float(heat_snapshot, "max"),
		GFAttributeSet.DEFAULT_MAX_VALUE,
		"非有限 max 应回落为框架默认边界。"
	)
	assert_false(
		attributes.set_value(&"heat", NAN),
		"运行时设置 NaN 应被拒绝。"
	)
	assert_false(
		attributes.set_base_value(&"heat", INF),
		"运行时设置 Infinity base 应被拒绝。"
	)
	assert_false(
		attributes.set_limits(
			&"heat",
			NAN,
			INF
		),
		"运行时设置非有限边界应被拒绝。"
	)


## 验证属性集合可通过通用规则计算派生属性。
func test_attribute_set_updates_derived_attribute_rules() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(&"strength", 5.0)
	attributes.define_attribute(&"power", 0.0)
	var rule: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule.attribute_id = &"power"
	rule.source_attribute_ids = [&"strength"]
	rule.source_weights = { &"strength": 2.0, }
	rule.flat_bonus = 1.0

	assert_true(
		attributes.add_derived_rule(rule),
		"有效派生规则应可注册。"
	)
	assert_eq(
		attributes.get_value(&"power"),
		11.0,
		"注册后应立即计算目标属性。"
	)

	var _set_value_result_485: Variant = attributes.set_value(&"strength", 7.0)

	assert_eq(
		attributes.get_value(&"power"),
		15.0,
		"来源属性变化后应自动重算派生属性。"
	)


## 验证派生属性规则可使用自定义回调。
func test_derived_attribute_rule_can_use_callback() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(&"base", 3.0)
	var rule: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule.attribute_id = &"score"
	rule.compute_callback = func(attribute_set: GFAttributeSet, _rule: GFDerivedAttributeRuleBase) -> float:
		return attribute_set.get_value(&"base") * 4.0

	var _add_derived_rule_result_499: Variant = attributes.add_derived_rule(rule)

	assert_true(
		attributes.has_attribute(&"score"),
		"派生规则应能创建缺失的目标属性。"
	)
	assert_eq(
		attributes.get_value(&"score"),
		12.0,
		"自定义回调结果应写入目标属性。"
	)


func test_derived_attribute_callback_cannot_mutate_same_attribute_set() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(&"source", 3.0)
	var mutation_result: Array[bool] = [true]
	var rule: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule.attribute_id = &"derived"
	rule.source_attribute_ids = [&"source"]
	rule.compute_callback = func(attribute_set: GFAttributeSet, _rule: GFDerivedAttributeRuleBase) -> float:
		mutation_result[0] = attribute_set.set_value(&"source", 9.0)
		return attribute_set.get_value(&"source") * 2.0

	var _added: bool = attributes.add_derived_rule(rule)

	assert_false(
		mutation_result[0],
		"派生计算回调不应同步写入同一个 AttributeSet。"
	)
	assert_eq(
		attributes.get_value(&"source"),
		3.0,
		"被拒绝的回调写入不应改变来源属性。"
	)
	assert_eq(
		attributes.get_value(&"derived"),
		6.0,
		"派生结果应基于稳定的只读输入计算。"
	)
	assert_push_warning("[GFAttributeSet][attribute_set.mutation_during_evaluation] set_value failed: the same attribute set cannot be modified while a derived rule is being evaluated.")


func test_attribute_set_recalculates_derived_rules_when_base_changes_with_synced_current() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(
		&"strength",
		5.0,
		10.0
	)
	var rule: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule.attribute_id = &"score"
	rule.source_attribute_ids = [&"strength"]
	rule.compute_callback = func(attribute_set: GFAttributeSet, _rule: GFDerivedAttributeRuleBase) -> float:
		return attribute_set.get_base_value(&"strength")
	var _add_derived_rule_result_513: Variant = attributes.add_derived_rule(rule)

	var _set_base_value_result_515: Variant = attributes.set_base_value(
		&"strength",
		10.0,
		true
	)

	assert_eq(
		attributes.get_value(&"score"),
		10.0,
		"base 改变但 current 未变化时也应重算派生属性。"
	)


func test_attribute_set_recalculates_derived_rules_when_limits_clamp_base() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(
		&"strength",
		20.0,
		5.0,
		0.0,
		30.0
	)
	var rule: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule.attribute_id = &"score"
	rule.source_attribute_ids = [&"strength"]
	rule.compute_callback = func(attribute_set: GFAttributeSet, _rule: GFDerivedAttributeRuleBase) -> float:
		return attribute_set.get_base_value(&"strength")
	var _add_derived_rule_result_528: Variant = attributes.add_derived_rule(rule)

	var _set_limits_result_530: Variant = attributes.set_limits(
		&"strength",
		0.0,
		10.0
	)

	assert_eq(
		attributes.get_value(&"score"),
		10.0,
		"limits 改变并夹取 base 时应重算派生属性。"
	)


func test_attribute_set_skips_entire_derived_cycle_without_partial_writes() -> void:
	var attributes: GFAttributeSet = GFAttributeSet.new()
	attributes.define_attribute(&"a", 5.0)
	attributes.define_attribute(&"b", 7.0)
	var rule_a: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule_a.attribute_id = &"a"
	rule_a.source_attribute_ids = [&"b"]
	rule_a.compute_callback = func(_attribute_set: GFAttributeSet, _rule: GFDerivedAttributeRuleBase) -> float:
		return 10.0
	var rule_b: GFDerivedAttributeRuleBase = GFDerivedAttributeRuleBase.new()
	rule_b.attribute_id = &"b"
	rule_b.source_attribute_ids = [&"a"]
	rule_b.compute_callback = func(_attribute_set: GFAttributeSet, _rule: GFDerivedAttributeRuleBase) -> float:
		return 20.0
	attributes.derived_rules = [rule_a, rule_b]

	attributes.recalculate_derived()
	assert_push_warning("[GFAttributeSet][attribute_set.cyclic_derived_attribute] Skipped a derived attribute cycle: a.")
	assert_push_warning("[GFAttributeSet][attribute_set.cyclic_derived_attribute] Skipped a derived attribute cycle: b.")

	assert_eq(
		attributes.get_value(&"a"),
		5.0,
		"派生规则成环时环内目标不应被部分写入。"
	)
	assert_eq(
		attributes.get_value(&"b"),
		7.0,
		"派生规则成环时整组环内目标都应跳过。"
	)


# --- 私有/辅助方法 ---

func _has_domain_issue_kind(issues: Array, kind: String) -> bool:
	for issue: Dictionary in issues:
		if GFVariantData.get_option_string(issue, "kind") == kind:
			return true
	return false


func _packed_int32_array(value: Variant) -> PackedInt32Array:
	if value is PackedInt32Array:
		var packed: PackedInt32Array = value
		return packed
	if value is Array:
		var values: Array = value
		return PackedInt32Array(values)
	return PackedInt32Array()


func _sorted_string_keys(dictionary: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for key: Variant in dictionary.keys():
		var _appended: bool = result.append(GFVariantData.to_text(key))
	result.sort()
	return result
