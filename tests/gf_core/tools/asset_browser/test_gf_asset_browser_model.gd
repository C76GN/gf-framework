@tool
extends GutTest

const GF_ASSET_BROWSER_MODEL_SCRIPT = preload("res://addons/gf/tools/asset_browser/gf_asset_browser_model.gd")


class ReentrantSubmitRenderer extends GFThumbnailRenderer:
	var during_submit: Callable
	var returned_task: GFThumbnailRenderTask

	func submit_render_request(request: GFThumbnailRenderRequest) -> GFThumbnailRenderTask:
		returned_task = GFThumbnailRenderTask.new(request, 1)
		during_submit.call()
		return returned_task


class ImmediateFailRenderer extends GFThumbnailRenderer:
	func submit_render_request(request: GFThumbnailRenderRequest) -> GFThumbnailRenderTask:
		var task: GFThumbnailRenderTask = GFThumbnailRenderTask.new(request, 1)
		var _failed: bool = task.fail("intentional_test_failure")
		return task


class PendingRenderer extends GFThumbnailRenderer:
	var submitted_tasks: Array[GFThumbnailRenderTask] = []

	func submit_render_request(request: GFThumbnailRenderRequest) -> GFThumbnailRenderTask:
		var task: GFThumbnailRenderTask = GFThumbnailRenderTask.new(
			request,
			submitted_tasks.size() + 1
		)
		submitted_tasks.append(task)
		return task


class ImmediateSuccessRenderer extends GFThumbnailRenderer:
	func submit_render_request(request: GFThumbnailRenderRequest) -> GFThumbnailRenderTask:
		var task: GFThumbnailRenderTask = GFThumbnailRenderTask.new(request, 1)
		var image: Image = Image.create(
			1,
			1,
			false,
			Image.FORMAT_RGBA8
		)
		var texture: ImageTexture = ImageTexture.create_from_image(image)
		var _succeeded: bool = task.succeed(
			{
				"ok": true,
				"generated_count": 1,
				"cancelled": false,
				"changes": [
					{
						"item_id": 7,
						"old_preview": null,
						"new_preview": texture,
					},
				],
			}
		)
		return task


class CyclicResultRenderer extends GFThumbnailRenderer:
	func submit_render_request(request: GFThumbnailRenderRequest) -> GFThumbnailRenderTask:
		var task: GFThumbnailRenderTask = GFThumbnailRenderTask.new(request, 1)
		var cyclic_result: Dictionary = {}
		cyclic_result["self"] = cyclic_result
		var _succeeded: bool = task.succeed(cyclic_result)
		return task


class OversizedPlanRenderer extends GFThumbnailRenderer:
	func submit_render_request(request: GFThumbnailRenderRequest) -> GFThumbnailRenderTask:
		var task: GFThumbnailRenderTask = GFThumbnailRenderTask.new(request, 1)
		var changes: Array = []
		var _resized: Error = changes.resize(GF_ASSET_BROWSER_MODEL_SCRIPT.MAX_RESULT_COUNT + 1) as Error
		var _succeeded: bool = task.succeed(
			{
				"ok": true,
				"generated_count": changes.size(),
				"cancelled": false,
				"changes": changes,
			}
		)
		return task


func test_catalog_and_query_cancel_callbacks_revoke_old_mutations() -> void:
	for change_catalog: bool in [false, true]:
		for dispose_in_callback: bool in [false, true]:
			var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
			var catalog: GFAssetCatalog = _make_catalog([_make_entry(&"mesh", "Mesh")])
			var _loaded: Dictionary = model.replace_catalog(catalog)
			var renderer: PendingRenderer = PendingRenderer.new()
			var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
			var task: GFThumbnailRenderTask = model.request_preview(
				&"mesh",
				renderer,
				request
			)
			var catalog_revision: int = model.get_catalog_revision()
			var query_generation: int = model.get_query_generation()
			var nested_tasks: Array[GFThumbnailRenderTask] = []
			var _connected: Error = task.completed.connect(
				func(_completed: GFThumbnailRenderTask) -> void:
					if dispose_in_callback:
						model.dispose()
					else:
						nested_tasks.append(
							model.request_preview(
								&"mesh",
								renderer,
								request
							)
						),
				CONNECT_ONE_SHOT
			) as Error
			var report: Dictionary = model.replace_catalog(catalog) if change_catalog else model.set_query("new query")
			assert_false(GFVariantData.get_option_bool(report, "ok"))
			assert_eq(
				model.get_catalog_revision(),
				catalog_revision
			)
			assert_eq(
				model.get_query_generation(),
				query_generation
			)
			if not dispose_in_callback:
				assert_eq(
					nested_tasks.size(),
					1
				)
				assert_same(
					model.get_active_preview_task(),
					nested_tasks[0]
				)
			model.dispose()
			renderer.free()


func test_preview_submission_rechecks_owner_after_renderer_callback() -> void:
	for mutation: String in ["dispose", "query"]:
		var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
		var _catalog_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"alpha", "Alpha")]))
		var renderer: ReentrantSubmitRenderer = ReentrantSubmitRenderer.new()
		add_child_autofree(renderer)
		renderer.during_submit = (
			model.dispose
			if mutation == "dispose"
			else func() -> void:
				var _query_report: Dictionary = model.set_query("changed")
		)
		var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
		var result: GFThumbnailRenderTask = model.request_preview(
			&"alpha",
			renderer,
			request
		)
		assert_null(result, "失效的提交不得返回当前代际任务。")
		assert_null(model.get_active_preview_task())
		assert_true(
			renderer.returned_task.is_cancelled(),
			"尚未认领的过期任务必须取消。"
		)
		model.dispose()


func test_catalog_replacement_is_isolated_and_invalidates_missing_selection() -> void:
	var source_catalog: GFAssetCatalog = _make_catalog(
		[
			_make_entry(
				&"alpha",
				"Alpha",
				{ "license": "CC0" }
			),
		]
	)
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()

	var first_report: Dictionary = model.replace_catalog(source_catalog)
	assert_true(GFVariantData.get_option_bool(first_report, "ok"))
	assert_eq(
		GFVariantData.get_option_int(first_report, "catalog_revision"),
		1
	)
	assert_true(model.select_asset(&"alpha"))

	var source_entry: GFAssetCatalogEntry = source_catalog.get_entry(&"alpha")
	source_entry.title = "Mutated"
	assert_true(source_catalog.set_entry(source_entry))
	var first_page: Dictionary = model.get_page()
	var first_items: Array = GFVariantData.get_option_array(first_page, "items")
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(first_items[0]),
			"title"
		),
		"Alpha",
		"模型必须持有隔离目录快照，不能观察到 provider 后续修改。"
	)

	var replacement_catalog: GFAssetCatalog = _make_catalog([_make_entry(&"beta", "Beta"),])
	var second_report: Dictionary = model.replace_catalog(replacement_catalog)

	assert_true(GFVariantData.get_option_bool(second_report, "ok"))
	assert_eq(
		GFVariantData.get_option_int(second_report, "catalog_revision"),
		2
	)
	assert_eq(
		model.get_selected_asset_id(),
		&"",
		"目录替换后必须清除已经不存在的稳定选择。"
	)


func test_nested_catalog_and_selection_notifications_are_fifo() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _initial_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"alpha", "Alpha"),]))
	assert_true(model.select_asset(&"alpha"))
	var first_catalog_revisions: Array[int] = []
	var second_catalog_revisions: Array[int] = []
	var second_selection_ids: Array[StringName] = []
	var nested_once: Array[bool] = [false]
	var first_catalog_callback: Callable = func(catalog_revision: int, _query_generation: int) -> void:
		first_catalog_revisions.append(catalog_revision)
		if catalog_revision != 2 or nested_once[0]:
			return
		nested_once[0] = true
		var _nested_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"gamma", "Gamma"),]))
		var _selected: bool = model.select_asset(&"gamma")
	var second_catalog_callback: Callable = func(catalog_revision: int, _query_generation: int) -> void:
		second_catalog_revisions.append(catalog_revision)
	var selection_callback: Callable = func(asset_id: StringName) -> void:
		second_selection_ids.append(asset_id)
	var _first_catalog_connected: Error = model.catalog_changed.connect(first_catalog_callback) as Error
	var _second_catalog_connected: Error = model.catalog_changed.connect(second_catalog_callback) as Error
	var _selection_connected: Error = model.selection_changed.connect(selection_callback) as Error

	var outer_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"beta", "Beta"),]))

	assert_true(GFVariantData.get_option_bool(outer_report, "ok"))
	assert_eq(
		first_catalog_revisions,
		[2, 3]
	)
	assert_eq(
		second_catalog_revisions,
		[2, 3],
		"同步嵌套替换不能让后注册监听器先看到新 revision、再看到旧 revision。"
	)
	assert_eq(
		second_selection_ids,
		[&"", &"gamma"],
		"目录清空选择与嵌套新选择必须按提交顺序各发布一次。"
	)
	assert_eq(
		model.get_selected_asset_id(),
		&"gamma"
	)
	model.catalog_changed.disconnect(first_catalog_callback)
	model.catalog_changed.disconnect(second_catalog_callback)
	model.selection_changed.disconnect(selection_callback)
	model.dispose()


func test_nested_query_notifications_are_fifo() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var first_generations: Array[int] = []
	var second_generations: Array[int] = []
	var nested_once: Array[bool] = [false]
	var first_callback: Callable = func(query_generation: int) -> void:
		first_generations.append(query_generation)
		if not nested_once[0]:
			nested_once[0] = true
			var _nested_report: Dictionary = model.set_query("nested")
	var second_callback: Callable = func(query_generation: int) -> void:
		second_generations.append(query_generation)
	var _first_connected: Error = model.query_changed.connect(first_callback) as Error
	var _second_connected: Error = model.query_changed.connect(second_callback) as Error

	var outer_report: Dictionary = model.set_query("outer")

	assert_true(GFVariantData.get_option_bool(outer_report, "ok"))
	assert_eq(
		first_generations,
		[1, 2]
	)
	assert_eq(
		second_generations,
		[1, 2],
		"同步嵌套查询不能使后注册监听器逆序观察 generation。"
	)
	model.query_changed.disconnect(first_callback)
	model.query_changed.disconnect(second_callback)
	model.dispose()


func test_nested_selection_aba_notifications_preserve_commit_order() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"alpha", "Alpha"), _make_entry(&"beta", "Beta"),]))
	assert_true(model.select_asset(&"alpha"))
	var second_selection_ids: Array[StringName] = []
	var nested_once: Array[bool] = [false]
	var first_callback: Callable = func(asset_id: StringName) -> void:
		if asset_id != &"beta" or nested_once[0]:
			return
		nested_once[0] = true
		var _selected_alpha: bool = model.select_asset(&"alpha")
		var _selected_beta: bool = model.select_asset(&"beta")
	var second_callback: Callable = func(asset_id: StringName) -> void:
		second_selection_ids.append(asset_id)
	var _first_connected: Error = model.selection_changed.connect(first_callback) as Error
	var _second_connected: Error = model.selection_changed.connect(second_callback) as Error

	assert_true(model.select_asset(&"beta"))

	assert_eq(
		second_selection_ids,
		[
			&"beta",
			&"alpha",
			&"beta",
		],
		"ABA 重入必须逐次发布提交时的稳定选择，不能从 live state 重读或倒序。"
	)
	assert_eq(
		model.get_selected_asset_id(),
		&"beta"
	)
	model.selection_changed.disconnect(first_callback)
	model.selection_changed.disconnect(second_callback)
	model.dispose()


func test_dispose_discards_notifications_committed_but_not_yet_dispatched() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _initial_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"alpha", "Alpha"),]))
	assert_true(model.select_asset(&"alpha"))
	var selection_ids: Array[StringName] = []
	var catalog_callback: Callable = func(_catalog_revision: int, _query_generation: int) -> void:
		model.dispose()
	var selection_callback: Callable = func(asset_id: StringName) -> void:
		selection_ids.append(asset_id)
	var _catalog_connected: Error = model.catalog_changed.connect(catalog_callback) as Error
	var _selection_connected: Error = model.selection_changed.connect(selection_callback) as Error

	var replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"beta", "Beta"),]))

	assert_true(GFVariantData.get_option_bool(replace_report, "ok"))
	assert_true(
		selection_ids.is_empty(),
		"dispose 后不能继续发布同一提交批次的尾随选择通知。"
	)
	assert_false(
		model.select_asset(&"beta"),
		"dispose 必须保持写入口终态关闭。"
	)
	model.catalog_changed.disconnect(catalog_callback)
	model.selection_changed.disconnect(selection_callback)


func test_nested_preview_resolution_notifications_are_fifo() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: ImmediateFailRenderer = ImmediateFailRenderer.new()
	var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
	var second_generations: Array[int] = []
	var nested_once: Array[bool] = [false]
	var first_callback: Callable = func(_report: Dictionary) -> void:
		if nested_once[0]:
			return
		nested_once[0] = true
		var _nested_task: GFThumbnailRenderTask = model.request_preview(
			&"mesh",
			renderer,
			request
		)
	var second_callback: Callable = func(report: Dictionary) -> void:
		assert_true(
			report.is_read_only(),
			"预览通知必须发布提交时冻结的报告 payload。"
		)
		second_generations.append(GFVariantData.get_option_int(report, "preview_generation"))
	var _first_connected: Error = model.preview_resolved.connect(first_callback) as Error
	var _second_connected: Error = model.preview_resolved.connect(second_callback) as Error

	var first_task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		request
	)

	assert_not_null(first_task)
	assert_true(first_task.is_finished())
	assert_eq(
		second_generations,
		[1, 2],
		"同步完成的嵌套预览必须按代际提交顺序发布，不能穿透当前信号分发。"
	)
	model.preview_resolved.disconnect(first_callback)
	model.preview_resolved.disconnect(second_callback)
	model.dispose()
	renderer.free()


func test_preview_resolution_recursively_freezes_nested_result() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: ImmediateSuccessRenderer = ImmediateSuccessRenderer.new()
	var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_library_preview_plan(MeshLibrary.new())
	var second_listener_label: Array[String] = []
	var first_callback: Callable = func(report: Dictionary) -> void:
		var result: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(report, "result"))
		var changes: Array = GFVariantData.as_array(GFVariantData.get_option_value(result, "changes"))
		var first_change: Dictionary = GFVariantData.as_dictionary(changes[0])
		if not result.is_read_only():
			result["generated_count"] = 99
		if not changes.is_read_only():
			changes[0] = { "item_id": 99 }
		if not first_change.is_read_only():
			first_change["item_id"] = 99
	var second_callback: Callable = func(report: Dictionary) -> void:
		var result: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(report, "result"))
		var changes: Array = GFVariantData.as_array(GFVariantData.get_option_value(result, "changes"))
		var first_change: Dictionary = GFVariantData.as_dictionary(changes[0])
		assert_true(
			result.is_read_only(),
			"预览 result Dictionary 必须冻结。"
		)
		assert_true(
			changes.is_read_only(),
			"预览 result 的嵌套 Array 必须冻结。"
		)
		assert_true(
			first_change.is_read_only(),
			"预览 result 的叶级 Dictionary 必须冻结。"
		)
		second_listener_label.append(str(GFVariantData.get_option_int(first_change, "item_id")))
	var _first_connected: Error = model.preview_resolved.connect(first_callback) as Error
	var _second_connected: Error = model.preview_resolved.connect(second_callback) as Error

	var task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		request
	)

	assert_not_null(task)
	assert_true(task.is_succeeded())
	assert_eq(
		second_listener_label,
		["7"],
		"先注册 listener 不能改写后续 listener 观察到的 nested result。"
	)
	model.preview_resolved.disconnect(first_callback)
	model.preview_resolved.disconnect(second_callback)
	model.dispose()
	renderer.free()


func test_preview_resolution_rejects_cyclic_custom_result() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: CyclicResultRenderer = CyclicResultRenderer.new()
	var reports: Array[Dictionary] = []
	var callback: Callable = func(report: Dictionary) -> void:
		reports.append(report)
	var _connected: Error = model.preview_resolved.connect(callback) as Error

	var task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		GFThumbnailRenderRequest.for_mesh_library_preview_plan(MeshLibrary.new())
	)

	assert_true(task.is_succeeded())
	assert_eq(
		reports.size(),
		1
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			reports[0],
			"state"
		),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_string(
			reports[0],
			"error"
		),
		"invalid_preview_plan"
	)
	assert_true(
		GFVariantData.get_option_value(
			reports[0],
			"result"
		) == null
	)
	model.preview_resolved.disconnect(callback)
	model.dispose()
	renderer.free()


func test_preview_resolution_rejects_oversized_preview_plan() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: OversizedPlanRenderer = OversizedPlanRenderer.new()
	var reports: Array[Dictionary] = []
	var callback: Callable = func(report: Dictionary) -> void:
		reports.append(report)
	var _connected: Error = model.preview_resolved.connect(callback) as Error

	var task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		GFThumbnailRenderRequest.for_mesh_library_preview_plan(MeshLibrary.new())
	)

	assert_true(task.is_succeeded())
	assert_eq(
		reports.size(),
		1
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			reports[0],
			"state"
		),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_string(
			reports[0],
			"error"
		),
		"preview_plan_change_limit_exceeded"
	)
	assert_true(
		GFVariantData.get_option_value(
			reports[0],
			"result"
		) == null
	)
	model.preview_resolved.disconnect(callback)
	model.dispose()
	renderer.free()


func test_terminal_preview_task_does_not_keep_a_completion_connection() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: ImmediateFailRenderer = ImmediateFailRenderer.new()
	var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())

	var task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		request
	)

	assert_not_null(task)
	assert_true(task.is_finished())
	assert_true(
		task.completed.get_connections().is_empty(),
		"终态任务不能遗留只会持有陈旧预览代际的 completion 连接。"
	)
	model.dispose()
	renderer.free()


func test_query_generation_and_page_size_are_bounded() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var catalog: GFAssetCatalog = _make_catalog(
		[
			_make_entry(&"alpha", "Alpha"),
			_make_entry(
				&"beta",
				"Beta",
				{ "license": "CC-BY" }
			),
			_make_entry(&"gamma", "Gamma"),
		]
	)
	var _replace_report: Dictionary = model.replace_catalog(catalog)

	var query_report: Dictionary = model.set_query("Beta")
	var query_generation: int = GFVariantData.get_option_int(query_report, "query_generation")
	var page: Dictionary = model.get_page(1, 10_000)
	var items: Array = GFVariantData.get_option_array(page, "items")
	var item: Dictionary = GFVariantData.as_dictionary(items[0])
	var metadata: Dictionary = GFVariantData.get_option_dictionary(item, "metadata")

	assert_true(GFVariantData.get_option_bool(query_report, "ok"))
	assert_eq(
		query_generation,
		2,
		"目录替换和查询变化必须分别推进查询 generation。"
	)
	assert_eq(
		GFVariantData.get_option_int(page, "page_size"),
		GF_ASSET_BROWSER_MODEL_SCRIPT.MAX_PAGE_SIZE,
		"调用方不能绕过模型的分页上限。"
	)
	assert_eq(
		GFVariantData.get_option_int(page, "total_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_string(item, "asset_id"),
		"beta"
	)
	assert_eq(
		GFVariantData.get_option_string(metadata, "license"),
		"CC-BY",
		"通用来源元数据必须原样保留。"
	)

	var oversized_query: String = "x".repeat(GF_ASSET_BROWSER_MODEL_SCRIPT.MAX_QUERY_LENGTH + 1)
	var rejected_report: Dictionary = model.set_query(oversized_query)
	assert_false(GFVariantData.get_option_bool(rejected_report, "ok"))
	assert_eq(
		GFVariantData.get_option_string(rejected_report, "error"),
		"query_too_long"
	)
	assert_eq(
		GFVariantData.get_option_int(rejected_report, "query_generation"),
		query_generation,
		"被拒绝的查询不能使已发布页面代际失效。"
	)


func test_preview_requests_cancel_superseded_thumbnail_tasks() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: GFThumbnailRenderer = GFThumbnailRenderer.new()
	var first_request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
	var second_request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(SphereMesh.new())

	var first_task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		first_request
	)
	var first_generation: int = model.get_preview_generation()
	var second_task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		second_request
	)

	assert_not_null(first_task)
	assert_not_null(second_task)
	assert_true(
		first_task.is_cancelled(),
		"新代际预览必须取消旧的等待任务。"
	)
	assert_eq(
		model.get_preview_generation(),
		first_generation + 1
	)
	assert_true(model.get_active_preview_task() == second_task)
	assert_true(model.cancel_preview(&"test_cancel"))
	assert_true(second_task.is_cancelled())
	assert_null(
		model.get_active_preview_task(),
		"终态任务不能继续被模型持有。"
	)
	assert_true(
		second_task.completed.get_connections().is_empty(),
		"一次性 completion 连接必须随异步任务终态自动释放。"
	)
	renderer.free()


func test_preview_cancel_reentry_preserves_the_newest_request_and_only_publishes_it() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _catalog_report: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"mesh", "Mesh"),]))
	var renderer: PendingRenderer = PendingRenderer.new()
	var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
	var first_task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		request
	)
	assert_not_null(first_task)
	if first_task == null:
		model.dispose()
		renderer.free()
		return
	var nested_tasks: Array[GFThumbnailRenderTask] = []
	var published_generations: Array[int] = []
	var publish_callback: Callable = func(report: Dictionary) -> void:
		published_generations.append(GFVariantData.get_option_int(report, "preview_generation"))
	var publish_error: Error = model.preview_resolved.connect(publish_callback) as Error
	assert_eq(publish_error, OK)
	var nested_callback: Callable = func(_completed_task: GFThumbnailRenderTask) -> void:
		nested_tasks.append(
			model.request_preview(
				&"mesh",
				renderer,
				request
			)
		)
	var nested_error: Error = first_task.completed.connect(
		nested_callback,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	assert_eq(nested_error, OK)

	var superseded_outer_task: GFThumbnailRenderTask = model.request_preview(
		&"mesh",
		renderer,
		request
	)
	assert_null(superseded_outer_task, "取消 A 的回调提交 C 后，外层 B 已过期，不得提交或取代 C。")
	assert_true(first_task.is_cancelled())
	assert_eq(
		renderer.submitted_tasks.size(),
		2,
		"仅 A、C 应到达 renderer。"
	)
	assert_eq(
		nested_tasks.size(),
		1
	)
	assert_true(
		published_generations.is_empty(),
		"A 的取消通知没有当前代际的发布资格。"
	)
	if nested_tasks.size() == 1 and nested_tasks[0] != null:
		var current_task: GFThumbnailRenderTask = nested_tasks[0]
		assert_true(model.get_active_preview_task() == current_task)
		var current_generation: int = model.get_preview_generation()
		var preview: Image = Image.create(
			1,
			1,
			false,
			Image.FORMAT_RGBA8
		)
		assert_false(
			first_task.succeed(preview),
			"真实终态任务不能被晚到成功重新开启。"
		)
		assert_true(current_task.succeed(preview))
		assert_eq(
			published_generations,
			[current_generation]
		)
		assert_null(model.get_active_preview_task())
		assert_true(current_task.completed.get_connections().is_empty())
	model.preview_resolved.disconnect(publish_callback)
	model.dispose()
	renderer.free()


func test_catalog_replacement_rejects_cyclic_metadata_without_mutating_state() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var initial_metadata: Dictionary = {
		"provenance": "internal-library",
		"license": "CC-BY-4.0",
		"hash": "sha256:stable",
	}
	var _initial_report: Dictionary = model.replace_catalog(
		_make_catalog(
			[
				_make_entry(
					&"stable",
					"Stable",
					initial_metadata
				),
			]
		)
	)
	assert_true(model.select_asset(&"stable"))
	var initial_revision: int = model.get_catalog_revision()
	var initial_generation: int = model.get_query_generation()
	var renderer: GFThumbnailRenderer = GFThumbnailRenderer.new()
	var active_task: GFThumbnailRenderTask = model.request_preview(
		&"stable",
		renderer,
		GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
	)
	var cyclic_metadata: Dictionary = {}
	cyclic_metadata["self"] = cyclic_metadata
	var hostile_entry: GFAssetCatalogEntry = GFAssetCatalogEntry.new()
	hostile_entry.asset_id = &"hostile"
	hostile_entry.title = "Hostile"
	hostile_entry.metadata = cyclic_metadata
	var hostile_catalog: GFAssetCatalog = GFAssetCatalog.new()
	hostile_catalog.entries.append(hostile_entry)

	var report: Dictionary = model.replace_catalog(hostile_catalog)

	assert_false(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_string(report, "error"),
		"catalog_metadata_cycle"
	)
	assert_eq(
		model.get_catalog_revision(),
		initial_revision
	)
	assert_eq(
		model.get_query_generation(),
		initial_generation
	)
	assert_eq(
		model.get_selected_asset_id(),
		&"stable"
	)
	assert_true(model.get_active_preview_task() == active_task)
	assert_false(
		active_task.is_cancelled(),
		"拒绝的目录不能取消仍属于旧快照的预览任务。"
	)
	_assert_first_page_metadata_equals(model, initial_metadata)
	var _cancelled: bool = model.cancel_preview(&"test_cleanup")
	renderer.free()


func test_catalog_replacement_rejects_invalid_last_entry_atomically() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _initial_report: Dictionary = model.replace_catalog(
		_make_catalog(
			[
				_make_entry(
					&"stable",
					"Stable",
					{ "license": "MIT" }
				),
			]
		)
	)
	assert_true(model.select_asset(&"stable"))
	var initial_revision: int = model.get_catalog_revision()
	var initial_generation: int = model.get_query_generation()
	var renderer: GFThumbnailRenderer = GFThumbnailRenderer.new()
	var active_task: GFThumbnailRenderTask = model.request_preview(
		&"stable",
		renderer,
		GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
	)
	var invalid_catalog: GFAssetCatalog = GFAssetCatalog.new()
	for index: int in range(256):
		var asset_id: StringName = StringName("candidate_%03d" % index)
		invalid_catalog.entries.append(
			_make_entry(
				asset_id,
				"Candidate %03d" % index
			)
		)
	invalid_catalog.entries.append(_make_entry(&"candidate_000", "Duplicate Last"))

	var report: Dictionary = model.replace_catalog(invalid_catalog)

	assert_false(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_string(report, "error"),
		"duplicate_catalog_asset_id"
	)
	assert_eq(
		model.get_catalog_revision(),
		initial_revision
	)
	assert_eq(
		model.get_query_generation(),
		initial_generation
	)
	assert_eq(
		model.get_selected_asset_id(),
		&"stable"
	)
	assert_true(model.get_active_preview_task() == active_task)
	assert_false(active_task.is_cancelled())
	var page: Dictionary = model.get_page()
	assert_eq(
		GFVariantData.get_option_int(page, "total_count"),
		1
	)
	var items: Array = GFVariantData.get_option_array(page, "items")
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(items[0]),
			"asset_id"
		),
		"stable"
	)
	var _cancelled: bool = model.cancel_preview(&"test_cleanup")
	renderer.free()


func test_large_catalog_replacement_builds_one_complete_index() -> void:
	var catalog: GFAssetCatalog = GFAssetCatalog.new()
	const ENTRY_COUNT: int = 2048
	for index: int in range(ENTRY_COUNT):
		var asset_id: StringName = StringName("asset_%04d" % index)
		catalog.entries.append(
			_make_entry(
				asset_id,
				"Asset %04d" % index
			)
		)
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()

	var report: Dictionary = model.replace_catalog(catalog)
	var last_page: Dictionary = model.get_page(21, 100)
	var items: Array = GFVariantData.get_option_array(last_page, "items")

	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_int(report, "asset_count"),
		ENTRY_COUNT
	)
	assert_eq(
		GFVariantData.get_option_int(last_page, "total_count"),
		ENTRY_COUNT
	)
	assert_eq(
		GFVariantData.get_option_int(last_page, "page_count"),
		21
	)
	assert_eq(
		items.size(),
		48
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(items[0]),
			"asset_id"
		),
		"asset_2000"
	)


func test_catalog_replacement_rejects_oversized_metadata_without_truncating_attribution() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var initial_metadata: Dictionary = {
		"provenance": "curated-source",
		"license": "MIT",
		"hash": "sha256:unchanged",
	}
	var _initial_report: Dictionary = model.replace_catalog(
		_make_catalog(
			[
				_make_entry(
					&"stable",
					"Stable",
					initial_metadata
				),
			]
		)
	)
	var initial_revision: int = model.get_catalog_revision()
	var initial_generation: int = model.get_query_generation()
	var oversized_entry: GFAssetCatalogEntry = GFAssetCatalogEntry.new()
	oversized_entry.asset_id = &"oversized"
	oversized_entry.metadata = {
		"provenance": "x".repeat(1_000_000),
		"license": "MIT",
		"hash": "sha256:hostile",
	}
	var oversized_catalog: GFAssetCatalog = GFAssetCatalog.new()
	oversized_catalog.entries.append(oversized_entry)

	var report: Dictionary = model.replace_catalog(oversized_catalog)

	assert_false(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_string(report, "error"),
		"catalog_metadata_text_limit_exceeded"
	)
	assert_eq(
		model.get_catalog_revision(),
		initial_revision
	)
	assert_eq(
		model.get_query_generation(),
		initial_generation
	)
	_assert_first_page_metadata_equals(model, initial_metadata)


func test_query_filters_fail_closed_and_dispose_is_terminal_for_writes() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var catalog: GFAssetCatalog = _make_catalog([_make_entry(&"stable", "Stable")])
	var _replace_report: Dictionary = model.replace_catalog(catalog)
	var initial_generation: int = model.get_query_generation()

	var whitespace_report: Dictionary = model.set_query(
		"",
		PackedStringArray([" "])
	)
	var padded_report: Dictionary = model.set_query(
		"",
		PackedStringArray([" stable "])
	)
	assert_false(GFVariantData.get_option_bool(whitespace_report, "ok"))
	assert_false(GFVariantData.get_option_bool(padded_report, "ok"))
	assert_eq(
		model.get_query_generation(),
		initial_generation
	)

	model.dispose()
	var disposed_catalog_report: Dictionary = model.replace_catalog(catalog)
	var disposed_query_report: Dictionary = model.set_query("Stable")
	assert_eq(
		GFVariantData.get_option_string(disposed_catalog_report, "error"),
		"disposed"
	)
	assert_eq(
		GFVariantData.get_option_string(disposed_query_report, "error"),
		"disposed"
	)
	assert_false(model.select_asset(&"stable"))
	var renderer: GFThumbnailRenderer = GFThumbnailRenderer.new()
	var request: GFThumbnailRenderRequest = GFThumbnailRenderRequest.for_mesh_texture(BoxMesh.new())
	assert_null(
		model.request_preview(
			&"stable",
			renderer,
			request
		)
	)
	renderer.free()


func test_incremental_pages_match_sync_results_and_respect_item_budget() -> void:
	const PAGE_QUERY_SCRIPT = preload("res://addons/gf/tools/asset_browser/gf_asset_browser_page_query.gd")
	var catalog: GFAssetCatalog = GFAssetCatalog.new()
	for index: int in range(120):
		catalog.entries.append(
			_make_entry(
				StringName("asset_%03d" % index),
				"Hero %02d"
				% [index % 7],
				{
					"nested": { "group": index % 3 },
				}
			)
		)
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replace: Dictionary = model.replace_catalog(catalog)
	for query: String in [
		"",
		"hero",
		"hero 03",
		"unmatchablequartz",
	]:
		for filter_ids: PackedStringArray in [
			PackedStringArray(),
			PackedStringArray(
				[
					"asset_002",
					"missing",
					"asset_101",
				]
			),
		]:
			var _query: Dictionary = model.set_query(query, filter_ids)
			var task_value: RefCounted = model.create_page_query(2, 13)
			assert_true(task_value is PAGE_QUERY_SCRIPT)
			if not task_value is PAGE_QUERY_SCRIPT:
				continue
			var task: PAGE_QUERY_SCRIPT = task_value
			var steps: int = 0
			while not task.step(7, 1000) and steps < 10000:
				assert_lte(
					GFVariantData.get_option_int(
						task.get_progress(),
						"last_step_items"
					),
					7
				)
				steps += 1
				await get_tree().process_frame
			assert_lt(steps, 10000)
			assert_eq(
				task.take_result(),
				model.get_page(2, 13)
			)
			assert_eq(
				task.take_result(),
				{},
				"结果所有权只能交还一次。"
			)
			task.join_worker()
	model.dispose()


## 同一搜索文字切换排序预设会撤销旧任务，新任务分页与同步目录保持相同顺序。
func test_rank_preset_changes_query_generation_and_page_order() -> void:
	const PAGE_QUERY_SCRIPT = preload("res://addons/gf/tools/asset_browser/gf_asset_browser_page_query.gd")
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var catalog: GFAssetCatalog = _make_catalog(
		[
			_make_entry(&"ui", "UI Audio"),
			_make_entry(&"background", "Background Audio"),
			_make_entry(&"deep", "Deep Underwater Environment Audio"),
			_make_entry(&"miss", "A missing sprite"),
		]
	)
	var _replace: Dictionary = model.replace_catalog(catalog)
	var _exact: Dictionary = model.set_query("audio")
	assert_eq(
		GFVariantData.get_option_packed_string_array(
			model.get_page(1, 2),
			"asset_ids"
		),
		PackedStringArray(["ui", "background"])
	)
	var old_task: RefCounted = model.create_page_query(1, 2)
	assert_true(old_task is PAGE_QUERY_SCRIPT)
	if not old_task is PAGE_QUERY_SCRIPT:
		model.dispose()
		return
	var stale: PAGE_QUERY_SCRIPT = old_task
	var _started: bool = stale.step(1, 1)
	var options: Dictionary = { "band_width": GFTextSearchScorer.NAME_BROWSE_BAND_WIDTH }
	var change: Dictionary = model.set_query(
		"audio",
		PackedStringArray(),
		options
	)
	assert_true(GFVariantData.get_option_bool(change, "changed"))
	assert_true(stale.step())
	assert_eq(
		stale.take_result(),
		{}
	)
	stale.join_worker()
	var expected: Dictionary = model.get_page(1, 2)
	assert_eq(
		GFVariantData.get_option_packed_string_array(expected, "asset_ids"),
		PackedStringArray(["background", "ui"])
	)
	var current_task: RefCounted = model.create_page_query(1, 2)
	assert_true(current_task is PAGE_QUERY_SCRIPT)
	if current_task is PAGE_QUERY_SCRIPT:
		var current: PAGE_QUERY_SCRIPT = current_task
		while not current.step():
			await get_tree().process_frame
		assert_eq(
			current.take_result(),
			expected
		)
		current.join_worker()
	options["include_unmatched"] = true
	var _with_unmatched: Dictionary = model.set_query(
		"audio",
		PackedStringArray(),
		options
	)
	var last_page: Dictionary = model.get_page(2, 2)
	assert_eq(
		GFVariantData.get_option_packed_string_array(last_page, "asset_ids"),
		PackedStringArray(["deep", "miss"])
	)
	var tail_task: RefCounted = model.create_page_query(2, 2)
	assert_true(tail_task is PAGE_QUERY_SCRIPT)
	if tail_task is PAGE_QUERY_SCRIPT:
		var tail: PAGE_QUERY_SCRIPT = tail_task
		while not tail.step():
			await get_tree().process_frame
		assert_eq(
			tail.take_result(),
			last_page
		)
		tail.join_worker()
	options["band_width"] = 25.0
	var width_change: Dictionary = model.set_query(
		"audio",
		PackedStringArray(),
		options
	)
	assert_true(GFVariantData.get_option_bool(width_change, "changed"))
	assert_eq(
		GFVariantData.get_option_packed_string_array(
			model.get_page(1, 2),
			"asset_ids"
		),
		PackedStringArray(["ui", "background"])
	)
	model.dispose()


func test_incremental_queries_cancel_on_generation_disposal_and_explicit_cancel() -> void:
	const PAGE_QUERY_SCRIPT = preload("res://addons/gf/tools/asset_browser/gf_asset_browser_page_query.gd")
	for mutation: String in [
		"query",
		"catalog",
		"dispose",
		"cancel",
		"finished_query",
	]:
		var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
		var catalog: GFAssetCatalog = _make_catalog([_make_entry(&"hero", "Hero")])
		var _replace: Dictionary = model.replace_catalog(catalog)
		var task_value: RefCounted = model.create_page_query()
		assert_true(task_value is PAGE_QUERY_SCRIPT)
		if not task_value is PAGE_QUERY_SCRIPT:
			continue
		var task: PAGE_QUERY_SCRIPT = task_value
		var _stepped: bool = task.step(1, 1)
		if mutation == "finished_query":
			while not task.step():
				pass
		match mutation:
			"query", "finished_query":
				var _query: Dictionary = model.set_query("changed")
			"catalog":
				var _replacement: Dictionary = model.replace_catalog(catalog)
			"dispose":
				model.dispose()
			"cancel":
				task.cancel()
		assert_true(task.step())
		assert_eq(
			task.take_result(),
			{}
		)
		model.dispose()


func test_active_query_workers_cancel_during_scoring_sorting_and_owner_revocation() -> void:
	const PAGE_QUERY_SCRIPT = preload("res://addons/gf/tools/asset_browser/gf_asset_browser_page_query.gd")
	var catalog: GFAssetCatalog = GFAssetCatalog.new()
	for index: int in range(2048):
		catalog.entries.append(
			_make_entry(
				StringName("asset_%04d" % index),
				"Hero %02d"
				% [index % 7]
			)
		)
	for mutation: String in [
		"cancel",
		"query",
		"dispose",
		"join_sort",
	]:
		var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
		var _replace: Dictionary = model.replace_catalog(catalog)
		var _query: Dictionary = model.set_query("hero")
		var task_value: RefCounted = model.create_page_query()
		assert_true(task_value is PAGE_QUERY_SCRIPT)
		if not task_value is PAGE_QUERY_SCRIPT:
			continue
		var task: PAGE_QUERY_SCRIPT = task_value
		var deadline: int = Time.get_ticks_msec() + 15000
		var expected_phase: StringName = &"sort" if mutation == "join_sort" else &"score"
		while (
			GFVariantData.get_option_string_name(
				task.get_progress(),
				"worker_phase"
			) != expected_phase
			and Time.get_ticks_msec() < deadline
		):
			var _done: bool = task.step(256, 2000)
			await get_tree().process_frame
		assert_eq(
			GFVariantData.get_option_string_name(
				task.get_progress(),
				"worker_phase"
			),
			expected_phase
		)
		assert_true(task.has_worker())
		match mutation:
			"query":
				var _changed: Dictionary = model.set_query("latest")
				assert_true(task.step())
			"dispose":
				model.dispose()
				assert_true(task.step())
			"join_sort":
				task.join_worker()
			_:
				task.cancel()
		assert_eq(
			task.take_result(),
			{},
			"取消必须立即撤销发布，即使线程尚在退出。"
		)
		while not task.reap_worker() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		assert_false(
			task.has_worker(),
			"每个任务必须完成线程回收。"
		)
		assert_eq(
			task.take_result(),
			{}
		)
		task.join_worker()
		model.dispose()


func test_replacement_reads_current_entries_even_when_source_lookup_is_clean() -> void:
	var source_catalog: GFAssetCatalog = _make_catalog([_make_entry(&"hero", "Old")])
	assert_eq(
		source_catalog.get_entry(&"hero").title,
		"Old"
	)
	source_catalog.entries[0].title = "Current"
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var report: Dictionary = model.replace_catalog(source_catalog)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	var items: Array = GFVariantData.get_option_array(
		model.get_page(),
		"items"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(items[0]),
			"title"
		),
		"Current"
	)
	source_catalog.entries[0].title = "Later"
	items = GFVariantData.get_option_array(
		model.get_page(),
		"items"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(items[0]),
			"title"
		),
		"Current"
	)
	model.dispose()


func test_empty_search_pages_keep_items_empty() -> void:
	var model: GF_ASSET_BROWSER_MODEL_SCRIPT = GF_ASSET_BROWSER_MODEL_SCRIPT.new()
	var _replacement: Dictionary = model.replace_catalog(_make_catalog([_make_entry(&"hero", "Hero")]))
	var _text_query: Dictionary = model.set_query("unmatchablequartz")
	assert_eq(
		GFVariantData.get_option_int(
			model.get_page(),
			"total_count"
		),
		0
	)
	assert_eq(
		GFVariantData.get_option_array(
			model.get_page(),
			"items"
		).size(),
		0
	)
	var _id_query: Dictionary = model.set_query(
		"",
		PackedStringArray(["missing"])
	)
	assert_eq(
		GFVariantData.get_option_int(
			model.get_page(),
			"total_count"
		),
		0
	)
	assert_eq(
		GFVariantData.get_option_array(
			model.get_page(),
			"items"
		).size(),
		0
	)
	model.dispose()


func _make_catalog(entries: Array[GFAssetCatalogEntry]) -> GFAssetCatalog:
	var catalog: GFAssetCatalog = GFAssetCatalog.new()
	for entry: GFAssetCatalogEntry in entries:
		assert_true(catalog.set_entry(entry))
	return catalog


func _make_entry(
	asset_id: StringName,
	title: String,
	metadata: Dictionary = {}
) -> GFAssetCatalogEntry:
	return (
		GFAssetCatalogEntry.new().configure(
			asset_id,
			"",
			{ "title": title, "metadata": metadata, }
		)
	)


func _assert_first_page_metadata_equals(model: GF_ASSET_BROWSER_MODEL_SCRIPT, expected: Dictionary) -> void:
	var items: Array = GFVariantData.get_option_array(
		model.get_page(),
		"items"
	)
	assert_eq(
		items.size(),
		1
	)
	var item: Dictionary = GFVariantData.as_dictionary(items[0])
	assert_eq(
		GFVariantData.get_option_dictionary(item, "metadata"),
		expected
	)


func test_image_import_previews_rejects_stale_and_undoes_one_batch() -> void:
	var model: GFAssetBrowserModel = GFAssetBrowserModel.new()
	var session: GFEditorCommandSession = GFEditorCommandSession.new()
	var paths: PackedStringArray = PackedStringArray(["res://addons/gut/images/red.png"])
	var item: Label = Label.new()
	add_child_autofree(item)
	var edits: Array[Dictionary] = [
		{
			"target": item,
			"property_name": &"text",
			"new_value": "preview",
		},
		{
			"target": item,
			"property_name": &"visible",
			"new_value": false,
		},
	]
	var preview: Dictionary = model.preview_image_import(
		paths,
		edits,
		2
	)
	var prepared: bool = preview.ok
	assert_true(prepared)
	assert_eq(item.text, "")
	var ticket: String = preview.ticket
	var stale_revision: bool = model.commit_image_import(
		ticket,
		3,
		session
	).ok
	assert_false(stale_revision)
	preview = model.preview_image_import(
		paths,
		edits,
		3
	)
	item.text = "other"
	ticket = preview.ticket
	var stale_value: bool = model.commit_image_import(
		ticket,
		3,
		session
	).ok
	assert_false(stale_value)
	preview = model.preview_image_import(
		paths,
		edits,
		3
	)
	ticket = preview.ticket
	var committed: bool = model.commit_image_import(
		ticket,
		3,
		session
	).ok
	assert_true(committed)
	var reused: bool = model.commit_image_import(
		ticket,
		3,
		session
	).ok
	assert_false(reused)
	assert_false(item.visible)
	assert_eq(item.text, "preview")
	var reverted: bool = session.revert_last().ok
	assert_true(reverted)
	assert_eq(item.text, "other")
	assert_true(item.visible)
	model.dispose()


func test_discarded_import_releases_the_old_batch_without_applying_it() -> void:
	var model: GFAssetBrowserModel = GFAssetBrowserModel.new()
	var session: GFEditorCommandSession = GFEditorCommandSession.new()
	var paths: PackedStringArray = PackedStringArray(["res://addons/gut/images/red.png"])
	var item: Label = Label.new()
	add_child_autofree(item)
	var edits: Array[Dictionary] = [
		{
			"target": item,
			"property_name": &"text",
			"new_value": "renamed",
		},
	]
	var planned: Dictionary = model.preview_image_import(
		paths,
		edits,
		1
	)
	var prepared: bool = planned.ok
	assert_true(prepared)
	model.discard_image_import()
	var ticket: String = planned.ticket
	var cancelled: bool = model.commit_image_import(
		ticket,
		1,
		session
	).ok
	assert_false(cancelled)
	assert_eq(item.text, "")
	assert_eq(
		session.get_history_count(),
		0
	)
	var preview: GFAssetImportPreview = GFAssetImportPreview.new()
	planned = preview.prepare(
		paths,
		edits,
		1
	)
	var images: Dictionary = planned.images
	var entries: Array = planned.entries
	images.clear()
	entries.clear()
	ticket = planned.ticket
	var committed: bool = preview.commit(
		ticket,
		1,
		session
	).ok
	assert_true(committed)
	assert_eq(item.text, "renamed")
	var reverted: bool = session.revert_last().ok
	assert_true(reverted)
	assert_eq(item.text, "")
	model.dispose()


func test_image_import_refuses_source_replacement_between_preview_and_commit() -> void:
	var model: GFAssetBrowserModel = GFAssetBrowserModel.new()
	var session: GFEditorCommandSession = GFEditorCommandSession.new()
	var path: String = "user://gf_preview_%d.png" % Time.get_ticks_usec()
	var image: Image = Image.create_empty(
		4,
		4,
		false,
		Image.FORMAT_RGB8
	)
	image.fill(Color.RED)
	assert_eq(
		image.save_png(path),
		OK
	)
	var item: Label = Label.new()
	add_child_autofree(item)
	var edits: Array[Dictionary] = [
		{
			"target": item,
			"property_name": &"text",
			"new_value": path,
		},
	]
	var report: Dictionary = model.preview_image_import(
		PackedStringArray([path]),
		edits,
		1
	)
	var prepared: bool = report.ok
	assert_true(prepared)
	image.fill(Color.BLUE)
	assert_eq(
		image.save_png(path),
		OK
	)
	var ticket: String = report.ticket
	var committed: bool = model.commit_image_import(
		ticket,
		1,
		session
	).ok
	assert_false(committed)
	assert_eq(item.text, "")
	assert_eq(
		session.get_history_count(),
		0
	)
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
		OK
	)
	model.dispose()


class ImportTarget extends RefCounted:
	var reads: int = 0
	var cancel_at: int = 0
	var cancel: Callable
	var writes: int = 0
	var text: String = "old":
		get:
			reads += 1
			if reads == cancel_at and writes == 0:
				cancel.call()
			return text
		set(value):
			writes += 1
			text = value


func test_import_cancellation_during_commit_preflight_prevents_writes_and_history() -> void:
	var paths: PackedStringArray = PackedStringArray(["res://addons/gut/images/red.png"])
	for external: bool in [false, true]:
		for cancel_at: int in [
			1,
			2,
			3,
			0,
		]:
			var model: GFAssetBrowserModel = GFAssetBrowserModel.new()
			var session: GFEditorCommandSession = GFEditorCommandSession.new()
			var context: GFEditorToolContext = GFEditorToolContext.new() if external else null
			var manager: UndoRecorder = UndoRecorder.new()
			if external:
				context.undo_manager = manager
			var target: ImportTarget = ImportTarget.new()
			var edits: Array[Dictionary] = [
				{
					"target": target,
					"property_name": &"text",
					"new_value": "imported",
				},
			]
			var planned: Dictionary = model.preview_image_import(
				paths,
				edits,
				1
			)
			var prepared: bool = planned.ok
			var ticket: String = planned.ticket
			assert_true(prepared)
			target.reads = 0
			target.cancel_at = cancel_at
			target.cancel = model.dispose if cancel_at == 2 else model.discard_image_import
			var result: Dictionary = model.commit_image_import(
				ticket,
				1,
				session,
				context
			)
			var committed: bool = result.ok
			if cancel_at != 0:
				var status: StringName = result.status
				assert_eq(status, &"stale_preview")
				assert_false(committed)
				assert_eq(target.writes, 0)
				assert_eq(target.text, "old")
				assert_eq(
					session.get_history_count(),
					0
				)
				assert_eq(manager.actions, 0)
			else:
				assert_true(committed)
				assert_eq(target.writes, 1)
				assert_eq(target.text, "imported")
				assert_eq(
					session.get_history_count(),
					0 if external else 1
				)
				if external:
					assert_eq(manager.actions, 1)
					model.dispose()
					assert_true(manager.history.undo())
					assert_eq(target.text, "old")
					assert_true(manager.history.redo())
					assert_eq(target.text, "imported")
			target.cancel = Callable()
			manager.history.free()


class UndoRecorder extends RefCounted:
	var actions: int = 0
	var history: UndoRedo = UndoRedo.new()

	func create_action(label: String) -> void:
		actions += 1
		history.create_action(label)


	func add_do_method(target: Object, method: String) -> void:
		history.add_do_method(Callable(target, method))
		history.add_do_reference(target)


	func add_undo_method(target: Object, method: String) -> void:
		history.add_undo_method(Callable(target, method))


	func commit_action(immediate: bool) -> void:
		history.commit_action(immediate)


class IndexedImportTarget extends RefCounted:
	var reads: int = 0
	var writes: int = 0
	var cancel_at: int = 0
	var cancel: Callable
	var vector: Vector2 = Vector2(1, 2):
		get:
			reads += 1
			if reads == cancel_at and writes == 0:
				cancel.call()
			return vector
		set(value):
			writes += 1
			vector = value
	var data: Dictionary = {}
	var child: IndexedChild = IndexedChild.new()


class IndexedChild extends Resource:
	var bounds: Rect2 = Rect2(
		1,
		2,
		3,
		4
	)


class MutableImportTarget extends RefCounted:
	var items: Array = ["old"]:
		set(value):
			if value.has("imported"):
				value.append("setter-added")
			items = value
	var metadata: Dictionary = {
		"key": ["old"],
	}:
		set(value):
			var items_to_store: Array = value.key
			if items_to_store.has("imported"):
				items_to_store.append("setter-added")
			metadata = value


func test_import_indexed_cancellation_at_last_read_never_writes_or_registers() -> void:
	var paths: PackedStringArray = PackedStringArray(["res://addons/gut/images/red.png"])
	for external: bool in [false, true]:
		for cancel_at: int in range(8):
			var preview: GFAssetImportPreview = GFAssetImportPreview.new()
			var session: GFEditorCommandSession = GFEditorCommandSession.new()
			var context: GFEditorToolContext = GFEditorToolContext.new() if external else null
			var manager: UndoRecorder = UndoRecorder.new()
			if external:
				context.undo_manager = manager
			var target: IndexedImportTarget = IndexedImportTarget.new()
			var edits: Array[Dictionary] = [
				{
					"target": target,
					"property_path": "vector:x",
					"new_value": 20.0,
				},
			]
			var plan: Dictionary = preview.prepare(
				paths,
				edits,
				1
			)
			var prepared: bool = plan.ok
			var ticket: String = plan.ticket
			assert_true(prepared)
			target.reads = 0
			target.cancel_at = cancel_at
			target.cancel = preview.discard
			var result: Dictionary = preview.commit(
				ticket,
				1,
				session,
				context
			)
			var committed: bool = result.ok
			if cancel_at > 0:
				var status: StringName = result.status
				assert_eq(status, &"stale_preview")
				assert_false(committed)
				assert_eq(target.writes, 0)
				assert_eq(
					target.vector,
					Vector2(1, 2)
				)
				assert_eq(
					session.get_history_count(),
					0
				)
				assert_eq(manager.actions, 0)
			else:
				assert_true(committed)
				assert_eq(
					target.vector,
					Vector2(20, 2)
				)
				assert_eq(target.writes, 1)
				assert_eq(
					manager.actions,
					1 if external else 0
				)
				if external:
					assert_true(manager.history.undo())
					assert_true(manager.history.redo())
					assert_eq(
						target.vector,
						Vector2(20, 2)
					)
			manager.history.free()


func test_import_nested_paths_keep_sibling_values_and_reference_identity() -> void:
	var target: IndexedImportTarget = IndexedImportTarget.new()
	var child: IndexedChild = target.child
	var shared: Dictionary = { "child": child }
	target.data = shared
	var session: GFEditorCommandSession = GFEditorCommandSession.new()
	var command: GFEditorPropertyBatchCommand = GFEditorPropertyBatchCommand.new().configure(
		[
			{
				"target": target,
				"property_name": &"vector",
				"new_value": Vector2(1, 2),
			},
			{
				"target": target,
				"property_path": ":data:child:bounds:position:x",
				"new_value": 22.0,
			},
			{
				"target": target,
				"property_path": "data:child:bounds:size:y",
				"new_value": 44.0,
			},
		]
	)
	var report: Dictionary = command.validate()
	var ready_to_commit: bool = report.ok
	assert_true(ready_to_commit)
	var entries: Array = report.entries
	var committed: bool = session.commit_property_preview(command, entries).ok
	assert_true(committed)
	assert_true(is_same(target.data, shared))
	var stored_child: IndexedChild = target.data.child
	assert_same(stored_child, child)
	assert_eq(
		child.bounds,
		Rect2(
			22,
			2,
			3,
			44
		)
	)
	var reverted: bool = session.revert_last().ok
	assert_true(reverted)
	assert_eq(
		child.bounds,
		Rect2(
			1,
			2,
			3,
			4
		)
	)


func test_import_mutating_setters_cannot_change_the_expected_snapshot() -> void:
	for field: StringName in [&"items", &"metadata"]:
		for route: String in [
			"ordinary",
			"session",
			"asset",
			"external",
		]:
			var target: MutableImportTarget = MutableImportTarget.new()
			var original: Variant
			var requested: Variant
			if field == &"items":
				original = target.items.duplicate(true)
				requested = ["imported"]
			else:
				original = target.metadata.duplicate(true)
				requested = {
					"key": ["imported"],
				}
			var edits: Array[Dictionary] = [
				{
					"target": target,
					"property_name": field,
					"new_value": requested,
				},
			]
			var session: GFEditorCommandSession = GFEditorCommandSession.new()
			var command: GFEditorPropertyBatchCommand = GFEditorPropertyBatchCommand.new().configure(edits)
			var before: Dictionary = command.validate()
			var result: Dictionary
			if route == "ordinary":
				result = session.commit_command(command)
			elif route == "asset":
				var preview: GFAssetImportPreview = GFAssetImportPreview.new()
				var paths: PackedStringArray = PackedStringArray(["res://addons/gut/images/red.png"])
				var plan: Dictionary = preview.prepare(
					paths,
					edits,
					1
				)
				var ticket: String = plan.ticket
				result = preview.commit(
					ticket,
					1,
					session
				)
			else:
				var manager: UndoRecorder = UndoRecorder.new()
				var context: GFEditorToolContext = GFEditorToolContext.new() if route == "external" else null
				if context != null:
					context.undo_manager = manager
				var entries: Array = before.entries
				result = session.commit_property_preview(
					command,
					entries,
					context
				)
				assert_eq(manager.actions, 0)
				manager.history.free()
			var committed: bool = result.ok
			assert_false(committed)
			assert_true(
				GFVariantData.values_equal(
					target.get(field),
					original
				)
			)
			assert_eq(
				session.get_history_count(),
				0
			)
			assert_true(
				GFVariantData.values_equal(
					before.entries[0].new_value,
					requested
				)
			)
			if route != "asset":
				var report: Dictionary = command.get_transaction_report()
				var successful: bool = report.ok
				var rolled_back: bool = report.rolled_back
				var issues: Array = report.issues
				assert_false(successful)
				assert_true(rolled_back)
				assert_false(issues.is_empty())
				if not issues.is_empty():
					var issue_kind: StringName = issues[0].kind
					assert_eq(issue_kind, &"final_state_mismatch")
