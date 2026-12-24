## GFConsoleUtility: 运行时开发者控制台。
##
## 提供命令注册、解析与执行能力，并在初始化时构建覆盖全屏的调试 GUI。
## 默认通过快捷键呼出，同时会消费 `GFLogUtility` 的日志信号进行彩色输出。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFConsoleUtility
extends GFUtility


# --- 枚举 ---

## 控制台命令风险等级。
## [br]
## @api public
enum CommandTier {
	## 只读观察类命令。
	OBSERVE,
	## 修改调试输入、过滤器或临时可视化状态的命令。
	INPUT,
	## 会改变运行时状态的控制类命令。
	CONTROL,
	## 删档、跳关、重连等高风险命令。
	DANGER,
}


# --- 常量 ---

## DANGER 命令的确认参数。
## [br]
## @api public
const DANGER_CONFIRMATION_ARGUMENT: String = "--confirm"

## 内置 help 命令的用法文本。
## [br]
## @api private
## [br]
const _HELP_USAGE: String = "help"

## 内置 clear 命令的用法文本。
## [br]
## @api private
## [br]
const _CLEAR_USAGE: String = "clear"

## 内置 scene.tree 命令的用法文本。
## [br]
## @api private
## [br]
const _SCENE_TREE_USAGE: String = "scene.tree [max_depth=3] [max_nodes=80] [root_path=.]"

## 内置 scene.node 命令的用法文本。
## [br]
## @api private
## [br]
const _SCENE_NODE_USAGE: String = "scene.node [path=.]"

## 内置场景命令限制参数可解析的最大有符号整数文本。
## [br]
## @api private
## [br]
const _MAX_LIMIT_DIGITS: String = "9223372036854775807"


# --- 公共变量 ---

## 呼出或隐藏控制台的快捷键；默认为 `KEY_F1`。
## [br]
## @api public
var toggle_key: Key = KEY_F1

## 控制台最多保留的输出行数，避免高频日志无限增长。
## [br]
## @api public
var max_output_lines: int = 1000:
	set(value):
		max_output_lines = maxi(value, 1)
		if is_instance_valid(_console_gui):
			_console_gui.max_output_lines = max_output_lines

## 控制台最多保留的历史命令数量。
## [br]
## @api public
var max_history_size: int = 100:
	set(value):
		max_history_size = maxi(value, 1)
		if is_instance_valid(_console_gui):
			_console_gui.max_history_size = max_history_size

## 控制台背景透明度，范围 0 到 1。
## [br]
## @api public
var background_alpha: float = 0.85:
	set(value):
		background_alpha = clampf(
			value,
			0.0,
			1.0
		)
		if is_instance_valid(_console_gui):
			_console_gui.background_alpha = background_alpha

## 是否使用可拖拽、可缩放的窗口模式。默认 false 保持全屏覆盖。
## [br]
## @api public
var windowed: bool = false:
	set(value):
		windowed = value
		if is_instance_valid(_console_gui):
			_console_gui.windowed = windowed

## 窗口模式初始尺寸相对视口比例。
## [br]
## @api public
var initial_window_size_ratio: Vector2 = Vector2(0.72, 0.55):
	set(value):
		initial_window_size_ratio = Vector2(
			clampf(
				value.x,
				0.2,
				1.0
			),
			clampf(
				value.y,
				0.2,
				1.0
			)
		)
		if is_instance_valid(_console_gui):
			_console_gui.initial_window_size_ratio = initial_window_size_ratio

## 窗口模式最小尺寸。
## [br]
## @api public
var minimum_window_size: Vector2 = Vector2(360.0, 220.0):
	set(value):
		minimum_window_size = Vector2(
			maxf(value.x, 120.0),
			maxf(value.y, 80.0)
		)
		if is_instance_valid(_console_gui):
			_console_gui.minimum_window_size = minimum_window_size

## 是否把控制台放在较高 CanvasLayer 层级。
## [br]
## @api public
var keep_topmost: bool = true:
	set(value):
		keep_topmost = value
		if is_instance_valid(_console_gui):
			_console_gui.keep_topmost = keep_topmost

## 按 Tab 找不到命令前缀时，是否显示最多八个模糊候选。模糊候选不会改写输入或执行命令。
## [br]
## @api public
## [br]
## @since unreleased
var fuzzy_completion_enabled: bool = false:
	set(value):
		fuzzy_completion_enabled = value
		if is_instance_valid(_console_gui):
			_console_gui.fuzzy_completion_enabled = value

## 是否只在 debug 构建中创建控制台 GUI。发布构建需要显式关闭此项才会创建控制台。
## [br]
## @api public
var debug_only: bool = true

## 允许执行的最高命令风险等级。
## [br]
## @api public
var max_command_tier: CommandTier = CommandTier.CONTROL

## 执行 DANGER 命令时是否要求传入 `--confirm` 参数。
## [br]
## @api public
var require_danger_confirmation: bool = true


# --- 私有变量 ---

# 已注册命令表。
## 以规范化命令名为键保存命令回调及其所有者记录。
## [br]
## @api private
## [br]
var _commands: Dictionary = {}

# 下一次命令注册使用的内部所有权标识。
## 分配给下一次命令登记的生命周期 ID。
## [br]
## @api private
## [br]
var _next_registration_id: int = 1

# 内置命令注册句柄。
## 保留内置命令的生命周期订阅，以便 utility 释放时撤销登记。
## [br]
## @api private
## [br]
var _builtin_command_subscriptions: Array[GFLifetimeSubscription] = []

# 控制台 GUI 实例。
## 当前创建的开发者控制台 GUI。
## [br]
## @api private
## [br]
var _console_gui: _GFConsoleGUI

# 当前已连接的日志工具。
## 当前已连接日志信号的 GFLogUtility 实例。
## [br]
## @api private
## [br]
var _connected_log_util: GFLogUtility = null


# --- GF 生命周期方法 ---

## 初始化控制台命令表和运行时 GUI。
## [br]
## @api public
func init() -> void:
	dispose()
	if debug_only and not OS.is_debug_build():
		return

	_remember_builtin_command(
		register_command(
			self,
			"help",
			_cmd_help,
			"显示所有可用指令。用法：%s" % _HELP_USAGE
		)
	)
	_remember_builtin_command(
		register_command(
			self,
			"clear",
			_cmd_clear,
			"清空控制台输出。用法：%s" % _CLEAR_USAGE
		)
	)
	_remember_builtin_command(
		register_command(
			self,
			"scene.tree",
			_cmd_scene_tree,
			"输出只读场景树摘要。用法：%s" % _SCENE_TREE_USAGE,
			{ "tier": CommandTier.OBSERVE, }
		)
	)
	_remember_builtin_command(
		register_command(
			self,
			"scene.node",
			_cmd_scene_node,
			"查看节点的只读摘要。用法：%s" % _SCENE_NODE_USAGE,
			{ "tier": CommandTier.OBSERVE, }
		)
	)

	_console_gui = _GFConsoleGUI.new()
	_console_gui.name = "GFConsoleOverlay"
	_console_gui.fuzzy_completion_enabled = fuzzy_completion_enabled
	_console_gui.toggle_key = toggle_key
	_console_gui.max_output_lines = max_output_lines
	_console_gui.max_history_size = max_history_size
	_console_gui.background_alpha = background_alpha
	_console_gui.windowed = windowed
	_console_gui.initial_window_size_ratio = initial_window_size_ratio
	_console_gui.minimum_window_size = minimum_window_size
	_console_gui.keep_topmost = keep_topmost
	_console_gui.command_name_provider = Callable(self, "get_command_names")
	_console_gui.command_argument_provider = Callable(self, "suggest_command_arguments")
	_connect_signal(_console_gui.command_submitted, _on_command_submitted)

	var tree: SceneTree = _get_main_scene_tree()
	if tree != null:
		_attach_overlay.call_deferred(_console_gui)


## 连接日志工具信号。
## [br]
## @api public
func ready() -> void:
	var log_util: GFLogUtility = _get_log_utility()
	if log_util == null or not log_util.has_signal("log_emitted"):
		return

	if _connected_log_util != null and _connected_log_util != log_util:
		if _connected_log_util.log_emitted.is_connected(_on_log_emitted):
			_connected_log_util.log_emitted.disconnect(_on_log_emitted)

	if not log_util.log_emitted.is_connected(_on_log_emitted):
		_connect_signal(log_util.log_emitted, _on_log_emitted)

	_connected_log_util = log_util


## 释放 GUI 并断开日志信号。
## [br]
## @api public
func dispose() -> void:
	if _connected_log_util != null and _connected_log_util.log_emitted.is_connected(_on_log_emitted):
		_connected_log_util.log_emitted.disconnect(_on_log_emitted)

	_connected_log_util = null

	if is_instance_valid(_console_gui):
		_console_gui.name = "RetiredConsoleOverlay_%d" % _console_gui.get_instance_id()
		_console_gui.visible = false
		_console_gui.set_process_input(false)
		_console_gui.command_name_provider = Callable()
		_console_gui.command_argument_provider = Callable()
		if _console_gui.command_submitted.is_connected(_on_command_submitted):
			_console_gui.command_submitted.disconnect(_on_command_submitted)
		if not _console_gui.is_queued_for_deletion():
			_console_gui.queue_free()

	_console_gui = null
	for subscription: GFLifetimeSubscription in _builtin_command_subscriptions:
		var _cancelled: bool = subscription.cancel()
	_builtin_command_subscriptions.clear()
	_commands.clear()


# --- 公共方法 ---

## 注册控制台命令。
## [br]
## @api public
## [br]
## @since 3.0.0
## [br]
## @param owner: 命令生命周期 owner。
## [br]
## @param cmd_name: 指令名称。
## [br]
## @param callback: 指令回调，签名为 `func(args: PackedStringArray) -> void`。
## [br]
## @param description: 指令说明文本。
## [br]
## @param metadata: 项目自定义元数据。
## [br]
## @return owner-bound 注册句柄；注册失败时返回 inactive token。
## [br]
## @schema metadata: Dictionary，支持 tier 等项目自定义命令元数据。
func register_command(
	owner: Object,
	cmd_name: String,
	callback: Callable,
	description: String,
	metadata: Dictionary = {}
) -> GFLifetimeSubscription:
	var normalized_name: String = cmd_name.strip_edges()
	if not _can_register_command_name(
		owner,
		normalized_name,
		callback
	):
		return GFLifetimeSubscription.new()
	if not _command_metadata_has_valid_tier(metadata, normalized_name):
		return GFLifetimeSubscription.new()

	var registration_id: int = _take_registration_id()
	_register_command_entry(
		owner,
		normalized_name,
		callback,
		description,
		metadata,
		registration_id
	)
	return GFLifetimeSubscription.new(
		owner,
		_cancel_registration.bind(registration_id),
		"GFConsoleUtility:%s" % normalized_name
	)


## 注册资源化控制台命令。
## [br]
## @api public
## [br]
## @since 3.0.0
## [br]
## @param owner: 命令生命周期 owner。
## [br]
## @param definition: 命令资源定义。
## [br]
## @param callback: 指令回调，签名为 `func(args: PackedStringArray) -> void`。
## [br]
## @return owner-bound 注册句柄；注册失败时返回 inactive token。
func register_command_definition(
	owner: Object,
	definition: GFConsoleCommandDefinition,
	callback: Callable
) -> GFLifetimeSubscription:
	if (
		owner == null
		or definition == null
		or not callback.is_valid()
	):
		return GFLifetimeSubscription.new()
	var command_names: PackedStringArray = definition.get_all_names()
	for command_name: String in command_names:
		if not _can_register_command_name(
			owner,
			command_name.strip_edges(),
			callback
		):
			return GFLifetimeSubscription.new()
	if not _command_metadata_has_valid_tier(
		definition.metadata,
		definition.command_name.strip_edges()
	):
		return GFLifetimeSubscription.new()

	var registration_id: int = _take_registration_id()
	for cmd_name: String in command_names:
		var metadata: Dictionary = definition.metadata.duplicate(true)
		metadata["definition"] = definition
		metadata["primary_command_name"] = definition.command_name
		if definition.argument_suggester.is_valid():
			metadata["argument_suggester"] = definition.argument_suggester
		_register_command_entry(
			owner,
			cmd_name,
			callback,
			definition.description,
			metadata,
			registration_id
		)
	return GFLifetimeSubscription.new(
		owner,
		_cancel_registration.bind(registration_id),
		"GFConsoleUtility:%s" % definition.command_name
	)


## 检查控制台命令是否已注册。
## [br]
## @api public
## [br]
## @param cmd_name: 指令名称。
## [br]
## @return 已注册返回 true。
func has_command(cmd_name: String) -> bool:
	return not _get_live_command_entry(cmd_name).is_empty()


## 获取当前已注册命令名称。
## [br]
## @api public
## [br]
## @return 排序后的命令名称数组。
func get_command_names() -> PackedStringArray:
	_prune_released_commands()
	var names: PackedStringArray = PackedStringArray()
	for cmd_name: String in _commands.keys():
		_append_packed_string(names, cmd_name)
	names.sort()
	return names


## 获取控制台命令目录。
## [br]
## @api public
## [br]
## @return 命令元数据字典。
## [br]
## @schema return: Dictionary[String, Dictionary]，每个值包含 description、metadata 和 tier。
func get_command_catalog() -> Dictionary:
	var result: Dictionary = {}
	for cmd_name: String in get_command_names():
		var entry: Dictionary = _get_command_entry(cmd_name)
		result[cmd_name] = {
			"description": GFVariantData.get_option_string(entry, "description"),
			"metadata": _make_command_catalog_metadata(GFVariantData.get_option_dictionary(entry, "metadata")),
			"tier": _get_command_tier(entry),
		}
	return result


## 根据前缀获取命令补全候选。
## [br]
## @api public
## [br]
## @param prefix: 命令名前缀。
## [br]
## @return 排序后的候选命令名数组。
func suggest_commands(prefix: String) -> PackedStringArray:
	var suggestions: PackedStringArray = PackedStringArray()
	for cmd_name: String in get_command_names():
		if prefix.is_empty() or cmd_name.begins_with(prefix):
			_append_packed_string(suggestions, cmd_name)
	return suggestions


## 根据当前输入获取命令参数补全候选。
##
## 命令通过 metadata.argument_suggester 或 GFConsoleCommandDefinition.argument_suggester
## 提供候选。回调接收的上下文字典包含 command_name、args、argument_index、
## prefix 和 raw_input。GF 会按当前参数前缀做一次稳定过滤。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param raw_input: 控制台当前输入。
## [br]
## @return 排序后的参数候选。
func suggest_command_arguments(raw_input: String) -> PackedStringArray:
	var text: String = raw_input.strip_edges(true, false)
	if text.is_empty() or not _has_argument_boundary(text):
		return PackedStringArray()

	var parts: PackedStringArray = _parse_command_line(text)
	if parts.is_empty():
		return PackedStringArray()

	var cmd_name: String = parts[0]
	var entry: Dictionary = _get_live_command_entry(cmd_name)
	if entry.is_empty():
		return PackedStringArray()

	var args: PackedStringArray = PackedStringArray()
	for index: int in range(
		1,
		parts.size()
	):
		_append_packed_string(
			args,
			parts[index]
		)

	var prefix: String = ""
	var argument_index: int = args.size()
	if not _ends_with_argument_separator(text) and not args.is_empty():
		argument_index = args.size() - 1
		prefix = args[argument_index]

	var context: Dictionary = {
		"command_name": cmd_name,
		"args": args,
		"argument_index": argument_index,
		"prefix": prefix,
		"raw_input": raw_input,
	}
	return _filter_suggestions_by_prefix(
		_call_argument_suggester(entry, context),
		prefix
	)


## 根据字符串相似度获取可能的命令名，用于未知命令诊断。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param cmd_name: 用户输入的命令名。
## [br]
## @param limit: 最多返回的候选数量。
## [br]
## @param threshold: 最低相似度，范围 0 到 1。
## [br]
## @return 按相似度降序排列的候选命令名。
func suggest_similar_commands(
	cmd_name: String,
	limit: int = 3,
	threshold: float = 0.5
) -> PackedStringArray:
	var registered_names: PackedStringArray = get_command_names()
	if (
		cmd_name.is_empty()
		or registered_names.is_empty()
		or limit <= 0
	):
		return PackedStringArray()

	var scored: Array[Array] = []
	for registered_name: String in registered_names:
		var score: float = cmd_name.similarity(registered_name)
		if score >= threshold:
			scored.append([score, registered_name])
	scored.sort_custom(
		func(a: Array, b: Array) -> bool:
			return GFVariantData.to_float(a[0]) > GFVariantData.to_float(b[0])
	)

	var suggestions: PackedStringArray = PackedStringArray()
	var result_count: int = mini(
		limit,
		scored.size()
	)
	for index: int in range(result_count):
		var score_entry: Array = scored[index]
		if score_entry.size() >= 2:
			_append_packed_string(
				suggestions,
				GFVariantData.to_text(score_entry[1])
			)
	return suggestions


## 解析并执行一条原始输入。
## 返回值只表示是否派发给有效回调，不读取回调返回值；内置命令的参数错误通过控制台反馈。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param raw_input: 用户输入的完整字符串。
## [br]
## @return 通过风险与确认检查并调用有效命令回调时返回 `true`，不保证回调业务成功。
func execute_command(raw_input: String) -> bool:
	var trimmed: String = raw_input.strip_edges()
	if trimmed.is_empty():
		return false

	var parts: PackedStringArray = _parse_command_line(trimmed)
	if parts.is_empty():
		return false

	var cmd_name: String = parts[0]
	var args: PackedStringArray = PackedStringArray()
	for i: int in range(
		1,
		parts.size()
	):
		_append_packed_string(
			args,
			parts[i]
		)

	var entry: Dictionary = _get_live_command_entry(cmd_name)
	if entry.is_empty():
		if is_instance_valid(_console_gui):
			var similar_commands: PackedStringArray = suggest_similar_commands(cmd_name)
			if similar_commands.is_empty():
				_console_gui.append_text("[color=red]未知指令：%s。输入 'help' 查看帮助。[/color]" % _escape_bbcode_text(cmd_name))
			else:
				_console_gui.append_text(
					"[color=red]未知指令：%s。你是不是想输入：%s？[/color]"
					% [_escape_bbcode_text(cmd_name), _escape_bbcode_text(", ".join(similar_commands)),]
				)
		return false

	if not _prepare_command_execution(
		cmd_name,
		entry,
		args
	):
		return false

	var cb: Callable = _get_callable_value(
		GFVariantData.get_option_value(
			entry,
			"callback",
			Callable()
		)
	)
	if not cb.is_valid():
		if is_instance_valid(_console_gui):
			_console_gui.append_text("[color=red]指令回调无效：%s。[/color]" % _escape_bbcode_text(cmd_name))
		return false
	cb.call(args)
	return true


## 设置控制台 GUI 可见性。GUI 未创建或已释放时不会执行任何操作。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param console_visible: 为 true 时显示控制台 GUI。
func set_console_visible(console_visible: bool) -> void:
	if not is_instance_valid(_console_gui):
		return

	_console_gui._set_console_visible(console_visible)


## 检查控制台 GUI 是否可见。GUI 未创建或已释放时返回 false。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 控制台 GUI 可见时返回 true。
func is_console_visible() -> bool:
	return is_instance_valid(_console_gui) and _console_gui.visible


## 向控制台输出追加一行 BBCode 文本。
## [br]
## @api public
## [br]
## @param bbcode_line: 要追加的一行 BBCode 文本。
func append_output_line(bbcode_line: String) -> void:
	if is_instance_valid(_console_gui):
		_console_gui.append_text(bbcode_line)


## 向控制台输出追加多行 BBCode 文本。
## [br]
## @api public
## [br]
## @param bbcode_lines: 要追加的 BBCode 文本行列表。
func append_output_lines(bbcode_lines: PackedStringArray) -> void:
	if is_instance_valid(_console_gui):
		_console_gui.append_lines(bbcode_lines)


## 清空控制台输出。
## [br]
## @api public
func clear_output() -> void:
	if is_instance_valid(_console_gui):
		_console_gui.clear_output()


## 立即刷新待追加的控制台输出。
## [br]
## @api public
func flush_output() -> void:
	if is_instance_valid(_console_gui):
		_console_gui.flush_output()


## 获取控制台调试快照。
## [br]
## @api public
## [br]
## @return 控制台命令、GUI 和配置状态。
## [br]
## @schema return: Dictionary，包含 command_count、command_names、command_catalog、has_console_gui、gui、配置字段。
func get_debug_snapshot() -> Dictionary:
	return {
		"command_count": _commands.size(),
		"command_names": get_command_names(),
		"command_catalog": get_command_catalog(),
		"has_console_gui": is_instance_valid(_console_gui),
		"gui": _console_gui.get_debug_snapshot() if is_instance_valid(_console_gui) else {},
		"toggle_key": toggle_key,
		"max_output_lines": max_output_lines,
		"max_history_size": max_history_size,
		"background_alpha": background_alpha,
		"windowed": windowed,
		"initial_window_size_ratio": initial_window_size_ratio,
		"minimum_window_size": minimum_window_size,
		"keep_topmost": keep_topmost,
		"debug_only": debug_only,
		"max_command_tier": max_command_tier,
		"require_danger_confirmation": require_danger_confirmation,
	}


# --- 私有/辅助方法 ---

## 延迟挂载时仅接纳当前仍由 Utility 持有的 GUI。
## [br]
## @api private
## [br]
## @param gui: init 创建的候选 GUI。
func _attach_overlay(gui: _GFConsoleGUI) -> void:
	if (
		not is_instance_valid(gui)
		or gui != _console_gui
		or gui.is_queued_for_deletion()
	):
		return
	var tree: SceneTree = _get_main_scene_tree()
	if tree != null and is_instance_valid(tree.root):
		tree.root.add_child(gui)


## 保存已验证的命令定义及所有者弱引用；metadata 在登记时深复制。
## [br]
## @api private
## [br]
func _register_command_entry(
	owner: Object,
	cmd_name: String,
	callback: Callable,
	description: String,
	metadata: Dictionary,
	registration_id: int
) -> void:
	var normalized_name: String = cmd_name.strip_edges()
	if normalized_name.is_empty():
		push_warning("[GFConsoleUtility][console_utility.command_name_empty] Cannot register command: command name is empty.")
		return
	if not callback.is_valid():
		push_warning("[GFConsoleUtility][console_utility.command_callback_invalid] Cannot register command: callback is invalid: %s." % normalized_name)
		return
	_commands[normalized_name] = {
		"owner_ref": weakref(owner),
		"owner_instance_id": owner.get_instance_id(),
		"callback": callback,
		"description": description,
		"metadata": metadata.duplicate(true),
		"registration_id": registration_id,
	}


## 读取命令登记表中的原始条目，缺失或非字典值时返回空字典。
## [br]
## @api private
## [br]
func _get_command_entry(cmd_name: String) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			_commands,
			cmd_name,
			{}
		)
	)


## 取得所有者仍存活的命令条目；所有者失效时撤销其登记并返回空字典。
## [br]
## @api private
## [br]
func _get_live_command_entry(cmd_name: String) -> Dictionary:
	var entry: Dictionary = _get_command_entry(cmd_name)
	if entry.is_empty():
		return {}
	if _command_entry_owner_is_live(entry):
		return entry
	_cancel_registration(
		GFVariantData.get_option_int(
			entry,
			"registration_id",
			-1
		)
	)
	return {}


## 验证登记参数，并允许空闲命令名或同一所有者重新登记。
## [br]
## @api private
## [br]
func _can_register_command_name(
	owner: Object,
	cmd_name: String,
	callback: Callable
) -> bool:
	if owner == null:
		return false
	if cmd_name.is_empty():
		push_warning("[GFConsoleUtility][console_utility.command_name_empty] Cannot register command: command name is empty.")
		return false
	if not callback.is_valid():
		push_warning("[GFConsoleUtility][console_utility.command_callback_invalid] Cannot register command: callback is invalid: %s." % cmd_name)
		return false

	var existing_entry: Dictionary = _get_live_command_entry(cmd_name)
	return (
		existing_entry.is_empty()
		or GFVariantData.get_option_int(
			existing_entry,
			"owner_instance_id",
			0
		) == owner.get_instance_id()
	)


## 核对条目的所有者弱引用、实例有效性及记录的实例 ID。
## [br]
## @api private
## [br]
func _command_entry_owner_is_live(entry: Dictionary) -> bool:
	var owner_ref_value: Variant = GFVariantData.get_option_value(entry, "owner_ref")
	if not (owner_ref_value is WeakRef):
		return false
	var owner_ref: WeakRef = owner_ref_value
	var owner_value: Variant = owner_ref.get_ref()
	if not (owner_value is Object):
		return false
	var owner: Object = owner_value
	return (
		is_instance_valid(owner)
		and owner.get_instance_id() == GFVariantData.get_option_int(
			entry,
			"owner_instance_id",
			0
		)
	)


## 移除登记表中属于指定 registration_id 的全部命令名。
## [br]
## @api private
## [br]
func _cancel_registration(registration_id: int) -> void:
	if registration_id <= 0:
		return
	var names_to_remove: PackedStringArray = PackedStringArray()
	for cmd_name: String in _commands.keys():
		var entry: Dictionary = _get_command_entry(cmd_name)
		if GFVariantData.get_option_int(
			entry,
			"registration_id",
			-1
		) == registration_id:
			_append_packed_string(names_to_remove, cmd_name)
	for cmd_name: String in names_to_remove:
		_erase_dictionary_key(_commands, cmd_name)


## 收集所有者已失效的登记 ID，并逐个清除其命令条目。
## [br]
## @api private
## [br]
func _prune_released_commands() -> void:
	var stale_registration_ids: PackedInt64Array = PackedInt64Array()
	for cmd_name: String in _commands.keys():
		var entry: Dictionary = _get_command_entry(cmd_name)
		if _command_entry_owner_is_live(entry):
			continue
		var registration_id: int = GFVariantData.get_option_int(
			entry,
			"registration_id",
			-1
		)
		if registration_id > 0 and not stale_registration_ids.has(registration_id):
			var _appended: bool = stale_registration_ids.append(registration_id)
	for registration_id: int in stale_registration_ids:
		_cancel_registration(registration_id)


## 仅保留当前活动的内置命令生命周期订阅。
## [br]
## @api private
## [br]
func _remember_builtin_command(subscription: GFLifetimeSubscription) -> void:
	if subscription != null and subscription.is_active():
		_builtin_command_subscriptions.append(subscription)


## 从 Engine 主循环取得 SceneTree；主循环不是场景树时返回 null。
## [br]
## @api private
## [br]
func _get_main_scene_tree() -> SceneTree:
	var main_loop: MainLoop = Engine.get_main_loop()
	if main_loop is SceneTree:
		var tree: SceneTree = main_loop
		return tree
	return null


## 获取已注册的 GFLogUtility；类型不符或不存在时返回 null。
## [br]
## @api private
## [br]
func _get_log_utility() -> GFLogUtility:
	var utility: Variant = get_utility(GFLogUtility)
	if utility is GFLogUtility:
		var log_utility: GFLogUtility = utility
		return log_utility
	return null


## 将文本追加到 PackedStringArray；数组 API 的返回值不向调用方传播。
## [br]
## @api private
## [br]
func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return


## 从字典移除指定键；字典 API 的返回值不向调用方传播。
## [br]
## @api private
## [br]
func _erase_dictionary_key(source: Dictionary, key: Variant) -> void:
	var erased: bool = source.erase(key)
	if erased:
		return


## 连接信号回调；连接 API 的错误码不向调用方传播。
## [br]
## @api private
## [br]
func _connect_signal(source_signal: Signal, callback: Callable) -> void:
	var connected: int = source_signal.connect(callback)
	if connected == OK:
		return


## 检查文本是否已包含空格或 Tab 参数分隔符。
## [br]
## @api private
## [br]
func _has_argument_boundary(text: String) -> bool:
	return text.find(" ") >= 0 or text.find("\t") >= 0


## 检查文本是否以空格或 Tab 参数分隔符结尾。
## [br]
## @api private
## [br]
func _ends_with_argument_separator(text: String) -> bool:
	return text.ends_with(" ") or text.ends_with("\t")


## 从条目 metadata 或命令定义取得补全器，使用复制的 context 调用并归一化结果。
## [br]
## @api private
## [br]
func _call_argument_suggester(entry: Dictionary, context: Dictionary) -> PackedStringArray:
	var metadata: Dictionary = GFVariantData.get_option_dictionary(entry, "metadata")
	var suggester: Callable = _get_callable_value(
		GFVariantData.get_option_value(
			metadata,
			"argument_suggester",
			Callable()
		)
	)
	if not suggester.is_valid():
		var definition_value: Variant = GFVariantData.get_option_value(metadata, "definition")
		if definition_value is GFConsoleCommandDefinition:
			var definition: GFConsoleCommandDefinition = definition_value
			suggester = definition.argument_suggester
	if not suggester.is_valid():
		return PackedStringArray()

	var raw_suggestions: Variant = suggester.call(context.duplicate(true))
	return _string_suggestions_from_variant(raw_suggestions)


## 将 PackedStringArray 或 Array 建议转换为唯一、排序后的字符串数组。
## [br]
## @api private
## [br]
func _string_suggestions_from_variant(value: Variant) -> PackedStringArray:
	var suggestions: PackedStringArray = PackedStringArray()
	if value is PackedStringArray:
		var packed_values: PackedStringArray = value
		for suggestion: String in packed_values:
			_append_unique_suggestion(suggestions, suggestion)
	elif value is Array:
		var array_values: Array = value
		for suggestion_value: Variant in array_values:
			_append_unique_suggestion(
				suggestions,
				GFVariantData.to_text(suggestion_value)
			)
	suggestions.sort()
	return suggestions


## 保留以给定前缀开头的建议；空前缀时直接返回原数组。
## [br]
## @api private
## [br]
func _filter_suggestions_by_prefix(suggestions: PackedStringArray, prefix: String) -> PackedStringArray:
	if prefix.is_empty():
		return suggestions

	var filtered: PackedStringArray = PackedStringArray()
	for suggestion: String in suggestions:
		if suggestion.begins_with(prefix):
			_append_packed_string(filtered, suggestion)
	return filtered


## 仅在目标数组尚无相同文本时追加建议。
## [br]
## @api private
## [br]
func _append_unique_suggestion(target: PackedStringArray, value: String) -> void:
	if target.has(value):
		return
	_append_packed_string(target, value)


## 按空格和 Tab 切分命令输入，支持单双引号分组及反斜线转义。
## [br]
## @api private
## [br]
func _parse_command_line(raw_input: String) -> PackedStringArray:
	var parts: PackedStringArray = PackedStringArray()
	var current: String = ""
	var in_quotes: bool = false
	var quote_char: String = ""
	var escaping: bool = false
	var token_started: bool = false

	for index: int in range(raw_input.length()):
		var ch: String = raw_input.substr(index, 1)
		if escaping:
			current += ch
			token_started = true
			escaping = false
			continue

		if ch == "\\":
			escaping = true
			token_started = true
			continue

		if in_quotes:
			if ch == quote_char:
				in_quotes = false
			else:
				current += ch
			continue

		if ch == "\"" or ch == "'":
			in_quotes = true
			quote_char = ch
			token_started = true
		elif ch == " " or ch == "\t":
			if token_started:
				_append_packed_string(parts, current)
				current = ""
				token_started = false
		else:
			current += ch
			token_started = true

	if escaping:
		current += "\\"
	if token_started:
		_append_packed_string(parts, current)
	return parts


## 检查命令风险等级；等级越限或缺少危险确认参数时阻止执行。
## 危险确认参数通过校验后会从 args 中移除。
## [br]
## @api private
## [br]
func _prepare_command_execution(
	cmd_name: String,
	entry: Dictionary,
	args: PackedStringArray
) -> bool:
	var tier: CommandTier = _get_command_tier(entry)
	if tier > max_command_tier:
		if is_instance_valid(_console_gui):
			_console_gui.append_text("[color=red]指令风险等级超过当前允许范围：%s。[/color]" % _escape_bbcode_text(cmd_name))
		return false

	if tier == CommandTier.DANGER and require_danger_confirmation:
		var confirmation_index: int = args.find(DANGER_CONFIRMATION_ARGUMENT)
		if confirmation_index < 0:
			if is_instance_valid(_console_gui):
				_console_gui.append_text("[color=yellow]危险指令需要追加 %s 确认。[/color]" % DANGER_CONFIRMATION_ARGUMENT)
			return false
		args.remove_at(confirmation_index)

	return true


## 从命令 metadata 读取风险等级，缺失或无法转成整数时按 OBSERVE 处理。
## [br]
## @api private
## [br]
func _get_command_tier(entry: Dictionary) -> CommandTier:
	var metadata: Dictionary = GFVariantData.get_option_dictionary(entry, "metadata")
	var tier_value: Variant = GFVariantData.get_option_value(
		metadata,
		"tier",
		CommandTier.OBSERVE
	)
	return _to_command_tier(GFVariantData.to_int(tier_value, CommandTier.OBSERVE))


## 接受缺省风险等级，或验证已提供的等级为 OBSERVE 到 DANGER 之间的整数。
## [br]
## @api private
## [br]
func _command_metadata_has_valid_tier(metadata: Dictionary, cmd_name: String) -> bool:
	if not metadata.has("tier") and not metadata.has(&"tier"):
		return true
	var tier_value: Variant = GFVariantData.get_option_value(metadata, "tier")
	if (
		typeof(tier_value) == TYPE_INT
		and tier_value >= CommandTier.OBSERVE
		and tier_value <= CommandTier.DANGER
	):
		return true
	push_warning("[GFConsoleUtility][console_utility.command_tier_invalid] Cannot register command: tier must be an integer from 0 to 3: %s." % cmd_name)
	return false


## 返回当前登记 ID 并递增计数器。
## [br]
## @api private
## [br]
func _take_registration_id() -> int:
	var registration_id: int = _next_registration_id
	_next_registration_id += 1
	return registration_id


## 将 metadata 转为目录可编码值，并排除定义对象和补全 Callable 字段。
## [br]
## @api private
## [br]
func _make_command_catalog_metadata(metadata: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for key: Variant in metadata.keys():
		var key_text: String = GFVariantData.to_text(key)
		if key_text == "definition" or key_text == "argument_suggester":
			continue
		result[key_text] = GFReportValueCodec.to_json_compatible(metadata[key])
	return result


## 仅当 Variant 实际为 Callable 时返回其值，否则返回空 Callable。
## [br]
## @api private
## [br]
func _get_callable_value(value: Variant) -> Callable:
	if value is Callable:
		var callback: Callable = value
		return callback
	return Callable()


## 将已知枚举整数还原为命令等级，未知值按 DANGER 处理。
## [br]
## @api private
## [br]
func _to_command_tier(value: int) -> CommandTier:
	match value:
		CommandTier.OBSERVE:
			return CommandTier.OBSERVE
		CommandTier.INPUT:
			return CommandTier.INPUT
		CommandTier.CONTROL:
			return CommandTier.CONTROL
		CommandTier.DANGER:
			return CommandTier.DANGER
		_:
			return CommandTier.DANGER


## 为需保护的命令参数加双引号，并转义反斜线和双引号。
## [br]
## @api private
## [br]
static func _encode_command_argument(value: String) -> String:
	var requires_quotes: bool = value.is_empty()
	for index: int in range(value.length()):
		var character: String = value.substr(index, 1)
		if (
			character == " "
			or character == "\t"
			or character == "\""
			or character == "'"
			or character == "\\"
		):
			requires_quotes = true
			break
	if not requires_quotes:
		return value
	return "\"%s\"" % value.replace("\\", "\\\\").replace("\"", "\\\"")


## 扫描引号和转义状态，返回当前末尾参数的起始索引；无活动参数时返回文本长度。
## [br]
## @api private
## [br]
static func _find_active_argument_start(text: String) -> int:
	var in_quotes: bool = false
	var quote_character: String = ""
	var escaping: bool = false
	var token_started: bool = false
	var token_start: int = text.length()
	for index: int in range(text.length()):
		var character: String = text.substr(index, 1)
		if escaping:
			escaping = false
			continue
		if character == "\\":
			if not token_started:
				token_started = true
				token_start = index
			escaping = true
			continue
		if in_quotes:
			if character == quote_character:
				in_quotes = false
			continue
		if character == "\"" or character == "'":
			if not token_started:
				token_started = true
				token_start = index
			in_quotes = true
			quote_character = character
		elif character == " " or character == "\t":
			token_started = false
			token_start = text.length()
		elif not token_started:
			token_started = true
			token_start = index
	return token_start


## 将 Variant 转为文本后执行 BBCode 方括号转义。
## [br]
## @api private
## [br]
func _escape_bbcode_text(value: Variant) -> String:
	return _escape_bbcode_string(GFVariantData.to_text(value))


## 转义原文中的右方括号，再将左方括号替换为 BBCode 安全标签。
## [br]
## @api private
## [br]
static func _escape_bbcode_string(text: String) -> String:
	# 先处理原文片段，再插入左括号标签，避免重新转义生成的标签。
	var segments: PackedStringArray = text.split("[")
	for index: int in range(segments.size()):
		segments[index] = segments[index].replace("]", "[rb]")
	return "[lb]".join(segments)


## 参数数量未超过上限时通过，否则输出用法错误并返回 false。
## [br]
## @api private
## [br]
func _validate_builtin_argument_count(
	args: PackedStringArray,
	maximum: int,
	usage: String
) -> bool:
	if args.size() <= maximum:
		return true
	_append_builtin_usage_error(
		usage,
		"最多接受 %d 个参数，实际收到 %d 个。"
		% [maximum, args.size()]
	)
	return false


## 以控制台错误颜色追加错误说明和内置命令用法。
## [br]
## @api private
## [br]
func _append_builtin_usage_error(usage: String, message: String) -> void:
	_console_gui.append_text("[color=red]%s[/color]" % _escape_bbcode_text(message))
	_console_gui.append_text("用法：%s" % _escape_bbcode_text(usage))


## 解析非负十进制限制值并检查 64 位上限和给定最小值；非法输入返回 -1。
## [br]
## @api private
## [br]
func _parse_builtin_limit(value: String, minimum: int) -> int:
	var negative: bool = value.begins_with("-")
	var digits: String = value.substr(1) if negative or value.begins_with("+") else value
	if digits.is_empty():
		return -1
	for character: String in digits:
		if character < "0" or character > "9":
			return -1
	var first_nonzero: int = 0
	while first_nonzero < digits.length() and digits[first_nonzero] == "0":
		first_nonzero += 1
	digits = digits.substr(first_nonzero)
	if digits.is_empty():
		return 0 if minimum == 0 else -1
	# 转换前检查符号与大小；to_int() 不负责溢出判定。
	if negative or digits.length() > _MAX_LIMIT_DIGITS.length():
		return -1
	if digits.length() == _MAX_LIMIT_DIGITS.length() and digits > _MAX_LIMIT_DIGITS:
		return -1
	var parsed: int = digits.to_int()
	return parsed if parsed >= minimum else -1


## 输出可用命令及描述；无 GUI 或多余参数时不继续处理。
## [br]
## @api private
## [br]
func _cmd_help(args: PackedStringArray) -> void:
	if not is_instance_valid(_console_gui):
		return
	if not _validate_builtin_argument_count(
		args,
		0,
		_HELP_USAGE
	):
		return

	_console_gui.append_text("[color=cyan]--- 可用指令 ---[/color]")
	for cmd_name: String in get_command_names():
		var entry: Dictionary = _get_command_entry(cmd_name)
		var desc: String = GFVariantData.get_option_string(entry, "description")
		_console_gui.append_text(
			"  [color=white]%s[/color] - %s"
			% [_escape_bbcode_text(cmd_name), _escape_bbcode_text(desc),]
		)
	_console_gui.append_text("[color=cyan]----------------[/color]")


## 校验 clear 参数后清空控制台输出。
## [br]
## @api private
## [br]
func _cmd_clear(args: PackedStringArray) -> void:
	if not is_instance_valid(_console_gui):
		return
	if not _validate_builtin_argument_count(
		args,
		0,
		_CLEAR_USAGE
	):
		return
	_console_gui.clear_output()


## 按可选深度、节点数和根路径生成场景树文本；无效限制或节点路径时输出用法错误。
## [br]
## @api private
## [br]
func _cmd_scene_tree(args: PackedStringArray) -> void:
	if not is_instance_valid(_console_gui):
		return
	if not _validate_builtin_argument_count(
		args,
		3,
		_SCENE_TREE_USAGE
	):
		return

	var max_depth: int = 3
	var max_nodes: int = 80
	var root_path: String = ""
	if args.size() >= 1:
		max_depth = _parse_builtin_limit(
			args[0],
			0
		)
		if max_depth < 0:
			_append_builtin_usage_error(
				_SCENE_TREE_USAGE,
				"max_depth 必须是 0 到 %s 的十进制整数，收到：\"%s\"。"
				% [_MAX_LIMIT_DIGITS, args[0]]
			)
			return
	if args.size() >= 2:
		max_nodes = _parse_builtin_limit(
			args[1],
			1
		)
		if max_nodes < 0:
			_append_builtin_usage_error(
				_SCENE_TREE_USAGE,
				"max_nodes 必须是 1 到 %s 的十进制整数，收到：\"%s\"。"
				% [_MAX_LIMIT_DIGITS, args[1]]
			)
			return
	if args.size() >= 3:
		root_path = args[2]

	var root: Node = _resolve_console_node(root_path)
	if root == null:
		_append_builtin_usage_error(
			_SCENE_TREE_USAGE,
			"没有找到场景树根节点：\"%s\"。" % root_path
		)
		return

	var lines: PackedStringArray = PackedStringArray()
	var counter: Dictionary = { "count": 0, "truncated": false }
	_append_scene_tree_lines(
		root,
		0,
		max_depth,
		max_nodes,
		counter,
		lines
	)
	if GFVariantData.get_option_bool(counter, "truncated"):
		_append_packed_string(lines, "... truncated")
	_console_gui.append_lines(_escape_plain_lines(lines))


## 输出指定节点的路径、类型、子节点数、脚本及成员计数等摘要。
## [br]
## @api private
## [br]
func _cmd_scene_node(args: PackedStringArray) -> void:
	if not is_instance_valid(_console_gui):
		return
	if not _validate_builtin_argument_count(
		args,
		1,
		_SCENE_NODE_USAGE
	):
		return

	var path: String = args[0] if args.size() > 0 else ""
	var node: Node = _resolve_console_node(path)
	if node == null:
		_append_builtin_usage_error(
			_SCENE_NODE_USAGE,
			"没有找到节点：\"%s\"。" % path
		)
		return

	var lines: PackedStringArray = PackedStringArray()
	_append_packed_string(
		lines,
		"path: %s" % _get_console_node_path(node)
	)
	_append_packed_string(
		lines,
		"type: %s" % node.get_class()
	)
	_append_packed_string(
		lines,
		"children: %d" % node.get_child_count()
	)
	var script: Script = null
	var script_value: Variant = node.get_script()
	if script_value is Script:
		script = script_value
	if script != null:
		_append_packed_string(
			lines,
			"script: %s" % script.resource_path
		)
	var groups: PackedStringArray = PackedStringArray()
	for group: StringName in node.get_groups():
		_append_packed_string(
			groups,
			String(group)
		)
	groups.sort()
	if not groups.is_empty():
		_append_packed_string(
			lines,
			"groups: %s" % ", ".join(groups)
		)
	_append_packed_string(
		lines,
		"signals: %d" % node.get_signal_list().size()
	)
	_append_packed_string(
		lines,
		"methods: %d" % node.get_method_list().size()
	)
	_console_gui.append_lines(_escape_plain_lines(lines))


## 按空路径、绝对路径或当前场景优先的相对路径解析节点。
## [br]
## @api private
## [br]
func _resolve_console_node(path: String) -> Node:
	var tree: SceneTree = _get_main_scene_tree()
	if tree == null:
		return null

	if path.is_empty() or path == ".":
		return tree.current_scene if tree.current_scene != null else tree.root

	var node_path: NodePath = NodePath(path)
	if path.begins_with("/"):
		return tree.root.get_node_or_null(node_path)
	if tree.current_scene != null:
		var scene_node: Node = tree.current_scene.get_node_or_null(node_path)
		if scene_node != null:
			return scene_node
	return tree.root.get_node_or_null(node_path)


## 递归追加节点及其子项，达到节点数或深度限制时标记结果已截断。
## [br]
## @api private
## [br]
func _append_scene_tree_lines(
	node: Node,
	depth: int,
	max_depth: int,
	max_nodes: int,
	counter: Dictionary,
	lines: PackedStringArray
) -> void:
	if GFVariantData.get_option_int(counter, "count") >= max_nodes:
		counter["truncated"] = true
		return

	counter["count"] = GFVariantData.get_option_int(counter, "count") + 1
	_append_packed_string(
		lines,
		"%s%s [%s]"
		% [
			_make_tree_indent(depth),
			node.name,
			node.get_class(),
		]
	)
	if depth >= max_depth:
		if node.get_child_count() > 0:
			counter["truncated"] = true
		return

	for child: Node in node.get_children():
		if GFVariantData.get_option_int(counter, "count") >= max_nodes:
			counter["truncated"] = true
			return
		_append_scene_tree_lines(
			child,
			depth + 1,
			max_depth,
			max_nodes,
			counter,
			lines
		)


## 将每一行纯文本转成 BBCode 安全文本。
## [br]
## @api private
## [br]
func _escape_plain_lines(lines: PackedStringArray) -> PackedStringArray:
	var escaped: PackedStringArray = PackedStringArray()
	for line: String in lines:
		_append_packed_string(
			escaped,
			_escape_bbcode_text(line)
		)
	return escaped


## 按深度生成每层两个空格的节点缩进。
## [br]
## @api private
## [br]
func _make_tree_indent(depth: int) -> String:
	var indent: String = ""
	for _index: int in range(depth):
		indent += "  "
	return indent


## 节点位于场景树中时返回完整路径，否则返回节点名。
## [br]
## @api private
## [br]
func _get_console_node_path(node: Node) -> String:
	return str(node.get_path()) if node.is_inside_tree() else String(node.name)


# --- 信号处理函数 ---

## 先在有效 GUI 中回显转义后的原始输入，再执行命令；命令执行仍可在 GUI 不存在时进行。
## [br]
## @api private
func _on_command_submitted(raw_input: String) -> void:
	if is_instance_valid(_console_gui):
		_console_gui.append_text("[color=gray]> %s[/color]" % _escape_bbcode_text(raw_input))

	var executed: bool = execute_command(raw_input)
	if executed:
		return


## 跳过无 GUI 或被过滤标签的日志，按等级着色并转义标签和正文，避免日志文本被当作 BBCode。
## [br]
## @api private
func _on_log_emitted(
	level: int,
	tag: String,
	message: String
) -> void:
	if not is_instance_valid(_console_gui):
		return

	if _console_gui.is_tag_ignored(tag):
		return

	var color: String
	match level:
		0:
			color = "cyan"
		2:
			color = "yellow"
		3, 4:
			color = "red"
		_:
			color = "white"

	var level_names: PackedStringArray = PackedStringArray(
		[
			"DEBUG",
			"INFO",
			"WARN",
			"ERROR",
			"FATAL",
		]
	)
	var level_str: String = level_names[level] if level >= 0 and level < level_names.size() else "UNKNOWN"
	_console_gui.append_text(
		"[color=%s][%s][%s] %s[/color]"
		% [
			color,
			level_str,
			_escape_bbcode_text(tag),
			_escape_bbcode_text(message),
		]
	)


# --- 内部类 ---

## 封装控制台画布层、输入控件和命令补全交互的私有 GUI 实现。
## [br]
## @api private
## [br]
class _GFConsoleGUI extends CanvasLayer:


	# --- 信号 ---

	## GUI 提交控制台输入时发出。
	## [br]
	## @api framework_internal
	## [br]
	## @param raw_input: 用户提交的原始输入。
	signal command_submitted(raw_input: String)


	# --- 常量 ---

	## 普通模式下控制台使用的 CanvasLayer 层级。
	## [br]
	## @api private
	## [br]
	const _DEFAULT_LAYER: int = 1

	## keep_topmost 启用时控制台使用的 CanvasLayer 层级。
	## [br]
	## @api private
	## [br]
	const _TOPMOST_LAYER: int = 150

	## 窗口模式面板与视口边缘之间的留白。
	## [br]
	## @api private
	## [br]
	const _WINDOW_MARGIN: float = 16.0

	## 可拖拽窗口右下角缩放手柄的边长。
	## [br]
	## @api private
	## [br]
	const _RESIZE_HANDLE_SIZE: float = 18.0


	# --- 公共变量 ---

	## 呼出或隐藏控制台的快捷键。
	## [br]
	## @api framework_internal
	var toggle_key: Key

	## 命令名提供回调。
	## [br]
	## @api framework_internal
	var command_name_provider: Callable

	## 仅在显式按下 Tab 且无前缀匹配时提供模糊命令名候选。
	## [br]
	## @api framework_internal
	var fuzzy_completion_enabled: bool = false

	## 命令参数补全提供回调。
	## [br]
	## @api framework_internal
	var command_argument_provider: Callable

	## 控制台最多保留的输出行数。
	## [br]
	## @api framework_internal
	var max_output_lines: int = 1000:
		set(value):
			max_output_lines = maxi(value, 1)
			_trim_output_lines()
			if is_instance_valid(_output):
				_render_output()

	## 控制台最多保留的历史命令数量。
	## [br]
	## @api framework_internal
	var max_history_size: int = 100:
		set(value):
			max_history_size = maxi(value, 1)
			_trim_command_history()

	## 控制台背景透明度，范围 0 到 1。
	## [br]
	## @api framework_internal
	var background_alpha: float = 0.85:
		set(value):
			background_alpha = clampf(
				value,
				0.0,
				1.0
			)
			_apply_background_alpha()

	## 是否使用可拖拽、可缩放的窗口模式。
	## [br]
	## @api framework_internal
	var windowed: bool = false:
		set(value):
			windowed = value
			_layout_console()

	## 窗口模式初始尺寸相对视口比例。
	## [br]
	## @api framework_internal
	var initial_window_size_ratio: Vector2 = Vector2(0.72, 0.55):
		set(value):
			initial_window_size_ratio = Vector2(
				clampf(
					value.x,
					0.2,
					1.0
				),
				clampf(
					value.y,
					0.2,
					1.0
				)
			)
			_window_layout_initialized = false
			_layout_console()

	## 窗口模式最小尺寸。
	## [br]
	## @api framework_internal
	var minimum_window_size: Vector2 = Vector2(360.0, 220.0):
		set(value):
			minimum_window_size = Vector2(
				maxf(value.x, 120.0),
				maxf(value.y, 80.0)
			)
			_layout_console()

	## 是否把控制台放在较高 CanvasLayer 层级。
	## [br]
	## @api framework_internal
	var keep_topmost: bool = true:
		set(value):
			keep_topmost = value
			_apply_layer()


	# --- 私有变量 ---

	## 控制台主面板控件。
	## [br]
	## @api private
	## [br]
	var _panel: PanelContainer

	## 控制台面板背景样式对象。
	## [br]
	## @api private
	## [br]
	var _panel_style: StyleBoxFlat

	## 显示控制台输出的富文本控件。
	## [br]
	## @api private
	## [br]
	var _output: RichTextLabel

	## 输入命令的文本框。
	## [br]
	## @api private
	## [br]
	var _input_field: LineEdit

	## 输入需要忽略的日志标签的文本框。
	## [br]
	## @api private
	## [br]
	var _filter_input: LineEdit

	## 窗口模式下用于缩放面板的控件。
	## [br]
	## @api private
	## [br]
	var _resize_handle: Panel

	## 当前不显示的日志标签集合。
	## [br]
	## @api private
	## [br]
	var _ignored_tags: PackedStringArray = PackedStringArray()

	## 已提交到输出控件的 BBCode 文本行。
	## [br]
	## @api private
	## [br]
	var _output_lines: PackedStringArray = PackedStringArray()

	## 等待延迟刷新追加的文本行。
	## [br]
	## @api private
	## [br]
	var _pending_lines: PackedStringArray = PackedStringArray()

	## 是否已经排入一次待追加输出的延迟刷新。
	## [br]
	## @api private
	## [br]
	var _flush_queued: bool = false

	## 已提交的命令历史。
	## [br]
	## @api private
	## [br]
	var _command_history: PackedStringArray = PackedStringArray()

	## 当前历史浏览索引；-1 表示输入框不在历史项上。
	## [br]
	## @api private
	## [br]
	var _history_index: int = -1

	## 是否已计算窗口模式的初始位置和尺寸。
	## [br]
	## @api private
	## [br]
	var _window_layout_initialized: bool = false

	## 是否正在拖动控制台窗口。
	## [br]
	## @api private
	## [br]
	var _dragging: bool = false

	## 是否正在缩放控制台窗口。
	## [br]
	## @api private
	## [br]
	var _resizing: bool = false

	## 拖动开始时鼠标相对面板左上角的偏移。
	## [br]
	## @api private
	## [br]
	var _drag_offset: Vector2 = Vector2.ZERO

	## 缩放开始时记录的鼠标位置。
	## [br]
	## @api private
	## [br]
	var _resize_origin_mouse: Vector2 = Vector2.ZERO

	## 缩放开始时记录的面板尺寸。
	## [br]
	## @api private
	## [br]
	var _resize_origin_size: Vector2 = Vector2.ZERO


	# --- Godot 生命周期方法 ---

	## 创建独立控制台控件树及其输入连接，初始隐藏并使用 ALWAYS 模式；最后按当前设置布局。
	## [br]
	## @api private
	func _init() -> void:
		_apply_layer()
		visible = false
		process_mode = Node.PROCESS_MODE_ALWAYS as Node.ProcessMode

		_panel = PanelContainer.new()
		_panel.name = "Panel"
		_panel.mouse_filter = Control.MOUSE_FILTER_STOP as Control.MouseFilter
		add_child(_panel)

		_panel_style = StyleBoxFlat.new()
		_panel_style.bg_color = Color(
			0.05,
			0.05,
			0.1,
			background_alpha
		)
		_panel.add_theme_stylebox_override("panel", _panel_style)

		var margin: MarginContainer = MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 12)
		margin.add_theme_constant_override("margin_top", 12)
		margin.add_theme_constant_override("margin_right", 12)
		margin.add_theme_constant_override("margin_bottom", 12)
		_panel.add_child(margin)

		var vbox: VBoxContainer = VBoxContainer.new()
		margin.add_child(vbox)

		var header_hbox: HBoxContainer = HBoxContainer.new()
		vbox.add_child(header_hbox)

		var header: Label = Label.new()
		header.text = "[ GF Developer Console ]"
		header.modulate = Color(
			0.4,
			0.8,
			1.0
		)
		header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.mouse_filter = Control.MOUSE_FILTER_STOP as Control.MouseFilter
		_connect_signal(header.gui_input, _on_header_gui_input)
		header_hbox.add_child(header)

		var filter_label: Label = Label.new()
		filter_label.text = "过滤标签: "
		filter_label.modulate = Color(
			0.8,
			0.8,
			0.8
		)
		header_hbox.add_child(filter_label)

		_filter_input = LineEdit.new()
		_filter_input.placeholder_text = "逗号分隔 (如 sys,net)"
		_filter_input.custom_minimum_size = Vector2(200, 0)
		_connect_signal(_filter_input.text_changed, _on_filter_changed)
		header_hbox.add_child(_filter_input)

		_output = RichTextLabel.new()
		_output.bbcode_enabled = true
		_output.scroll_following = true
		_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_output.selection_enabled = true
		vbox.add_child(_output)

		_input_field = LineEdit.new()
		_input_field.placeholder_text = "输入指令..."
		_input_field.clear_button_enabled = true
		_connect_signal(_input_field.text_submitted, _on_input_submitted)
		vbox.add_child(_input_field)

		_resize_handle = Panel.new()
		_resize_handle.mouse_filter = Control.MOUSE_FILTER_STOP as Control.MouseFilter
		_resize_handle.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
		_resize_handle.visible = false
		_connect_signal(_resize_handle.gui_input, _on_resize_handle_gui_input)
		var resize_style: StyleBoxFlat = StyleBoxFlat.new()
		resize_style.bg_color = Color(
			0.4,
			0.8,
			1.0,
			0.45
		)
		_resize_handle.add_theme_stylebox_override("panel", resize_style)
		add_child(_resize_handle)

		_layout_console()


	## 入树后重新应用层级、透明度与布局，使构造后的配置变更在首次显示前生效。
	## [br]
	## @api private
	func _ready() -> void:
		_apply_layer()
		_apply_background_alpha()
		_layout_console()


	## 拖动或缩放时优先消费输入；否则处理非重复按键的开关、历史浏览和补全，避免这些操作继续传给游戏。
	## [br]
	## @api private
	func _input(event: InputEvent) -> void:
		if (
			visible
			and (
				_dragging
				or _resizing
			)
		):
			_update_window_interaction(event)
			get_viewport().set_input_as_handled()
			return

		if event is InputEventKey:
			var key_event: InputEventKey = event
			if not key_event.pressed or key_event.echo:
				return
			if key_event.keycode == toggle_key:
				_set_console_visible(not visible)
				get_viewport().set_input_as_handled()
			elif (
				visible
				and _input_field.has_focus()
				and key_event.keycode == KEY_UP
			):
				_show_previous_history()
				get_viewport().set_input_as_handled()
			elif (
				visible
				and _input_field.has_focus()
				and key_event.keycode == KEY_DOWN
			):
				_show_next_history()
				get_viewport().set_input_as_handled()
			elif (
				visible
				and _input_field.has_focus()
				and key_event.keycode == KEY_TAB
			):
				_apply_command_completion()
				get_viewport().set_input_as_handled()


	# --- 公共方法 ---

	## 向控制台输出追加一行文本。
	## [br]
	## @api framework_internal
	## [br]
	## @param bbcode_line: 要追加的一行 BBCode 文本。
	func append_text(bbcode_line: String) -> void:
		_append_packed_string(_pending_lines, bbcode_line)
		_queue_flush()


	## 向控制台输出追加多行文本。
	## [br]
	## @api framework_internal
	## [br]
	## @param bbcode_lines: 要追加的 BBCode 文本行列表。
	func append_lines(bbcode_lines: PackedStringArray) -> void:
		for bbcode_line: String in bbcode_lines:
			_append_packed_string(_pending_lines, bbcode_line)
		_queue_flush()


	## 清空控制台输出。
	## [br]
	## @api framework_internal
	func clear_output() -> void:
		_output_lines.clear()
		_pending_lines.clear()
		_flush_queued = false
		_output.clear()


	## 立即刷新待追加的控制台输出。
	## [br]
	## @api framework_internal
	func flush_output() -> void:
		_flush_pending_lines()


	## 检查日志标签是否被忽略。
	## [br]
	## @api framework_internal
	## [br]
	## @param tag: 日志标签。
	## [br]
	## @return 被忽略返回 true。
	func is_tag_ignored(tag: String) -> bool:
		if _ignored_tags.is_empty():
			return false

		return _ignored_tags.has(tag)


	## 获取 GUI 调试快照。
	## [br]
	## @api framework_internal
	## [br]
	## @return GUI 输出、历史、布局和配置状态。
	## [br]
	## @schema return: Dictionary，包含 visible、layer、output_lines、pending_line_count、command_history、background_alpha、windowed、resize_handle_visible、panel_size、panel_background_alpha。
	func get_debug_snapshot() -> Dictionary:
		return {
			"visible": visible,
			"layer": layer,
			"output_lines": _output_lines.duplicate(),
			"pending_line_count": _pending_lines.size(),
			"command_history": _command_history.duplicate(),
			"history_index": _history_index,
			"background_alpha": background_alpha,
			"windowed": windowed,
			"resize_handle_visible": _resize_handle.visible if is_instance_valid(_resize_handle) else false,
			"panel_size": _panel.size if is_instance_valid(_panel) else Vector2.ZERO,
			"panel_background_alpha": _panel_style.bg_color.a if _panel_style != null else 0.0,
			"max_output_lines": max_output_lines,
			"max_history_size": max_history_size,
			"keep_topmost": keep_topmost,
		}


	# --- 私有/辅助方法 ---

	## 更新控制台可见状态；关闭时取消拖动/缩放，打开时布局并延迟聚焦输入框。
	## [br]
	## @api private
	## [br]
	func _set_console_visible(console_visible: bool) -> void:
		visible = console_visible
		if not visible:
			_dragging = false
			_resizing = false
			return

		_layout_console()
		call_deferred("_grab_input_focus_if_visible")


	## 控件仍有效、在树中且控制台可见时将焦点交给命令输入框。
	## [br]
	## @api private
	## [br]
	func _grab_input_focus_if_visible() -> void:
		if (
			is_queued_for_deletion()
			or not visible
			or not is_inside_tree()
		):
			return
		if not is_instance_valid(_input_field) or not _input_field.is_inside_tree():
			return

		_input_field.grab_focus()


	## 根据 keep_topmost 选择控制台 CanvasLayer 层级。
	## [br]
	## @api private
	## [br]
	func _apply_layer() -> void:
		layer = _TOPMOST_LAYER if keep_topmost else _DEFAULT_LAYER


	## 将 background_alpha 写入面板样式当前背景色的 alpha 通道。
	## [br]
	## @api private
	## [br]
	func _apply_background_alpha() -> void:
		if _panel_style == null:
			return

		var color: Color = _panel_style.bg_color
		color.a = background_alpha
		_panel_style.bg_color = color


	## 在铺满视口和可拖拽窗口两种模式间布局面板并同步缩放手柄。
	## [br]
	## @api private
	## [br]
	func _layout_console() -> void:
		if not is_instance_valid(_panel):
			return

		if not windowed:
			_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			_panel.position = Vector2.ZERO
			_window_layout_initialized = false
			if is_instance_valid(_resize_handle):
				_resize_handle.visible = false
			return

		_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		if not _window_layout_initialized:
			var viewport_size: Vector2 = _get_viewport_size()
			var target_size: Vector2 = Vector2(
				viewport_size.x * initial_window_size_ratio.x,
				viewport_size.y * initial_window_size_ratio.y
			)
			_panel.position = Vector2(_WINDOW_MARGIN, _WINDOW_MARGIN)
			_panel.size = _get_clamped_window_size(target_size)
			_window_layout_initialized = true
		else:
			_panel.size = _get_clamped_window_size(_panel.size)

		_clamp_panel_rect()
		_sync_resize_handle()


	## 返回视口可见矩形尺寸；视口不可用时返回零向量。
	## [br]
	## @api private
	## [br]
	func _get_viewport_size() -> Vector2:
		var viewport: Viewport = get_viewport()
		if viewport == null:
			return Vector2.ZERO

		var viewport_rect: Rect2 = viewport.get_visible_rect()
		return Vector2(viewport_rect.size.x, viewport_rect.size.y)


	## 将请求窗口尺寸限制在最小尺寸与视口留白后最大尺寸之间。
	## [br]
	## @api private
	## [br]
	func _get_clamped_window_size(requested_size: Vector2) -> Vector2:
		var viewport_size: Vector2 = _get_viewport_size()
		if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
			return minimum_window_size

		var max_size: Vector2 = Vector2(
			maxf(
				1.0,
				viewport_size.x - _WINDOW_MARGIN * 2.0
			),
			maxf(
				1.0,
				viewport_size.y - _WINDOW_MARGIN * 2.0
			)
		)
		var min_size: Vector2 = Vector2(
			minf(minimum_window_size.x, max_size.x),
			minf(minimum_window_size.y, max_size.y)
		)
		return Vector2(
			clampf(
				requested_size.x,
				min_size.x,
				max_size.x
			),
			clampf(
				requested_size.y,
				min_size.y,
				max_size.y
			)
		)


	## 将面板尺寸及左上角位置限制在视口内，并保留窗口边缘留白。
	## [br]
	## @api private
	## [br]
	func _clamp_panel_rect() -> void:
		if not is_instance_valid(_panel):
			return

		_panel.size = _get_clamped_window_size(_panel.size)
		var viewport_size: Vector2 = _get_viewport_size()
		var max_position: Vector2 = viewport_size - _panel.size - Vector2(_WINDOW_MARGIN, _WINDOW_MARGIN)
		var safe_max_position: Vector2 = Vector2(
			maxf(_WINDOW_MARGIN, max_position.x),
			maxf(_WINDOW_MARGIN, max_position.y)
		)
		_panel.position = Vector2(
			clampf(
				_panel.position.x,
				_WINDOW_MARGIN,
				safe_max_position.x
			),
			clampf(
				_panel.position.y,
				_WINDOW_MARGIN,
				safe_max_position.y
			)
		)


	## 将缩放手柄可见性、位置和尺寸同步到当前窗口布局。
	## [br]
	## @api private
	## [br]
	func _sync_resize_handle() -> void:
		if not is_instance_valid(_resize_handle) or not is_instance_valid(_panel):
			return

		_resize_handle.visible = windowed
		_resize_handle.position = _panel.position + _panel.size - Vector2(_RESIZE_HANDLE_SIZE, _RESIZE_HANDLE_SIZE)
		_resize_handle.size = Vector2(_RESIZE_HANDLE_SIZE, _RESIZE_HANDLE_SIZE)


	## 处理鼠标释放以终止拖动/缩放，并按当前模式更新面板位置或尺寸。
	## [br]
	## @api private
	## [br]
	func _update_window_interaction(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var button_event: InputEventMouseButton = event
			if button_event.button_index == MOUSE_BUTTON_LEFT and not button_event.pressed:
				_dragging = false
				_resizing = false
				return

		if not (event is InputEventMouseMotion):
			return

		var mouse_position: Vector2 = get_viewport().get_mouse_position()
		if _dragging:
			_panel.position = mouse_position - _drag_offset
			_clamp_panel_rect()
			_sync_resize_handle()
		elif _resizing:
			_panel.size = _resize_origin_size + mouse_position - _resize_origin_mouse
			_clamp_panel_rect()
			_sync_resize_handle()


	## 仅排入一次延迟输出刷新。
	## [br]
	## @api private
	## [br]
	func _queue_flush() -> void:
		if _flush_queued:
			return

		_flush_queued = true
		call_deferred("_flush_pending_lines")


	## 将待处理行移入输出缓冲，修剪行数并重绘文本控件。
	## [br]
	## @api private
	## [br]
	func _flush_pending_lines() -> void:
		_flush_queued = false
		if _pending_lines.is_empty():
			return

		for line: String in _pending_lines:
			_append_packed_string(_output_lines, line)
		_pending_lines.clear()
		_trim_output_lines()
		_render_output()


	## 移除最旧输出行，直至不超过至少为 1 的 max_output_lines。
	## [br]
	## @api private
	## [br]
	func _trim_output_lines() -> void:
		var max_lines: int = maxi(max_output_lines, 1)
		while _output_lines.size() > max_lines:
			_output_lines.remove_at(0)


	## 清空富文本控件并按换行符重绘当前输出缓冲。
	## [br]
	## @api private
	## [br]
	func _render_output() -> void:
		_output.clear()
		if _output_lines.is_empty():
			return

		_output.append_text("\n".join(_output_lines) + "\n")


	## 将历史浏览位置移向较早的一条命令并填入输入框。
	## [br]
	## @api private
	## [br]
	func _show_previous_history() -> void:
		if _command_history.is_empty():
			return
		if _history_index < 0:
			_history_index = _command_history.size() - 1
		else:
			_history_index = maxi(
				_history_index - 1,
				0
			)
		_set_input_text(_command_history[_history_index])


	## 将历史浏览位置移向较新的命令；越过末尾时清空输入框并退出历史浏览。
	## [br]
	## @api private
	## [br]
	func _show_next_history() -> void:
		if _command_history.is_empty() or _history_index < 0:
			return
		_history_index += 1
		if _history_index >= _command_history.size():
			_history_index = -1
			_set_input_text("")
			return
		_set_input_text(_command_history[_history_index])


	## 先尝试参数补全；否则按当前命令前缀补全命令名或列出多个匹配项。
	## [br]
	## @api private
	## [br]
	func _apply_command_completion() -> void:
		var text: String = _input_field.text
		if _try_apply_argument_completion(text):
			return
		if not command_name_provider.is_valid():
			return

		var parts: PackedStringArray = text.split(" ", false)
		var prefix: String = parts[0] if parts.size() > 0 else text
		var names_variant: Variant = command_name_provider.call()
		var names: PackedStringArray = PackedStringArray()
		if names_variant is PackedStringArray:
			names = names_variant
		elif names_variant is Array:
			for name_variant: Variant in names_variant:
				_append_packed_string(
					names,
					GFVariantData.to_text(name_variant)
				)

		var matches: PackedStringArray = PackedStringArray()
		for cmd_name: String in names:
			if cmd_name.begins_with(prefix):
				_append_packed_string(matches, cmd_name)
		if matches.size() == 1:
			_set_input_text(matches[0] + " ")
			return

		if (
			matches.is_empty()
			and fuzzy_completion_enabled
			and not prefix.is_empty()
			and prefix == text
		):
			var search: FuzzySearch = FuzzySearch.new()
			search.max_results = 8
			for candidate: FuzzySearchMatch in search.search_all(prefix, names):
				_append_packed_string(matches, candidate.target)
		if not matches.is_empty():
			append_text("[color=cyan]%s[/color]" % GFConsoleUtility._escape_bbcode_string(", ".join(matches)))


	## 有参数边界且参数补全器有效时调用它，并应用唯一结果或显示多个结果。
	## [br]
	## @api private
	## [br]
	func _try_apply_argument_completion(text: String) -> bool:
		if not command_argument_provider.is_valid() or not _input_has_argument_boundary(text):
			return false

		var suggestions_variant: Variant = command_argument_provider.call(text)
		var suggestions: PackedStringArray = PackedStringArray()
		if suggestions_variant is PackedStringArray:
			suggestions = suggestions_variant
		elif suggestions_variant is Array:
			var suggestion_array: Array = suggestions_variant
			for suggestion_value: Variant in suggestion_array:
				_append_packed_string(
					suggestions,
					GFVariantData.to_text(suggestion_value)
				)

		if suggestions.size() == 1:
			_set_input_text(
				_replace_active_argument(
					text,
					suggestions[0]
				)
			)
			return true
		if suggestions.size() > 1:
			append_text("[color=cyan]%s[/color]" % GFConsoleUtility._escape_bbcode_string(", ".join(suggestions)))
			return true
		return false


	## 检查去除左侧空白后的输入是否包含空格或 Tab。
	## [br]
	## @api private
	## [br]
	func _input_has_argument_boundary(text: String) -> bool:
		var stripped_left: String = text.strip_edges(true, false)
		return stripped_left.find(" ") >= 0 or stripped_left.find("\t") >= 0


	## 编码补全文本并替换当前活动参数，再在其后追加空格。
	## [br]
	## @api private
	## [br]
	func _replace_active_argument(text: String, completion: String) -> String:
		var argument_start: int = GFConsoleUtility._find_active_argument_start(text)
		var encoded_completion: String = GFConsoleUtility._encode_command_argument(completion)
		return text.substr(0, argument_start) + encoded_completion + " "


	## 修剪超出至少保留一项的历史上限，并在索引越界时退出历史浏览。
	## [br]
	## @api private
	## [br]
	func _trim_command_history() -> void:
		var max_size: int = maxi(max_history_size, 1)
		while _command_history.size() > max_size:
			_command_history.remove_at(0)
		if _history_index >= _command_history.size():
			_history_index = -1


	## 设置命令输入文本并将插入光标移至末尾。
	## [br]
	## @api private
	## [br]
	func _set_input_text(text: String) -> void:
		_input_field.text = text
		_input_field.caret_column = text.length()


	## 原地追加输出或历史字符串并显式消费 append 返回值；调用者负责数量限制。
	## [br]
	## @api private
	func _append_packed_string(target: PackedStringArray, value: String) -> void:
		var appended: bool = target.append(value)
		if appended:
			return


	## 构造控件时连接内部回调并消费错误码；此包装不重试，也不主动断开既有连接。
	## [br]
	## @api private
	func _connect_signal(source_signal: Signal, callback: Callable) -> void:
		var connected: int = source_signal.connect(callback)
		if connected == OK:
			return


	# --- 信号处理函数 ---

	## 记录非空提交命令、复位历史浏览状态、发出提交信号并清空输入框。
	## [br]
	## @api private
	## [br]
	func _on_input_submitted(text: String) -> void:
		if text.strip_edges().is_empty():
			return

		_append_packed_string(_command_history, text)
		_trim_command_history()
		_history_index = -1
		command_submitted.emit(text)
		_input_field.clear()


	## 将空过滤文本转换为空集合，否则移除空格并按逗号拆分忽略标签。
	## [br]
	## @api private
	## [br]
	func _on_filter_changed(text: String) -> void:
		if text.is_empty():
			_ignored_tags.clear()
		else:
			_ignored_tags = text.replace(" ", "").split(",", false)


	## 在窗口模式中响应标题栏鼠标输入，记录拖动偏移并转发拖动过程。
	## [br]
	## @api private
	## [br]
	func _on_header_gui_input(event: InputEvent) -> void:
		if not windowed or not is_instance_valid(_panel):
			return

		if event is InputEventMouseButton:
			var button_event: InputEventMouseButton = event
			if button_event.button_index != MOUSE_BUTTON_LEFT:
				return
			_dragging = button_event.pressed
			_resizing = false
			if _dragging:
				_drag_offset = get_viewport().get_mouse_position() - _panel.position
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion and _dragging:
			_update_window_interaction(event)
			get_viewport().set_input_as_handled()


	## 在窗口模式中响应缩放手柄输入，并记录缩放起始鼠标位置和面板尺寸。
	## [br]
	## @api private
	## [br]
	func _on_resize_handle_gui_input(event: InputEvent) -> void:
		if not windowed or not is_instance_valid(_panel):
			return

		if event is InputEventMouseButton:
			var button_event: InputEventMouseButton = event
			if button_event.button_index != MOUSE_BUTTON_LEFT:
				return
			_resizing = button_event.pressed
			_dragging = false
			if _resizing:
				_resize_origin_mouse = get_viewport().get_mouse_position()
				_resize_origin_size = _panel.size
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion and _resizing:
			_update_window_interaction(event)
			get_viewport().set_input_as_handled()
