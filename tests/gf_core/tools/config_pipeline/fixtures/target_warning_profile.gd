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
		for row: Dictionary in database.get_table_resource(&"items").records:
			if GFVariantData.get_option_string(row, "name").length() > 6:
				reporter.add_issue(
					report,
					"error" if blocked else "warning",
					"author_name" if consumer == null else "consumer_name",
					&"items",
					row.id,
					&"name",
					"Name exceeds six characters"
				)
		reporter.finalize_report(report)
		if not GFVariantData.get_option_bool(report, "ok"):
			result.success = false
			result.error = "name_budget_exceeded"
		return result
