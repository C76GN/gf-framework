# 仅由 run_editor_smoke.py 在独立工程中运行，验证读取输入和提交之间的编译器复核。
extends SceneTree

const HELPER: String = "res://addons/gf/kernel/core/gf_file_operations.gd"


class DriftReader extends GFConfigPipelineReaderStage:
	var change_helper: bool = false
	var changed: bool = false

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/verify_commit_dependency_drift.gd"
		descriptor["implementation_variant"] = "drift_reader"
		descriptor["configuration_key"] = str(change_helper)
		return descriptor


	func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
		var report: Dictionary = super.read_source(source, options)
		if (
			change_helper
			and not changed
			and GFVariantData.get_option_bool(report, "success")
		):
			var file: FileAccess = FileAccess.open(HELPER, FileAccess.READ_WRITE)
			if file != null:
				file.seek_end()
				changed = file.store_string("\n# Controlled compiler drift in the private copy.\n")
				file.close()
		return report


func _initialize() -> void:
	var private_root: String = OS.get_environment("GF_CONFIG_SMOKE_PROJECT").replace("\\", "/").simplify_path()
	if private_root.is_empty() or private_root != ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/"):
		quit(1)
		return
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	var _author_dir: Error = DirAccess.make_dir_recursive_absolute("user://author")
	source.source_path = "user://author/drift.csv"
	var csv: FileAccess = FileAccess.open(source.source_path, FileAccess.WRITE)
	if csv == null or not csv.store_string("id,name\n1,Potion\n"):
		quit(1)
		return
	csv.close()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"commit_drift"
	profile.database_id = &"main"
	profile.sources = [source]
	var reader: DriftReader = DriftReader.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([DriftReader]).configure_stages(reader)
	var digest: String = FileAccess.get_sha256(HELPER)
	profile.output_path = "user://gf-output/control.tres"
	var control: Dictionary = pipeline.export_profile(profile)
	if (
		digest.is_empty()
		or not GFVariantData.get_option_bool(control, "success")
		or not FileAccess.file_exists(profile.output_path)
	):
		print("Export control failed ", control)
		quit(1)
		return

	profile.output_path = "user://gf-output/drift.tres"
	reader.change_helper = true
	var result: Dictionary = pipeline.export_profile(profile)
	var error: String = GFVariantData.get_option_string(result, "error")
	var written: bool = FileAccess.file_exists(profile.output_path)
	# 直接核对受控文件，原 Reader 只提供配置，不承接执行实例的局部状态。
	var current: String = FileAccess.get_sha256(HELPER)
	var changed: bool = not current.is_empty() and current != digest
	print(
		"Commit dependency changed=",
		changed,
		" error=",
		error,
		" written=",
		written
	)
	if (
		not changed
		or reader.changed
		or GFVariantData.get_option_bool(result, "success")
		or error != "compiler_changed_during_export"
		or written
	):
		quit(1)
		return
	print("GF_CONFIG_COMMIT_DRIFT_OK")
	quit(0)
