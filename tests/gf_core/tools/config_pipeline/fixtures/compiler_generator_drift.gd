@tool
extends GFConfigPipelineCommitStage


const HOST: String = """extends GFConfigAccessGenerator

func get_artifact_marker(_path: String) -> String:
	return "# @generated_by gf.tool.config_pipeline v1"

class Inner extends GFConfigAccessGenerator:
	func get_artifact_marker(_path: String) -> String:
		return "# @generated_by gf.tool.config_pipeline v1"
"""

const CHILD: String = """extends "%s"%s
%s

func get_stage_descriptor() -> Dictionary:
	return {
		"implementation_path": "%s",
		"implementation_variant": "client",
		"implementation_version": 1,
		"configuration_key": "",
		"required_implementation_dependencies": %s,
	}
"""

var host_path: String = ""


func begin(paths: PackedStringArray, options: Dictionary = {}) -> Dictionary:
	var transaction: Dictionary = super.begin(paths, options)
	if GFVariantData.get_option_bool(transaction, "ok"):
		var file: FileAccess = FileAccess.open(host_path, FileAccess.WRITE)
		var _written: bool = file.store_string(HOST.replace("v1", "v2"))
		file.close()
	return transaction
