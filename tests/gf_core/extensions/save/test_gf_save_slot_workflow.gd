## 测试 GFSaveSlotWorkflow 的槽位标识、元数据/卡片构建与存储摘要索引。
extends GutTest

const _OWNED_TEST_TREE_SUPPORT = preload("res://tests/gf_core/support/gf_owned_test_tree_support.gd")
const _GF_STORAGE_FAMILY_STORE_SCRIPT = preload("res://addons/gf/standard/utilities/storage/gf_storage_family_store.gd")
var _storage: GFStorageUtility
var _save_dir_name: String = ""


class MutatingClock extends GFClock:
	var original: GFSaveDocument

	func get_unix_time_seconds() -> int:
		var _mutated: GFSaveDocument = original.configure(&"", 1)
		return 71


class CorruptMetadataStorageUtility extends GFStorageUtility:
	var corrupt_file_name: String = ""

	func load_data(file_name: String) -> GFStorageReadResult:
		if file_name == corrupt_file_name:
			return (
				GFStorageReadResult.new().configure_failure(
					"Injected corrupt slot metadata.",
					ERR_FILE_CORRUPT,
					{},
					GFStorageReadResult.IntegrityStatus.INVALID,
					0,
					GFStorageReadResult.FailureKind.CORRUPT
				)
			)
		return super.load_data(file_name)


class PermissiveSlotAdapter extends GFSaveSlotStorageAdapter:
	func _accept_slot(_slot_index: int, _operation: String) -> bool:
		return true


class DelegatingMigrationStorage extends GFStorageUtility:
	func migrate_data(
		data: Dictionary,
		from_version: int,
		to_version: int
	) -> Dictionary:
		return super.migrate_data(
			data,
			from_version,
			to_version
		)


func before_each() -> void:
	_save_dir_name = "gf-save-slot-workflow-" + GFUuid.generate_v4()
	_storage = GFStorageUtility.new()
	_storage.save_dir_name = _save_dir_name
	_storage.init()


func after_each() -> void:
	if _storage != null:
		_storage.dispose()
		_storage = null
	if not _save_dir_name.is_empty():
		var storage_root_path: String = _GF_STORAGE_FAMILY_STORE_SCRIPT.make_storage_root_path_for_framework(_save_dir_name)
		assert_true(
			storage_root_path.begins_with("user://gf-save-slot-workflow-"),
			"测试清理只能作用于本例 UUID root。"
		)
		if storage_root_path.begins_with("user://gf-save-slot-workflow-"):
			assert_eq(
				_OWNED_TEST_TREE_SUPPORT.remove_owned_tree(storage_root_path),
				OK
			)
	_save_dir_name = ""


func test_get_slot_id_for_index_replaces_template() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	assert_eq(wf.active_slot_index, 0)
	wf.slot_id_template = "save_{index}_data"
	assert_eq(
		wf.get_slot_id_for_index(3),
		&"save_3_data"
	)


func test_slot_id_override_and_clear() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	wf.set_slot_id_override(2, &"cloud_a")
	assert_eq(
		wf.get_slot_id_for_index(2),
		&"cloud_a"
	)
	wf.set_slot_id_override(2, &"")
	assert_eq(
		wf.get_slot_id_for_index(2),
		&"slot_2"
	)
	wf.set_slot_id_override(1, &"x")
	wf.clear_slot_id_overrides()
	assert_eq(
		wf.get_slot_id_for_index(1),
		&"slot_1"
	)


func test_slot_id_override_rejects_negative_index() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()

	wf.set_slot_id_override(-1, &"invalid")

	assert_eq(
		wf.get_slot_id_for_index(-1),
		&"slot_-1",
		"负索引不得写入 override 状态。"
	)
	assert_push_error("[GFSaveSlotWorkflow][save_slot_workflow.invalid_slot_index] set_slot_id_override failed: index must be at least 0.")


func test_select_slot_index_clamps_negative() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	var _select_slot_index_result_41: Variant = wf.select_slot_index(-3)
	assert_eq(wf.active_slot_index, 0)


func test_build_slot_metadata_injects_slot_role() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	var clock: GFManualClock = GFManualClock.new(0, 1700000005000)
	assert_true(
		wf.set_clock(clock),
		"槽位工作流应接受墙上时钟。"
	)
	wf.slot_role = &"manual"
	var meta: GFSaveSlotMetadata = wf.build_slot_metadata(
		1,
		"标题",
		{ "k": 1 }
	)
	assert_eq(meta.slot_id, &"slot_1")
	assert_eq(meta.display_name, "标题")
	assert_eq(
		GFVariantData.get_option_int(meta.custom_metadata, "k"),
		1
	)
	assert_eq(
		GFVariantData.get_option_string_name(meta.custom_metadata, "slot_role"),
		&"manual"
	)
	assert_eq(
		meta.created_at_unix,
		1700000005,
		"元数据应使用注入的 Unix 秒时间。"
	)
	assert_eq(
		meta.updated_at_unix,
		1700000005,
		"创建与更新时间应来自同一采样。"
	)


func test_build_empty_card_marks_active_slot() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	wf.active_slot_index = 2
	var card: GFSaveSlotCard = wf.build_empty_card(2)
	assert_true(card.is_empty)
	assert_true(card.is_active)
	assert_eq(card.slot_index, 2)


func test_empty_card_respects_explicit_selection_override() -> void:
	var workflow: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	workflow.active_slot_index = 0
	assert_true(
		workflow.build_card_for_index(
			2,
			{},
			2
		).is_active
	)
	assert_false(
		workflow.build_card_for_index(
			0,
			{},
			2
		).is_active
	)
	assert_true(workflow.build_card_for_index(0).is_active)


func test_empty_display_name_template_is_opt_in() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	var default_card: GFSaveSlotCard = wf.build_empty_card(2)
	var default_metadata: GFSaveSlotMetadata = wf.build_slot_metadata(2)

	assert_eq(
		wf.get_empty_display_name_for_index(2),
		""
	)
	assert_eq(default_card.display_name, "")
	assert_eq(default_metadata.display_name, "")

	wf.empty_display_name_template = "Slot {index}"
	assert_eq(
		wf.get_empty_display_name_for_index(2),
		"Slot 2"
	)
	assert_eq(
		wf.build_empty_card(2).display_name,
		"Slot 2"
	)


func test_build_card_for_index_empty_summary_returns_empty_card() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	var card: GFSaveSlotCard = wf.build_card_for_index(1, {})
	assert_true(card.is_empty)


func test_build_cards_for_indices_matches_summary_by_index() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	var summaries: Array = [
		{
			"slot_index": 1,
			"metadata": { "display_name": "A" },
			"is_compatible": true,
		},
	]
	var cards: Array[GFSaveSlotCard] = wf.build_cards_for_indices(
		[1, 2],
		summaries
	)
	assert_eq(
		cards.size(),
		2
	)
	assert_false(cards[0].is_empty)
	assert_eq(
		cards[0].display_name,
		"A"
	)
	assert_true(cards[1].is_empty)


func test_file_and_memory_stores_share_slot_contract() -> void:
	var stores: Array[GFSaveSlotStore] = [GFSaveSlotStorageAdapter.new().setup(_storage), GFMemorySaveSlotStore.new(),]
	var clock: GFManualClock = GFManualClock.new(0, 123000)
	for store: GFSaveSlotStore in stores:
		assert_true(store.set_clock(clock))
		assert_eq(
			store.load_slot(12).get_storage_result().get_status(),
			GFSaveStoreRead.Status.MISSING
		)
		var metadata: Dictionary = {
			"display_name": "One",
			"tags": ["old"],
		}
		assert_eq(
			store.save_slot(
				12,
				_make_slot_document({ "hp": 1 }),
				metadata
			),
			OK
		)
		metadata["tags"] = []
		assert_eq(
			store.save_slot(
				2,
				_make_slot_document({ "hp": 2 })
			),
			OK
		)
		var summaries: Array[Dictionary] = store.list_slots()
		assert_eq(
			summaries.size(),
			2
		)
		assert_eq(
			GFVariantData.get_option_int(
				summaries[0],
				"slot_index"
			),
			2
		)
		assert_eq(
			GFVariantData.get_option_int(
				summaries[1],
				"modified_time"
			),
			123
		)
		assert_eq(
			GFVariantData.get_option_array(
				store.load_slot_metadata(12),
				"tags"
			),
			["old"]
		)
		summaries[1]["metadata"]["display_name"] = "changed"
		assert_eq(
			GFVariantData.get_option_string(
				store.load_slot_metadata(12),
				"display_name"
			),
			"One"
		)
		var cards: Array[GFSaveSlotCard] = GFSaveSlotWorkflow.new().build_cards_from_slot_store(store)
		assert_eq(
			cards[1].display_name,
			"One"
		)
		var bad: Dictionary = { "schema_id": &"another", "schema_version": 1 }
		assert_eq(
			store.save_slot(
				12,
				_make_slot_document({ "hp": 99 }),
				bad
			),
			ERR_INVALID_DATA
		)
		assert_push_error("[GFSaveSlotStore][save_slot_store.metadata_schema_mismatch]")
		assert_eq(
			GFVariantData.get_option_int(
				_get_slot_payload(store.load_slot(12)),
				"hp"
			),
			1
		)
		assert_eq(
			GFVariantData.get_option_string(
				store.load_slot_metadata(12),
				"display_name"
			),
			"One"
		)
		assert_eq(
			store.delete_slot(12),
			OK
		)
		assert_false(store.has_slot(12))
		assert_eq(
			store.delete_slot(12),
			ERR_FILE_NOT_FOUND
		)


func test_clock_callback_cannot_change_validated_slot() -> void:
	var stores: Array[GFSaveSlotStore] = [GFMemorySaveSlotStore.new(), GFSaveSlotStorageAdapter.new().setup(_storage)]
	for store: GFSaveSlotStore in stores:
		var document: GFSaveDocument = _make_slot_document({ "hp": 17 })
		var clock: MutatingClock = MutatingClock.new()
		clock.original = document
		assert_true(store.set_clock(clock))
		assert_eq(
			store.save_slot(3, document),
			OK
		)
		assert_eq(
			document.get_schema_id(),
			&""
		)
		var loaded: GFSaveDocumentReadResult = store.load_slot(3)
		assert_true(loaded.is_successful())
		assert_eq(
			GFVariantData.get_option_int(
				_get_slot_payload(loaded),
				"hp"
			),
			17
		)
		var metadata: Dictionary = store.load_slot_metadata(3)
		assert_eq(
			GFVariantData.get_option_string_name(metadata, "schema_id"),
			loaded.get_document().get_schema_id()
		)
		assert_eq(
			GFVariantData.get_option_int(metadata, "updated_at_unix"),
			71
		)


func test_file_store_distinguishes_incomplete_pairs_from_missing_slots() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	for index: int in [1, 2]:
		assert_eq(
			store.save_slot(
				index,
				_make_slot_document({ "hp": index })
			),
			OK
		)
	assert_eq(
		_storage.delete_file(store.get_data_file_name(1)),
		OK
	)
	assert_eq(
		_storage.delete_file(store.get_metadata_file_name(2)),
		OK
	)
	for index: int in [1, 2]:
		var read: GFSaveDocumentReadResult = store.load_slot(index)
		assert_false(read.is_successful())
		assert_eq(
			read.get_error_code(),
			ERR_FILE_CORRUPT
		)
		assert_eq(
			read.get_storage_result().get_status(),
			GFSaveStoreRead.Status.CORRUPT
		)
	assert_true(store.list_slots().is_empty())
	assert_eq(
		store.load_slot(3).get_storage_result().get_status(),
		GFSaveStoreRead.Status.MISSING
	)


func test_file_store_reads_pre_refactor_slot_bytes() -> void:
	_restore_legacy_files("res://tests/gf_core/extensions/save/fixtures/slot_v1_ca9b9d25.json", 7)
	var store: GFSaveSlotStore = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(store.load_slot(2)),
			"hp"
		),
		17
	)
	var summaries: Array[Dictionary] = store.list_slots()
	assert_eq(
		summaries.size(),
		1
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(
				summaries[0],
				"metadata"
			),
			"display_name"
		),
		"Legacy slot"
	)
	assert_eq(
		GFVariantData.get_option_int(
			summaries[0],
			"modified_time"
		),
		1700000010
	)


func test_legacy_graph_slot_restores_position_after_document_migration_reorders_keys() -> void:
	_restore_legacy_files("res://tests/gf_core/extensions/save/fixtures/graph_slot_v1_b6aa7f4b.json", 7)
	var file_store: GFSaveSlotStore = GFSaveSlotStorageAdapter.new().setup(_storage)
	var original: GFSaveDocumentReadResult = file_store.load_slot(0)
	assert_true(
		original.is_successful(),
		original.get_error()
	)
	if not original.is_successful():
		return
	var memory_store: GFSaveSlotStore = GFMemorySaveSlotStore.new()
	assert_eq(
		memory_store.save_slot(
			0,
			original.get_document()
		),
		OK
	)

	var scope: GFSaveScope = GFSaveScope.new()
	scope.scope_key = &"root"
	add_child_autofree(scope)
	var target: Node2D = Node2D.new()
	target.name = "Target"
	scope.add_child(target)
	var serializer: GFNodePropertySerializer = GFNodePropertySerializer.new()
	serializer.properties = PackedStringArray(["position"])
	var source: GFSaveSource = GFSaveSource.new()
	source.source_key = &"property"
	source.target_node_path = NodePath("../Target")
	source.serializers = [serializer]
	scope.add_child(source)

	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"project.cross_version",
		2,
		{ &"game": 1 }
	)
	var migrations: GFSaveMigrationRegistry = GFSaveMigrationRegistry.new()
	assert_true(migrations.register_step(ReorderGraphFields.new()))
	var graph: GFSaveGraphUtility = GFSaveGraphUtility.new()
	for store: GFSaveSlotStore in [file_store, memory_store]:
		var migrated: GFSaveDocumentReadResult = store.load_slot(
			0,
			schema,
			migrations
		)
		assert_true(
			migrated.is_successful(),
			migrated.get_error()
		)
		if not migrated.is_successful():
			continue
		assert_true(migrated.was_migrated())
		assert_ne(
			_get_slot_payload(original).keys(),
			_get_slot_payload(migrated).keys()
		)
		target.position = Vector2.ZERO
		var result: Dictionary = graph.apply_section(
			scope,
			migrated.get_document().get_section(&"game")
		)
		assert_true(
			GFResultDictionary.is_ok(result),
			str(result)
		)
		assert_eq(
			target.position,
			Vector2(11.0, 12.0)
		)


func test_recover_slot_document_migrates_a_valid_body_without_publishing_a_summary() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 2 }
	)
	var migrations: GFSaveMigrationRegistry = GFSaveMigrationRegistry.new()
	assert_true(migrations.register_step(SlotPayloadMigration.new()))
	for slot: int in [0, 1]:
		assert_eq(
			store.save_slot(
				slot,
				_make_slot_document({ "hp": 73 })
			),
			OK
		)
		var body_path: String = _storage._get_full_path(store.get_data_file_name(slot))
		var original: PackedByteArray = FileAccess.get_file_as_bytes(body_path)
		var summary_name: String = store.get_metadata_file_name(slot)
		var summary_path: String = _storage._get_full_path(summary_name)
		if slot == 0:
			assert_eq(
				_storage.delete_file(summary_name),
				OK
			)
		else:
			var file: FileAccess = FileAccess.open(summary_path, FileAccess.WRITE)
			assert_not_null(file)
			file.close()
		assert_eq(
			store.load_slot(slot).get_error_code(),
			ERR_FILE_CORRUPT
		)
		assert_false(store.recover_slot_document(slot, schema).is_successful())
		var recovered: GFSaveDocumentReadResult = store.recover_slot_document(
			slot,
			schema,
			migrations
		)
		assert_true(
			recovered.was_migrated(),
			recovered.get_error()
		)
		assert_eq(
			GFVariantData.get_option_int(
				_get_slot_payload(recovered),
				"hit_points"
			),
			73
		)
		assert_eq(
			FileAccess.get_file_as_bytes(body_path),
			original
		)
		assert_eq(
			FileAccess.file_exists(summary_path),
			slot == 1
		)
		if slot == 1:
			assert_true(FileAccess.get_file_as_bytes(summary_path).is_empty())
		assert_eq(
			store.load_slot(slot).get_error_code(),
			ERR_FILE_CORRUPT
		)


func test_recover_slot_document_preserves_body_schema_and_storage_failures() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 1 }
	)
	var body: String = store.get_data_file_name(0)
	var summary: String = store.get_metadata_file_name(0)
	assert_eq(
		store.recover_slot_document(0, schema).get_error_code(),
		ERR_FILE_NOT_FOUND
	)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "hp": 73 })
		),
		OK
	)
	assert_eq(
		store.recover_slot_document(0, null).get_error_code(),
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		_storage.delete_file(summary),
		OK
	)
	var wrong: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(&"another.game", 1)
	assert_eq(
		store.recover_slot_document(0, wrong).get_error_code(),
		ERR_INVALID_DATA
	)
	assert_eq(
		_storage.save_data(
			body,
			{ "hp": 73 }
		),
		OK
	)
	assert_eq(
		store.recover_slot_document(0, schema).get_error_code(),
		ERR_FILE_CORRUPT
	)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "hp": 73 })
		),
		OK
	)
	_storage.save_version = 2
	assert_eq(
		_storage.save_data(
			summary,
			{ "label": "x".repeat(4096) }
		),
		OK
	)
	_storage.save_version = 1
	assert_eq(
		store.recover_slot_document(0, schema).get_storage_result().get_status(),
		GFSaveStoreRead.Status.FUTURE_VERSION
	)
	assert_push_error("Unsupported future storage version: 2 > 1")
	_storage.max_read_bytes = FileAccess.get_file_as_bytes(_storage._get_full_path(body)).size()
	assert_eq(
		store.recover_slot_document(0, schema).get_error_code(),
		ERR_OUT_OF_MEMORY
	)


func test_json_slot_rejects_expired_projection_before_publishing_either_member() -> void:
	_storage.use_integrity_checksum = true
	_storage.normalize_json_numbers = true
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "hp": 73 })
		),
		OK
	)
	var loaded: GFSaveDocument = store.load_slot(0).get_document()
	assert_eq(
		store.save_slot(
			1,
			loaded,
			{ "label": "Previous" }
		),
		OK
	)
	var source: Dictionary = loaded.get_section(&"game").get_storage_json_projection_for_framework()
	var observed: Variant = source.get("result")
	assert_true(observed is GFStorageReadResult)
	if not observed is GFStorageReadResult:
		return
	var observation: GFStorageReadResult = observed
	observation.integrity_status = GFStorageReadResult.IntegrityStatus.INVALID
	assert_eq(
		store.save_slot(
			1,
			loaded,
			{ "label": "Replacement" }
		),
		ERR_INVALID_DATA
	)
	assert_eq(
		GFVariantData.get_option_string(
			store.load_slot_metadata(1),
			"label"
		),
		"Previous"
	)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(store.load_slot(1)),
			"hp"
		),
		73
	)


func test_json_slot_rewrite_keeps_defaults_added_to_plain_and_typed_dictionaries() -> void:
	_storage.normalize_json_numbers = true
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var typed: Variant = GFVariantJsonCodec.variant_to_json_compatible(
		{ Vector2(4, 5): "old", "literal": GFVariantJsonCodec.variant_to_json_compatible(Vector2(1, 2)) },
		{ "encode_dictionary_keys": true }
	)
	var document: GFSaveDocument = _make_slot_document({ "hp": 7, "attributes": typed })
	assert_eq(
		store.save_slot(0, document),
		OK
	)
	# 历史 JSON 正文内的手工编码在读取时解码一次。
	assert_eq(
		_storage.save_data(
			store.get_data_file_name(0),
			document.to_dict()
		),
		OK
	)
	_storage.default_values_for_new_keys = {
		"sections": {
			"game": {
				"payload": {
					"mp": 11,
					"attributes": { Vector2(6, 7): "new" },
					"inventory": [
						{ Vector2(8, 9): "new key", "literal": GFVariantJsonCodec.variant_to_json_compatible(Vector2(2.5, 3.25)) },
					],
				},
			},
		},
	}
	var original: GFSaveDocumentReadResult = store.load_slot(0)
	var expected: Dictionary = _get_slot_payload(original)
	assert_true(
		GFVariantData.values_equal(
			expected["attributes"][Vector2(4, 5)],
			"old"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(expected, "mp"),
		11
	)
	_storage.default_values_for_new_keys = {}
	assert_eq(
		store.save_slot(
			1,
			original.get_document()
		),
		OK
	)
	var actual: Dictionary = _get_slot_payload(store.load_slot(1))
	assert_eq(actual, expected)
	assert_true(GFVariantData.as_dictionary(actual.get("attributes")).has(Vector2(6, 7)))


func test_binary_slot_transfer_keeps_native_sections_metadata_and_new_defaults() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	_storage.use_integrity_checksum = true
	_storage.normalize_json_numbers = true
	var native: Dictionary = {
		"position": Vector2(7, 9),
		"nested": [
			{ "count": 2, "rounded": 2.000001 },
		],
	}
	var document: GFSaveDocument = _make_slot_document(
		native,
		{ "position": Vector2(3, 1) }
	)
	assert_eq(
		store.save_slot(0, document),
		OK
	)
	var loaded: GFSaveDocument = store.load_slot(0).get_document()
	var expected: Dictionary = GFVariantData.as_dictionary(loaded.get_section(&"game").get_payload())
	assert_true(
		GFVariantData.values_equal(
			expected.get("position"),
			Vector2(7, 9)
		)
	)
	assert_eq(
		typeof(expected["nested"][0]["rounded"]),
		TYPE_INT
	)
	_storage.file_format = GFStorageCodec.Format.BINARY
	assert_eq(
		store.save_slot(1, loaded),
		OK
	)
	_storage.default_values_for_new_keys = {
		"sections": {
			"game": {
				"payload": { "extra": Vector3.ONE },
			},
		},
	}
	var transferred: GFSaveDocumentReadResult = store.load_slot(1)
	assert_true(
		transferred.is_successful(),
		transferred.get_error()
	)
	expected["extra"] = Vector3.ONE
	assert_eq(
		var_to_bytes(_get_slot_payload(transferred)),
		var_to_bytes(expected)
	)
	assert_true(
		GFVariantData.values_equal(
			transferred.get_document().get_metadata().get("position"),
			Vector2(3, 1)
		)
	)
	_storage.default_values_for_new_keys = {}
	_storage.file_format = GFStorageCodec.Format.JSON
	assert_eq(
		store.save_slot(
			2,
			transferred.get_document()
		),
		OK
	)
	assert_eq(
		_get_slot_payload(store.load_slot(2)),
		expected
	)


func test_new_section_preserves_native_keys_and_literal_values_on_direct_and_memory_json_writes() -> void:
	var ab: Dictionary = { "a": 1, "b": 2 }
	var ba: Dictionary = { "b": 2, "a": 1 }
	var keyed: Dictionary = {
		7: "integer",
		Vector2(4, 5): "vector",
		[7]: "integer array",
		[7.0]: "float array",
		ab: "ab",
		ba: "ba",
	}
	var fields: Dictionary = keyed.duplicate()
	fields["literal"] = GFVariantJsonCodec.variant_to_json_compatible(Vector2.ONE)
	var document: GFSaveDocument = _make_slot_document(fields)
	assert_true(
		document.set_section(
			GFSaveSection.new().configure(
				&"literal",
				1,
				fields["literal"]
			)
		)
	)
	var memory: GFMemorySaveSlotStore = GFMemorySaveSlotStore.new()
	assert_eq(
		memory.save_slot(0, document),
		OK
	)
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	for candidate: GFSaveDocument in [document, memory.load_slot(0).get_document()]:
		assert_eq(
			store.save_slot(0, candidate),
			OK
		)
		var read: GFSaveDocumentReadResult = store.load_slot(0)
		assert_true(
			read.is_successful(),
			read.get_error()
		)
		var actual: Dictionary = _get_slot_payload(read)
		for key: Variant in keyed:
			assert_true(
				GFVariantData.values_equal(
					actual.get(key),
					keyed[key]
				),
				str(key)
			)
		assert_false(actual.has("7"))
		var expected_marker: Dictionary = JSON.parse_string(JSON.stringify(fields["literal"]))
		assert_eq(
			GFVariantData.get_option_dictionary(actual, "literal"),
			expected_marker
		)
		if read.is_successful():
			assert_eq(
				GFVariantData.as_dictionary(read.get_document().get_section(&"literal").get_payload()),
				expected_marker
			)


func test_rewriting_native_literal_marker_keeps_defaults_inside_the_marker() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var literal: Variant = GFVariantJsonCodec.variant_to_json_compatible(Vector2.ONE)
	var document: GFSaveDocument = _make_slot_document({ "literal": literal })
	assert_eq(
		store.save_slot(0, document),
		OK
	)
	_storage.default_values_for_new_keys = {
		"sections": {
			"game": {
				"payload": {
					"literal": {
						"__gf_variant__": { "label": "spawn" },
					},
				},
			},
		},
	}
	var read: GFSaveDocumentReadResult = store.load_slot(0)
	assert_true(
		read.is_successful(),
		read.get_error()
	)
	_storage.default_values_for_new_keys.clear()
	if read.is_successful():
		assert_eq(
			store.save_slot(
				1,
				read.get_document()
			),
			OK
		)
		var expected: Dictionary = JSON.parse_string(JSON.stringify(literal))
		expected["__gf_variant__"]["label"] = "spawn"
		assert_eq(
			GFVariantData.get_option_dictionary(
				_get_slot_payload(store.load_slot(1)),
				"literal"
			),
			expected
		)


func test_native_binary_dictionary_keeps_typed_keys_and_literal_markers_in_json() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	_storage.file_format = GFStorageCodec.Format.BINARY
	var fields: Dictionary = {
		7: "integer",
		Vector2(4, 5): "vector",
		"literal": GFVariantJsonCodec.variant_to_json_compatible(Vector2.ONE),
		"hp": 5,
	}
	var section: GFSaveSection = GFSaveSection.new().configure(
		&"game",
		1,
		fields,
		fields
	)
	var document: GFSaveDocument = GFSaveDocument.new().configure(
		&"test.save",
		1,
		[section],
		fields
	)
	assert_eq(
		store.save_slot(0, document),
		OK
	)
	var memory: GFMemorySaveSlotStore = GFMemorySaveSlotStore.new()
	assert_eq(
		memory.save_slot(
			0,
			store.load_slot(0).get_document()
		),
		OK
	)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 2 }
	)
	var migrations: GFSaveMigrationRegistry = GFSaveMigrationRegistry.new()
	assert_true(migrations.register_step(SlotPayloadMigration.new()))
	var changed: Array[GFSaveDocumentReadResult] = [
		store.load_slot(
			0,
			schema,
			migrations
		),
		memory.load_slot(
			0,
			schema,
			migrations
		),
	]
	_storage.file_format = GFStorageCodec.Format.JSON
	assert_eq(
		store.save_slot(
			1,
			memory.load_slot(0).get_document(),
			{ "custom": fields }
		),
		OK
	)
	var reopened: GFSaveDocumentReadResult = store.load_slot(1)
	assert_true(
		reopened.is_successful(),
		reopened.get_error()
	)
	section = reopened.get_document().get_section(&"game")
	var records: Array[Dictionary] = [
		_get_slot_payload(reopened),
		reopened.get_document().get_metadata(),
		section.get_metadata(),
		GFVariantData.as_dictionary(store.load_slot_metadata(1).get("custom")),
	]
	for record: Dictionary in records:
		assert_true(record.has(7))
		assert_false(record.has("7"))
		assert_true(record.has(Vector2(4, 5)))
		assert_true(record.get("literal") is Dictionary)
	assert_eq(
		store.save_slot(
			2,
			reopened.get_document()
		),
		OK
	)
	assert_eq(
		_get_slot_payload(store.load_slot(2)),
		records[0]
	)
	for migrated: GFSaveDocumentReadResult in changed:
		assert_true(migrated.was_migrated())
		assert_eq(
			store.save_slot(
				3,
				migrated.get_document()
			),
			OK
		)
		var updated: Dictionary = _get_slot_payload(store.load_slot(3))
		assert_true(updated.has(7))
		assert_false(updated.has("7"))
		assert_true(updated.has(Vector2(4, 5)))
		assert_eq(
			GFVariantData.get_option_int(updated, "hit_points"),
			5
		)
	_storage.save_version += 1
	assert_true(
		_storage.register_migration(
			1,
			2,
			_replace_native_json_section
		)
	)
	assert_eq(
		_get_slot_payload(store.load_slot(1)),
		{ "replaced": true }
	)


func _replace_native_json_section(
	payload: Dictionary,
	_from: int,
	_to: int
) -> Dictionary:
	if payload.has("_gf_slot_native_sections_v1"):
		payload["sections"]["game"]["payload"] = { "replaced": true }
		payload["_gf_slot_native_sections_v1"] = []
	return payload


func test_empty_section_defaults_do_not_hide_a_stale_binary_digest() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	_storage.use_integrity_checksum = true
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "n": 2.000001, "position": Vector2.ONE })
		),
		OK
	)
	var loaded: GFSaveDocument = store.load_slot(0).get_document()
	_storage.file_format = GFStorageCodec.Format.BINARY
	assert_eq(
		store.save_slot(1, loaded),
		OK
	)
	var body_file: String = store.get_data_file_name(1)
	var physical: Dictionary = _storage.load_data(body_file).payload
	_storage.default_values_for_new_keys = {
		"sections": { "game": {} },
	}
	var altered: Dictionary = physical.duplicate(true)
	altered["sections"]["game"]["payload"]["n"] = 2
	assert_eq(
		_storage.save_data(body_file, altered),
		OK
	)
	assert_eq(
		store.load_slot(1).get_error_code(),
		ERR_FILE_CORRUPT
	)
	physical["_gf_slot_json_sections_v1"]["game"]["native_sha256"] = "0".repeat(64)
	assert_eq(
		_storage.save_data(body_file, physical),
		OK
	)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 1 }
	)
	assert_eq(
		store.recover_slot_document(1, schema).get_error_code(),
		ERR_FILE_CORRUPT
	)


func test_mismatched_binary_encoding_is_rejected_by_slot_load_and_recovery() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	_storage.use_integrity_checksum = true
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "position": Vector2.ONE })
		),
		OK
	)
	var loaded: GFSaveDocument = store.load_slot(0).get_document()
	_storage.file_format = GFStorageCodec.Format.BINARY
	assert_eq(
		store.save_slot(1, loaded),
		OK
	)
	var body_file: String = store.get_data_file_name(1)
	var physical: Dictionary = _storage.load_data(body_file).payload
	physical["sections"]["game"]["payload"]["position"] = Vector2.ZERO
	assert_eq(
		_storage.save_data(body_file, physical),
		OK
	)
	assert_eq(
		store.load_slot(1).get_error_code(),
		ERR_FILE_CORRUPT
	)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 1 }
	)
	assert_eq(
		store.recover_slot_document(1, schema).get_error_code(),
		ERR_FILE_CORRUPT
	)


func test_combined_json_sections_over_budget_preserve_existing_binary_slot() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var items: Array = []
	var _resized: Error = items.resize(3500) as Error
	var combined: GFSaveDocument = GFSaveDocument.new().configure(&"combined", 1)
	for index: int in range(5):
		var id: StringName = StringName("part_%s" % index)
		var section: GFSaveSection = GFSaveSection.new().configure(
			id,
			1,
			{ "items": items, "position": Vector2.ONE }
		)
		var part: GFSaveDocument = GFSaveDocument.new().configure(
			&"part",
			1,
			[section]
		)
		assert_eq(
			store.save_slot(index, part),
			OK
		)
		assert_true(combined.set_section(store.load_slot(index).get_document().get_section(id)))
	assert_true(GFResultDictionary.is_ok(combined.validate_document()))
	_storage.file_format = GFStorageCodec.Format.BINARY
	assert_eq(
		store.save_slot(
			7,
			_make_slot_document({ "old": true }),
			{ "label": "old" }
		),
		OK
	)
	var body: String = _storage._get_full_path(store.get_data_file_name(7))
	var summary: String = _storage._get_full_path(store.get_metadata_file_name(7))
	var old_body: PackedByteArray = FileAccess.get_file_as_bytes(body)
	var old_summary: PackedByteArray = FileAccess.get_file_as_bytes(summary)
	assert_eq(
		store.save_slot(
			7,
			combined,
			{ "label": "new" }
		),
		ERR_INVALID_DATA
	)
	assert_eq(
		FileAccess.get_file_as_bytes(body),
		old_body
	)
	assert_eq(
		FileAccess.get_file_as_bytes(summary),
		old_summary
	)


func test_binary_transfer_with_expired_source_preserves_both_destination_files() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "position": Vector2.ONE })
		),
		OK
	)
	var loaded: GFSaveDocument = store.load_slot(0).get_document()
	_storage.file_format = GFStorageCodec.Format.BINARY
	assert_eq(
		store.save_slot(
			1,
			_make_slot_document({ "hp": 73 }),
			{ "label": "old" }
		),
		OK
	)
	var body: String = _storage._get_full_path(store.get_data_file_name(1))
	var summary: String = _storage._get_full_path(store.get_metadata_file_name(1))
	var body_before: PackedByteArray = FileAccess.get_file_as_bytes(body)
	var summary_before: PackedByteArray = FileAccess.get_file_as_bytes(summary)
	var source: Dictionary = loaded.get_section(&"game").get_storage_json_projection_for_framework()
	var observed: Variant = source.get("result")
	assert_true(observed is GFStorageReadResult)
	if not observed is GFStorageReadResult:
		return
	var observation: GFStorageReadResult = observed
	observation.integrity_status = GFStorageReadResult.IntegrityStatus.INVALID
	assert_eq(
		store.save_slot(
			1,
			loaded,
			{ "label": "new" }
		),
		ERR_INVALID_DATA
	)
	assert_false(body_before.is_empty())
	assert_false(summary_before.is_empty())
	assert_eq(
		FileAccess.get_file_as_bytes(body),
		body_before
	)
	assert_eq(
		FileAccess.get_file_as_bytes(summary),
		summary_before
	)


func test_storage_migration_preserves_unchanged_binary_sections_and_rejects_stale_encodings() -> void:
	_assert_binary_migration_preserves_unchanged_sections()


func test_delegated_binary_storage_migration_uses_the_defaults_applied_to_this_read() -> void:
	_use_delegating_migration_storage()
	_assert_binary_migration_preserves_unchanged_sections()


func _assert_binary_migration_preserves_unchanged_sections() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "position": Vector2.ONE })
		),
		OK
	)
	var loaded: GFSaveDocument = store.load_slot(0).get_document()
	_storage.file_format = GFStorageCodec.Format.BINARY
	assert_eq(
		store.save_slot(1, loaded),
		OK
	)
	_storage.save_version += 1
	_storage.default_values_for_new_keys = {
		"sections": {
			"game": {
				"payload": { "new_field": 9 },
			},
		},
	}
	var _connected: int = _storage.data_migrated.connect(_clear_defaults_after_migration, CONNECT_ONE_SHOT)
	var migrated: GFSaveDocumentReadResult = store.load_slot(1)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(migrated),
			"new_field"
		),
		9
	)
	assert_true(
		migrated.is_successful(),
		migrated.get_error()
	)
	assert_false(migrated.get_document().get_section(&"game").get_storage_json_projection_for_framework().is_empty())
	assert_true(
		_storage.register_migration(
			1,
			2,
			_migrate_slot_position
		)
	)
	migrated = store.load_slot(1)
	assert_eq(
		migrated.get_error_code(),
		ERR_INVALID_DATA
	)
	assert_string_contains(
		migrated.get_error(),
		"Storage migration"
	)


func _migrate_slot_position(
	payload: Dictionary,
	_from: int,
	_to: int
) -> Dictionary:
	if payload.has("sections"):
		payload["sections"]["game"]["payload"]["position"] = Vector2.ZERO
	return payload


func test_storage_json_migration_retains_unchanged_sections_and_discards_changed_sources() -> void:
	_assert_json_migration_preserves_unchanged_sections()


func test_delegated_json_storage_migration_uses_the_defaults_applied_to_this_read() -> void:
	_use_delegating_migration_storage()
	_assert_json_migration_preserves_unchanged_sections()


func _use_delegating_migration_storage() -> void:
	_storage.dispose()
	_storage = DelegatingMigrationStorage.new()
	_storage.save_dir_name = _save_dir_name
	_storage.init()


func _assert_json_migration_preserves_unchanged_sections() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "position": Vector2.ONE })
		),
		OK
	)
	_storage.save_version += 1
	_storage.default_values_for_new_keys = {
		"sections": {
			"game": {
				"payload": { "new_field": 9 },
			},
		},
	}
	var _connected: int = _storage.data_migrated.connect(_clear_defaults_after_migration, CONNECT_ONE_SHOT)
	var read: GFSaveDocumentReadResult = store.load_slot(0)
	assert_true(
		read.is_successful(),
		read.get_error()
	)
	var section: GFSaveSection = read.get_document().get_section(&"game")
	assert_false(section.get_storage_json_projection_for_framework().is_empty())
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(read),
			"new_field"
		),
		9
	)
	assert_true(
		_storage.register_migration(
			1,
			2,
			_migrate_slot_position
		)
	)
	read = store.load_slot(0)
	assert_true(
		read.is_successful(),
		read.get_error()
	)
	section = read.get_document().get_section(&"game")
	assert_true(section.get_storage_json_projection_for_framework().is_empty())
	assert_eq(
		GFVariantData.get_option_vector2(
			_get_slot_payload(read),
			"position",
			Vector2.INF
		),
		Vector2.ZERO
	)


func _clear_defaults_after_migration(
	_file: String,
	_from: int,
	_to: int
) -> void:
	_storage.default_values_for_new_keys.clear()


func test_rewriting_migrated_slot_preserves_new_string_value_and_key_types() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 2 }
	)
	var migrations: GFSaveMigrationRegistry = GFSaveMigrationRegistry.new()
	assert_true(migrations.register_step(StringPayloadMigration.new()))
	var keyed: Variant = GFVariantJsonCodec.variant_to_json_compatible(
		{ &"hero": 1 },
		{ "encode_dictionary_keys": true }
	)
	for original: Variant in [&"hero", keyed]:
		var section: GFSaveSection = GFSaveSection.new().configure(
			&"game",
			1,
			original
		)
		var document: GFSaveDocument = GFSaveDocument.new().configure(
			&"test.save",
			1,
			[section]
		)
		assert_eq(
			store.save_slot(0, document),
			OK
		)
		var migrated: GFSaveDocumentReadResult = store.load_slot(
			0,
			schema,
			migrations
		)
		assert_true(migrated.was_migrated())
		assert_eq(
			store.save_slot(
				1,
				migrated.get_document()
			),
			OK
		)
		for read: GFSaveDocumentReadResult in [migrated, store.load_slot(1, schema)]:
			var value: Variant = read.get_document().get_section(&"game").get_payload()
			if value is Dictionary:
				var fields: Dictionary = value
				value = fields.keys()[0]
			assert_eq(
				typeof(value),
				TYPE_STRING
			)
			if value is String:
				var text: String = value
				assert_eq(text, "hero")


func test_recover_slot_document_rejects_broken_summary_family_ownership() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 1 }
	)
	assert_eq(
		store.save_slot(
			0,
			_make_slot_document({ "hp": 73 })
		),
		OK
	)
	var family: Dictionary = _storage._make_family_descriptor(store.get_metadata_file_name(0))
	assert_eq(
		DirAccess.remove_absolute(GFVariantData.get_option_string(family, "owner_path")),
		OK
	)
	assert_eq(
		store.recover_slot_document(0, schema).get_error_code(),
		ERR_FILE_CORRUPT
	)


func test_slot_recovery_validates_index_before_custom_backend_admission() -> void:
	var store: GFSaveSlotStorageAdapter = PermissiveSlotAdapter.new().setup(_storage)
	var schema: GFSaveDocumentSchema = GFSaveDocumentSchema.new().configure(
		&"test.save",
		1,
		{ &"game": 1 }
	)
	assert_eq(
		store.recover_slot_document(-1, schema).get_error_code(),
		ERR_INVALID_PARAMETER
	)


func test_file_profile_loads_player_data_written_by_previous_runtime() -> void:
	_restore_legacy_files("res://tests/gf_core/extensions/save/fixtures/profile_v1_ca9b9d25.json", 4)
	var root: String = _GF_STORAGE_FAMILY_STORE_SCRIPT.make_storage_root_path_for_framework(_save_dir_name)
	var resource_path: String = root.path_join("profile.tres")
	var file: FileAccess = FileAccess.open(resource_path, FileAccess.WRITE)
	assert_not_null(file)
	if file == null:
		return
	assert_true(file.store_string(FileAccess.get_file_as_string("res://tests/gf_core/extensions/save/fixtures/legacy_file_profile.tres.txt")))
	file.close()
	var resource: Resource = ResourceLoader.load(resource_path)
	assert_true(resource is GFSaveProfile)
	if not resource is GFSaveProfile:
		return
	var profile: GFSaveProfile = resource
	assert_eq(profile.storage_key, "campaign/old.sav")
	var provider: GFSaveProfileTransactionTestSupport.MemorySectionProvider = GFSaveProfileTransactionTestSupport.make_provider(&"state", 0)
	profile.providers = [provider]
	var profiles: GFSaveProfileUtility = GFSaveProfileUtility.new().setup(GFFileSaveProfileStore.new(_storage))
	assert_true(
		GFVariantData.get_option_bool(
			profiles.register_profile(profile),
			"registered"
		)
	)
	var load_operation: GFSaveProfileOperation = profiles.load_profile(profile.profile_id)
	for frame: int in range(360):
		profiles.tick(0.0)
		_storage.tick(0.0)
		if load_operation.is_completed():
			break
		await get_tree().process_frame
	assert_true(load_operation.is_completed())
	if load_operation.is_completed():
		assert_true(load_operation.get_result().is_successful())
		assert_eq(provider.value, 73)
	profiles.dispose()


func test_incomplete_future_slot_preserves_version_diagnostic() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	_storage.save_version = 2
	for index: int in [1, 2]:
		assert_eq(
			store.save_slot(
				index,
				_make_slot_document({ "hp": index })
			),
			OK
		)
	assert_eq(
		_storage.delete_file(store.get_data_file_name(1)),
		OK
	)
	assert_eq(
		_storage.delete_file(store.get_metadata_file_name(2)),
		OK
	)
	_storage.save_version = 1
	for index: int in [1, 2]:
		assert_eq(
			store.load_slot(index).get_storage_result().get_status(),
			GFSaveStoreRead.Status.FUTURE_VERSION
		)
		assert_push_error("Unsupported future storage version: 2 > 1")
	assert_true(store.list_slots().is_empty())


func test_interrupted_group_publish_recovers_matching_document_and_summary() -> void:
	var store: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		store.save_slot(
			4,
			_make_slot_document({ "hp": 1 }),
			{ "display_name": "Old" }
		),
		OK
	)
	var members: Array[String] = [store.get_data_file_name(4), store.get_metadata_file_name(4)]
	var metadata: Dictionary = store.load_slot_metadata(4)
	metadata["display_name"] = "New"
	assert_eq(
		_storage._write_transaction_markers(members, false),
		OK
	)
	assert_eq(
		_storage._write_json(
			_storage._get_temp_filename(members[0]),
			_make_slot_document({ "hp": 2 }).to_dict()
		),
		OK
	)
	assert_eq(
		_storage._write_json(
			_storage._get_temp_filename(members[1]),
			metadata
		),
		OK
	)
	# Model a restart after only the new document reached its final path.
	var final_path: String = _storage._get_full_path(members[0])
	assert_eq(
		DirAccess.rename_absolute(
			final_path,
			_storage._get_full_path(_storage._get_backup_filename(members[0]))
		),
		OK
	)
	assert_eq(
		DirAccess.rename_absolute(
			_storage._get_full_path(_storage._get_temp_filename(members[0])),
			final_path
		),
		OK
	)
	_storage.dispose()
	_storage = GFStorageUtility.new()
	_storage.save_dir_name = _save_dir_name
	_storage.init()
	store = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(store.load_slot(4)),
			"hp"
		),
		1
	)
	assert_eq(
		GFVariantData.get_option_string(
			store.load_slot_metadata(4),
			"display_name"
		),
		"Old"
	)
	assert_eq(
		store.save_slot(
			4,
			_make_slot_document({ "hp": 2 }),
			metadata
		),
		OK
	)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(store.load_slot(4)),
			"hp"
		),
		2
	)
	assert_eq(
		GFVariantData.get_option_string(
			store.load_slot_metadata(4),
			"display_name"
		),
		"New"
	)


func test_save_slot_storage_adapter_round_trips_slots_and_cards() -> void:
	var clock: GFManualClock = GFManualClock.new(0, 1700000010000)
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage, clock)
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	wf.empty_display_name_template = "Slot {index}"

	var save_error: Error = adapter.save_slot(
		2,
		_make_slot_document({ "hp": 10 }),
		{ "slot_id": &"manual_2", "display_name": "手动二", }
	)
	var read_result: GFSaveDocumentReadResult = adapter.load_slot(2)
	var data: Dictionary = _get_slot_payload(read_result)
	var metadata: Dictionary = adapter.load_slot_metadata(2)
	var summaries: Array[Dictionary] = adapter.list_slots()
	var cards: Array[GFSaveSlotCard] = wf.build_cards_from_slot_store(
		adapter,
		[2, 3]
	)

	assert_eq(
		save_error,
		OK,
		"slot adapter 应通过 storage 事务保存数据和元数据。"
	)
	assert_true(
		read_result.is_successful(),
		read_result.get_error()
	)
	assert_true(
		adapter.has_slot(2),
		"保存后槽位应存在。"
	)
	assert_eq(
		GFVariantData.get_option_int(data, "hp"),
		10,
		"slot adapter 应能读取数据。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(metadata, "slot_id"),
		&"manual_2",
		"slot adapter 应保留逻辑 slot_id。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(metadata, "schema_id"),
		&"test.save",
		"metadata schema 应以文档为权威来源。"
	)
	assert_eq(
		GFVariantData.get_option_int(metadata, "schema_version"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(metadata, "updated_at_unix"),
		1700000010,
		"缺省更新时间应使用适配器时钟。"
	)
	assert_eq(
		summaries.size(),
		1,
		"slot adapter 应枚举完整槽位。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			summaries[0],
			"slot_index"
		),
		2,
		"slot summary 应包含槽位索引。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			summaries[0],
			"modified_time"
		),
		1700000010,
		"slot summary 应复用已读取 metadata 的更新时间。"
	)
	assert_false(
		cards[0].is_empty,
		"已有槽位应构建为非空卡片。"
	)
	assert_eq(
		cards[0].display_name,
		"手动二",
		"卡片应读取元数据显示名。"
	)
	assert_true(
		cards[1].is_empty,
		"缺失槽位应构建为空卡片。"
	)


func test_save_slot_storage_adapter_uses_zero_when_domain_update_time_is_missing() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var slot_index: int = 10
	assert_eq(
		_storage.save_data_group(
			{
				adapter.get_data_file_name(slot_index): { "legacy": true },
				adapter.get_metadata_file_name(slot_index): { "slot_id": "legacy_10", "display_name": "Legacy", },
			}
		),
		OK,
		"测试夹具应能写入没有 updated_at_unix 的完整旧槽位。"
	)

	var summaries: Array[Dictionary] = adapter.list_slots()

	assert_eq(
		summaries.size(),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(
			summaries[0],
			"modified_time",
			-1
		),
		0,
		"缺少领域更新时间时 modified_time 必须稳定回退为 0。"
	)


func test_save_slot_storage_adapter_supports_custom_file_templates() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	adapter.data_file_template = "campaign/{index}/data.json"
	adapter.metadata_file_template = "campaign/{index}/meta.json"

	var save_error: Error = adapter.save_slot(
		4,
		_make_slot_document({ "xp": 12 }),
		{ "display_name": "Campaign" }
	)
	var summaries: Array[Dictionary] = adapter.list_slots()

	assert_eq(
		save_error,
		OK,
		"slot adapter 应支持项目自定义文件模板。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(adapter.load_slot(4)),
			"xp"
		),
		12,
		"自定义模板槽位数据应可读取。"
	)
	assert_eq(
		summaries.size(),
		1,
		"自定义模板槽位应可枚举。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(
				summaries[0],
				"metadata"
			),
			"display_name"
		),
		"Campaign",
		"自定义模板槽位元数据应可读取。"
	)
	var delete_error: Error = adapter.delete_slot(4)
	assert_eq(
		delete_error,
		OK,
		"自定义模板槽位应可删除。"
	)


func test_save_slot_storage_adapter_rejects_template_without_index_marker() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	adapter.data_file_template = "shared_data.sav"

	var save_error: Error = adapter.save_slot(
		1,
		_make_slot_document({ "hp": 10 })
	)

	assert_eq(
		save_error,
		ERR_INVALID_PARAMETER,
		"不含 index 的模板会让多个槽位覆盖同一文件，必须拒绝。"
	)
	assert_push_error("[GFSaveSlotStorageAdapter][save_slot_storage_adapter.invalid_file_templates] save_slot failed: invalid file templates (data_file_template must contain {index}).")


func test_save_slot_storage_adapter_rejects_data_metadata_path_collision() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	adapter.data_file_template = "slot_{index}.sav"
	adapter.metadata_file_template = "slot_{index}.sav"

	var save_error: Error = adapter.save_slot(
		1,
		_make_slot_document({ "hp": 10 })
	)

	assert_eq(
		save_error,
		ERR_INVALID_PARAMETER,
		"data 与 metadata 解析到同一路径时必须拒绝保存。"
	)
	assert_push_error("[GFSaveSlotStorageAdapter][save_slot_storage_adapter.invalid_file_templates] save_slot failed: invalid file templates (Data and metadata templates resolve to the same storage target")


func test_save_slot_storage_adapter_rejects_noncanonical_template_before_writing() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	adapter.data_file_template = "slot_{index}.sav"
	adapter.metadata_file_template = "./slot_{index}.sav"

	var save_error: Error = adapter.save_slot(
		7,
		_make_slot_document({ "hp": 10 })
	)

	assert_eq(
		save_error,
		ERR_INVALID_PARAMETER,
		"非规范 logical identity 必须在写入前拒绝。"
	)
	assert_false(
		_storage.has_file("slot_7.sav"),
		"模板校验失败时不得写入任一 logical target。"
	)
	assert_push_error_count(1, "无 Storage 的模板预检应在 backend 准入前报告一次有界诊断。")


func test_save_slot_storage_adapter_excludes_missing_metadata_from_summaries() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		adapter.save_slot(
			5,
			_make_slot_document({ "hp": 10 }),
			{ "display_name": "Healthy" }
		),
		OK
	)
	assert_eq(
		_storage.delete_file(adapter.get_metadata_file_name(5)),
		OK
	)

	var summaries: Array[Dictionary] = adapter.list_slots()

	assert_eq(
		summaries.size(),
		0,
		"metadata 缺失的半槽位不得伪装成健康非空槽位。"
	)


func test_save_slot_storage_adapter_excludes_corrupt_metadata_from_summaries() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		adapter.save_slot(
			5,
			_make_slot_document({ "hp": 10 }),
			{ "display_name": "Healthy" }
		),
		OK
	)
	var corrupt_storage: CorruptMetadataStorageUtility = CorruptMetadataStorageUtility.new()
	corrupt_storage.save_dir_name = _save_dir_name
	corrupt_storage.corrupt_file_name = adapter.get_metadata_file_name(5)
	_storage.dispose()
	_storage = corrupt_storage
	_storage.init()
	adapter = GFSaveSlotStorageAdapter.new().setup(_storage)

	var summaries: Array[Dictionary] = adapter.list_slots()

	assert_eq(
		summaries.size(),
		0,
		"类型化 CORRUPT metadata 不得伪装成健康非空槽位。"
	)


func test_save_slot_storage_adapter_reports_partial_delete_as_failure() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	assert_eq(
		_storage.save_data(
			adapter.get_data_file_name(6),
			{ "hp": 10 }
		),
		OK
	)

	var delete_error: Error = adapter.delete_slot(6)

	assert_eq(
		delete_error,
		ERR_FILE_NOT_FOUND,
		"缺少 metadata 的半槽位不能报告完整删除成功。"
	)
	assert_false(_storage.has_file(adapter.get_data_file_name(6)))


func test_save_slot_storage_adapter_rejects_unsafe_persisted_values() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var unsafe_object: RefCounted = RefCounted.new()
	var object_document: GFSaveDocument = _make_slot_document(
		{ "hp": 10 },
		{ "unsafe": unsafe_object, }
	)
	var finite_document: GFSaveDocument = _make_slot_document(
		{ "hp": 10 },
		{ "unsafe": INF, }
	)

	var object_error: Error = adapter.save_slot(7, object_document)
	var finite_error: Error = adapter.save_slot(7, finite_document)

	assert_eq(
		object_error,
		ERR_INVALID_DATA,
		"Object 不得在持久化边界被静默转换为 null。"
	)
	assert_eq(
		finite_error,
		ERR_INVALID_DATA,
		"非有限数不得进入稳定持久化载荷。"
	)
	assert_false(
		adapter.has_slot(7),
		"preflight 失败不得留下半写入槽位。"
	)
	assert_push_error("[GFSaveSlotStore][save_slot_store.invalid_document] save_slot failed: document is invalid.")
	assert_push_error("[GFSaveSlotStore][save_slot_store.invalid_document] save_slot failed: document is invalid.")


func test_save_slot_storage_adapter_rejects_conflicting_metadata_schema() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var document: GFSaveDocument = _make_slot_document({ "hp": 10 })

	var save_error: Error = adapter.save_slot(
		8,
		document,
		{ "schema_id": &"other.save", "schema_version": 1, }
	)

	assert_eq(save_error, ERR_INVALID_DATA)
	assert_false(adapter.has_slot(8))
	assert_push_error("[GFSaveSlotStore][save_slot_store.metadata_schema_mismatch] save_slot failed: metadata schema does not match document.")


func test_save_slot_storage_adapter_requires_and_applies_section_migration() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(_storage)
	var source_document: GFSaveDocument = _make_slot_document({ "hp": 10 })
	assert_eq(
		adapter.save_slot(9, source_document),
		OK
	)
	var target_schema: GFSaveDocumentSchema = (
		GFSaveDocumentSchema.new().configure(
			&"test.save",
			1,
			{ &"game": 2 },
			{
				"required_sections": PackedStringArray(["game"]),
			}
		)
	)

	var missing_migration_result: GFSaveDocumentReadResult = adapter.load_slot(9, target_schema)
	var registry: GFSaveMigrationRegistry = GFSaveMigrationRegistry.new()
	assert_true(registry.register_step(SlotPayloadMigration.new()))
	var migrated_result: GFSaveDocumentReadResult = adapter.load_slot(
		9,
		target_schema,
		registry
	)
	var stored_again: GFSaveDocumentReadResult = adapter.load_slot(9)

	assert_false(
		missing_migration_result.is_successful(),
		"旧分区缺少 Registry 时必须失败。"
	)
	assert_true(missing_migration_result.get_error().contains("migrat"))
	assert_true(
		migrated_result.is_successful(),
		migrated_result.get_error()
	)
	assert_true(migrated_result.was_migrated())
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(migrated_result),
			"hit_points"
		),
		10
	)
	assert_eq(
		GFVariantData.get_option_int(
			_get_slot_payload(stored_again),
			"hp"
		),
		10,
		"读取迁移不得隐式回写槽位文件。"
	)
	assert_false(_get_slot_payload(stored_again).has("hit_points"))


func test_save_slot_read_entries_reject_invalid_integrity() -> void:
	var storage: IntegrityMarkingStorage = IntegrityMarkingStorage.new()
	storage.save_dir_name = "test_workflow_slot_integrity"
	storage.init()
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new().setup(storage)
	assert_eq(
		adapter.save_slot(
			3,
			_make_slot_document({ "hp": 10 }),
			{ "display_name": "Unsafe" }
		),
		OK
	)
	storage.mark_reads_invalid = true

	var document_result: GFSaveDocumentReadResult = adapter.load_slot(3)
	var metadata: Dictionary = adapter.load_slot_metadata(3)
	var summaries: Array[Dictionary] = adapter.list_slots()

	assert_false(document_result.is_successful())
	assert_eq(
		document_result.get_error_code(),
		ERR_FILE_CORRUPT
	)
	assert_true(
		metadata.is_empty(),
		"明确 INVALID 的 metadata 不得进入 UI 摘要。"
	)
	assert_true(
		summaries.is_empty(),
		"list_slots 不得展示完整性失败的槽位。"
	)
	storage.mark_reads_invalid = false
	assert_eq(
		adapter.delete_slot(3),
		OK
	)
	storage.dispose()


func test_save_slot_workflow_preflights_custom_script_base_type() -> void:
	WrongMetadataResource.init_count = 0
	WrongCardResource.init_count = 0
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	wf.metadata_script = WrongMetadataResource
	wf.card_script = WrongCardResource

	var metadata: GFSaveSlotMetadata = wf.build_slot_metadata(1)
	var card: GFSaveSlotCard = wf.build_empty_card(1)

	assert_not_null(metadata, "错误 metadata_script 应回退到框架默认类型。")
	assert_not_null(card, "错误 card_script 应回退到框架默认类型。")
	assert_eq(
		WrongMetadataResource.init_count,
		0,
		"错误 metadata script 不得先构造再做后验型别检查。"
	)
	assert_eq(
		WrongCardResource.init_count,
		0,
		"错误 card script 不得先构造再做后验型别检查。"
	)
	assert_push_error("[GFSaveSlotWorkflow][save_slot_workflow.invalid_metadata_script] metadata_script must inherit GFSaveSlotMetadata and be instantiable.")
	assert_push_error("[GFSaveSlotWorkflow][save_slot_workflow.invalid_card_script] card_script must inherit GFSaveSlotCard and be instantiable.")


func test_parse_slot_index_from_custom_template_id() -> void:
	var wf: GFSaveSlotWorkflow = GFSaveSlotWorkflow.new()
	wf.slot_id_template = "save_{index}_data"
	var summaries: Array = [
		{
			"slot_id": "save_4_data",
			"metadata": {},
			"is_compatible": true,
		},
	]
	var cards: Array[GFSaveSlotCard] = wf.build_cards_for_indices(
		[4],
		summaries
	)
	assert_false(cards[0].is_empty)


func test_slot_file_plan_can_feed_generic_transfer() -> void:
	var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new()
	adapter.data_file_template = "slots/{index}/data.json"
	adapter.metadata_file_template = "slots/{index}/meta.json"
	var local: MemoryStorageBackend = MemoryStorageBackend.new()
	var remote: MemoryStorageBackend = MemoryStorageBackend.new()
	local.set_record(
		adapter.get_data_file_name(2),
		{ "hp": 10 },
		{ "timestamp_unix": 100 }
	)
	local.set_record(
		adapter.get_metadata_file_name(2),
		{ "display_name": "Slot 2" },
		{ "timestamp_unix": 100 }
	)
	var plan: Dictionary = adapter.build_slot_file_plan(2)
	assert_true(GFVariantData.get_option_bool(plan, "ok"))
	var file_names: PackedStringArray = PackedStringArray([GFVariantData.get_option_string(plan, "data_file_name"), GFVariantData.get_option_string(plan, "metadata_file_name"),])
	var transfer: GFStorageTransfer = GFStorageTransfer.new()
	var result: Dictionary = transfer.transfer_many(
		file_names,
		local,
		remote
	)
	var remote_data: Dictionary = GFVariantData.get_option_dictionary(
		remote.load_data(adapter.get_data_file_name(2)),
		"data"
	)
	var remote_metadata: Dictionary = GFVariantData.get_option_dictionary(
		remote.load_data(adapter.get_metadata_file_name(2)),
		"data"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		"普通传输应接受槽位 adapter 已验收的文件计划。"
	)
	assert_eq(
		GFVariantData.get_option_int(remote_data, "hp"),
		10,
		"数据文件应复制到远端。"
	)
	assert_eq(
		GFVariantData.get_option_string(remote_metadata, "display_name"),
		"Slot 2",
		"元数据文件应复制到远端。"
	)
	assert_eq(
		file_names,
		PackedStringArray(["slots/2/data.json", "slots/2/meta.json"]),
		"文件计划应精确列出参与传输的文件。"
	)


func test_slot_transfer_file_plan_rejects_invalid_or_colliding_templates() -> void:
	var cases: Array[Dictionary] = [
		{ "data": "shared.sav", "metadata": "slot_{index}_meta.sav", },
		{ "data": "slot_{index}.sav", "metadata": "slot_{index}.sav", },
		{ "data": "slot_{index}.sav", "metadata": "./slot_{index}.sav", },
	]
	for case: Dictionary in cases:
		var adapter: GFSaveSlotStorageAdapter = GFSaveSlotStorageAdapter.new()
		adapter.data_file_template = GFVariantData.get_option_string(case, "data")
		adapter.metadata_file_template = GFVariantData.get_option_string(case, "metadata")
		var local: MemoryStorageBackend = MemoryStorageBackend.new()
		var remote: MemoryStorageBackend = MemoryStorageBackend.new()
		var result: Dictionary = adapter.build_slot_file_plan(2)

		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_false(GFVariantData.get_option_string(result, "error").is_empty())
		assert_eq(
			local.operation_count,
			0,
			"模板 preflight 失败前不得访问本地 backend。"
		)
		assert_eq(
			remote.operation_count,
			0,
			"模板 preflight 失败前不得访问远端 backend。"
		)


# --- 私有/辅助方法 ---

func _restore_legacy_files(archive_path: String, expected_count: int) -> void:
	var files: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(FileAccess.get_file_as_string(archive_path)))
	assert_eq(
		files.size(),
		expected_count
	)
	var root: String = _GF_STORAGE_FAMILY_STORE_SCRIPT.make_storage_root_path_for_framework(_save_dir_name)
	for relative_path: String in files:
		assert_true(relative_path.begins_with(".gf-storage/v1/"))
		var path: String = root.path_join(relative_path)
		assert_eq(
			DirAccess.make_dir_recursive_absolute(path.get_base_dir()),
			OK
		)
		var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		assert_not_null(file)
		if file == null:
			return
		assert_true(file.store_string(GFVariantData.get_option_string(files, relative_path)))
		file.close()


func _make_slot_document(payload: Dictionary, metadata: Dictionary = {}) -> GFSaveDocument:
	var section: GFSaveSection = (
		GFSaveSection.new().configure(
			&"game",
			1,
			payload
		)
	)
	var sections: Array[GFSaveSection] = [section]
	return (
		GFSaveDocument.new().configure(
			&"test.save",
			1,
			sections,
			metadata
		)
	)


func _get_slot_payload(read_result: GFSaveDocumentReadResult) -> Dictionary:
	if read_result == null or not read_result.is_successful():
		return {}
	var document: GFSaveDocument = read_result.get_document()
	if document == null:
		return {}
	var section: GFSaveSection = document.get_section(&"game")
	if section == null:
		return {}
	var payload_value: Variant = section.get_payload()
	if payload_value is Dictionary:
		var payload: Dictionary = payload_value
		return payload
	return {}


# --- 辅助类型 ---

class MemoryStorageBackend:
	extends GFStorageBackend

	var records: Dictionary = {}
	var operation_count: int = 0

	func set_record(
		file_name: String,
		data: Dictionary,
		metadata: Dictionary = {}
	) -> void:
		records[file_name] = { "data": data.duplicate(true), "metadata": metadata.duplicate(true), }


	func _save_data(
		file_name: String,
		data: Dictionary,
		metadata: Dictionary
	) -> Error:
		operation_count += 1
		set_record(
			file_name,
			data,
			metadata
		)
		return OK


	func _load_data(file_name: String) -> Dictionary:
		operation_count += 1
		if not records.has(file_name):
			return {
				"ok": false,
				"data": {},
				"metadata": {},
				"error": "missing",
				"error_code": ERR_DOES_NOT_EXIST,
			}
		var record: Dictionary = GFVariantData.get_option_dictionary(records, file_name)
		return {
			"ok": true,
			"data": GFVariantData.get_option_dictionary(record, "data"),
			"metadata": GFVariantData.get_option_dictionary(record, "metadata"),
			"error": "",
		}


	func _get_capabilities() -> Dictionary:
		return {
			"read": true,
			"write": true,
			"delete": false,
			"list": false,
			"sync": true,
		}


class IntegrityMarkingStorage extends GFStorageUtility:
	var mark_reads_invalid: bool = false

	func load_data(file_name: String) -> GFStorageReadResult:
		var result: GFStorageReadResult = super.load_data(file_name)
		if mark_reads_invalid and result.ok:
			result.integrity_status = GFStorageReadResult.IntegrityStatus.INVALID
		return result


class WrongMetadataResource extends Resource:
	static var init_count: int = 0

	func _init() -> void:
		init_count += 1


class WrongCardResource extends Resource:
	static var init_count: int = 0

	func _init() -> void:
		init_count += 1


class ReorderGraphFields extends GFSaveMigrationStep:
	func _init() -> void:
		step_id = &"reorder_graph_fields"
		schema_id = &"project.cross_version"
		from_version = 1
		to_version = 2


	func _migrate_document(document: GFSaveDocument, _context: Dictionary = {}) -> GFSaveDocument:
		var section: GFSaveSection = document.get_section(&"game")
		var payload: Dictionary = GFVariantData.as_dictionary(section.get_payload())
		var keys: Array = payload.keys()
		keys.reverse()
		var reordered: Dictionary = {}
		for key: Variant in keys:
			reordered[key] = payload[key]
		var replaced: bool = document.set_section(
			GFSaveSection.new().configure(
				section.get_section_id(),
				section.get_schema_version(),
				reordered,
				section.get_metadata()
			)
		)
		return document if replaced else null


class SlotPayloadMigration extends GFSaveMigrationStep:
	func _init() -> void:
		step_id = &"slot_game_1_to_2"
		schema_id = &"test.save"
		section_id = &"game"
		from_version = 1
		to_version = 2


	func _migrate_section(section: GFSaveSection, _context: Dictionary = {}) -> GFSaveSection:
		var payload_value: Variant = section.get_payload()
		if not payload_value is Dictionary:
			return null
		var payload: Dictionary = GFVariantData.as_dictionary(payload_value)
		payload["hit_points"] = GFVariantData.get_option_int(payload, "hp")
		var _erased: bool = payload.erase("hp")
		return (
			GFSaveSection.new().configure(
				section.get_section_id(),
				section.get_schema_version(),
				payload,
				section.get_metadata()
			)
		)


class StringPayloadMigration extends SlotPayloadMigration:
	func _migrate_section(section: GFSaveSection, _context: Dictionary = {}) -> GFSaveSection:
		var payload: Variant = "hero"
		if section.get_payload() is Dictionary:
			payload = { "hero": 1 }
		return GFSaveSection.new().configure(
			section.get_section_id(),
			section.get_schema_version(),
			payload
		)
