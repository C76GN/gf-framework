# 验证通用摘要目录的投影边界、发布和取消。
extends GutTest


signal resume_source
const FILE: String = "user://gf_catalog_summary_fixture.json"
var _keys: Array[String] = []
var _revisions: Dictionary[String, String] = {}
var _documents: Dictionary[String, Variant] = {}
var _reads: Array[String] = []
var _partial: bool = false
var _enumeration_error: Error = OK
var _pause_read: bool = false
var _pause_list: bool = false
var _stale_add_accepted: bool = false


func after_each() -> void:
	if FileAccess.file_exists(FILE):
		var _removed: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func test_memory_projection_cache_uses_the_read_revision_and_copies_payloads() -> void:
	_keys.assign(
		[
			"history: April",
			"bad",
			"no revision",
		]
	)
	_revisions = {
		"history: April": "1",
		"bad": "1",
		"no revision": "1",
	}
	var bytes: PackedByteArray = "win".to_utf8_buffer()
	_documents = {
		"history: April": { "summary": bytes, "revision": "2" },
		"bad": ERR_FILE_CORRUPT,
		"no revision": { "summary": PackedByteArray() },
	}
	var catalog: GFSummaryCatalog = GFSummaryCatalog.create(
		_enumerate,
		_read,
		3,
		3
	)
	var initial_status: String = catalog.get_snapshot().status
	assert_eq(initial_status, "unavailable")
	var first: Dictionary = await catalog.refresh()
	var first_status: String = first.status
	assert_eq(first_status, "complete")
	var first_bytes: int = first.summary_bytes
	assert_eq(first_bytes, 3)
	assert_eq(
		[first.rows[1].status, first.rows[1].error],
		["unreadable", ERR_FILE_CORRUPT]
	)
	var exported: PackedByteArray = first.rows[0].summary
	exported[0] = 0
	bytes[1] = 0
	var retained: PackedByteArray = catalog.get_snapshot().rows[0].summary
	assert_eq(
		retained.get_string_from_utf8(),
		"win"
	)
	_reads.clear()
	var second: Dictionary = await catalog.refresh()
	var checked_status: String = second.rows[0].status
	assert_eq(checked_status, "checked")
	assert_eq(_reads, _keys)
	_revisions["history: April"] = "2"
	_reads.clear()
	var third: Dictionary = await catalog.refresh()
	var cached_status: String = third.rows[0].status
	assert_eq(cached_status, "cached")
	assert_eq(
		_reads,
		["bad", "no revision"]
	)


func test_limits_failed_enumeration_and_empty_success_have_distinct_publication() -> void:
	_keys.assign(["first"])
	_documents = {
		"first": {
			"summary": PackedByteArray([1]),
		},
		"second": {
			"summary": PackedByteArray([2, 3]),
		},
	}
	var catalog: GFSummaryCatalog = GFSummaryCatalog.create(
		_enumerate,
		_read,
		2,
		2
	)
	var full: Dictionary = await catalog.refresh()
	var full_status: String = full.status
	assert_eq(full_status, "complete")
	_keys.append("second")
	var short_bytes: Dictionary = await catalog.refresh()
	assert_eq(
		[
			short_bytes.status,
			_row_count(short_bytes),
			short_bytes.summary_bytes,
		],
		[
			"incomplete",
			1,
			1,
		]
	)
	assert_eq(
		catalog.get_snapshot(),
		full
	)
	_documents["second"] = { "summary": PackedByteArray() }
	_keys.append("third")
	var short_rows: Dictionary = await catalog.refresh()
	assert_eq(
		[short_rows.status, _row_count(short_rows)],
		["incomplete", 2]
	)
	assert_eq(
		catalog.get_snapshot(),
		full
	)
	_keys.clear()
	_partial = true
	var partial: Dictionary = await catalog.refresh()
	assert_eq(
		[partial.status, _row_count(partial)],
		["incomplete", 0]
	)
	_partial = false
	_enumeration_error = ERR_CANT_OPEN
	var failed: Dictionary = await catalog.refresh()
	assert_eq(
		[failed.status, failed.error],
		["failed", ERR_CANT_OPEN]
	)
	assert_eq(
		catalog.get_snapshot(),
		full
	)
	_enumeration_error = OK
	for invalid_keys: Array in [
		[""],
		["same", "same"],
	]:
		_keys.assign(invalid_keys)
		var invalid: Dictionary = await catalog.refresh()
		assert_eq(
			[invalid.status, invalid.error],
			["failed", ERR_INVALID_DATA]
		)
		assert_eq(
			catalog.get_snapshot(),
			full
		)
	_keys.clear()
	var empty: Dictionary = await catalog.refresh()
	assert_eq(
		[empty.status, _row_count(empty)],
		["complete", 0]
	)
	assert_eq(
		catalog.get_snapshot(),
		empty
	)


func test_suspended_enumeration_and_reads_cannot_publish_after_supersession() -> void:
	_keys.assign(["old"])
	_documents = {
		"old": {
			"summary": PackedByteArray([1]),
		},
		"new": {
			"summary": PackedByteArray([2]),
		},
	}
	var catalog: GFSummaryCatalog = GFSummaryCatalog.create(_enumerate, _read)
	for pause_enumeration: bool in [true, false]:
		_keys.assign(["old"])
		_pause_list = pause_enumeration
		_pause_read = not pause_enumeration
		var old_result: Dictionary = {}
		_capture.call(catalog, old_result)
		assert_true(old_result.is_empty())
		_keys.assign(["new"])
		var fresh: Dictionary = await catalog.refresh()
		var fresh_key: String = fresh.rows[0].key
		assert_eq(fresh_key, "new")
		resume_source.emit()
		var old_status: String = old_result.status
		assert_eq(old_status, "cancelled")
		assert_false(_stale_add_accepted)
		assert_eq(
			catalog.get_snapshot(),
			fresh
		)
	_pause_read = true
	var cancelled: Dictionary = {}
	_capture.call(catalog, cancelled)
	assert_true(catalog.cancel_refresh())
	assert_false(catalog.cancel_refresh())
	resume_source.emit()
	var cancelled_status: String = cancelled.status
	assert_eq(cancelled_status, "cancelled")


func test_plain_file_browser_reads_existing_documents_without_sidecar_metadata() -> void:
	var file: FileAccess = FileAccess.open(FILE, FileAccess.WRITE)
	assert_true(file.store_string('{"title":"Round 7","turns":[1,2]}'))
	file.close()
	var list_files: Callable = func(listing: GFSummaryCatalogListing) -> Error:
		if FileAccess.file_exists(FILE):
			var _added: bool = listing.add("replay:final")
		return OK
	var read_title: Callable = func(key: String, remaining: int) -> Variant:
		assert_eq(key, "replay:final")
		var doc: Dictionary = GFJsonDocumentReader.read_file(FILE, GFJsonDocumentReader.Root.OBJECT)
		if not doc.ok:
			return ERR_FILE_CORRUPT
		var title: String = doc.data.title
		var bytes: PackedByteArray = title.to_utf8_buffer()
		if bytes.size() > remaining:
			return null
		return { "summary": bytes }
	var catalog: GFSummaryCatalog = GFSummaryCatalog.create(list_files, read_title)
	var result: Dictionary = await catalog.refresh()
	var payload: PackedByteArray = result.rows[0].summary
	assert_eq(
		payload.get_string_from_utf8(),
		"Round 7"
	)
	var file_key: String = result.rows[0].key
	assert_eq(file_key, "replay:final")


func _row_count(result: Dictionary) -> int:
	var rows: Array[Dictionary] = result.rows
	return rows.size()


func _capture(catalog: GFSummaryCatalog, output: Dictionary) -> void:
	var result: Dictionary = await catalog.refresh()
	output.merge(result)


func _enumerate(listing: GFSummaryCatalogListing) -> Error:
	if _pause_list:
		_pause_list = false
		await resume_source
		_stale_add_accepted = listing.add("stale")
		return OK
	for key: String in _keys:
		var revision: String = _revisions.get(key, "")
		if not listing.add(key, revision):
			break
	if _partial:
		listing.mark_incomplete()
	return _enumeration_error


func _read(key: String, _remaining: int) -> Variant:
	_reads.append(key)
	if _pause_read:
		_pause_read = false
		await resume_source
	return _documents.get(key, ERR_DOES_NOT_EXIST)
