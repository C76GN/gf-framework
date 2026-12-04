## GFMultiplayerPeerNetworkBackend: 可接管外部 MultiplayerPeer 的通用网络后端。
##
## 平台 Adapter 负责通过 Steam、小游戏或其他 SDK 创建 `MultiplayerPeer`，本类只负责
## GF bytes 边界、轮询、连接事件和所有权。它不依赖任何第三方 SDK 类型。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 10.0.0
class_name GFMultiplayerPeerNetworkBackend
extends GFNetworkBackend


# --- 枚举 ---

## 被接管 Peer 的所有权。
## [br]
## @api public
## [br]
## @since 10.0.0
enum Ownership {
	## Backend 只借用 Peer，释放时不得关闭它。
	BORROWED,
	## Backend 拥有 Peer，释放时负责关闭它。
	OWNED,
}


## Peer 在当前会话中的角色。
## [br]
## @api public
## [br]
## @since 10.0.0
enum Role {
	## Adapter 未声明角色。
	UNKNOWN,
	## 主机或服务器。
	SERVER,
	## 客户端。
	CLIENT,
}


# --- 常量 ---

## 广播 peer 标识。
## [br]
## @api public
## [br]
## @since 10.0.0
const BROADCAST_PEER_ID: int = -1


# --- 公共变量 ---

## 每次 poll 最多派发的入站包数量。小于等于 0 表示不限制。
## [br]
## @api public
## [br]
## @since 10.0.0
var max_packets_per_poll: int = 64


# --- 私有变量 ---

## 当前挂接的 MultiplayerPeer 实例。
## [br]
## @api private
## [br]
var _peer: MultiplayerPeer = null

## 当前 Peer 的资源所有权策略。
## [br]
## @api private
## [br]
var _ownership: Ownership = Ownership.BORROWED

## 当前 Peer 会话的服务器或客户端角色。
## [br]
## @api private
## [br]
var _role: Role = Role.UNKNOWN

## 当前连接使用的端点地址。
## [br]
## @api private
## [br]
var _endpoint: String = ""

## 当前 Peer 是否支持指定传输频道。
## [br]
## @api private
## [br]
var _supports_channels: bool = true

## 当前 Peer 是否支持指定传输模式。
## [br]
## @api private
## [br]
var _supports_transfer_modes: bool = true

## 上次观测到的连接状态，用于识别状态转换。
## [br]
## @api private
## [br]
var _last_status: int = MultiplayerPeer.CONNECTION_DISCONNECTED

## 当前仍被跟踪的远端 peer ID 集合。
## [br]
## @api private
## [br]
var _connected_peer_ids: Dictionary[int, bool] = {}

## Peer 挂接代次，用于使旧会话回调失效。
## [br]
## @api private
## [br]
var _peer_generation: int = 0

## 正在写入的外层数据包及其空闲路由。
## [br]
## @api private
var _active_route: _SendRoute

## 普通发送复用一份路由，只有同步嵌套发送才另存本包的状态。
## [br]
## @api private
var _root_route: _SendRoute = _SendRoute.new()

## 正在读取或设置自定义 Peer 的路由属性。
## [br]
## @api private
var _configuring_route: bool = false

## 路由属性回调期间收到关闭请求，完整恢复后立即执行。
## [br]
## @api private
var _disconnect_after_route: bool = false


# --- 公共方法 ---

## 接管一个已由外部 Adapter 初始化的 MultiplayerPeer。
##
## Peer 必须已经处于 connecting 或 connected。替换现有 Peer 时，旧 Peer 会按其
## ownership 关闭或仅解除借用。若释放回调已接管另一个 Peer，当前调用返回 ERR_BUSY，
## 保留回调提交的新 Peer，调用方继续持有本次未接管的 peer。从 Peer 的路由属性或 put_packet 回调调用此方法会返回 ERR_BUSY，调用方可在最外层 send_bytes 返回后重试。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param peer: 外部创建的 MultiplayerPeer。
## [br]
## @param options: 支持 ownership、role、endpoint、supports_channels 和 supports_transfer_modes。
## [br]
## @schema options: Dictionary adoptable MultiplayerPeer capabilities and ownership.
## [br]
## @return Godot 错误码。
func adopt_peer(peer: MultiplayerPeer, options: Dictionary = {}) -> Error:
	if _configuring_route or _active_route != null:
		return ERR_BUSY
	if peer == null:
		return ERR_INVALID_PARAMETER
	if _peer == peer:
		return ERR_ALREADY_IN_USE
	if not options.has("ownership") or not options.has("role"):
		return ERR_INVALID_PARAMETER
	var ownership_value: Variant = options["ownership"]
	var role_value: Variant = options["role"]
	if not (ownership_value is int) or not (role_value is int):
		return ERR_INVALID_PARAMETER
	var ownership_id: int = ownership_value
	var role_id: int = role_value
	if ownership_id not in [Ownership.BORROWED, Ownership.OWNED]:
		return ERR_INVALID_PARAMETER
	var next_role: Role = _get_role(role_id)
	if next_role == Role.UNKNOWN:
		return ERR_INVALID_PARAMETER
	var status: int = peer.get_connection_status()
	if status == MultiplayerPeer.CONNECTION_DISCONNECTED:
		return ERR_INVALID_PARAMETER
	if _peer != null:
		var detached_generation: int = _peer_generation + 1
		var _released_peer: MultiplayerPeer = _detach_peer(
			true,
			true,
			"peer_replaced"
		)
		if _peer_generation != detached_generation:
			return ERR_BUSY
	_peer_generation += 1
	_peer = peer
	_ownership = _get_ownership(ownership_id)
	_role = next_role
	_endpoint = GFVariantData.get_option_string(options, "endpoint").strip_edges()
	_supports_channels = GFVariantData.get_option_bool(
		options,
		"supports_channels",
		true
	)
	_supports_transfer_modes = GFVariantData.get_option_bool(
		options,
		"supports_transfer_modes",
		true
	)
	_last_status = status
	_reset_transport_metrics()
	_connect_peer_signals()
	if status == MultiplayerPeer.CONNECTION_CONNECTED:
		_emit_connected()
	return OK


## 获取当前 Peer 的借用引用。
##
## 该引用只用于 Provider 状态检查，不得 poll、读取包或装配到 SceneTree.multiplayer；
## Backend 独占 Peer 数据面。需要交给 SceneMultiplayer 时先使用 `take_peer()`。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @return 当前 Peer；未配置时返回 null。
func get_peer() -> MultiplayerPeer:
	return _peer


## 将 Peer 及其关闭责任转移给调用方。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @return 当前 Peer。未配置或仍在发送时返回 null，调用方可在最外层 send_bytes 返回后重试。
func take_peer() -> MultiplayerPeer:
	if _configuring_route or _active_route != null:
		return null
	return _detach_peer(
		false,
		true,
		"peer_taken"
	)


## 检查 Backend 是否拥有当前 Peer。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @return 当前 Peer 存在且 ownership 为 OWNED 时返回 true。
func owns_peer() -> bool:
	return _peer != null and _ownership == Ownership.OWNED


## 获取外部 Peer 的会话接管字段。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @return role 对应的 Session mode、端点和本地 peer ID。
## [br]
## @schema return: Dictionary network session bootstrap fields.
func get_session_bootstrap() -> Dictionary:
	if _peer == null or _role == Role.UNKNOWN:
		return {}
	return {
		"mode": (GFNetworkSession.Mode.HOST if _role == Role.SERVER else GFNetworkSession.Mode.CLIENT),
		"endpoint": _endpoint if not _endpoint.is_empty() else "multiplayer-peer",
		"local_peer_id": _peer.get_unique_id(),
		"metadata": { "backend": "GFMultiplayerPeerNetworkBackend" },
	}


## 断开并释放当前 Peer。
##
## OWNED Peer 会关闭，BORROWED Peer 由外部 Adapter 继续管理。发送回调中请求关闭会等待最外层数据包返回并恢复完整路由。
## [br]
## @api public
## [br]
## @since 10.0.0
func disconnect_backend() -> void:
	if _configuring_route or _active_route != null:
		_disconnect_after_route = _peer != null
		return
	var _released_peer: MultiplayerPeer = _detach_peer(
		true,
		true,
		"closed"
	)


## 发送 bytes。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param peer_id: 目标 peer；-1 表示广播。
## [br]
## @param bytes: 消息 bytes。
## [br]
## @param options: channel 为本包的通道，默认 0。transfer_mode 显式覆盖本包的模式，省略时使用最外层发送前的 Peer 模式。
## [br]
## @schema options: Dictionary generic MultiplayerPeer send options.
## [br]
## @return Godot 错误码。
func send_bytes(
	peer_id: int,
	bytes: PackedByteArray,
	options: Dictionary = {}
) -> Error:
	if _peer == null:
		return ERR_UNCONFIGURED
	if bytes.is_empty():
		return ERR_INVALID_DATA
	if _configuring_route or _disconnect_after_route:
		return ERR_BUSY
	if not _supports_channels and GFVariantData.get_option_int(options, "channel") != 0:
		return ERR_UNAVAILABLE
	if not _supports_transfer_modes and options.has("transfer_mode"):
		return ERR_UNAVAILABLE
	if not _has_valid_transfer_mode(options):
		return ERR_INVALID_PARAMETER
	var sending_peer: MultiplayerPeer = _peer
	var generation: int = _peer_generation
	var parent: _SendRoute = _active_route
	_configuring_route = true
	var status: int = sending_peer.get_connection_status()
	if status == MultiplayerPeer.CONNECTION_DISCONNECTED or generation != _peer_generation:
		_finish_route_change()
		return ERR_CONNECTION_ERROR
	var route: _SendRoute = _root_route if parent == null else _SendRoute.new()
	if parent == null:
		if _supports_transfer_modes:
			route._default_mode = sending_peer.transfer_mode
		if _supports_channels:
			route._idle_channel = sending_peer.transfer_channel
	else:
		route._default_mode = parent._default_mode
		route._idle_channel = parent._idle_channel
	if generation != _peer_generation:
		_finish_route_change()
		return ERR_CONNECTION_ERROR
	route._target = _map_target_peer(peer_id)
	route._channel = GFVariantData.get_option_int(options, "channel")
	route._mode = GFVariantData.get_option_int(
		options,
		"transfer_mode",
		route._default_mode
	) as MultiplayerPeer.TransferMode
	_active_route = route
	_apply_route(
		sending_peer,
		route._target,
		route._channel,
		route._mode,
		generation
	)
	_finish_route_change()
	if generation != _peer_generation:
		return ERR_CONNECTION_ERROR
	var error: Error = sending_peer.put_packet(bytes)
	if generation == _peer_generation:
		_configuring_route = true
		_active_route = parent
		if parent == null:
			_apply_route(
				sending_peer,
				MultiplayerPeer.TARGET_PEER_BROADCAST,
				route._idle_channel,
				route._default_mode,
				generation
			)
		else:
			_apply_route(
				sending_peer,
				parent._target,
				parent._channel,
				parent._mode,
				generation
			)
		_finish_route_change()
		if error == OK and generation == _peer_generation:
			_record_transport_packet_sent(bytes.size())
	return error


## 轮询 Peer 状态和入站包。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param _delta: 本帧时间增量；底层 MultiplayerPeer 自行维护时钟。
func poll(_delta: float) -> void:
	if _configuring_route or _active_route != null:
		return
	if _peer == null:
		return
	_peer.poll()
	_update_connection_status()
	var processed_packets: int = 0
	while (
		_peer != null
		and _peer.get_available_packet_count() > 0
		and (
			max_packets_per_poll <= 0
			or processed_packets < max_packets_per_poll
		)
	):
		var peer_id: int = _peer.get_packet_peer()
		var bytes: PackedByteArray = _peer.get_packet()
		_emit_message_received(peer_id, bytes)
		processed_packets += 1


## 获取 Backend 调试快照。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @return 已脱敏 Backend 状态。
## [br]
## @schema return: Dictionary adoptable MultiplayerPeer backend snapshot.
func get_debug_snapshot() -> Dictionary:
	var status: int = (MultiplayerPeer.CONNECTION_DISCONNECTED if _peer == null else _peer.get_connection_status())
	return GFNetworkDebugTools.sanitize_debug_dictionary(
		{
			"backend": "GFMultiplayerPeerNetworkBackend",
			"available": _peer != null,
			"ownership": _get_ownership_name(_ownership),
			"role": _get_role_name(_role),
			"endpoint": _endpoint,
			"connection_status": status,
			"connection_status_name": _get_status_name(status),
			"connected_peer_count": _connected_peer_ids.size(),
			"available_packet_count": 0 if _peer == null else _peer.get_available_packet_count(),
			"max_packets_per_poll": max_packets_per_poll,
			"supports_channels": _supports_channels,
			"supports_transfer_modes": _supports_transfer_modes,
		}
	)


# --- 可重写钩子 / 虚方法 ---

## 在基础指标上补充当前 MultiplayerPeer 已缓存的待收包数量，不 poll 或取走数据包。
## 未挂接 Peer 或消费一步预算失败时直接返回；本实现最多尝试写入一个可选指标。
## [br]
## @api protected
## [br]
## @since 10.0.0
## [br]
## @param metrics: 基类本次采样创建的有界指标快照，仅追加 RECEIVE_QUEUE_PACKETS。
## [br]
## @param budget: 基类提供的协作预算，读取队列数量并尝试写入前必须成功消费一步。
func _enrich_transport_metrics(metrics: GFNetworkTransportMetrics, budget: GFExecutionBudget) -> void:
	if _peer == null:
		return
	if not budget.consume_steps():
		return
	var _queue_set: bool = metrics.set_metric(
		GFNetworkTransportMetrics.RECEIVE_QUEUE_PACKETS,
		float(_peer.get_available_packet_count())
	)


# --- 私有/辅助方法 ---

## 路由稳定后处理属性回调期间请求的关闭。
## [br]
## @api private
func _finish_route_change() -> void:
	_configuring_route = false
	if _disconnect_after_route and _active_route == null:
		_disconnect_after_route = false
		disconnect_backend()


## 在同一挂接代次内应用一份完整路由。
## [br]
## @api private
func _apply_route(
	peer: MultiplayerPeer,
	target: int,
	channel: int,
	mode: MultiplayerPeer.TransferMode,
	generation: int
) -> void:
	peer.set_target_peer(target)
	if generation == _peer_generation and _supports_channels:
		peer.transfer_channel = channel
	if generation == _peer_generation and _supports_transfer_modes:
		peer.transfer_mode = mode


## 将当前 Peer 的远端连接信号接入后端回调。
## [br]
## @api private
## [br]
func _connect_peer_signals() -> void:
	if _peer == null:
		return
	if not _peer.peer_connected.is_connected(_on_peer_connected):
		var _connected_error: Error = _peer.peer_connected.connect(_on_peer_connected) as Error
	if not _peer.peer_disconnected.is_connected(_on_peer_disconnected):
		var _disconnected_error: Error = _peer.peer_disconnected.connect(_on_peer_disconnected) as Error


## 移除当前 Peer 上由后端建立的信号连接。
## [br]
## @api private
## [br]
func _disconnect_peer_signals() -> void:
	if _peer == null:
		return
	if _peer.peer_connected.is_connected(_on_peer_connected):
		_peer.peer_connected.disconnect(_on_peer_connected)
	if _peer.peer_disconnected.is_connected(_on_peer_disconnected):
		_peer.peer_disconnected.disconnect(_on_peer_disconnected)


## 释放当前 Peer 的信号、角色和指标状态，按所有权关闭旧 Peer，并返回已脱离的实例。
## [br]
## @api private
## [br]
func _detach_peer(
	close_owned: bool,
	should_emit_disconnected: bool,
	reason: String
) -> MultiplayerPeer:
	if _peer == null:
		_emit_tracked_peer_disconnections(
			_take_tracked_peer_ids(),
			_peer_generation
		)
		return null
	var detached_peer: MultiplayerPeer = _peer
	var should_close: bool = close_owned and _ownership == Ownership.OWNED
	_disconnect_peer_signals()
	_peer_generation += 1
	var detached_generation: int = _peer_generation
	_peer = null
	_last_status = MultiplayerPeer.CONNECTION_DISCONNECTED
	_ownership = Ownership.BORROWED
	_role = Role.UNKNOWN
	_endpoint = ""
	_supports_channels = true
	_supports_transfer_modes = true
	_reset_transport_connection()
	var detached_peer_ids: Array[int] = _take_tracked_peer_ids()
	if should_close:
		detached_peer.close()
	_emit_tracked_peer_disconnections(detached_peer_ids, detached_generation)
	if should_emit_disconnected and _peer_generation == detached_generation:
		_emit_disconnected(reason)
	return detached_peer


## 读取状态变化并执行连接完成或断开清理。
## [br]
## @api private
## [br]
func _update_connection_status() -> void:
	if _peer == null:
		return
	var status: int = _peer.get_connection_status()
	if status == _last_status:
		return
	_last_status = status
	match status:
		MultiplayerPeer.CONNECTION_CONNECTED:
			_emit_connected()
		MultiplayerPeer.CONNECTION_DISCONNECTED:
			var _released_peer: MultiplayerPeer = _detach_peer(
				true,
				true,
				"connection_status_disconnected"
			)


## 将框架广播标识转换为 MultiplayerPeer 广播目标。
## [br]
## @api private
## [br]
func _map_target_peer(peer_id: int) -> int:
	return (MultiplayerPeer.TARGET_PEER_BROADCAST if peer_id == BROADCAST_PEER_ID else peer_id)


## 将输入值归一化为 owned 或 borrowed 所有权。
## [br]
## @api private
## [br]
func _get_ownership(value: int) -> Ownership:
	return Ownership.OWNED if value == Ownership.OWNED else Ownership.BORROWED


## 将输入值归一化为已知服务器或客户端角色。
## [br]
## @api private
## [br]
func _get_role(value: int) -> Role:
	match value:
		Role.SERVER:
			return Role.SERVER
		Role.CLIENT:
			return Role.CLIENT
		_:
			return Role.UNKNOWN


## 将 Peer 所有权转换为调试文本。
## [br]
## @api private
## [br]
func _get_ownership_name(value: Ownership) -> String:
	return "owned" if value == Ownership.OWNED else "borrowed"


## 将 Peer 角色转换为调试文本。
## [br]
## @api private
## [br]
func _get_role_name(value: Role) -> String:
	match value:
		Role.SERVER:
			return "server"
		Role.CLIENT:
			return "client"
		_:
			return "unknown"


## 将 MultiplayerPeer 连接状态转换为调试名称。
## [br]
## @api private
## [br]
func _get_status_name(status: int) -> String:
	match status:
		MultiplayerPeer.CONNECTION_DISCONNECTED:
			return "disconnected"
		MultiplayerPeer.CONNECTION_CONNECTING:
			return "connecting"
		MultiplayerPeer.CONNECTION_CONNECTED:
			return "connected"
		_:
			return "unknown"


## 按 ID 排序取出并清空当前跟踪的 peer 集合。
## [br]
## @api private
## [br]
func _take_tracked_peer_ids() -> Array[int]:
	var peer_ids: Array[int] = []
	for peer_id: int in _connected_peer_ids.keys():
		peer_ids.append(peer_id)
	peer_ids.sort()
	_connected_peer_ids.clear()
	return peer_ids


## 逐个转发断开通知，并在 Peer 代次变化时停止派发。
## [br]
## @api private
## [br]
func _emit_tracked_peer_disconnections(peer_ids: Array[int], generation: int) -> void:
	for peer_id: int in peer_ids:
		if generation != _peer_generation:
			return
		_emit_peer_disconnected(peer_id)


# --- 信号处理函数 ---

## 登记新连接的 peer 并转发连接信号。
## [br]
## @api private
## [br]
func _on_peer_connected(peer_id: int) -> void:
	_connected_peer_ids[peer_id] = true
	_emit_peer_connected(peer_id)


## 移除已断开的 peer 记录并转发断开信号。
## [br]
## @api private
## [br]
func _on_peer_disconnected(peer_id: int) -> void:
	var _erased: bool = _connected_peer_ids.erase(peer_id)
	_emit_peer_disconnected(peer_id)


# --- 内部类 ---

## 一次同步发送的路由和外层开始前的 Peer 设置。
## [br]
## @api private
class _SendRoute extends RefCounted:


	# --- 私有变量 ---

	## 当前包的目标。
	## [br]
	## @api private
	var _target: int

	## 当前包的通道。
	## [br]
	## @api private
	var _channel: int

	## 当前包的传输模式。
	## [br]
	## @api private
	var _mode: MultiplayerPeer.TransferMode

	## 空闲时的通道。
	## [br]
	## @api private
	var _idle_channel: int

	## 整个同步调用栈共享的默认模式。
	## [br]
	## @api private
	var _default_mode: MultiplayerPeer.TransferMode
