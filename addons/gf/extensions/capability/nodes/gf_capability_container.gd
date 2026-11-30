## GFCapabilityContainer: 场景树中的能力组件容器。
##
## 将该节点作为某个 Node 的子节点后，容器内带脚本的子节点会被注册为父节点的能力。
## 容器通过当前架构的 GFCapabilityRegistry 登记能力。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFCapabilityContainer
extends Node


# --- 常量 ---

## 提供有效实例节点解析的 Guard 脚本。
## [br]
## @api private
const _INSTANCE_GUARD: Script = preload("res://addons/gf/kernel/core/gf_instance_guard.gd")


# --- 导出变量 ---

## 是否在进入场景树后自动注册已有子节点。
## [br]
## @api public
@export var auto_register_children: bool = true

## 是否在子节点顺序变化时自动注册新增子节点。
## [br]
## @api public
@export var watch_child_changes: bool = true


# --- 私有变量 ---

## 已注册子节点的脚本、弱引用和退出信号回调记录。
## [br]
## @api private
var _registered_children: Dictionary = {}

## 正在登记或注销的子节点。其余子节点仍可在依赖回调中被发现。
## [br]
## @api private
var _changing_children: Dictionary[int, bool] = {}

## 对尚待注销的子节点标记本次挂载，离开容器后再次加入会得到新标记。
## [br]
## @api private
var _child_attachments: Dictionary[int, RefCounted] = {}

## 是否正在扫描并注册子节点。
## [br]
## @api private
var _is_registering_children: bool = false

## 离开接收者期间拒绝回调重新登记即将退出的子节点。
## [br]
## @api private
var _is_unregistering_children: bool = false

## 是否已有延迟子节点扫描排入队列。
## [br]
## @api private
var _register_children_deferred_queued: bool = false


# --- Godot 生命周期方法 ---

func _enter_tree() -> void:
	if not child_order_changed.is_connected(_on_child_order_changed):
		_connect_signal(child_order_changed, _on_child_order_changed)

	if auto_register_children:
		_register_children(false)
		_queue_register_children()


func _exit_tree() -> void:
	_unregister_registered_children()
	_child_attachments.clear()
	if child_order_changed.is_connected(_on_child_order_changed):
		child_order_changed.disconnect(_on_child_order_changed)
	_registered_children.clear()
	_is_registering_children = false
	_register_children_deferred_queued = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_UNPARENTED:
		_unregister_registered_children()
		_child_attachments.clear()


# --- 公共方法 ---

## 获取容器服务的能力接收者。
## [br]
## @api public
## [br]
## @return: 容器的父节点；容器尚未挂载时返回 null。
func get_receiver() -> Node:
	return get_parent()


## 立即扫描并注册容器中的子节点能力。
## [br]
## @api public
func register_children_now() -> void:
	_register_children()


# --- 框架内部方法 ---

## 标识子节点与当前接收者的一次连续挂载，供延迟注销区分普通查询与重新挂载。
## [br]
## @api framework_internal
## [br]
## @param child: 要追踪的直接子节点。
## [br]
## @return: 这次挂载的标记，子节点已离开时返回 null。
func get_child_attachment_for_framework(child: Node) -> RefCounted:
	if not is_instance_valid(child) or child.get_parent() != self:
		return null
	var child_id: int = child.get_instance_id()
	if not _child_attachments.has(child_id):
		_child_attachments[child_id] = RefCounted.new()
		if not child_order_changed.is_connected(_on_child_order_changed):
			_connect_signal(child_order_changed, _on_child_order_changed)
	return _child_attachments[child_id]


## 为查询发现的子节点建立场景登记，后续扫描复用原记录。
## [br]
## @api framework_internal
## [br]
## @param child: 容器中被发现的子节点。
## [br]
## @param fallback: 离线对象尚无架构服务时使用的查询服务。
func sync_scene_child_for_framework(child: Node, fallback: GFCapabilityRegistry) -> void:
	if not is_instance_valid(child) or child.get_parent() != self:
		return
	var child_id: int = child.get_instance_id()
	if _registered_children.has(child_id) or _changing_children.has(child_id):
		return
	var registry: GFCapabilityRegistry = _get_registry(null if is_inside_tree() else fallback)
	if registry != null:
		_register_child(
			get_receiver(),
			child,
			registry
		)


# --- 私有/辅助方法 ---

## 去重后排入一次延迟子节点注册扫描。
## [br]
## @api private
func _queue_register_children() -> void:
	if _register_children_deferred_queued:
		return

	_register_children_deferred_queued = true
	call_deferred("_register_children_deferred")


## 清除排队标记并在仍位于场景树时扫描子节点。
## [br]
## @api private
func _register_children_deferred() -> void:
	_register_children_deferred_queued = false
	if not is_inside_tree():
		return

	_register_children(true)


## 为未登记且带脚本的子节点注册能力并连接树退出回调。
## [br]
## @api private
func _register_children(warn_if_missing_utility: bool = true) -> void:
	if _is_registering_children:
		return

	var receiver: Node = get_receiver()
	if not is_instance_valid(receiver):
		return

	var registry: GFCapabilityRegistry = _get_registry()
	if registry == null:
		if warn_if_missing_utility:
			push_warning("[GFCapabilityContainer][capability_container.missing_capability_utility] Cannot register child node capabilities: No capability registry is available in the current architecture.")
		return

	_is_registering_children = true
	for child: Node in get_children():
		if not is_instance_valid(receiver) or receiver != get_receiver():
			break
		_register_child(
			receiver,
			child,
			registry
		)
	_is_registering_children = false


## 单个子节点只登记一次，回调移走对象时将凭证交还原服务。
## [br]
## @api private
func _register_child(
	receiver: Node,
	child: Node,
	registry: GFCapabilityRegistry
) -> void:
	if (
		_is_unregistering_children
		or not is_instance_valid(receiver)
		or not is_instance_valid(child)
		or child.get_parent() != self
	):
		return
	var child_id: int = child.get_instance_id()
	if _registered_children.has(child_id) or _changing_children.has(child_id):
		return
	var child_script: Script = _get_node_script(child)
	if child_script == null:
		return
	_changing_children[child_id] = true
	var started_in_tree: bool = is_inside_tree()
	var registration: RefCounted = registry.register_scene_child(
		receiver,
		child,
		child_script,
		false
	)
	if registration != null:
		if (
			is_instance_valid(receiver)
			and receiver == get_receiver()
			and not receiver.is_queued_for_deletion()
			and is_instance_valid(child)
			and child.get_parent() == self
			and not child.is_queued_for_deletion()
			and not is_queued_for_deletion()
			and (
				not started_in_tree
				or is_inside_tree()
			)
		):
			var exiting: Callable = _on_registered_child_tree_exiting.bind(child_id)
			_connect_signal(child.tree_exiting, exiting)
			if not child_order_changed.is_connected(_on_child_order_changed):
				_connect_signal(child_order_changed, _on_child_order_changed)
			_registered_children[child_id] = {
				"script": child_script,
				"ref": weakref(child),
				"receiver": weakref(receiver),
				"registry": registry,
				"registration": registration,
				"tree_exiting": exiting,
			}
		elif is_instance_valid(receiver):
			registry.unregister_scene_child(
				receiver,
				child_script,
				registration
			)
	var _done: bool = _changing_children.erase(child_id)


## 按保存的子节点记录注销仍由该容器登记的能力。
## [br]
## @api private
func _unregister_registered_children() -> void:
	if _registered_children.is_empty() or _is_unregistering_children:
		return

	_is_unregistering_children = true
	var child_ids: Array = _registered_children.keys()
	for child_id_variant: Variant in child_ids:
		_unregister_child_record(GFVariantData.to_int(child_id_variant))
	_is_unregistering_children = false


## 从最近的架构查找负责场景能力登记的协议实现。
## [br]
## @api private
func _get_registry(fallback: GFCapabilityRegistry = null) -> GFCapabilityRegistry:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return fallback
	var utility: Object = architecture.find_utility_implementation_for_framework(GFCapabilityRegistry, fallback)
	if utility is GFCapabilityRegistry:
		return utility
	return null


## 查找最近节点上下文的架构，未找到时回退到 Autoload。
## [br]
## @api private
func _get_architecture_or_null() -> GFArchitecture:
	var current_node: Node = self
	while current_node != null:
		if current_node is GFNodeContext:
			var context: GFNodeContext = current_node
			var context_architecture: GFArchitecture = context.get_architecture()
			if context_architecture != null:
				return context_architecture
		current_node = current_node.get_parent()

	return GFAutoload.get_architecture_or_null()


## 移除子节点登记、断开退出信号，并注销仍对应的能力实例。
## [br]
## @api private
func _unregister_child_record(child_id: int) -> void:
	if not _registered_children.has(child_id):
		return

	var record: Dictionary = GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			_registered_children,
			child_id,
			{}
		)
	)
	_erase_dictionary_key(_registered_children, child_id)
	if record.is_empty():
		return

	var child_ref: WeakRef = _get_weak_ref_value(GFVariantData.get_option_value(record, "ref"))
	var child: Node = _get_live_node_from_ref(child_ref)
	var exiting_callback: Callable = _get_callable_value(GFVariantData.get_option_value(record, "tree_exiting"))
	if (
		child != null
		and exiting_callback.is_valid()
		and child.tree_exiting.is_connected(exiting_callback)
	):
		child.tree_exiting.disconnect(exiting_callback)

	var child_script: Script = _get_script_value(GFVariantData.get_option_value(record, "script"))
	if child_script == null:
		return
	var receiver: Node = _get_live_node_from_ref(_get_weak_ref_value(record.get("receiver")))
	var provider: Variant = record.get("registry")
	if (
		is_instance_valid(receiver)
		and is_instance_valid(provider)
		and provider is GFCapabilityRegistry
	):
		var registry: GFCapabilityRegistry = provider
		var registration: Variant = record.get("registration")
		if registration is RefCounted:
			var ticket: RefCounted = registration
			_changing_children[child_id] = true
			registry.unregister_scene_child(
				receiver,
				child_script,
				ticket
			)
			var _done: bool = _changing_children.erase(child_id)


## 读取节点脚本并收窄为 Script。
## [br]
## @api private
func _get_node_script(node: Node) -> Script:
	var script_value: Variant = node.get_script()
	return _get_script_value(script_value)


## 通过 Guard 从弱引用解析有效 Node。
## [br]
## @api private
func _get_live_node_from_ref(source_ref: WeakRef) -> Node:
	var result: Variant = _INSTANCE_GUARD.call("_get_live_node_from_ref", source_ref)
	if result is Node:
		var node: Node = result
		return node
	return null


## 将 Variant 收窄为 WeakRef，其他类型返回 null。
## [br]
## @api private
func _get_weak_ref_value(value: Variant) -> WeakRef:
	if value is WeakRef:
		var source_ref: WeakRef = value
		return source_ref
	return null


## 将 Variant 收窄为 Callable，无效时返回空 Callable。
## [br]
## @api private
func _get_callable_value(value: Variant) -> Callable:
	if value is Callable:
		var callback: Callable = value
		return callback
	return Callable()


## 将 Variant 收窄为 Script，其他类型返回 null。
## [br]
## @api private
func _get_script_value(value: Variant) -> Script:
	if value is Script:
		var script: Script = value
		return script
	return null


## 尝试连接指定信号与回调。
## [br]
## @api private
func _connect_signal(source_signal: Signal, callback: Callable) -> void:
	var connected: int = source_signal.connect(callback)
	if connected == OK:
		return


## 从字典中移除指定键。
## [br]
## @api private
func _erase_dictionary_key(source: Dictionary, key: Variant) -> void:
	var erased: bool = source.erase(key)
	if erased:
		return


# --- 信号处理函数 ---

## 仅在监听已开启且容器在树中时同步登记现有子项，再排队补做登记。
## [br]
## @api private
func _on_child_order_changed() -> void:
	if not _child_attachments.is_empty():
		var present: Dictionary[int, RefCounted] = {}
		for child: Node in get_children():
			var child_id: int = child.get_instance_id()
			if _child_attachments.has(child_id):
				present[child_id] = _child_attachments[child_id]
		_child_attachments = present
	if not is_inside_tree():
		for child_id: int in _registered_children.keys():
			var record: Dictionary = _registered_children.get(child_id, {})
			var child: Node = _get_live_node_from_ref(_get_weak_ref_value(record.get("ref")))
			if child == null or child.get_parent() != self:
				_unregister_child_record(child_id)
	if watch_child_changes and is_inside_tree():
		_register_children(false)
		_queue_register_children()


## 子项退出时撤销其能力登记；接收者或能力工具已不可用时只移除本地记录。
## [br]
## @api private
func _on_registered_child_tree_exiting(child_id: int) -> void:
	_unregister_child_record(child_id)
