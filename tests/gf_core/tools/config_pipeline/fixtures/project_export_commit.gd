@tool
extends GFConfigPipelineCommitStage


const Observer = preload("project_export_observer.gd")
static var obstruct_destination: String:
	get:
		return Observer.obstruct_destination
	set(value):
		Observer.obstruct_destination = value

static var fail_next_cleanup: bool:
	get:
		return Observer.fail_next_cleanup
	set(value):
		Observer.fail_next_cleanup = value

static var last_completion_pid: int:
	get:
		return Observer.last_completion_pid
	set(value):
		Observer.last_completion_pid = value
var folder: String = ""


func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "project_commit"
	descriptor["configuration_key"] = str(fail_next_cleanup)
	return descriptor


func begin(paths: PackedStringArray, options: Dictionary = {}) -> Dictionary:
	folder = paths[0].get_base_dir()
	var snapshot: Dictionary = super.begin(paths, options)
	if GFVariantData.get_option_bool(snapshot, "ok") and not obstruct_destination.is_empty():
		var path: String = obstruct_destination
		obstruct_destination = ""
		if path in paths and DirAccess.rename_absolute(
			path,
			path + ".held"
		) == OK:
			var _obstructed: Error = DirAccess.make_dir_absolute(path)
	return snapshot


func complete(transaction: Dictionary) -> Dictionary:
	last_completion_pid = OS.get_process_id()
	if not fail_next_cleanup:
		return super.complete(transaction)
	fail_next_cleanup = false
	var dir: DirAccess = DirAccess.open(folder)
	dir.include_hidden = true
	var held: Dictionary = {}
	for leaf: String in dir.get_files():
		if leaf.begins_with(".gf-artifact-backup-"):
			var backup: String = folder.path_join(leaf)
			if DirAccess.rename_absolute(
				backup,
				backup + ".held"
			) == OK:
				var _created: Error = DirAccess.make_dir_absolute(backup)
				held[backup] = backup + ".held"
	var report: Dictionary = super.complete(transaction)
	for backup: String in held:
		var _removed: Error = DirAccess.remove_absolute(backup)
		var _restored: Error = DirAccess.rename_absolute(
			GFVariantData.get_option_string(held, backup),
			backup
		)
	return report
