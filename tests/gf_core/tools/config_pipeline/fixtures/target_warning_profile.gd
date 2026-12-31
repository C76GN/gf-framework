@tool
extends GFConfigPipelineProfile


@export var reject_server: bool = false


func create_pipeline() -> GFConfigPipeline:
	var stage: NameBudget = NameBudget.new()
	stage.reject_server = reject_server
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		stage
	)


class NameBudget extends GFConfigPipelineTargetStage:
	var reject_server: bool = false

	func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.materialize_database(compilation_ir, options)
		if not GFVariantData.get_option_bool(result, "success"):
			return result
		var consumer: GFConfigPipelineConsumerTarget = options.get("consumer_target")
		var database: GFConfigDatabaseResource = result.database
		var reporter: GFConfigValidationReport = GFConfigValidationReport.new()
		var report: Dictionary = result.report
		var blocked: bool = (
			consumer != null
			and consumer.target_id == &"server"
			and reject_server
		)
		var rows: Array[Dictionary] = database.get_table_resource(&"items").records
		var read: GFConfigIRReadResult = compilation_ir.get_table(&"items").get_source_map()
		if not read.success:
			return { "success": false, "error": read.error }
		var source_map: Dictionary = read.value
		for index: int in rows.size():
			var row: Dictionary = rows[index]
			if GFVariantData.get_option_string(row, "name").length() > 6:
				var location: Dictionary = { "source": compilation_ir.get_table(&"items").get_source_path() }
				var row_locations: Array = GFVariantData.get_option_array(source_map, "row_locations")
				if index < row_locations.size():
					var fields: Dictionary = GFVariantData.get_option_dictionary(
						GFVariantData.as_dictionary(row_locations[index]),
						"fields"
					)
					location.merge(
						GFVariantData.get_option_dictionary(fields, "name"),
						true
					)
				reporter.add_issue(
					report,
					"error" if blocked else "warning",
					"author_name" if consumer == null else "consumer_name",
					&"items",
					row.id,
					&"name",
					GFDiagnosticMessage.create(
						"test.name_budget",
						"Name exceeds %d characters",
						[6]
					),
					location
				)
		reporter.finalize_report(report)
		if not GFVariantData.get_option_bool(report, "ok"):
			result.success = false
			result.error = "name_budget_exceeded"
		return result
