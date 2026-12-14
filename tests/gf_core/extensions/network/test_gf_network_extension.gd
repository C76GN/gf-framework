## 测试 GF 网络抽象的消息编码、后端桥接与限流器。
extends GutTest

const _GENERATOR_OUTPUT_TEST_SUPPORT = preload("res://tests/gf_core/support/gf_generator_output_test_support.gd")


class ClosingHookPeer extends MultiplayerPeerExtension:
	var close_hook: Callable = Callable()

	func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
		return MultiplayerPeer.CONNECTION_CONNECTED


	func _get_unique_id() -> int:
		return 1


	func _is_server() -> bool:
		return true


	func _close() -> void:
		if close_hook.is_valid():
			close_hook.call()


class ReentrantSendPeer extends ClosingHookPeer:
	var target_id: int
	var channel: int
	var mode: MultiplayerPeer.TransferMode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	var packet_hook: Callable
	var on_broadcast: Callable
	var routes: Array = []

	func _set_target_peer(id: int) -> void:
		target_id = id
		if id == MultiplayerPeer.TARGET_PEER_BROADCAST and on_broadcast.is_valid():
			on_broadcast.call()


	func _get_transfer_channel() -> int:
		return channel


	func _set_transfer_channel(value: int) -> void:
		channel = value


	func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
		return mode


	func _set_transfer_mode(value: MultiplayerPeer.TransferMode) -> void:
		mode = value


	func _put_packet_script(bytes: PackedByteArray) -> Error:
		if bytes[0] == 1:
			packet_hook.call()
		routes.append(
			[
				bytes[0],
				target_id,
				channel,
				mode,
			]
		)
		return OK


func test_nested_packet_uses_its_own_mode_and_restores_the_outer_route() -> void:
	var peer: ReentrantSendPeer = ReentrantSendPeer.new()
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	assert_eq(
		backend.adopt_peer(
			peer,
			{ "ownership": GFMultiplayerPeerNetworkBackend.Ownership.BORROWED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER }
		),
		OK
	)
	peer.packet_hook = func() -> void:
		assert_eq(
			backend.send_bytes(
				3,
				PackedByteArray([2]),
				{ "channel": 2 }
			),
			OK
		)
	var options: Dictionary = { "transfer_mode": MultiplayerPeer.TRANSFER_MODE_UNRELIABLE, "channel": 1 }
	assert_eq(
		backend.send_bytes(
			4,
			PackedByteArray([1]),
			options
		),
		OK
	)
	assert_eq(
		peer.routes,
		[
			[
				2,
				3,
				2,
				MultiplayerPeer.TRANSFER_MODE_RELIABLE,
			],
			[
				1,
				4,
				1,
				MultiplayerPeer.TRANSFER_MODE_UNRELIABLE,
			],
		]
	)
	assert_eq(peer.mode, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	assert_eq(peer.target_id, MultiplayerPeer.TARGET_PEER_BROADCAST)
	peer.packet_hook = Callable()
	var _detached: MultiplayerPeer = backend.take_peer()


func test_peer_take_and_replacement_wait_for_the_complete_idle_route() -> void:
	var peer: ReentrantSendPeer = ReentrantSendPeer.new()
	var next: ReentrantSendPeer = ReentrantSendPeer.new()
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	var options: Dictionary = { "ownership": GFMultiplayerPeerNetworkBackend.Ownership.OWNED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER }
	assert_eq(
		backend.adopt_peer(peer, options),
		OK
	)
	var seen: Array = []
	peer.on_broadcast = func() -> void:
		seen.append(backend.take_peer())
		seen.append(backend.adopt_peer(next, options))
	peer.packet_hook = func() -> void:
		assert_null(backend.take_peer())
		assert_eq(
			backend.adopt_peer(next, options),
			ERR_BUSY
		)
		backend.disconnect_backend()
	assert_eq(
		backend.send_bytes(
			2,
			PackedByteArray([1]),
			{ "channel": 4, "transfer_mode": MultiplayerPeer.TRANSFER_MODE_UNRELIABLE }
		),
		OK
	)
	assert_eq(
		seen,
		[null, ERR_BUSY]
	)
	assert_eq(
		peer.routes,
		[
			[
				1,
				2,
				4,
				MultiplayerPeer.TRANSFER_MODE_UNRELIABLE,
			],
		]
	)
	assert_eq(peer.channel, 0)
	assert_eq(peer.mode, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	assert_null(backend.get_peer())
	assert_eq(
		backend.adopt_peer(next, options),
		OK
	)
	assert_true(backend.owns_peer())
	peer.packet_hook = Callable()
	peer.on_broadcast = Callable()
	next.on_broadcast = func() -> void:
		assert_null(backend.take_peer())
		backend.disconnect_backend()
	assert_eq(
		backend.send_bytes(
			2,
			PackedByteArray([2]),
			{ "channel": 3 }
		),
		OK
	)
	assert_null(backend.get_peer())
	assert_eq(
		next.routes,
		[
			[
				2,
				2,
				3,
				MultiplayerPeer.TRANSFER_MODE_RELIABLE,
			],
		]
	)
	assert_eq(next.channel, 0)
	next.on_broadcast = Callable()


func test_multiplayer_close_callback_cannot_disconnect_new_peer_ids() -> void:
	for replace_outer: bool in [false, true]:
		var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
		var first: ClosingHookPeer = ClosingHookPeer.new()
		var replacement: OfflineMultiplayerPeer = OfflineMultiplayerPeer.new()
		var outer_peer: OfflineMultiplayerPeer = OfflineMultiplayerPeer.new()
		var options: Dictionary = { "ownership": GFMultiplayerPeerNetworkBackend.Ownership.OWNED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
		assert_eq(
			backend.adopt_peer(first, options),
			OK
		)
		first.peer_connected.emit(2)
		var disconnected_ids: Array[int] = []
		var listener: Callable = func(peer_id: int) -> void:
			disconnected_ids.append(peer_id)
		var _connected: int = backend.peer_disconnected.connect(listener)
		first.close_hook = func() -> void:
			assert_eq(
				backend.adopt_peer(replacement, options),
				OK
			)
			replacement.peer_connected.emit(77)
		if replace_outer:
			assert_eq(
				backend.adopt_peer(outer_peer, options),
				ERR_BUSY
			)
		else:
			backend.disconnect_backend()
		assert_same(
			backend.get_peer(),
			replacement
		)
		assert_true(backend.owns_peer())
		assert_true(backend.is_backend_connected())
		assert_false(disconnected_ids.has(77))
		assert_eq(
			GFVariantData.get_option_int(
				backend.get_debug_snapshot(),
				"connected_peer_count"
			),
			1
		)
		backend.disconnect_backend()
		assert_eq(
			disconnected_ids.count(77),
			1
		)
		assert_eq(
			GFVariantData.get_option_int(
				backend.get_debug_snapshot(),
				"connected_peer_count"
			),
			0
		)
		first.close_hook = Callable()
		backend.peer_disconnected.disconnect(listener)


func test_optional_contract_field_rejects_explicit_null_unless_allowed() -> void:
	var field: GFNetworkContractField = GFNetworkContractField.new()
	field.field_name = &"optional"
	field.required = false
	field.allow_null = false
	assert_false(
		GFVariantData.get_option_bool(
			field.validate_value(null),
			"ok"
		)
	)
	field.allow_null = true
	assert_true(
		GFVariantData.get_option_bool(
			field.validate_value(null),
			"ok"
		)
	)


func test_discovery_expiry_rechecks_deadline_after_lost_callback_refresh() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var records: Array[Dictionary] = []
	for index: int in 2:
		var advertisement: Dictionary = discovery.make_advertisement(
			&"test",
			"ws://localhost:%d" % (1000 + index),
			{},
			{ "ttl_seconds": 1.0, "sequence": 1 }
		)
		records.append(advertisement)
		var _accepted: Dictionary = discovery.accept_advertisement(advertisement)
	var lost: Array[String] = []
	var callback: Callable = func(
		key: String,
		_record: Dictionary,
		_reason: String
	) -> void:
		lost.append(key)
		if lost.size() == 1:
			for advertisement: Dictionary in records:
				var other_key: String = GFNetworkServiceDiscovery.make_service_key(
					&"test",
					GFVariantData.get_option_string(advertisement, "endpoint")
				)
				if other_key != key:
					advertisement["sequence"] = 2
					advertisement["ttl_seconds"] = 5.0
					var _refreshed: Dictionary = discovery.accept_advertisement(advertisement)
	var _connection: int = discovery.service_lost.connect(callback)
	discovery.tick(1.1)
	assert_eq(
		lost.size(),
		1
	)
	assert_eq(
		discovery.get_services().size(),
		1
	)
	discovery.service_lost.disconnect(callback)


func test_multiplayer_detach_preserves_peer_adopted_by_disconnect_callback() -> void:
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	var first: OfflineMultiplayerPeer = OfflineMultiplayerPeer.new()
	var replacement: OfflineMultiplayerPeer = OfflineMultiplayerPeer.new()
	var options: Dictionary = { "ownership": GFMultiplayerPeerNetworkBackend.Ownership.OWNED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
	assert_eq(
		backend.adopt_peer(first, options),
		OK
	)
	backend._on_peer_connected(2)
	var adopted: Array[Error] = []
	var callback: Callable = func(_peer_id: int) -> void:
		adopted.append(backend.adopt_peer(replacement, options))
	var _connection: int = backend.peer_disconnected.connect(callback)
	backend.disconnect_backend()
	assert_eq(
		adopted,
		[OK]
	)
	assert_same(
		backend.get_peer(),
		replacement
	)
	assert_true(backend.owns_peer())
	assert_true(backend.is_backend_connected())
	backend.peer_disconnected.disconnect(callback)
	backend.disconnect_backend()


# --- 常量 ---

const GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT = preload("res://tests/gf_core/support/gf_transient_gdscript_test_support.gd")


# --- 辅助类 ---

class FakeBackend extends GFNetworkBackend:
	var host_call_count: int = 0
	var connect_call_count: int = 0
	var sent_peer_id: int = 0
	var sent_bytes: PackedByteArray = PackedByteArray()
	var sent_options: Dictionary = {}
	var disconnected_by_utility: bool = false

	func send_bytes(
		peer_id: int,
		bytes: PackedByteArray,
		options: Dictionary = {}
	) -> Error:
		sent_peer_id = peer_id
		sent_bytes = bytes
		sent_options = options.duplicate(true)
		_record_transport_packet_sent(bytes.size())
		return OK


	func host(_options: Dictionary = {}) -> Error:
		host_call_count += 1
		return OK


	func connect_to_endpoint(_endpoint: String, _options: Dictionary = {}) -> Error:
		connect_call_count += 1
		return OK


	func disconnect_backend() -> void:
		disconnected_by_utility = true
		disconnected.emit("closed")


	func emit_packet_for_test(peer_id: int, bytes: PackedByteArray) -> void:
		_emit_message_received(peer_id, bytes)


	func mark_connected_at_zero_for_test() -> void:
		_transport_connected = true
		_transport_connected_at_msec = 0


class ReentrantBootstrapBackend extends FakeBackend:
	var bootstrap_callback: Callable
	var connected_probe_callback: Callable

	func get_session_bootstrap() -> Dictionary:
		if bootstrap_callback.is_valid():
			var callback: Callable = bootstrap_callback
			bootstrap_callback = Callable()
			var _callback_result: Variant = callback.call()
		return { "mode": GFNetworkSession.Mode.HOST, "endpoint": "old-bootstrap" }


	func is_backend_connected() -> bool:
		if not connected_probe_callback.is_valid():
			return super.is_backend_connected()
		var callback: Callable = connected_probe_callback
		connected_probe_callback = Callable()
		var _callback_result: Variant = callback.call()
		return true


class BoundedMetricsBackend extends FakeBackend:
	var rejected_metric_count: int = 0

	func _enrich_transport_metrics(metrics: GFNetworkTransportMetrics, budget: GFExecutionBudget) -> void:
		for index: int in range(GFNetworkTransportMetrics.ABSOLUTE_MAX_CUSTOM_METRIC_COUNT + 1):
			if not budget.consume_steps():
				return
			var metric_set: bool = metrics.set_metric(
				StringName("custom_%02d" % index),
				float(index)
			)
			if not metric_set:
				rejected_metric_count += 1
				return


class BudgetViolatingMetricsBackend extends FakeBackend:
	func _enrich_transport_metrics(metrics: GFNetworkTransportMetrics, budget: GFExecutionBudget) -> void:
		for index: int in range(GFNetworkTransportMetrics.ABSOLUTE_MAX_METRIC_COUNT + 1):
			if not budget.consume_steps():
				return
			if index == 0:
				var _metric_set: bool = metrics.set_metric(&"must_be_discarded", 1.0)


class UnbudgetedMetricsBackend extends FakeBackend:
	func _enrich_transport_metrics(metrics: GFNetworkTransportMetrics, _budget: GFExecutionBudget) -> void:
		var _metric_set: bool = metrics.set_metric(&"unbudgeted_metric", 1.0)


class ReplacingBaseMetricsBackend extends FakeBackend:
	func _enrich_transport_metrics(metrics: GFNetworkTransportMetrics, budget: GFExecutionBudget) -> void:
		if not budget.consume_steps():
			return
		var _base_cleared: bool = metrics.clear_metric(GFNetworkTransportMetrics.BYTES_SENT)
		var _replacement_set: bool = metrics.set_metric(&"replacement_metric", 1.0)


class EagerConnectedBackend extends FakeBackend:
	func host(_options: Dictionary = {}) -> Error:
		connected.emit()
		return OK


class FailingHostBackend extends FakeBackend:
	func host(_options: Dictionary = {}) -> Error:
		return ERR_CANT_CREATE


class ScriptedAcceptWebSocketBackend extends GFWebSocketNetworkBackend:
	var pending_accept_attempts: int = 0
	var stream_accept_result: Error = ERR_CANT_CONNECT

	func configure_for_test(
		server_capacity: int,
		pending_attempts: int,
		accept_result: Error = ERR_CANT_CONNECT
	) -> void:
		_server = TCPServer.new()
		_mode = Mode.SERVER
		_server_capacity = server_capacity
		pending_accept_attempts = pending_attempts
		stream_accept_result = accept_result


	func _is_server_connection_available() -> bool:
		return pending_accept_attempts > 0


	func _take_server_connection() -> StreamPeerTCP:
		pending_accept_attempts -= 1
		return StreamPeerTCP.new()


	func _accept_server_stream(_peer: WebSocketPeer, _stream: StreamPeerTCP) -> Error:
		return stream_accept_result


class ScriptedHandshakeWebSocketBackend extends ScriptedAcceptWebSocketBackend:
	var now_msec: int = 0

	func _get_ticks_msec() -> int:
		return now_msec


	func _get_server_peer_ready_state(_peer_id: int, _peer: WebSocketPeer) -> int:
		return WebSocketPeer.STATE_CONNECTING


class FactoryTrackingWebSocketBackend extends GFWebSocketNetworkBackend:
	var tcp_server_create_count: int = 0
	var websocket_peer_create_count: int = 0

	func configure_existing_client_for_test(peer: WebSocketPeer, endpoint: String) -> void:
		_client = peer
		_mode = Mode.CLIENT
		_endpoint = endpoint


	func _create_tcp_server() -> TCPServer:
		tcp_server_create_count += 1
		return TCPServer.new()


	func _create_websocket_peer() -> WebSocketPeer:
		websocket_peer_create_count += 1
		return WebSocketPeer.new()


class ScriptedPacketWebSocketBackend extends GFWebSocketNetworkBackend:
	var pending_packets_by_peer: Dictionary[int, int] = {}
	var serviced_peer_ids: Array[int] = []
	var expand_budgets_on_first_service: bool = false

	func configure_for_test(peer_ids: Array[int], packets_per_peer: int) -> void:
		_mode = Mode.SERVER
		_server_capacity = peer_ids.size()
		for peer_id: int in peer_ids:
			_peers[peer_id] = WebSocketPeer.new()
			_service_peer_ids.append(peer_id)
			pending_packets_by_peer[peer_id] = packets_per_peer


	func _service_server_peer(
		peer_id: int,
		_peer: WebSocketPeer,
		packet_limit: int
	) -> int:
		if expand_budgets_on_first_service and serviced_peer_ids.is_empty():
			max_packets_per_peer_per_poll = (ABSOLUTE_MAX_PACKETS_PER_PEER_PER_POLL)
			max_packets_per_poll = ABSOLUTE_MAX_PACKETS_PER_POLL
			max_service_peers_per_poll = ABSOLUTE_MAX_SERVICE_PEERS_PER_POLL
		serviced_peer_ids.append(peer_id)
		var pending_packets: int = GFVariantData.to_int(pending_packets_by_peer.get(peer_id, 0))
		var processed_packets: int = mini(pending_packets, packet_limit)
		pending_packets_by_peer[peer_id] = pending_packets - processed_packets
		return processed_packets


	func _server_peer_has_available_packets(peer_id: int, _peer: WebSocketPeer) -> bool:
		return ((GFVariantData.to_int(pending_packets_by_peer.get(peer_id, 0))) > 0)


class ReentrantLifecycleWebSocketBackend extends GFWebSocketNetworkBackend:
	var client_ready_state: int = WebSocketPeer.STATE_OPEN
	var server_ready_states: Dictionary[int, int] = {}
	var packet_queues: Dictionary[int, Array] = {}

	func start_scripted_client(
		endpoint: String,
		packets: Array,
		was_open: bool = false
	) -> void:
		_close_all(false)
		_client = WebSocketPeer.new()
		_mode = Mode.CLIENT
		_endpoint = endpoint
		_client_was_open = was_open
		client_ready_state = WebSocketPeer.STATE_OPEN
		server_ready_states.clear()
		packet_queues.clear()
		packet_queues[SERVER_PEER_ID] = packets
		_reset_transport_metrics()


	func start_scripted_server(
		endpoint: String,
		peer_id: int = 0,
		packets: Array = [],
		mark_open: bool = false
	) -> void:
		_close_all(false)
		_mode = Mode.SERVER
		_endpoint = endpoint
		_server_capacity = 8
		server_ready_states.clear()
		packet_queues.clear()
		_reset_transport_metrics()
		if peer_id <= 0:
			return
		var peer: WebSocketPeer = WebSocketPeer.new()
		_peers[peer_id] = peer
		_service_peer_ids.append(peer_id)
		server_ready_states[peer_id] = WebSocketPeer.STATE_OPEN
		packet_queues[peer_id] = packets
		if mark_open:
			_open_peer_ids[peer_id] = true


	func start_scripted_server_with_open_peers(endpoint: String, peer_ids: Array[int]) -> void:
		start_scripted_server(endpoint)
		for peer_id: int in peer_ids:
			var peer: WebSocketPeer = WebSocketPeer.new()
			_peers[peer_id] = peer
			_service_peer_ids.append(peer_id)
			server_ready_states[peer_id] = WebSocketPeer.STATE_OPEN
			packet_queues[peer_id] = []
			_open_peer_ids[peer_id] = true


	func _poll_client_peer(_peer: WebSocketPeer) -> void:
		pass


	func _get_client_ready_state(_peer: WebSocketPeer) -> int:
		return client_ready_state


	func _get_server_peer_ready_state(peer_id: int, _peer: WebSocketPeer) -> int:
		return GFVariantData.to_int(server_ready_states.get(peer_id, WebSocketPeer.STATE_CLOSED))


	func _get_peer_available_packet_count(peer_id: int, _peer: WebSocketPeer) -> int:
		var queue_value: Variant = packet_queues.get(peer_id)
		if queue_value is Array:
			var queue: Array = queue_value
			return queue.size()
		return 0


	func _get_peer_packet(peer_id: int, _peer: WebSocketPeer) -> PackedByteArray:
		var queue_value: Variant = packet_queues.get(peer_id)
		if not queue_value is Array:
			return PackedByteArray()
		var queue: Array = queue_value
		if queue.is_empty():
			return PackedByteArray()
		var packet_value: Variant = queue.pop_front()
		return (packet_value if packet_value is PackedByteArray else PackedByteArray())


	func _server_peer_has_available_packets(peer_id: int, peer: WebSocketPeer) -> bool:
		return (
			_is_server_peer_current(
				_session_generation,
				peer_id,
				peer
			)
			and _get_peer_available_packet_count(peer_id, peer) > 0
		)


class FakeLobbyBackend extends GFNetworkLobbyBackend:
	var closed: bool = false
	var lobbies: Array[GFNetworkLobbyDescriptor] = []
	var held_handles: Dictionary = {}
	var cancel_count: int = 0
	var complete_during_poll: bool = false
	var reenter_on_cancel: bool = false
	var reentrant_status: StringName = &""

	func _dispatch_operation(request: GFNetworkLobbyOperationRequest, handle: GFNetworkLobbyOperationHandle) -> bool:
		if GFVariantData.get_option_bool(request.provider_options, "hold"):
			held_handles[String(request.request_id)] = handle
			return true
		if request.provider_options.has("malformed_lobbies"):
			var malformed_lobbies: Variant = request.provider_options["malformed_lobbies"]
			return _succeed_operation(
				handle,
				{ "lobbies": malformed_lobbies }
			)
		if GFVariantData.get_option_bool(request.provider_options, "invalid_result"):
			if request.operation == GFNetworkLobbyOperationRequest.OP_QUERY_LOBBIES:
				var duplicate_lobby: GFNetworkLobbyDescriptor = (GFNetworkLobbyDescriptor.new().configure("duplicate-lobby"))
				return _succeed_operation(
					handle,
					{
						"lobbies": [duplicate_lobby, duplicate_lobby],
					}
				)
			return _succeed_operation(handle)
		match request.operation:
			GFNetworkLobbyOperationRequest.OP_CREATE_LOBBY:
				return _create_lobby(request, handle)
			GFNetworkLobbyOperationRequest.OP_QUERY_LOBBIES:
				return _query_lobbies(request, handle)
			GFNetworkLobbyOperationRequest.OP_JOIN_LOBBY:
				return _join_lobby(request, handle)
			GFNetworkLobbyOperationRequest.OP_LEAVE_LOBBY:
				return _succeed_operation(
					handle,
					{ "lobby_id": request.lobby_id }
				)
			GFNetworkLobbyOperationRequest.OP_SET_LOBBY_METADATA:
				return _set_lobby_metadata(request, handle)
			GFNetworkLobbyOperationRequest.OP_SET_MEMBER_METADATA:
				return _set_member_metadata(request, handle)
		return false


	func _cancel_operation(_handle: GFNetworkLobbyOperationHandle, _reason: StringName) -> void:
		cancel_count += 1
		if reenter_on_cancel:
			var reentrant_request: GFNetworkLobbyOperationRequest = (GFNetworkLobbyOperationRequest.new().configure(&"close_reentrant", GFNetworkLobbyOperationRequest.OP_QUERY_LOBBIES))
			var reentrant: GFNetworkLobbyOperationHandle = invoke_operation(reentrant_request)
			reentrant_status = reentrant.get_result().status


	func _poll(_delta: float) -> void:
		if not complete_during_poll:
			return
		complete_during_poll = false
		for request_key: Variant in held_handles.keys().duplicate():
			var _completed: bool = complete_held(StringName(str(request_key)))


	func _close() -> void:
		closed = true
		held_handles.clear()


	func complete_held(request_id: StringName) -> bool:
		var value: Variant = GFVariantData.get_option_value(
			held_handles,
			String(request_id)
		)
		if not (value is GFNetworkLobbyOperationHandle):
			return false
		var handle: GFNetworkLobbyOperationHandle = value
		var _erased: bool = held_handles.erase(String(request_id))
		return _complete_handle_successfully(handle)


	func complete_handle_late(handle: GFNetworkLobbyOperationHandle) -> bool:
		if handle != null:
			var _erased: bool = held_handles.erase(String(handle.get_request_id()))
		return _succeed_operation(handle)


	func _complete_handle_successfully(handle: GFNetworkLobbyOperationHandle) -> bool:
		var request: GFNetworkLobbyOperationRequest = handle.get_request()
		match request.operation:
			GFNetworkLobbyOperationRequest.OP_CREATE_LOBBY:
				var create_lobby_id: String = request.lobby_id
				if create_lobby_id.is_empty():
					create_lobby_id = "held-lobby"
				var created_lobby: GFNetworkLobbyDescriptor = (GFNetworkLobbyDescriptor.new().configure(create_lobby_id))
				return _succeed_operation(
					handle,
					{ "lobby": created_lobby }
				)
			GFNetworkLobbyOperationRequest.OP_JOIN_LOBBY:
				var joined_lobby_id: String = request.lobby_id
				if joined_lobby_id.is_empty():
					joined_lobby_id = "held-lobby"
				var joined_lobby: GFNetworkLobbyDescriptor = GFNetworkLobbyDescriptor.new().configure(joined_lobby_id)
				return _succeed_operation(
					handle,
					{ "lobby": joined_lobby }
				)
			GFNetworkLobbyOperationRequest.OP_QUERY_LOBBIES:
				return _succeed_operation(
					handle,
					{ "lobbies": [] }
				)
		return _succeed_operation(
			handle,
			{ "lobby_id": request.lobby_id }
		)


	func _create_lobby(request: GFNetworkLobbyOperationRequest, handle: GFNetworkLobbyOperationHandle) -> bool:
		var options: Dictionary = request.provider_options
		var lobby: GFNetworkLobbyDescriptor = (
			GFNetworkLobbyDescriptor.new().configure(
				GFVariantData.get_option_string(
					options,
					"lobby_id",
					"test-lobby"
				),
				{
					"backend_id": &"fake",
					"display_name": GFVariantData.get_option_string(
						options,
						"display_name",
						"Test Lobby"
					),
					"max_members": GFVariantData.get_option_int(
						options,
						"max_members",
						4
					),
					"tags": GFVariantData.get_option_packed_string_array(options, "tags"),
					"metadata": GFVariantData.get_option_dictionary(options, "metadata"),
				}
			)
		)
		_store_lobby(lobby)
		return _succeed_operation(
			handle,
			{ "lobby": lobby }
		)


	func _query_lobbies(request: GFNetworkLobbyOperationRequest, handle: GFNetworkLobbyOperationHandle) -> bool:
		var query: GFNetworkLobbyQuery = request.query
		var result: Array[GFNetworkLobbyDescriptor] = []
		for lobby: GFNetworkLobbyDescriptor in lobbies:
			if lobby == null:
				continue
			if query != null and not query.matches(lobby):
				continue
			result.append(lobby.duplicate_lobby())
			if (
				query != null
				and query.max_results > 0
				and result.size() >= query.max_results
			):
				break
		return _succeed_operation(
			handle,
			{ "lobbies": result }
		)


	func _join_lobby(request: GFNetworkLobbyOperationRequest, handle: GFNetworkLobbyOperationHandle) -> bool:
		var lobby: GFNetworkLobbyDescriptor = _find_lobby(request.lobby_id)
		if lobby == null:
			return _fail_operation(
				handle,
				&"not_found",
				"Lobby was not found."
			)
		return _succeed_operation(
			handle,
			{ "lobby": lobby }
		)


	func _set_lobby_metadata(request: GFNetworkLobbyOperationRequest, handle: GFNetworkLobbyOperationHandle) -> bool:
		var lobby: GFNetworkLobbyDescriptor = _find_lobby(request.lobby_id)
		if lobby == null:
			return _fail_operation(
				handle,
				&"not_found",
				"Lobby was not found."
			)
		lobby.metadata = GFVariantData.merge_dictionary(
			lobby.metadata,
			request.payload,
			true
		)
		_store_lobby(lobby)
		_emit_lobby_updated(lobby)
		return _succeed_operation(
			handle,
			{ "lobby": lobby }
		)


	func _set_member_metadata(request: GFNetworkLobbyOperationRequest, handle: GFNetworkLobbyOperationHandle) -> bool:
		var lobby: GFNetworkLobbyDescriptor = _find_lobby(request.lobby_id)
		if lobby == null:
			return _fail_operation(
				handle,
				&"not_found",
				"Lobby was not found."
			)
		var member: GFNetworkLobbyMember = lobby.get_member(request.peer_id)
		if member == null:
			return _fail_operation(
				handle,
				&"member_not_found",
				"Lobby member was not found."
			)
		member.metadata = GFVariantData.merge_dictionary(
			member.metadata,
			request.payload,
			true
		)
		lobby.set_member(member)
		_store_lobby(lobby)
		_emit_lobby_updated(lobby)
		return _succeed_operation(
			handle,
			{ "lobby": lobby }
		)


	func emit_member_joined_for_test(lobby_id: String, member: GFNetworkLobbyMember) -> void:
		_emit_member_joined(lobby_id, member)


	func emit_member_left_for_test(lobby_id: String, peer_id: int) -> void:
		_emit_member_left(
			lobby_id,
			peer_id,
			"left"
		)


	func _store_lobby(lobby: GFNetworkLobbyDescriptor) -> void:
		for index: int in range(lobbies.size()):
			if lobbies[index] != null and lobbies[index].lobby_id == lobby.lobby_id:
				lobbies[index] = lobby.duplicate_lobby()
				return
		lobbies.append(lobby.duplicate_lobby())


	func _find_lobby(lobby_id: String) -> GFNetworkLobbyDescriptor:
		for lobby: GFNetworkLobbyDescriptor in lobbies:
			if lobby != null and lobby.lobby_id == lobby_id:
				return lobby.duplicate_lobby()
		return null


# --- 测试方法 ---

## 验证消息序列化可保留通用元信息与载荷。
func test_network_serializer_round_trips_message() -> void:
	var serializer: GFNetworkSerializer = GFNetworkSerializer.new()
	var message: GFNetworkMessage = GFNetworkMessage.new(
		&"state",
		{ "hp": 10 },
		7,
		12,
		3,
		&"state_channel"
	)

	var decoded: GFNetworkMessage = serializer.deserialize_message(serializer.serialize_message(message))

	assert_not_null(decoded, "解码结果不应为空。")
	assert_eq(
		decoded.message_type,
		&"state",
		"消息类型应保留。"
	)
	assert_eq(
		decoded.sequence,
		7,
		"sequence 应保留。"
	)
	assert_eq(
		decoded.tick,
		12,
		"tick 应保留。"
	)
	assert_eq(
		decoded.sender_id,
		3,
		"sender_id 应保留。"
	)
	assert_eq(
		decoded.channel_id,
		&"state_channel",
		"channel_id 应保留。"
	)
	assert_eq(
		GFVariantData.get_option_int(decoded.payload, "hp"),
		10,
		"payload 应保留。"
	)


func test_network_serializer_result_distinguishes_empty_dictionary_from_decode_failure() -> void:
	var serializer: GFNetworkSerializer = GFNetworkSerializer.new()
	serializer.format = GFNetworkSerializer.Format.JSON

	var empty_result: Dictionary = serializer.deserialize_dictionary_result("{}".to_utf8_buffer())
	var empty_bytes_result: Dictionary = serializer.deserialize_dictionary_result(PackedByteArray())
	var array_result: Dictionary = serializer.deserialize_dictionary_result("[]".to_utf8_buffer())

	assert_true(
		GFVariantData.get_option_bool(empty_result, "ok"),
		"合法空字典应是成功结果。"
	)
	assert_true(
		GFVariantData.get_option_dictionary(empty_result, "data").is_empty(),
		"合法空字典应保留为空数据。"
	)
	assert_false(
		GFVariantData.get_option_bool(empty_bytes_result, "ok"),
		"空 bytes 不应与合法空字典混淆。"
	)
	assert_eq(
		GFVariantData.get_option_string(empty_bytes_result, "error"),
		"empty_bytes",
		"空 bytes 应报告明确错误。"
	)
	assert_false(
		GFVariantData.get_option_bool(array_result, "ok"),
		"非字典 JSON 不应解码成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(array_result, "error"),
		"json_not_dictionary",
		"非字典 JSON 应报告明确错误。"
	)


func test_network_serializer_message_result_rejects_empty_message() -> void:
	var serializer: GFNetworkSerializer = GFNetworkSerializer.new()
	serializer.format = GFNetworkSerializer.Format.JSON

	var result: Dictionary = serializer.deserialize_message_result("{}".to_utf8_buffer())

	assert_false(
		GFVariantData.get_option_bool(result, "ok"),
		"空字典不能被当作有效网络消息。"
	)
	assert_eq(
		GFVariantData.get_option_string(result, "error"),
		"empty_message",
		"空消息应报告明确错误。"
	)


func test_network_serializer_rejects_malformed_message_schema_before_normalization() -> void:
	var serializer: GFNetworkSerializer = GFNetworkSerializer.new()
	var malformed_payload: PackedByteArray = serializer.serialize_dictionary({ "type": &"state_update", "payload": "not-a-dictionary", })
	var malformed_sequence: PackedByteArray = serializer.serialize_dictionary(
		{
			"type": &"state_update",
			"payload": {},
			"sequence": "seven",
		}
	)

	var payload_result: Dictionary = serializer.deserialize_message_result(malformed_payload)
	var sequence_result: Dictionary = serializer.deserialize_message_result(malformed_sequence)

	assert_false(
		GFVariantData.get_option_bool(payload_result, "ok"),
		"错误 payload 类型不得归一化为空字典。"
	)
	assert_eq(
		GFVariantData.get_option_string(payload_result, "error"),
		"payload_not_dictionary"
	)
	assert_false(
		GFVariantData.get_option_bool(sequence_result, "ok"),
		"错误 sequence 类型必须在构造消息前拒绝。"
	)
	assert_eq(
		GFVariantData.get_option_string(sequence_result, "error"),
		"sequence_not_integer"
	)


func test_network_service_discovery_round_trips_packet_and_expires_service() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var found_keys: PackedStringArray = PackedStringArray()
	var lost_keys: PackedStringArray = PackedStringArray()
	var _found_connected: Variant = discovery.service_found.connect(
		func(found_service_key: String, _record: Dictionary) -> void:
			var _append_result: bool = found_keys.append(found_service_key)
	)
	var _lost_connected: Variant = discovery.service_lost.connect(
		func(
			lost_service_key: String,
			_record: Dictionary,
			_reason: String
		) -> void:
			var _append_result: bool = lost_keys.append(lost_service_key)
	)
	var advertisement: Dictionary = discovery.make_advertisement(
		&"lobby",
		"enet://127.0.0.1:24567",
		{ "players": 2 },
		{
			"ttl_seconds": 1.0,
			"tags": PackedStringArray(["lan", "debug"]),
			"sequence": 7,
		}
	)

	var packet: PackedByteArray = GFNetworkServiceDiscovery.encode_advertisement(advertisement)
	var decoded: Dictionary = GFNetworkServiceDiscovery.decode_advertisement(packet)
	var accept_report: Dictionary = discovery.accept_packet(
		packet,
		"127.0.0.1",
		32000
	)
	var service_key: String = GFVariantData.get_option_string(accept_report, "service_key")
	var record: Dictionary = discovery.get_service(service_key)
	var metadata: Dictionary = GFVariantData.get_option_dictionary(record, "metadata")
	var tags: PackedStringArray = GFVariantData.get_option_packed_string_array(record, "tags")

	assert_true(
		GFVariantData.get_option_bool(decoded, "ok"),
		"服务广告应能 JSON 往返。"
	)
	assert_true(
		GFVariantData.get_option_bool(accept_report, "ok"),
		"合法服务广告应被接收。"
	)
	assert_eq(
		GFVariantData.get_option_string(accept_report, "status"),
		"found",
		"首次接收应报告 found。"
	)
	assert_eq(
		service_key,
		GFNetworkServiceDiscovery.make_service_key(&"lobby", "enet://127.0.0.1:24567"),
		"服务 key 应稳定。"
	)
	assert_true(
		found_keys.has(service_key),
		"首次接收应发出 service_found。"
	)
	assert_eq(
		GFVariantData.get_option_int(metadata, "players"),
		2,
		"服务 metadata 应保留。"
	)
	assert_true(
		tags.has("lan"),
		"服务 tags 应保留。"
	)
	assert_eq(
		GFVariantData.get_option_string(record, "remote_address"),
		"127.0.0.1",
		"远端地址应写入记录。"
	)
	assert_eq(
		GFVariantData.get_option_int(record, "remote_port"),
		32000,
		"远端端口应写入记录。"
	)

	discovery.tick(0.9)
	assert_eq(
		discovery.get_services().size(),
		1,
		"TTL 未到期时服务应保留。"
	)
	discovery.tick(0.2)
	assert_true(
		discovery.get_services().is_empty(),
		"TTL 到期后服务应移除。"
	)
	assert_true(
		lost_keys.has(service_key),
		"服务过期应发出 service_lost。"
	)


func test_network_service_discovery_refresh_extends_existing_service_ttl() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var updated_keys: PackedStringArray = PackedStringArray()
	var _updated_connected: Variant = discovery.service_updated.connect(
		func(updated_service_key: String, _record: Dictionary) -> void:
			var _append_result: bool = updated_keys.append(updated_service_key)
	)
	var advertisement: Dictionary = discovery.make_advertisement(
		&"lobby",
		"ws://localhost:9988",
		{},
		{ "ttl_seconds": 1.0, "sequence": 1, }
	)

	var first_report: Dictionary = discovery.accept_advertisement(advertisement)
	discovery.tick(0.8)
	advertisement["sequence"] = 2
	var refresh_report: Dictionary = discovery.accept_advertisement(advertisement)
	discovery.tick(0.3)
	var service_key: String = GFVariantData.get_option_string(first_report, "service_key")
	var record: Dictionary = discovery.get_service(service_key)

	assert_true(
		GFVariantData.get_option_bool(first_report, "ok"),
		"首次服务广告应通过。"
	)
	assert_eq(
		GFVariantData.get_option_string(refresh_report, "status"),
		"updated",
		"重复 endpoint 应报告 updated。"
	)
	assert_true(
		updated_keys.has(service_key),
		"刷新服务应发出 service_updated。"
	)
	assert_false(
		record.is_empty(),
		"刷新后的服务不应按旧 TTL 提前过期。"
	)
	assert_eq(
		GFVariantData.get_option_int(record, "sequence"),
		2,
		"刷新应更新服务记录字段。"
	)


func test_network_service_discovery_custom_record_time_does_not_change_ttl_clock_domain() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var advertisement: Dictionary = discovery.make_advertisement(
		&"lobby",
		"ws://localhost:9988",
		{},
		{ "ttl_seconds": 1.0 }
	)

	var report: Dictionary = discovery.accept_advertisement(
		advertisement,
		{ "now_seconds": 1000.0 }
	)
	var service_key: String = GFVariantData.get_option_string(report, "service_key")
	var record: Dictionary = discovery.get_service(service_key)
	discovery.tick(1.01)

	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"合法的自定义记录时间应被接受。"
	)
	assert_eq(
		GFVariantData.get_option_float(record, "last_seen_seconds"),
		1000.0,
		"now_seconds 应保留为记录时间。"
	)
	assert_eq(
		GFVariantData.get_option_float(record, "expires_at_seconds"),
		1001.0,
		"公开记录应保留调用方时间域。"
	)
	assert_true(
		discovery.get_services().is_empty(),
		"TTL 淘汰必须使用 discovery 自己的 elapsed clock，而不是外部 epoch。"
	)


func test_network_service_discovery_uses_redacted_stable_service_keys() -> void:
	var raw_endpoint: String = "wss://user:secret@example.test:443/lobby?token=abc#debug"
	var key: String = GFNetworkServiceDiscovery.make_service_key(&"lobby", raw_endpoint)

	assert_true(
		key.begins_with("lobby@"),
		"服务 key 应保留服务类型前缀。"
	)
	assert_false(
		key.contains("user"),
		"服务 key 不应暴露 endpoint userinfo。"
	)
	assert_false(
		key.contains("secret"),
		"服务 key 不应暴露 endpoint 密码。"
	)
	assert_false(
		key.contains("token"),
		"服务 key 不应暴露 query。"
	)
	assert_false(
		key.contains("example.test"),
		"服务 key 不应暴露原始 host。"
	)


func test_network_service_discovery_ignores_stale_advertisements() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var advertisement: Dictionary = discovery.make_advertisement(
		&"lobby",
		"ws://localhost:9988",
		{ "players": 4, },
		{ "sequence": 10, "time_msec": 1000, }
	)

	var first_report: Dictionary = discovery.accept_advertisement(advertisement)
	advertisement["sequence"] = 9
	advertisement["metadata"] = { "players": 1 }
	var stale_report: Dictionary = discovery.accept_advertisement(advertisement)
	var record: Dictionary = discovery.get_service(GFVariantData.get_option_string(first_report, "service_key"))
	var metadata: Dictionary = GFVariantData.get_option_dictionary(record, "metadata")

	assert_eq(
		GFVariantData.get_option_string(stale_report, "status"),
		"ignored_stale",
		"低 sequence 广告不应覆盖当前记录。"
	)
	assert_eq(
		GFVariantData.get_option_int(metadata, "players"),
		4,
		"陈旧广告不应覆盖已有 metadata。"
	)


func test_network_service_discovery_rejects_invalid_payloads() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var empty_result: Dictionary = GFNetworkServiceDiscovery.decode_advertisement(PackedByteArray())
	var invalid_payload: Dictionary = {
		"kind": GFNetworkServiceDiscovery.MESSAGE_KIND,
		"schema_version": GFNetworkServiceDiscovery.SCHEMA_VERSION,
		"service_id": "",
		"endpoint": "",
		"ttl_seconds": NAN,
	}
	var invalid_packet: PackedByteArray = (GFVariantJsonCodec.stringify_json_compatible(invalid_payload).to_utf8_buffer())
	var invalid_result: Dictionary = discovery.accept_packet(invalid_packet)

	assert_false(
		GFVariantData.get_option_bool(empty_result, "ok"),
		"空 packet 应被拒绝。"
	)
	assert_eq(
		GFVariantData.get_option_string(empty_result, "error"),
		"empty_bytes",
		"空 packet 应报告明确错误。"
	)
	assert_false(
		GFVariantData.get_option_bool(invalid_result, "ok"),
		"无效服务广告应被拒绝。"
	)
	assert_false(
		_find_report_issue(invalid_result, "missing_service_id").is_empty(),
		"缺失 service_id 应有稳定 issue kind。"
	)
	assert_false(
		_find_report_issue(invalid_result, "missing_endpoint").is_empty(),
		"缺失 endpoint 应有稳定 issue kind。"
	)
	assert_false(
		_find_report_issue(invalid_result, "invalid_ttl_seconds").is_empty(),
		"无效 TTL 应有稳定 issue kind。"
	)
	assert_true(
		discovery.get_services().is_empty(),
		"坏包不应写入发现列表。"
	)


func test_network_service_discovery_enforces_packet_and_metadata_budgets() -> void:
	var oversized_packet: PackedByteArray = PackedByteArray()
	var _resize_error: Error = oversized_packet.resize(GFNetworkMessageValidator.DEFAULT_MAX_PACKET_SIZE + 1) as Error
	var oversized_result: Dictionary = GFNetworkServiceDiscovery.decode_advertisement(oversized_packet)

	var metadata: Dictionary = {}
	var cursor: Dictionary = metadata
	for index: int in range(6):
		var child: Dictionary = { "index": index }
		cursor["child"] = child
		cursor = child
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var advertisement: Dictionary = discovery.make_advertisement(
		&"lobby",
		"ws://localhost:9988",
		metadata
	)
	var deep_packet: PackedByteArray = GFNetworkServiceDiscovery.encode_advertisement(advertisement)
	var restricted_options: Dictionary = { "max_metadata_depth": 3, "max_metadata_entries": 64, }
	var rejected_encode: PackedByteArray = GFNetworkServiceDiscovery.encode_advertisement(advertisement, restricted_options)
	var deep_result: Dictionary = GFNetworkServiceDiscovery.decode_advertisement(deep_packet, restricted_options)

	assert_false(
		GFVariantData.get_option_bool(oversized_result, "ok"),
		"超大广告应在 JSON parse 前拒绝。"
	)
	assert_eq(
		GFVariantData.get_option_string(oversized_result, "error"),
		"advertisement_too_large"
	)
	assert_true(
		rejected_encode.is_empty(),
		"encode 与 decode 必须共享相同 metadata 深度预算。"
	)
	assert_false(
		GFVariantData.get_option_bool(deep_result, "ok"),
		"超深 metadata 应被结构预算拒绝。"
	)
	assert_eq(
		GFVariantData.get_option_string(deep_result, "error"),
		"metadata_max_depth_exceeded"
	)
	assert_push_error("[GFNetworkServiceDiscovery][network_service_discovery.advertisement_encoding_failed] Advertisement encoding failed: metadata_max_depth_exceeded.")


func test_network_service_discovery_shares_byte_and_packed_entry_budgets() -> void:
	var discovery: GFNetworkServiceDiscovery = GFNetworkServiceDiscovery.new()
	var packed_metadata: PackedByteArray = PackedByteArray()
	var _packed_resize_error: Error = packed_metadata.resize(32) as Error
	var advertisement: Dictionary = discovery.make_advertisement(
		&"lobby",
		"ws://localhost:9988",
		{ "packed": packed_metadata, "description": "x".repeat(256), }
	)
	var default_packet: PackedByteArray = GFNetworkServiceDiscovery.encode_advertisement(advertisement)
	var entry_options: Dictionary = { "max_metadata_entries": 16, }
	var byte_options: Dictionary = { "max_advertisement_bytes": 64, }

	var entry_rejected_encode: PackedByteArray = GFNetworkServiceDiscovery.encode_advertisement(advertisement, entry_options)
	var entry_rejected_decode: Dictionary = GFNetworkServiceDiscovery.decode_advertisement(default_packet, entry_options)
	var byte_rejected_encode: PackedByteArray = GFNetworkServiceDiscovery.encode_advertisement(advertisement, byte_options)
	var byte_rejected_decode: Dictionary = GFNetworkServiceDiscovery.decode_advertisement(default_packet, byte_options)

	assert_true(
		entry_rejected_encode.is_empty(),
		"PackedArray 元素必须计入 encode 的 metadata 总节点预算。"
	)
	assert_eq(
		GFVariantData.get_option_string(entry_rejected_decode, "error"),
		"metadata_max_nodes_exceeded",
		"decode 必须使用相同 PackedArray 节点预算。"
	)
	assert_true(
		byte_rejected_encode.is_empty(),
		"encode 必须在返回前执行最终 UTF-8 byte 预算。"
	)
	assert_eq(
		GFVariantData.get_option_string(byte_rejected_decode, "error"),
		"advertisement_too_large",
		"decode 必须在 parse 前执行同一 byte 预算。"
	)
	assert_push_error("[GFNetworkServiceDiscovery][network_service_discovery.advertisement_encoding_failed] Advertisement encoding failed: metadata_max_nodes_exceeded.")
	assert_push_error("[GFNetworkServiceDiscovery][network_service_discovery.advertisement_too_large] Advertisement encoding failed: advertisement_too_large.")


func test_network_contract_builds_and_validates_typed_message() -> void:
	var slot_field: GFNetworkContractField = GFNetworkContractField.new()
	slot_field.field_name = &"slot"
	slot_field.value_type = GFNetworkContractField.ValueType.INT
	var ready_field: GFNetworkContractField = GFNetworkContractField.new()
	ready_field.field_name = &"ready"
	ready_field.value_type = GFNetworkContractField.ValueType.BOOL
	ready_field.required = false
	ready_field.default_value = false
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"player_ready"
	message_contract.channel_id = &"lobby"
	message_contract.fields = [slot_field, ready_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"lobby"
	contract.messages = [message_contract]

	var message: GFNetworkMessage = contract.make_message(
		&"player_ready",
		{ &"slot": 2 }
	)
	var valid_report: Dictionary = contract.validate_message(message)
	var missing_report: Dictionary = message_contract.validate_payload({})
	var wrong_type_report: Dictionary = message_contract.validate_payload({ &"slot": "2" })

	assert_not_null(message, "契约应能构造 GFNetworkMessage。")
	assert_eq(
		message.message_type,
		&"player_ready",
		"消息类型应来自契约。"
	)
	assert_eq(
		message.channel_id,
		&"lobby",
		"默认通道应写入消息元信息。"
	)
	assert_eq(
		GFVariantData.get_option_int(message.payload, &"slot"),
		2,
		"payload 应写入字段值。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			message.payload,
			&"ready",
			true
		),
		"可选字段应使用默认值。"
	)
	assert_true(
		GFVariantData.get_option_bool(valid_report, "ok"),
		"有效消息应通过契约校验。"
	)
	assert_false(
		GFVariantData.get_option_bool(missing_report, "ok"),
		"缺失必填字段应校验失败。"
	)
	assert_false(
		GFVariantData.get_option_bool(wrong_type_report, "ok"),
		"字段类型错误应校验失败。"
	)
	var missing_issues: Array = GFVariantData.get_option_array(missing_report, "issues")
	var first_missing_issue: Dictionary = GFVariantData.as_dictionary(missing_issues[0])
	var missing_counts: Dictionary = GFVariantData.get_option_dictionary(missing_report, "issue_counts_by_kind")
	assert_eq(
		GFVariantData.get_option_string(first_missing_issue, "kind"),
		"missing_required_field",
		"契约校验问题应使用标准 kind 字段。"
	)
	assert_eq(
		GFVariantData.get_option_int(missing_report, "issue_count"),
		1,
		"契约校验报告应统计问题总数。"
	)
	assert_eq(
		GFVariantData.get_option_int(missing_counts, "missing_required_field"),
		1,
		"契约校验报告应按 kind 统计。"
	)
	assert_true(
		GFVariantData.get_option_string(missing_report, "next_action").contains("required field"),
		"契约校验报告应提供下一步建议。"
	)


func test_network_contract_rejects_object_value_type() -> void:
	var field: GFNetworkContractField = GFNetworkContractField.new()
	field.field_name = &"runtime_object"
	field.value_type = GFNetworkContractField.ValueType.OBJECT

	var definition_report: Dictionary = field.validate_definition()
	var object_value: Node = Node.new()
	var value_report: Dictionary = field.validate_value(object_value)
	object_value.free()

	assert_false(
		GFVariantData.get_option_bool(definition_report, "ok"),
		"网络契约不应允许 Object 类型字段定义。"
	)
	assert_false(
		GFVariantData.get_option_bool(value_report, "ok"),
		"网络契约不应允许 Object 值跨传输边界。"
	)
	assert_false(
		_find_report_issue(definition_report, "object_value_type_not_transport_safe").is_empty(),
		"定义报告应说明 Object 不可传输。"
	)


func test_network_contract_definition_rejects_invalid_default_values() -> void:
	var wrong_type_field: GFNetworkContractField = GFNetworkContractField.new()
	wrong_type_field.field_name = &"count"
	wrong_type_field.value_type = GFNetworkContractField.ValueType.INT
	wrong_type_field.required = false
	wrong_type_field.default_value = "7"
	var non_finite_field: GFNetworkContractField = GFNetworkContractField.new()
	non_finite_field.field_name = &"ratio"
	non_finite_field.value_type = GFNetworkContractField.ValueType.FLOAT
	non_finite_field.required = false
	non_finite_field.default_value = INF

	var wrong_type_report: Dictionary = wrong_type_field.validate_definition()
	var non_finite_report: Dictionary = non_finite_field.validate_definition()

	assert_false(
		GFVariantData.get_option_bool(wrong_type_report, "ok"),
		"默认值必须匹配字段声明类型。"
	)
	assert_false(
		_find_report_issue(wrong_type_report, "default_value_type_mismatch").is_empty(),
		"错类型默认值应有定义期稳定 issue。"
	)
	assert_false(
		GFVariantData.get_option_bool(non_finite_report, "ok"),
		"非有限默认值不得进入契约定义。"
	)
	assert_false(
		_find_report_issue(non_finite_report, "default_value_not_transport_safe").is_empty(),
		"非有限默认值应在定义期按 transport safety 失败。"
	)


func test_network_contract_nullable_field_preserves_explicit_null_over_default() -> void:
	var field: GFNetworkContractField = GFNetworkContractField.new()
	field.field_name = &"note"
	field.value_type = GFNetworkContractField.ValueType.STRING
	field.required = false
	field.allow_null = true
	field.default_value = "fallback"
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"nullable_note"
	message_contract.fields = [field]

	var omitted_payload: Dictionary = message_contract.build_payload()
	var explicit_null_payload: Dictionary = message_contract.build_payload({ &"note": null })
	var omitted_note: String = GFVariantData.get_option_string(omitted_payload, &"note")

	assert_eq(
		omitted_note,
		"fallback",
		"省略 nullable 字段时仍应使用声明默认值。"
	)
	assert_true(
		explicit_null_payload.has(&"note"),
		"显式 null 必须保留字段存在性。"
	)
	assert_true(
		explicit_null_payload[&"note"] == null,
		"allow_null=true 时显式 null 不得被默认值替换。"
	)


func test_network_contract_rejects_nested_transport_unsafe_values() -> void:
	var object_value: Node = Node.new()
	var dictionary_field: GFNetworkContractField = GFNetworkContractField.new()
	dictionary_field.field_name = &"dictionary"
	dictionary_field.value_type = GFNetworkContractField.ValueType.DICTIONARY
	var array_field: GFNetworkContractField = GFNetworkContractField.new()
	array_field.field_name = &"array"
	array_field.value_type = GFNetworkContractField.ValueType.ARRAY
	var variant_field: GFNetworkContractField = GFNetworkContractField.new()
	variant_field.field_name = &"variant"
	variant_field.value_type = GFNetworkContractField.ValueType.VARIANT

	var dictionary_report: Dictionary = dictionary_field.validate_value(
		{
			"nested": { "object": object_value },
		}
	)
	var array_report: Dictionary = array_field.validate_value(
		[
			[object_value],
		]
	)
	var variant_report: Dictionary = variant_field.validate_value({ "object": object_value })
	object_value.free()

	assert_false(
		GFVariantData.get_option_bool(dictionary_report, "ok"),
		"Dictionary 字段不能嵌套 Object。"
	)
	assert_false(
		GFVariantData.get_option_bool(array_report, "ok"),
		"Array 字段不能嵌套 Object。"
	)
	assert_false(
		GFVariantData.get_option_bool(variant_report, "ok"),
		"Variant 字段不能绕过 transport-safe 校验。"
	)
	assert_false(
		_find_report_issue(dictionary_report, "value_not_transport_safe").is_empty(),
		"报告应提供稳定 transport-safe issue。"
	)


func test_network_transport_validator_rejects_non_finite_composite_values() -> void:
	var field: GFNetworkContractField = GFNetworkContractField.new()
	field.field_name = &"composite"
	field.value_type = GFNetworkContractField.ValueType.VARIANT
	var invalid_basis: Basis = Basis(
		Vector3.RIGHT,
		Vector3.UP,
		Vector3(
			0.0,
			0.0,
			NAN
		)
	)
	var cases: Array[Dictionary] = [
		{ "label": "Vector2", "value": Vector2(NAN, 0.0) },
		{
			"label": "Rect2",
			"value": Rect2(
				Vector2.ZERO,
				Vector2(INF, 1.0)
			),
		},
		{
			"label": "Vector3",
			"value": Vector3(
				0.0,
				NAN,
				0.0
			),
		},
		{
			"label": "Transform2D",
			"value": Transform2D(
				Vector2.RIGHT,
				Vector2.DOWN,
				Vector2(INF, 0.0)
			),
		},
		{
			"label": "Vector4",
			"value": Vector4(
				0.0,
				0.0,
				0.0,
				NAN
			),
		},
		{ "label": "Plane", "value": Plane(Vector3.UP, NAN) },
		{
			"label": "Quaternion",
			"value": Quaternion(
				0.0,
				0.0,
				NAN,
				1.0
			),
		},
		{
			"label": "AABB",
			"value": AABB(
				Vector3.ZERO,
				Vector3(
					INF,
					1.0,
					1.0
				)
			),
		},
		{ "label": "Basis", "value": invalid_basis },
		{
			"label": "Transform3D",
			"value": Transform3D(
				Basis.IDENTITY,
				Vector3(
					0.0,
					INF,
					0.0
				)
			),
		},
		{
			"label": "Color",
			"value": Color(
				1.0,
				1.0,
				INF,
				1.0
			),
		},
		{
			"label": "PackedVector2Array",
			"value": PackedVector2Array([Vector2(NAN, 0.0)]),
		},
		{
			"label": "PackedVector3Array",
			"value": PackedVector3Array(
				[
					Vector3(
						0.0,
						INF,
						0.0
					),
				]
			),
		},
		{
			"label": "PackedVector4Array",
			"value": PackedVector4Array(
				[
					Vector4(
						0.0,
						0.0,
						NAN,
						0.0
					),
				]
			),
		},
		{
			"label": "PackedColorArray",
			"value": PackedColorArray(
				[
					Color(
						1.0,
						NAN,
						1.0,
						1.0
					),
				]
			),
		},
	]

	for case_data: Dictionary in cases:
		var report: Dictionary = field.validate_value(case_data["value"])
		assert_false(
			GFVariantData.get_option_bool(report, "ok"),
			"%s 内的非有限分量必须在 transport 边界失败关闭。" % GFVariantData.get_option_string(case_data, "label")
		)


func test_network_peer_identity_and_lobby_descriptor_are_platform_neutral() -> void:
	var identity: GFNetworkPeerIdentity = (
		GFNetworkPeerIdentity.new().configure(
			42,
			&"custom_platform",
			"external-user-1",
			"Tester",
			{ "region": "asia" },
			PackedStringArray(["invite", "lobby"])
		)
	)
	var member: GFNetworkLobbyMember = (
		GFNetworkLobbyMember.new().configure(
			42,
			identity,
			{ "slot": 1 },
			{ "is_owner": true, }
		)
	)
	var lobby: GFNetworkLobbyDescriptor = (
		GFNetworkLobbyDescriptor.new().configure(
			"room-1",
			{
				"backend_id": &"fake",
				"owner_peer_id": 42,
				"max_members": 2,
				"tags": PackedStringArray(["ranked"]),
				"metadata": { "mode": "duel" },
				"members": [member],
			}
		)
	)
	var copy: GFNetworkLobbyDescriptor = GFNetworkLobbyDescriptor.from_dict(lobby.to_dict())

	assert_eq(
		identity.get_stable_key(),
		"custom_platform:external-user-1",
		"身份 key 应优先使用平台中立 platform/user 组合。"
	)
	assert_true(
		identity.has_capability(&"invite"),
		"身份能力应可查询。"
	)
	assert_eq(
		copy.lobby_id,
		"room-1",
		"Lobby ID 应能字典往返。"
	)
	assert_eq(
		copy.get_member_count(),
		1,
		"成员列表应能字典往返。"
	)
	assert_eq(
		copy.get_member(42).get_display_name(),
		"Tester",
		"成员应保留身份展示名。"
	)
	assert_false(
		copy.is_full(),
		"未达到 max_members 时不应视为已满。"
	)


func test_network_lobby_query_filters_tags_metadata_and_capacity() -> void:
	var query: GFNetworkLobbyQuery = GFNetworkLobbyQuery.new()
	query.required_tags = PackedStringArray(["ranked"])
	query.required_metadata = { "mode": "duel" }
	var lobby: GFNetworkLobbyDescriptor = (
		GFNetworkLobbyDescriptor.new().configure(
			"room-1",
			{
				"display_name": "Ranked Duel",
				"max_members": 1,
				"tags": PackedStringArray(["ranked"]),
				"metadata": { "mode": "duel" },
				"members": [GFNetworkLobbyMember.new().configure(1),],
			}
		)
	)

	assert_false(
		query.matches(lobby),
		"默认查询不应包含已满 lobby。"
	)
	query.include_full_lobbies = true
	assert_true(
		query.matches(lobby),
		"允许已满 lobby 后应匹配 tag 和 metadata。"
	)
	query.search_text = "coop"
	assert_false(
		query.matches(lobby),
		"搜索文本不匹配时应拒绝。"
	)


func test_network_lobby_service_tracks_backend_results_and_member_diffs() -> void:
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new()
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)
	watch_signals(service)

	var create_handle: GFNetworkLobbyOperationHandle = service.create_lobby(
		{
			"lobby_id": "room-1",
			"display_name": "Room One",
			"tags": PackedStringArray(["ranked"]),
		}
	)
	var member: GFNetworkLobbyMember = (
		GFNetworkLobbyMember.new().configure(
			7,
			GFNetworkPeerIdentity.new().configure(
				7,
				&"lan",
				"7"
			)
		)
	)
	backend.emit_member_joined_for_test("room-1", member)
	var current_after_join: GFNetworkLobbyDescriptor = service.current_lobby
	backend.emit_member_left_for_test("room-1", 7)
	var current_after_left: GFNetworkLobbyDescriptor = service.current_lobby
	var leave_handle: GFNetworkLobbyOperationHandle = service.leave_lobby()

	assert_true(
		create_handle.is_successful(),
		"创建请求应成功完成。"
	)
	assert_not_null(current_after_join, "创建成功后 service 应记录 current_lobby。")
	assert_eq(
		current_after_join.get_member_count(),
		1,
		"成员加入事件应更新 current_lobby。"
	)
	assert_eq(
		current_after_left.get_member_count(),
		0,
		"成员离开事件应更新 current_lobby。"
	)
	assert_true(
		leave_handle.is_successful(),
		"离开请求应成功完成。"
	)
	assert_signal_emitted(
		service,
		"lobby_created",
		"创建完成应转发 lobby_created。"
	)
	assert_signal_emitted(
		service,
		"member_joined",
		"成员加入应转发 member_joined。"
	)
	assert_signal_emitted(
		service,
		"member_left",
		"成员离开应转发 member_left。"
	)


func test_network_lobby_service_correlates_concurrent_operations() -> void:
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new()
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)

	var first: GFNetworkLobbyOperationHandle = service.create_lobby({ "request_id": &"first", "hold": true, })
	var second: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{ "request_id": &"second", "hold": true, }
	)
	var duplicate_handle: GFNetworkLobbyOperationHandle = service.create_lobby({ "request_id": &"first", })

	assert_true(
		first.is_pending(),
		"首个操作应保持等待。"
	)
	assert_true(
		second.is_pending(),
		"第二个操作应独立保持等待。"
	)
	assert_eq(
		duplicate_handle.get_result().status,
		&"duplicate_request_id",
		"等待中的请求 ID 不得复用。"
	)
	assert_true(
		backend.complete_held(&"second"),
		"应可按请求 ID 完成第二个操作。"
	)
	assert_true(
		second.is_successful(),
		"第二个操作应成功。"
	)
	assert_true(
		first.is_pending(),
		"完成第二个操作不应影响首个操作。"
	)
	assert_true(
		backend.complete_held(&"first"),
		"应可按请求 ID 完成首个操作。"
	)
	assert_eq(
		first.get_result().request_id,
		&"first",
		"结果必须保留请求关联。"
	)


func test_network_lobby_service_timeout_cancels_backend_and_ignores_late_callback() -> void:
	var clock: GFManualClock = GFManualClock.new(1000000, 1700000000000)
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new(clock)
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)
	var handle: GFNetworkLobbyOperationHandle = service.create_lobby(
		{
			"request_id": &"slow",
			"timeout_msec": 25,
			"hold": true,
		}
	)

	var _advanced: bool = clock.advance_msec(25)
	service.tick(0.025)

	assert_eq(
		handle.get_result().status,
		&"timed_out",
		"截止时间应产生稳定超时终态。"
	)
	assert_eq(
		backend.cancel_count,
		1,
		"超时应通知 Backend 取消底层调用。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.get_debug_snapshot(),
			"active_operation_count"
		),
		1,
		"Provider 确认前 Backend 必须保留操作租约。"
	)
	assert_false(
		backend.complete_handle_late(handle),
		"迟到回调不得覆盖超时结果。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.get_debug_snapshot(),
			"active_operation_count"
		),
		0,
		"迟到 Provider 终态应释放操作租约。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.get_debug_snapshot(),
			"ignored_terminal_count"
		),
		1,
		"Backend 应记录被忽略的迟到终态。"
	)


func test_network_lobby_service_backend_replacement_cancels_pending_operation() -> void:
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new()
	var old_backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var next_backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(old_backend)
	var populated: GFNetworkLobbyOperationHandle = service.create_lobby({ "lobby_id": "old-room", })
	assert_true(
		populated.is_successful(),
		"旧 Backend 应先建立可观察状态。"
	)
	assert_not_null(service.current_lobby, "测试应记录旧 Lobby。")
	var handle: GFNetworkLobbyOperationHandle = service.create_lobby({ "hold": true })

	service.backend = next_backend

	assert_eq(
		handle.get_result().status,
		&"backend_replaced",
		"替换 Backend 应取消等待操作。"
	)
	assert_eq(
		old_backend.cancel_count,
		1,
		"旧 Backend 应收到取消通知。"
	)
	assert_true(old_backend.closed, "旧 Backend 应在断开信号后关闭。")
	assert_eq(
		service.backend,
		next_backend,
		"Service 应切换到新 Backend。"
	)
	assert_null(service.current_lobby, "Backend 世代切换必须清除旧 current_lobby。")
	assert_true(
		service.get_lobbies().is_empty(),
		"Backend 世代切换必须清除旧快照。"
	)


func test_network_lobby_operation_started_reentry_cannot_reuse_request_id() -> void:
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new()
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)
	var nested_handles: Array[GFNetworkLobbyOperationHandle] = []
	var started_callback: Callable = (
		func(_request: GFNetworkLobbyOperationRequest) -> void:
			nested_handles.append(
				service.query_lobbies(
					null,
					{ "request_id": &"same_lobby_request", }
				)
			)
	)
	var connected: Error = service.operation_started.connect(started_callback) as Error
	assert_eq(
		connected,
		OK,
		"测试应监听操作开始信号。"
	)

	var original: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{ "request_id": &"same_lobby_request", "hold": true, }
	)

	assert_true(
		original.is_pending(),
		"原操作应保留唯一请求租约。"
	)
	assert_eq(
		nested_handles.size(),
		1,
		"开始回调只应触发一次重入尝试。"
	)
	assert_eq(
		nested_handles[0].get_result().status,
		&"duplicate_request_id",
		"开始信号重入不得绕过请求 ID 预留。"
	)
	service.operation_started.disconnect(started_callback)
	assert_true(
		service.cancel_operation(&"same_lobby_request"),
		"测试清理应取消原操作。"
	)
	assert_false(
		backend.complete_held(&"same_lobby_request"),
		"迟到完成不得覆盖取消。"
	)
	service.dispose()


func test_network_lobby_backend_change_during_start_fails_before_dispatch() -> void:
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new()
	var old_backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var next_backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(old_backend)
	var started_callback: Callable = (
		func(_request: GFNetworkLobbyOperationRequest) -> void:
			service.backend = next_backend
	)
	var connected: Error = service.operation_started.connect(started_callback) as Error
	assert_eq(
		connected,
		OK,
		"测试应监听操作开始信号。"
	)

	var handle: GFNetworkLobbyOperationHandle = service.query_lobbies()

	service.operation_started.disconnect(started_callback)
	assert_eq(
		handle.get_result().status,
		&"backend_replaced_before_dispatch",
		"开始回调替换 Backend 后不得向旧世代派发。"
	)
	assert_true(old_backend.closed, "旧 Backend 应关闭。")
	assert_eq(
		service.backend,
		next_backend,
		"Service 应保留新 Backend。"
	)
	service.dispose()


func test_network_lobby_invalid_success_results_fail_closed() -> void:
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new()
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)

	var create_handle: GFNetworkLobbyOperationHandle = service.create_lobby({ "invalid_result": true, })
	var query_handle: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{ "invalid_result": true, }
	)
	var malformed_entry_handle: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{
			"malformed_lobbies": [123],
		}
	)
	var malformed_container_handle: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{ "malformed_lobbies": "not-an-array", }
	)

	assert_eq(
		create_handle.get_result().status,
		&"invalid_backend_result",
		"创建成功不得缺少 Lobby。"
	)
	assert_eq(
		query_handle.get_result().status,
		&"invalid_backend_result",
		"查询成功不得包含重复 Lobby ID。"
	)
	assert_eq(
		malformed_entry_handle.get_result().status,
		&"invalid_backend_result",
		"查询成功不得静默丢弃非法 Lobby 条目。"
	)
	assert_eq(
		malformed_container_handle.get_result().status,
		&"invalid_backend_result",
		"查询成功不得把非法 Lobby 容器降级为空列表。"
	)
	var malformed_serialized: GFNetworkLobbyOperationResult = GFNetworkLobbyOperationResult.from_dict(
		{
			"request_id": &"serialized_invalid_lobbies",
			"operation": GFNetworkLobbyOperationRequest.OP_QUERY_LOBBIES,
			"ok": true,
			"status": &"ok",
			"lobbies": [123],
		}
	)
	assert_false(
		malformed_serialized.is_valid(),
		"反序列化结果不得丢弃非法 Lobby 条目。"
	)
	assert_false(
		malformed_serialized.duplicate_result().is_valid(),
		"非法载荷状态必须在结果深拷贝后保留。"
	)
	service.dispose()


func test_network_lobby_timeout_wins_same_tick_provider_completion() -> void:
	var clock: GFManualClock = GFManualClock.new(1000000, 1700000000000)
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new(clock)
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)
	var handle: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{
			"request_id": &"deadline_race",
			"timeout_msec": 10,
			"hold": true,
		}
	)
	backend.complete_during_poll = true
	var _advanced: bool = clock.advance_msec(10)

	service.tick(0.01)

	assert_eq(
		handle.get_result().status,
		&"timed_out",
		"截止时间终态必须先于同帧 poll。"
	)
	assert_eq(
		backend.cancel_count,
		1,
		"超时只应请求一次 Provider 取消。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.get_debug_snapshot(),
			"ignored_terminal_count"
		),
		1,
		"同帧迟到成功应被记录并忽略。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.get_debug_snapshot(),
			"active_operation_count"
		),
		0,
		"迟到回调后 Provider 租约应释放。"
	)
	service.dispose()


func test_network_lobby_debug_snapshot_omits_request_secrets_and_zero_time_is_valid() -> void:
	var clock: GFManualClock = GFManualClock.new(0, 1700000000000)
	var service: GFNetworkLobbyService = GFNetworkLobbyService.new(clock)
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	var _backend_set: bool = service.set_backend(backend)
	var pending_handle: GFNetworkLobbyOperationHandle = service.query_lobbies(
		null,
		{
			"request_id": &"secret_lobby_request",
			"hold": true,
			"token": "provider-secret",
			"metadata": { "access_token": "metadata-secret" },
		}
	)
	var debug_text: String = JSON.stringify(pending_handle.get_debug_snapshot())

	assert_false(
		debug_text.contains("provider-secret"),
		"Provider 选项不得进入句柄快照。"
	)
	assert_false(
		debug_text.contains("metadata-secret"),
		"请求 metadata 不得进入句柄快照。"
	)
	assert_true(
		service.cancel_operation(&"secret_lobby_request"),
		"测试应取消等待操作。"
	)
	assert_false(
		backend.complete_held(&"secret_lobby_request"),
		"迟到成功不得覆盖取消。"
	)

	var completed: GFNetworkLobbyOperationHandle = service.create_lobby({ "lobby_id": "zero-time-room", })
	assert_true(
		completed.is_successful(),
		"零时间戳成功结果必须有效。"
	)
	assert_eq(
		completed.get_result().started_at_msec,
		0
	)
	assert_eq(
		completed.get_result().completed_at_msec,
		0
	)
	assert_eq(
		completed.get_result().get_duration_msec(),
		0
	)
	service.dispose()


func test_network_lobby_backend_close_blocks_cancel_hook_reentry() -> void:
	var backend: FakeLobbyBackend = FakeLobbyBackend.new()
	backend.reenter_on_cancel = true
	var request: GFNetworkLobbyOperationRequest = (
		GFNetworkLobbyOperationRequest.new().configure(
			&"close_pending",
			GFNetworkLobbyOperationRequest.OP_QUERY_LOBBIES,
			{
				"provider_options": { "hold": true },
			}
		)
	)
	var handle: GFNetworkLobbyOperationHandle = backend.invoke_operation(request)

	backend.close()

	assert_eq(
		handle.get_result().status,
		&"backend_closed",
		"关闭应结束等待操作。"
	)
	assert_eq(
		backend.cancel_count,
		1,
		"关闭只应通知取消一次。"
	)
	assert_eq(
		backend.reentrant_status,
		&"backend_closed",
		"取消钩子中的重入必须被关闭状态拒绝。"
	)


func test_network_message_validator_strict_contract_and_peer_context() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	var validator: GFNetworkMessageValidator = GFNetworkMessageValidator.new()
	validator.configure_from_contract(contract)
	validator.require_contract_message = true
	validator.enforce_sender_id_matches_peer = true
	validator.require_sender_id = true
	validator.min_sequence = 1
	validator.max_sequence = 10
	var valid: GFNetworkMessage = contract.make_message(
		&"player_ready",
		{ "slot": 1 },
		{ "sender_id": 3, "sequence": 2, }
	)
	var spoofed: GFNetworkMessage = contract.make_message(
		&"player_ready",
		{ "slot": 1 },
		{ "sender_id": 9, "sequence": 2, }
	)
	var unknown: GFNetworkMessage = GFNetworkMessage.new(
		&"unknown",
		{},
		2,
		0,
		3
	)
	var wrong_type: GFNetworkMessage = contract.make_message(
		&"player_ready",
		{ "slot": "1" },
		{ "sender_id": 3, "sequence": 2, }
	)

	var valid_report: Dictionary = validator.validate_message_for_peer(valid, 3)
	var spoofed_report: Dictionary = validator.validate_message_for_peer(spoofed, 3)
	var unknown_report: Dictionary = validator.validate_message_for_peer(unknown, 3)
	var wrong_type_report: Dictionary = validator.validate_message_for_peer(wrong_type, 3)

	assert_true(
		GFVariantData.get_option_bool(valid_report, "ok"),
		"合法消息应通过 strict 校验。"
	)
	assert_false(
		GFVariantData.get_option_bool(spoofed_report, "ok"),
		"sender_id 与实际 peer 不一致应失败。"
	)
	assert_true(
		GFVariantData.get_option_packed_string_array(spoofed_report, "errors").has("sender_id_mismatch"),
		"伪造 sender 应有稳定错误。"
	)
	assert_true(
		GFVariantData.get_option_packed_string_array(unknown_report, "errors").has("unknown_contract_message_type"),
		"未知契约消息应失败。"
	)
	assert_true(
		GFVariantData.get_option_packed_string_array(wrong_type_report, "errors").has("contract:type_mismatch"),
		"payload 类型错误应进入 contract 错误。"
	)


func test_network_contract_audit_reports_loose_fields_and_unknown_channels() -> void:
	var loose_field: GFNetworkContractField = GFNetworkContractField.new()
	loose_field.field_name = &"payload"
	loose_field.value_type = GFNetworkContractField.ValueType.VARIANT
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"loose"
	message_contract.channel_id = &"unknown"
	message_contract.fields = [loose_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"audit"
	contract.messages = [message_contract]
	var audit: GFNetworkContractAudit = GFNetworkContractAudit.new()

	var report: Dictionary = audit.audit_contract(
		contract,
		{
			"known_channel_ids": PackedStringArray(["reliable"]),
		}
	)

	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"松散字段和未知通道应产生审计问题。"
	)
	assert_false(
		_find_report_issue(report, "unknown_channel_id").is_empty(),
		"未知通道应有稳定 issue kind。"
	)
	assert_false(
		_find_report_issue(report, "loose_variant_field").is_empty(),
		"Variant 字段应有稳定 issue kind。"
	)


func test_network_contract_audit_marks_collection_bounds_as_manual_review() -> void:
	var collection_field: GFNetworkContractField = GFNetworkContractField.new()
	collection_field.field_name = &"items"
	collection_field.value_type = GFNetworkContractField.ValueType.ARRAY
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"inventory"
	message_contract.fields = [collection_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"audit_collection"
	contract.contract_version_major = 1
	contract.messages = [message_contract]
	var audit: GFNetworkContractAudit = GFNetworkContractAudit.new()

	var report: Dictionary = audit.audit_contract(contract)
	var issue: Dictionary = _find_report_issue(report, "collection_bounds_review_required")

	assert_false(
		issue.is_empty(),
		"框架未解释项目 metadata 时应诚实标记为人工边界复核。"
	)
	assert_true(
		GFVariantData.get_option_string(issue, "message").contains("manual review"),
		"诊断不得声称存在实际未读取的 bounds schema。"
	)
	assert_true(
		GFVariantData.get_option_string(report, "next_action").contains("enforce"),
		"next action 应说明边界需要由可执行策略落实。"
	)


func test_network_contract_audit_paths_preserves_resource_provenance_and_definition_phase() -> void:
	var stamp: int = Time.get_ticks_usec()
	var first_path: String = "user://gf_network_audit_provenance_first_%d.tres" % stamp
	var second_path: String = "user://gf_network_audit_provenance_second_%d.tres" % stamp
	var first_contract: GFNetworkContract = _make_invalid_default_network_contract(&"shared")
	var second_contract: GFNetworkContract = _make_invalid_default_network_contract(&"shared")
	assert_eq(
		ResourceSaver.save(first_contract, first_path),
		OK
	)
	assert_eq(
		ResourceSaver.save(second_contract, second_path),
		OK
	)
	var audit: GFNetworkContractAudit = GFNetworkContractAudit.new()

	var report: Dictionary = audit.audit_paths(PackedStringArray([first_path, second_path]))
	var matching_issues: Array[Dictionary] = []
	for issue_value: Variant in GFVariantData.get_option_array(report, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_value)
		if GFVariantData.get_option_string(issue, "kind") == "default_value_type_mismatch":
			matching_issues.append(issue)

	assert_eq(
		matching_issues.size(),
		2,
		"同 contract_id 的两份资源问题不得互相覆盖。"
	)
	if matching_issues.size() == 2:
		assert_eq(
			GFVariantData.get_option_string_name(
				matching_issues[0],
				"phase"
			),
			&"definition"
		)
		assert_eq(
			GFVariantData.get_option_string_name(
				matching_issues[0],
				"aggregation_phase"
			),
			&"path_audit"
		)
		assert_eq(
			GFVariantData.get_option_string(
				matching_issues[0],
				"resource_path"
			),
			first_path
		)
		assert_eq(
			GFVariantData.get_option_string(
				matching_issues[1],
				"resource_path"
			),
			second_path
		)
	var _remove_first_error: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(first_path))
	var _remove_second_error: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(second_path))


func test_network_contract_audit_rejects_known_channel_budget_before_policy_scan() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	var audit: GFNetworkContractAudit = GFNetworkContractAudit.new()

	var report: Dictionary = audit.audit_contract(
		contract,
		{
			"known_channel_ids": PackedStringArray(["a", "b"]),
			"max_known_channel_ids": 1,
		}
	)

	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"超出 channel 预算时审计必须 fail closed。"
	)
	assert_false(_find_report_issue(report, "audit_budget_exceeded").is_empty())


func test_network_field_serializer_replaces_non_finite_numbers() -> void:
	var serializer: GFNetworkFieldSerializer = GFNetworkFieldSerializer.new()
	serializer.value_type = GFNetworkFieldSerializer.ValueType.VECTOR3

	var encoded: Array = serializer.serialize_value(
		Vector3(
			NAN,
			INF,
			1.5
		)
	)

	assert_eq(
		GFVariantData.to_float(encoded[0]),
		0.0,
		"NaN 不应穿过网络字段序列化边界。"
	)
	assert_eq(
		GFVariantData.to_float(encoded[1]),
		0.0,
		"INF 不应穿过网络字段序列化边界。"
	)
	assert_eq(
		GFVariantData.to_float(encoded[2]),
		1.5,
		"有限值应保留。"
	)


func test_network_field_serializer_round_trips_normalized_quaternion() -> void:
	var serializer: GFNetworkFieldSerializer = GFNetworkFieldSerializer.new()
	serializer.value_type = GFNetworkFieldSerializer.ValueType.QUATERNION
	var source_quaternion: Quaternion = Quaternion(Vector3.UP, 0.75)

	var encoded: Array = GFVariantData.as_array(serializer.serialize_value(source_quaternion))
	var decoded_value: Variant = serializer.deserialize_value(encoded)

	assert_eq(
		encoded.size(),
		4,
		"Quaternion 应编码为 x/y/z/w 四个分量。"
	)
	assert_true(
		decoded_value is Quaternion,
		"Quaternion 字段应恢复原始值类型。"
	)
	if not (decoded_value is Quaternion):
		return
	var decoded_quaternion: Quaternion = decoded_value
	assert_almost_eq(
		decoded_quaternion.x,
		source_quaternion.x,
		0.000001,
		"x 分量应往返。"
	)
	assert_almost_eq(
		decoded_quaternion.y,
		source_quaternion.y,
		0.000001,
		"y 分量应往返。"
	)
	assert_almost_eq(
		decoded_quaternion.z,
		source_quaternion.z,
		0.000001,
		"z 分量应往返。"
	)
	assert_almost_eq(
		decoded_quaternion.w,
		source_quaternion.w,
		0.000001,
		"w 分量应往返。"
	)
	assert_almost_eq(
		decoded_quaternion.length_squared(),
		1.0,
		0.000001,
		"解码后的旋转应保持单位长度。"
	)


func test_network_field_serializer_sanitizes_and_quantizes_quaternion() -> void:
	var serializer: GFNetworkFieldSerializer = GFNetworkFieldSerializer.new()
	serializer.value_type = GFNetworkFieldSerializer.ValueType.QUATERNION
	serializer.quantize_decimals = 1

	var encoded: Array = GFVariantData.as_array(
		serializer.serialize_value(
			Quaternion(
				0.2,
				0.4,
				0.1,
				0.8
			)
		)
	)
	var encoded_quaternion: Quaternion = Quaternion(
		GFVariantData.to_float(encoded[0]),
		GFVariantData.to_float(encoded[1]),
		GFVariantData.to_float(encoded[2]),
		GFVariantData.to_float(encoded[3])
	)
	var invalid_encoded: Array = GFVariantData.as_array(
		serializer.serialize_value(
			Quaternion(
				NAN,
				0.0,
				0.0,
				1.0
			)
		)
	)
	var huge_encoded: Array = GFVariantData.as_array(
		serializer.serialize_value(
			Quaternion(
				1.0e20,
				0.0,
				0.0,
				1.0
			)
		)
	)
	var huge_quaternion: Quaternion = Quaternion(
		GFVariantData.to_float(huge_encoded[0]),
		GFVariantData.to_float(huge_encoded[1]),
		GFVariantData.to_float(huge_encoded[2]),
		GFVariantData.to_float(huge_encoded[3])
	)
	var huge_decoded: Variant = serializer.deserialize_value(
		[
			1.0e300,
			0.0,
			0.0,
			1.0,
		]
	)
	var zero_decoded: Variant = serializer.deserialize_value(
		[
			0.0,
			0.0,
			0.0,
			0.0,
		]
	)
	var non_finite_decoded: Variant = serializer.deserialize_value(
		[
			0.0,
			INF,
			0.0,
			1.0,
		]
	)
	var huge_decoded_quaternion: Quaternion = Quaternion.IDENTITY
	var zero_quaternion: Quaternion = Quaternion.IDENTITY
	var non_finite_quaternion: Quaternion = Quaternion.IDENTITY
	assert_true(
		huge_decoded is Quaternion,
		"有限超大分量仍应恢复 Quaternion 类型。"
	)
	assert_true(
		zero_decoded is Quaternion,
		"零长度字段仍应恢复 Quaternion 类型。"
	)
	assert_true(
		non_finite_decoded is Quaternion,
		"非有限字段仍应恢复 Quaternion 类型。"
	)
	if huge_decoded is Quaternion:
		huge_decoded_quaternion = huge_decoded
	if zero_decoded is Quaternion:
		zero_quaternion = zero_decoded
	if non_finite_decoded is Quaternion:
		non_finite_quaternion = non_finite_decoded

	var expected_quantized: Quaternion = Quaternion(
		0.2,
		0.4,
		0.1,
		0.9
	).normalized()
	assert_almost_eq(
		encoded_quaternion.x,
		expected_quantized.x,
		0.000001,
		"Quaternion 的 x 分量应按策略量化后归一化。"
	)
	assert_almost_eq(
		encoded_quaternion.y,
		expected_quantized.y,
		0.000001,
		"Quaternion 的 y 分量应按策略量化后归一化。"
	)
	assert_almost_eq(
		encoded_quaternion.z,
		expected_quantized.z,
		0.000001,
		"Quaternion 的 z 分量应按策略量化后归一化。"
	)
	assert_almost_eq(
		encoded_quaternion.w,
		expected_quantized.w,
		0.000001,
		"Quaternion 的 w 分量应按策略量化后归一化。"
	)
	assert_almost_eq(
		encoded_quaternion.length_squared(),
		1.0,
		0.000001,
		"量化后仍应重新归一化 Quaternion。"
	)
	assert_almost_eq(
		huge_quaternion.length_squared(),
		1.0,
		0.000001,
		"有限超大分量不应因平方溢出变成零 Quaternion。"
	)
	assert_almost_eq(
		huge_quaternion.x,
		1.0,
		0.000001,
		"超大分量编码应保留旋转方向。"
	)
	assert_almost_eq(
		huge_quaternion.w,
		0.0,
		0.000001,
		"超大分量编码不应伪装成单位旋转。"
	)
	assert_almost_eq(
		huge_decoded_quaternion.length_squared(),
		1.0,
		0.000001,
		"超大分量解码结果应保持单位长度。"
	)
	assert_almost_eq(
		huge_decoded_quaternion.x,
		1.0,
		0.000001,
		"超大分量解码应保留旋转方向。"
	)
	assert_almost_eq(
		huge_decoded_quaternion.w,
		0.0,
		0.000001,
		"超大分量解码不应退化为单位旋转。"
	)
	assert_eq(
		invalid_encoded,
		[
			0.0,
			0.0,
			0.0,
			1.0,
		],
		"非有限 Quaternion 应编码为单位旋转。"
	)
	assert_eq(
		zero_quaternion,
		Quaternion.IDENTITY,
		"零长度 Quaternion 应解码为单位旋转。"
	)
	assert_eq(
		non_finite_quaternion,
		Quaternion.IDENTITY,
		"非有限 Quaternion 分量应解码为单位旋转。"
	)


func test_network_contract_exposes_version_digest_and_peer_preflight() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	contract.contract_version_major = 2
	contract.contract_version_minor = 20260308

	var version: Dictionary = contract.get_contract_version()
	var digest: String = GFVariantData.get_option_string(version, "schema_digest")
	var ok_report: Dictionary = contract.validate_peer_contract_version(
		version,
		{ "require_schema_digest": true, }
	)
	var mismatched_major: Dictionary = version.duplicate(true)
	mismatched_major["version_major"] = 3
	var major_report: Dictionary = contract.validate_peer_contract_version(mismatched_major)
	var mismatched_digest: Dictionary = version.duplicate(true)
	mismatched_digest["schema_digest"] = "0000000000000000000000000000000000000000000000000000000000000000"
	var digest_report: Dictionary = contract.validate_peer_contract_version(
		mismatched_digest,
		{ "require_schema_digest": true, }
	)

	assert_eq(
		GFVariantData.get_option_string_name(version, "contract_id"),
		&"lobby",
		"版本字典应包含契约 ID。"
	)
	assert_eq(
		GFVariantData.get_option_int(version, "version_major"),
		2,
		"版本字典应包含大版本。"
	)
	assert_eq(
		GFVariantData.get_option_int(version, "version_minor"),
		20260308,
		"版本字典应包含小版本。"
	)
	assert_eq(
		GFVariantData.get_option_int(version, "schema_descriptor_version"),
		2,
		"版本字典应包含 schema 描述格式版本。"
	)
	assert_eq(
		digest.length(),
		64,
		"schema digest 应为 SHA-256 hex。"
	)
	assert_true(
		digest.is_valid_hex_number(),
		"schema digest 应使用 hex 文本。"
	)
	assert_true(
		GFVariantData.get_option_bool(ok_report, "ok"),
		"相同契约版本和摘要应通过预检。"
	)
	assert_false(
		GFVariantData.get_option_bool(major_report, "ok"),
		"大版本不一致应失败。"
	)
	assert_false(
		_find_report_issue(major_report, "contract_version_major_mismatch").is_empty(),
		"大版本不一致应有稳定 issue kind。"
	)
	assert_false(
		GFVariantData.get_option_bool(digest_report, "ok"),
		"要求摘要时 schema digest 不一致应失败。"
	)
	assert_false(
		_find_report_issue(digest_report, "contract_schema_digest_mismatch").is_empty(),
		"摘要不一致应有稳定 issue kind。"
	)


func test_network_contract_schema_digest_ignores_display_metadata_and_tracks_structure() -> void:
	var first: GFNetworkContract = _make_lobby_network_contract()
	first.display_name = "Lobby A"
	first.metadata = { "owner": "tools" }
	var second: GFNetworkContract = _make_lobby_network_contract()
	second.display_name = "Lobby B"
	second.metadata = { "owner": "runtime" }

	assert_eq(
		first.get_schema_digest(),
		second.get_schema_digest(),
		"display_name 和 metadata 不应改变 schema digest。"
	)

	var message_contract: GFNetworkContractMessage = second.get_message_contract(&"player_ready")
	assert_not_null(message_contract, "测试契约应包含 player_ready 消息。")
	if message_contract == null:
		return
	var slot_field: GFNetworkContractField = message_contract.get_field(&"slot")
	assert_not_null(slot_field, "测试契约应包含 slot 字段。")
	if slot_field == null:
		return
	slot_field.required = false

	assert_ne(
		first.get_schema_digest(),
		second.get_schema_digest(),
		"字段结构变化应改变 schema digest。"
	)


func test_network_contract_generator_builds_typed_helpers() -> void:
	var slot_field: GFNetworkContractField = GFNetworkContractField.new()
	slot_field.field_name = &"slot"
	slot_field.value_type = GFNetworkContractField.ValueType.INT
	var ready_field: GFNetworkContractField = GFNetworkContractField.new()
	ready_field.field_name = &"ready"
	ready_field.value_type = GFNetworkContractField.ValueType.BOOL
	ready_field.required = false
	ready_field.default_value = false
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"player_ready"
	message_contract.channel_id = &"lobby"
	message_contract.fields = [slot_field, ready_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"lobby"
	contract.contract_version_major = 2
	contract.contract_version_minor = 42
	contract.messages = [message_contract]
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()

	var source: String = generator.build_source(
		contract,
		{ "class_name": "LobbyNetworkMessages" }
	)

	assert_true(
		source.contains("class_name LobbyNetworkMessages"),
		"应生成指定 class_name。"
	)
	assert_true(
		source.contains("const CONTRACT_ID: StringName = &\"lobby\""),
		"应生成契约 ID 常量。"
	)
	assert_true(
		source.contains("const CONTRACT_VERSION_MAJOR: int = 2"),
		"应生成契约大版本常量。"
	)
	assert_true(
		source.contains("const CONTRACT_VERSION_MINOR: int = 42"),
		"应生成契约小版本常量。"
	)
	assert_true(
		source.contains("const CONTRACT_SCHEMA_DIGEST: String = \""),
		"应生成契约 schema digest 常量。"
	)
	assert_true(
		source.contains("static func get_contract_version() -> Dictionary:"),
		"应生成契约版本描述函数。"
	)
	assert_true(
		source.contains("static func validate_peer_contract_version(peer_version: Dictionary, options: Dictionary = {}) -> Dictionary:"),
		"应生成契约版本预检函数。"
	)
	assert_true(
		source.contains("const MESSAGE_PLAYER_READY: StringName = &\"player_ready\""),
		"应生成消息常量。"
	)
	assert_true(
		source.contains("const CHANNEL_PLAYER_READY: StringName = &\"lobby\""),
		"应生成默认通道常量。"
	)
	assert_true(
		source.contains("static func make_player_ready(slot: int, ready: bool = false, options: Dictionary = {}) -> GFNetworkMessage:"),
		"应生成强类型构造函数。"
	)
	assert_true(
		source.contains("static func send_player_ready(network: GFNetworkUtility, peer_id: int, slot: int, ready: bool = false, options: Dictionary = {}) -> Error:"),
		"应生成强类型发送函数。"
	)
	assert_true(
		source.contains("static func get_player_ready_slot(message: GFNetworkMessage, default_value: int = 0) -> int:"),
		"应生成字段读取函数。"
	)

	var compile_report: Dictionary = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.compile_and_release(source.replace("class_name LobbyNetworkMessages\n", ""))
	assert_true(
		GFVariantData.get_option_bool(compile_report, "ok"),
		"生成源码去掉全局类注册行后应能被 GDScript 编译：%s" % compile_report
	)


func test_network_contract_generated_float_defaults_compile_and_preserve_values() -> void:
	var expected_values: Array[float] = [
		1.0e20,
		-1.0e20,
		1.0e-20,
		1.0e100,
		1.0e-100,
		1.25,
		2.0,
		1.0000000000000002,
		1.0e308,
		5.0e-324,
		0.0,
		-0.0,
	]
	var sample_bits: Array[int] = [
		0x000fffffffffffff,
		0x0010000000000000,
		0x0010000000000001,
		0x2b2bff2ee48e052e,
		0x2b2bff2ee48e052f,
		0x2b2bff2ee48e0530,
		0x3fd5555555555555,
		0x3ff0000000000001,
		0x7fefffffffffffff,
	]
	var sample_bytes: PackedByteArray = PackedByteArray()
	var _resize_error: Error = sample_bytes.resize(8) as Error
	for bits: int in sample_bits:
		sample_bytes.encode_u64(0, bits)
		var sample: float = sample_bytes.decode_double(0)
		expected_values.append(sample)
		expected_values.append(-sample)
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"numeric"
	for index: int in range(expected_values.size()):
		var field: GFNetworkContractField = GFNetworkContractField.new()
		field.field_name = StringName("value_%d" % index)
		field.value_type = GFNetworkContractField.ValueType.FLOAT
		field.required = false
		field.default_value = expected_values[index]
		message_contract.fields.append(field)
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"float_defaults"
	contract.messages = [message_contract]
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var runtime_script: GDScript = GDScript.new()
	runtime_script.source_code = (
		generator.build_source(
			contract,
			{ "class_name": "FloatDefaultMessages", }
		).replace("class_name FloatDefaultMessages\n", "")
	)
	var compile_error: Error = runtime_script.reload(false)
	assert_eq(
		compile_error,
		OK,
		"大、小指数及普通小数默认值必须生成可编译的 float 字面量。"
	)
	if compile_error == OK:
		var message_value: Variant = runtime_script.call(&"make_numeric")
		assert_true(message_value is GFNetworkMessage)
		if message_value is GFNetworkMessage:
			var message: GFNetworkMessage = message_value
			for index: int in range(expected_values.size()):
				var diagnostic: String = (
					"index=%d expected_bytes=%s json=%s"
					% [
						index,
						var_to_bytes(expected_values[index]).hex_encode(),
						JSON.stringify(
							expected_values[index],
							"",
							false,
							true
						),
					]
				)
				var actual_value: Variant = message.payload.get(StringName("value_%d" % index))
				assert_eq(
					var_to_bytes(actual_value),
					var_to_bytes(expected_values[index]),
					"生成参数默认值必须保留原始有限 float 位型：%s actual_bytes=%s。"
					% [diagnostic, var_to_bytes(actual_value).hex_encode()]
				)
				var getter_value: Variant = runtime_script.call(
					StringName("get_numeric_value_%d" % index),
					null
				)
				assert_eq(
					var_to_bytes(getter_value),
					var_to_bytes(expected_values[index]),
					"生成 getter 的回退默认值必须保留原始有限 float 位型：%s actual_bytes=%s。"
					% [diagnostic, var_to_bytes(getter_value).hex_encode()]
				)
	var cleanup_errors: Array[int] = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.release(runtime_script)
	assert_true(cleanup_errors.is_empty())


func test_network_contract_generated_version_preflight_matches_runtime_report() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	contract.contract_version_major = 2
	contract.contract_version_minor = 9
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var source: String = (
		generator.build_source(
			contract,
			{ "class_name": "VersionNetworkMessages", }
		).replace("class_name VersionNetworkMessages\n", "")
	)
	var runtime_script: GDScript = GDScript.new()
	runtime_script.source_code = source
	var compile_error: Error = runtime_script.reload(false)
	assert_eq(
		compile_error,
		OK,
		"差分测试的生成脚本必须先编译成功。"
	)
	if compile_error != OK:
		var _cleanup_errors: Array[int] = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.release(runtime_script)
		return
	var peer_version: Dictionary = contract.get_contract_version()
	peer_version["schema_digest"] = "mismatch"
	var options: Dictionary = { "require_schema_digest": true }
	var runtime_report: Dictionary = contract.validate_peer_contract_version(peer_version, options)
	var generated_report_value: Variant = runtime_script.call(
		&"validate_peer_contract_version",
		peer_version,
		options
	)
	assert_true(
		generated_report_value is Dictionary,
		"生成脚本版本预检应返回报告字典。"
	)
	if generated_report_value is Dictionary:
		var generated_report: Dictionary = generated_report_value
		assert_eq(
			generated_report,
			runtime_report,
			"Resource 与 generated helper 必须共享完全相同的版本校验语义。"
		)
	var cleanup_errors: Array[int] = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.release(runtime_script)
	assert_true(
		cleanup_errors.is_empty(),
		"差分测试生成脚本必须完整释放。"
	)


func test_network_contract_generator_omits_optional_null_fields() -> void:
	var slot_field: GFNetworkContractField = GFNetworkContractField.new()
	slot_field.field_name = &"slot"
	slot_field.value_type = GFNetworkContractField.ValueType.INT
	var note_field: GFNetworkContractField = GFNetworkContractField.new()
	note_field.field_name = &"note"
	note_field.value_type = GFNetworkContractField.ValueType.STRING
	note_field.required = false
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"player_note"
	message_contract.fields = [slot_field, note_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"lobby"
	contract.messages = [message_contract]
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()

	var source: String = generator.build_source(
		contract,
		{ "class_name": "LobbyNetworkMessages" }
	)

	assert_true(
		source.contains("static func make_player_note(slot: int, note: Variant = null, options: Dictionary = {}) -> GFNetworkMessage:"),
		"无默认值的可选字段应保留 null 作为未提供语义。"
	)
	assert_true(
		source.contains("if note != null or GFVariantData.get_option_bool(options, \"include_null_optional_fields\"):"),
		"payload 构建应默认省略 null 可选字段。"
	)

	var compile_report: Dictionary = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.compile_and_release(source.replace("class_name LobbyNetworkMessages\n", ""))
	assert_true(
		GFVariantData.get_option_bool(compile_report, "ok"),
		"可选 null 语义生成源码应能编译：%s" % compile_report
	)


func test_network_contract_generator_allocates_keyword_and_colliding_field_identifiers() -> void:
	var keyword_field: GFNetworkContractField = GFNetworkContractField.new()
	keyword_field.field_name = &"class"
	keyword_field.value_type = GFNetworkContractField.ValueType.INT
	var first_collision: GFNetworkContractField = GFNetworkContractField.new()
	first_collision.field_name = &"foo-bar"
	first_collision.value_type = GFNetworkContractField.ValueType.INT
	var second_collision: GFNetworkContractField = GFNetworkContractField.new()
	second_collision.field_name = &"foo_bar"
	second_collision.value_type = GFNetworkContractField.ValueType.INT
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"hostile"
	message_contract.fields = [
		keyword_field,
		first_collision,
		second_collision,
	]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"hostile"
	contract.messages = [message_contract]
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()

	var source: String = generator.build_source(
		contract,
		{ "class_name": "HostileNetworkMessages" }
	)
	var compile_report: Dictionary = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.compile_and_release(source.replace("class_name HostileNetworkMessages\n", ""))

	assert_true(
		source.contains("field_class: int"),
		"GDScript 关键字字段必须分配合法参数名。"
	)
	assert_true(
		source.contains("get_hostile_foo_bar("),
		"首次清洗名应保留稳定 getter。"
	)
	assert_true(
		source.contains("get_hostile_foo_bar_2("),
		"清洗碰撞的 getter 必须在同一 scope 唯一分配。"
	)
	assert_true(
		GFVariantData.get_option_bool(compile_report, "ok"),
		"敌意字段名仍必须生成可编译源码：%s" % compile_report
	)


func test_network_contract_generator_preserves_collection_defaults_and_nullable_parameters() -> void:
	var settings_field: GFNetworkContractField = GFNetworkContractField.new()
	settings_field.field_name = &"settings"
	settings_field.value_type = GFNetworkContractField.ValueType.DICTIONARY
	settings_field.required = false
	settings_field.default_value = {
		&"attempts": 3,
		"tags": ["safe", "deterministic"],
	}
	var score_field: GFNetworkContractField = GFNetworkContractField.new()
	score_field.field_name = &"score"
	score_field.value_type = GFNetworkContractField.ValueType.INT
	score_field.required = false
	score_field.allow_null = true
	score_field.default_value = 7
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"defaults"
	message_contract.fields = [settings_field, score_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"defaults"
	contract.messages = [message_contract]
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()

	var source: String = generator.build_source(
		contract,
		{ "class_name": "DefaultNetworkMessages" }
	)
	var compile_report: Dictionary = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.compile_and_release(source.replace("class_name DefaultNetworkMessages\n", ""))

	assert_true(
		source.contains("&\"attempts\": 3"),
		"Dictionary 默认值的 StringName key 不得退化或丢失。"
	)
	assert_true(
		source.contains("\"tags\": [\"safe\", \"deterministic\"]"),
		"嵌套 Array 默认值不得退化为空集合。"
	)
	assert_true(
		source.contains("score: Variant = 7"),
		"允许 null 的具体类型参数必须能接收显式 null。"
	)
	assert_true(
		GFVariantData.get_option_bool(compile_report, "ok"),
		"完整默认值字面量必须能被 Godot 编译：%s" % compile_report
	)


func test_network_contract_generator_reports_invalid_resources_with_standard_report() -> void:
	var invalid_path: String = "user://not_a_network_contract.tres"
	assert_eq(
		ResourceSaver.save(
			Resource.new(),
			invalid_path
		),
		OK,
		"测试应能写入临时非契约资源。"
	)
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()

	var report: Dictionary = generator.generate_many(PackedStringArray([invalid_path]))

	var issues: Array = GFVariantData.get_option_array(report, "issues")
	var first_issue: Dictionary = GFVariantData.as_dictionary(issues[0])
	var issue_counts: Dictionary = GFVariantData.get_option_dictionary(report, "issue_counts_by_kind")
	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"非 GFNetworkContract 资源应让生成报告失败。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "issue_count"),
		1,
		"生成报告应统计问题总数。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_issue, "kind"),
		"invalid_contract_resource",
		"生成报告问题应使用标准 kind。"
	)
	assert_eq(
		GFVariantData.get_option_int(issue_counts, "invalid_contract_resource"),
		1,
		"生成报告应按 kind 统计。"
	)
	var _remove_absolute_result_200: Variant = DirAccess.remove_absolute(ProjectSettings.globalize_path(invalid_path))


func test_network_contract_generator_generate_with_report_reports_skipped_without_writing() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var path: String = "user://gf_network_contract_generator_skip_%d.gd" % Time.get_ticks_usec()
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file, "测试应能创建临时网络契约生成文件。")
	if file == null:
		return
	var _store_string_result_214: Variant = file.store_string("manual")
	file.close()

	var report: Dictionary = generator.generate_with_report(
		contract,
		path,
		{
			"class_name": "LobbyNetworkMessages",
			"overwrite_existing": false,
			"scan_filesystem": false,
		}
	)
	var read_file: FileAccess = FileAccess.open(path, FileAccess.READ)
	assert_not_null(read_file, "测试应能读取临时网络契约生成文件。")
	if read_file == null:
		var _cleanup_error_227: Variant = DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return
	var content: String = read_file.get_as_text()
	read_file.close()
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
		OK,
		"测试应能删除临时网络契约生成文件。"
	)

	assert_true(
		GFVariantData.get_option_bool(report, "success"),
		"skipped artifact 不应被标记为失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(report, "status"),
		GFGeneratedArtifactReport.STATUS_SKIPPED,
		"禁止覆盖时应返回 skipped 产物状态。"
	)
	assert_eq(
		GFGeneratedArtifactReport.get_error_code(report),
		ERR_ALREADY_EXISTS,
		"报告仍应保留可供调用方阻断的错误码。"
	)
	assert_false(
		GFVariantData.get_option_bool(report, "written"),
		"skipped artifact 不应写入文件。"
	)
	assert_eq(
		content,
		"manual",
		"skipped artifact 不应改写已有文件。"
	)
	assert_push_warning("[GFGeneratedArtifactReport][generated_artifact_report.output_exists] Artifact operation for GFNetworkContractGenerator reported the following.\nThe target file already exists and was skipped: %s." % path)


func test_network_contract_generator_pre_save_failures_reject_forged_written_state() -> void:
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var invalid_contract: GFNetworkContract = GFNetworkContract.new()
	invalid_contract.contract_version_major = -1
	var forged_options: Dictionary = {
		"written": true,
		"changed": true,
		"conflict": true,
		"size_bytes": 1024,
		"content_sha256": "spoofed-content",
		"previous_sha256": "spoofed-previous",
	}

	var null_report: Dictionary = generator.generate_with_report(
		null,
		"",
		forged_options
	)
	var invalid_report: Dictionary = generator.generate_with_report(
		invalid_contract,
		"",
		forged_options
	)
	var null_error: Error = generator.generate(
		null,
		"",
		true,
		forged_options
	)
	var invalid_error: Error = generator.generate(
		invalid_contract,
		"",
		true,
		forged_options
	)

	assert_false(GFVariantData.get_option_bool(null_report, "success"))
	assert_eq(
		GFVariantData.get_option_string_name(null_report, "status"),
		GFGeneratedArtifactReport.STATUS_FAILED
	)
	assert_eq(
		GFGeneratedArtifactReport.get_error_code(null_report),
		ERR_INVALID_PARAMETER
	)
	assert_false(
		GFVariantData.get_option_bool(null_report, "written"),
		"null validation failure 不得接受伪造 written。"
	)
	assert_false(
		GFVariantData.get_option_bool(null_report, "changed"),
		"null validation failure 不得接受伪造 changed。"
	)
	assert_false(
		GFVariantData.get_option_bool(null_report, "conflict"),
		"null validation failure 不得接受伪造 conflict。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			null_report,
			"size_bytes",
			-1
		),
		0
	)
	assert_eq(
		GFVariantData.get_option_string(null_report, "content_sha256"),
		""
	)
	assert_eq(
		GFVariantData.get_option_string(null_report, "previous_sha256"),
		""
	)
	assert_false(GFVariantData.get_option_bool(invalid_report, "success"))
	assert_eq(
		GFVariantData.get_option_string_name(invalid_report, "status"),
		GFGeneratedArtifactReport.STATUS_FAILED
	)
	assert_eq(
		GFGeneratedArtifactReport.get_error_code(invalid_report),
		ERR_INVALID_DATA
	)
	assert_false(
		GFVariantData.get_option_bool(invalid_report, "written"),
		"invalid validation failure 不得接受伪造 written。"
	)
	assert_false(
		GFVariantData.get_option_bool(invalid_report, "changed"),
		"invalid validation failure 不得接受伪造 changed。"
	)
	assert_false(
		GFVariantData.get_option_bool(invalid_report, "conflict"),
		"invalid validation failure 不得接受伪造 conflict。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			invalid_report,
			"size_bytes",
			-1
		),
		0
	)
	assert_eq(
		GFVariantData.get_option_string(invalid_report, "content_sha256"),
		""
	)
	assert_eq(
		GFVariantData.get_option_string(invalid_report, "previous_sha256"),
		""
	)
	assert_eq(
		null_error,
		ERR_INVALID_PARAMETER,
		"legacy generate 必须保留 null validation 的原始错误。"
	)
	assert_eq(
		invalid_error,
		ERR_INVALID_DATA,
		"legacy generate 必须保留 invalid validation 的原始错误。"
	)


func test_network_contract_generator_legacy_save_source_projects_committed_failure_to_ok() -> void:
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var stamp: int = Time.get_ticks_usec()
	var report_path: String = "user://gf_network_contract_committed_report_%d.gd" % stamp
	var save_path: String = "user://gf_network_contract_committed_save_%d.gd" % stamp
	GFGeneratedArtifactReport._reset_test_state()
	_configure_committed_generator_failure()

	var report: Dictionary = generator.save_source_with_report(
		report_path,
		"expected",
		{ "scan_filesystem": false, }
	)
	_configure_committed_generator_failure()
	var save_error: Error = generator.save_source(save_path, "expected")
	GFGeneratedArtifactReport._reset_test_state()
	var report_content: String = FileAccess.get_file_as_string(report_path)
	var save_content: String = FileAccess.get_file_as_string(save_path)
	_remove_generated_test_file(report_path)
	_remove_generated_test_file(save_path)

	assert_false(
		GFVariantData.get_option_bool(report, "success"),
		"报告入口必须保留 post-commit 失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(report, "status"),
		GFGeneratedArtifactReport.STATUS_FAILED
	)
	assert_true(
		GFVariantData.get_option_bool(report, "written"),
		"最终替换已发生时报告必须保留 written。"
	)
	assert_eq(
		GFGeneratedArtifactReport.get_error_code(report),
		ERR_FILE_CORRUPT,
		"报告必须保留原始后置复核错误。"
	)
	assert_eq(
		save_error,
		OK,
		"Error-only save_source 不得把已提交结果伪装成可重试失败。"
	)
	assert_eq(report_content, "external-post-commit-change")
	assert_eq(save_content, "external-post-commit-change")
	assert_push_error_count(2, "每次注入的 post-commit 复核失败都应保留诊断。")


func test_network_contract_generator_legacy_error_entries_preserve_write_outcomes() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var stamp: int = Time.get_ticks_usec()
	var generate_path: String = "user://gf_network_contract_legacy_generate_%d.gd" % stamp
	var save_path: String = "user://gf_network_contract_legacy_save_%d.gd" % stamp
	var options: Dictionary = { "class_name": "LegacyNetworkMessages", "scan_filesystem": false }
	var generate_error: Error = generator.generate(
		contract,
		generate_path,
		true,
		options
	)
	var generated_content: String = FileAccess.get_file_as_string(generate_path)
	var save_error: Error = generator.save_source(save_path, "manual")
	var skipped_save_error: Error = generator.save_source(
		save_path,
		"replacement",
		false
	)
	var skipped_generate_error: Error = generator.generate(
		contract,
		save_path,
		false,
		options
	)
	var skipped_content: String = FileAccess.get_file_as_string(save_path)
	GFGeneratedArtifactReport._reset_test_state()
	_configure_committed_generator_failure()
	var committed_error: Error = generator.generate(
		contract,
		generate_path,
		true,
		{ "class_name": "ChangedLegacyNetworkMessages", "scan_filesystem": false }
	)
	GFGeneratedArtifactReport._reset_test_state()
	var committed_content: String = FileAccess.get_file_as_string(generate_path)
	_remove_generated_test_file(generate_path)
	_remove_generated_test_file(save_path)

	assert_eq(generate_error, OK)
	assert_eq(save_error, OK)
	assert_eq(
		generated_content,
		generator.build_source(contract, options)
	)
	assert_eq(skipped_save_error, ERR_ALREADY_EXISTS)
	assert_eq(skipped_generate_error, ERR_ALREADY_EXISTS)
	assert_eq(
		skipped_content,
		"manual",
		"未提交的失败必须保留原目标。"
	)
	assert_eq(
		committed_error,
		OK,
		"generate 已提交后不能返回可重试失败。"
	)
	assert_eq(committed_content, "external-post-commit-change")
	assert_push_warning("[GFGeneratedArtifactReport][generated_artifact_report.output_exists] Artifact operation for GFNetworkContractGenerator reported the following.\nThe target file already exists and was skipped: %s." % save_path)
	assert_push_warning("[GFGeneratedArtifactReport][generated_artifact_report.output_exists] Artifact operation for GFNetworkContractGenerator reported the following.\nThe target file already exists and was skipped: %s." % save_path)
	assert_push_error_count(1, "提交后的复核失败仍须保留诊断。")


func test_network_contract_generator_generate_many_treats_skipped_artifacts_as_non_failed() -> void:
	var contract: GFNetworkContract = _make_lobby_network_contract()
	var generator: GFNetworkContractGenerator = GFNetworkContractGenerator.new()
	var stamp: int = Time.get_ticks_usec()
	var contract_path: String = "user://gf_network_contract_%d.tres" % stamp
	var output_dir: String = "user://gf_network_contract_many_%d" % stamp
	var output_path: String = output_dir.path_join("lobby_network_messages.gd")
	assert_eq(
		ResourceSaver.save(contract, contract_path),
		OK,
		"测试应能写入临时契约资源。"
	)
	assert_eq(
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output_dir)),
		OK,
		"测试应能创建临时输出目录。"
	)
	var file: FileAccess = FileAccess.open(output_path, FileAccess.WRITE)
	assert_not_null(file, "测试应能创建临时输出文件。")
	if file == null:
		var _cleanup_contract_error_258: Variant = DirAccess.remove_absolute(ProjectSettings.globalize_path(contract_path))
		var _cleanup_dir_error_259: Variant = DirAccess.remove_absolute(ProjectSettings.globalize_path(output_dir))
		return
	var _store_string_result_262: Variant = file.store_string("manual")
	file.close()

	var report: Dictionary = generator.generate_many(
		PackedStringArray([contract_path]),
		output_dir,
		false,
		{ "scan_filesystem": false, }
	)
	var artifact_summary: Dictionary = GFVariantData.get_option_dictionary(report, "artifact_summary")
	var generated_items: Array = GFVariantData.get_option_array(report, "generated")
	var first_item: Dictionary = GFVariantData.as_dictionary(generated_items[0])
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(output_path)),
		OK,
		"测试应能删除临时输出文件。"
	)
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(contract_path)),
		OK,
		"测试应能删除临时契约资源。"
	)
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(output_dir)),
		OK,
		"测试应能删除临时输出目录。"
	)

	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"批量生成中的 skipped artifact 不应让报告失败。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "issue_count"),
		0,
		"skipped artifact 不应生成 issue。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "attempted_count"),
		1,
		"批量报告应统计所有输入路径。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "generated_count"),
		0,
		"skipped artifact 不应计入实际写入数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "skipped_count"),
		1,
		"批量报告应统计 skipped artifact。"
	)
	assert_eq(
		GFVariantData.get_option_int(artifact_summary, "skipped_count"),
		1,
		"artifact summary 应保留 skipped 计数。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_item, "status"),
		String(GFGeneratedArtifactReport.STATUS_SKIPPED),
		"生成记录应暴露 artifact status。"
	)
	assert_push_warning("[GFGeneratedArtifactReport][generated_artifact_report.output_exists] Artifact operation for GFNetworkContractGenerator reported the following.\nThe target file already exists and was skipped: %s." % output_path)


func test_network_json_serializer_can_use_typed_variant_codec() -> void:
	var serializer: GFNetworkSerializer = GFNetworkSerializer.new()
	serializer.format = GFNetworkSerializer.Format.JSON
	serializer.use_typed_json_codec = true
	var message: GFNetworkMessage = GFNetworkMessage.new(
		&"state",
		{
			"position": Vector2(1.0, 2.0),
			"tags": PackedStringArray(["a", "b"]),
		}
	)

	var decoded: GFNetworkMessage = serializer.deserialize_message(serializer.serialize_message(message))

	assert_not_null(decoded, "类型化 JSON 解码结果不应为空。")
	assert_eq(
		GFVariantData.get_option_vector2(decoded.payload, "position"),
		Vector2(1.0, 2.0),
		"类型化 JSON 应保留 Vector2。"
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(decoded.payload, "tags"),
		PackedStringArray(["a", "b"]),
		"类型化 JSON 应保留 PackedStringArray。"
	)


func test_reconnect_policy_uses_delay_sequence_and_attempt_limit() -> void:
	var policy: GFNetworkReconnectPolicy = GFNetworkReconnectPolicy.new()
	policy.delays_msec = [10, 20]
	policy.max_attempts = 3

	assert_eq(
		policy.get_next_delay_msec(),
		10
	)
	assert_eq(
		policy.get_next_delay_msec(),
		20
	)
	assert_eq(
		policy.get_next_delay_msec(),
		20,
		"超过序列长度后应复用最后一个延迟。"
	)
	assert_eq(
		policy.get_next_delay_msec(),
		-1,
		"达到最大尝试次数后应拒绝继续。"
	)

	policy.record_success()
	assert_eq(
		policy.get_attempt_count(),
		0,
		"连接成功后应重置尝试次数。"
	)


func test_reconnect_policy_jitter_respects_seeded_rng_state() -> void:
	var policy: GFNetworkReconnectPolicy = GFNetworkReconnectPolicy.new()
	var expected_rng: GFDeterministicRandom = GFDeterministicRandom.new()
	policy.delays_msec = [100]
	policy.jitter_ratio = 0.5
	policy.set_jitter_seed(12345)
	expected_rng.set_seed(12345)

	var expected: int = maxi(
		roundi(100.0 + expected_rng.next_float_range(-50.0, 50.0)),
		0
	)

	assert_eq(
		policy.get_next_delay_msec(),
		expected,
		"jitter 应通过公开 seed 入口保持确定性。"
	)


func test_network_runtime_numeric_configuration_rejects_non_finite_values() -> void:
	var limiter: GFNetworkRateLimiter = GFNetworkRateLimiter.new()
	limiter.capacity = NAN
	limiter.refill_per_second = INF
	limiter.tick(NAN)
	var consumed_infinite: bool = limiter.consume(INF)

	var policy: GFNetworkReconnectPolicy = GFNetworkReconnectPolicy.new()
	policy.jitter_ratio = NAN
	var nan_jitter: float = policy.jitter_ratio
	policy.jitter_ratio = INF

	var tracker: GFNetworkDirtyStateTracker = GFNetworkDirtyStateTracker.new()
	tracker.epsilon = NAN
	var nan_epsilon: float = tracker.epsilon
	tracker.epsilon = INF

	assert_false(
		is_nan(limiter.capacity) or is_inf(limiter.capacity),
		"capacity 必须保持有限。"
	)
	assert_false(
		is_nan(limiter.refill_per_second) or is_inf(limiter.refill_per_second),
		"refill 必须保持有限。"
	)
	assert_false(consumed_infinite, "非有限令牌消费必须 fail closed。")
	assert_eq(
		nan_jitter,
		0.0,
		"NaN jitter 应归一化为禁用抖动。"
	)
	assert_eq(
		policy.jitter_ratio,
		0.0,
		"Inf jitter 应归一化为禁用抖动。"
	)
	assert_eq(
		nan_epsilon,
		0.0,
		"NaN epsilon 应归一化为严格比较。"
	)
	assert_eq(
		tracker.epsilon,
		0.0,
		"Inf epsilon 应归一化为严格比较。"
	)


## 验证 NetworkUtility 会通过后端发送并解码后端收到的消息。
func test_network_utility_bridges_backend_messages() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var received: Array[GFNetworkMessage] = []
	var _connect_result_252: Variant = utility.message_received.connect(
		func(_peer_id: int, received_message: GFNetworkMessage) -> void:
			received.append(received_message)
	)

	var outgoing_message: GFNetworkMessage = GFNetworkMessage.new(
		&"ping",
		{ "value": 1 }
	)
	var error: Error = utility.send_message(4, outgoing_message)
	backend.message_received.emit(4, backend.sent_bytes)

	assert_eq(
		error,
		OK,
		"发送消息应成功。"
	)
	assert_eq(
		backend.sent_peer_id,
		4,
		"后端应收到目标 peer。"
	)
	assert_eq(
		received.size(),
		1,
		"后端消息应被解码并广播。"
	)
	assert_eq(
		received[0].message_type,
		&"ping",
		"解码后的消息类型应正确。"
	)
	assert_eq(
		received[0].sender_id,
		4,
		"入站消息的 sender_id 应以传输层 peer_id 为准，不能信任载荷自报。"
	)


func test_network_sequence_is_transport_metadata_not_builtin_dedupe() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var received: Array[GFNetworkMessage] = []
	var _connect_result_271: Variant = utility.message_received.connect(
		func(_peer_id: int, received_message: GFNetworkMessage) -> void:
			received.append(received_message)
	)
	var serializer: GFNetworkSerializer = GFNetworkSerializer.new()
	var bytes: PackedByteArray = serializer.serialize_message(
		GFNetworkMessage.new(
			&"state",
			{ "hp": 10 },
			7
		)
	)

	backend.message_received.emit(4, bytes)
	backend.message_received.emit(4, bytes)

	assert_eq(
		received.size(),
		2,
		"GF Network 不应基于 sequence 内置去重，ACK/去重属于项目层协议。"
	)
	assert_eq(
		received[0].sequence,
		7
	)
	assert_eq(
		received[1].sequence,
		7
	)


func test_network_utility_reports_decode_failure_details() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.serializer.format = GFNetworkSerializer.Format.JSON
	utility.set_backend(backend)
	watch_signals(utility)

	backend.message_received.emit(
		1,
		"[]".to_utf8_buffer()
	)

	assert_signal_emitted_with_parameters(
		utility,
		"message_rejected",
		[
			1,
			"decode_failed",
			{
				"ok": false,
				"data": {},
				"error": "json_not_dictionary",
			},
		]
	)


## 验证令牌桶限流器按时间恢复令牌。
func test_network_rate_limiter_refills_tokens() -> void:
	var limiter: GFNetworkRateLimiter = GFNetworkRateLimiter.new(1.0, 2.0)

	assert_true(
		limiter.consume(),
		"初始令牌应允许一次消费。"
	)
	assert_false(
		limiter.consume(),
		"令牌耗尽后应拒绝消费。"
	)
	limiter.tick(0.5)

	assert_true(
		limiter.consume(),
		"恢复足够令牌后应允许消费。"
	)


## 验证网络频道会合并发送选项并进入调试快照。
func test_network_channel_controls_send_options() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	channel.transfer_channel = 2
	channel.transfer_mode = MultiplayerPeer.TRANSFER_MODE_UNRELIABLE
	utility.register_channel(channel)

	var error: Error = utility.send_message_on_channel(
		3,
		GFNetworkMessage.new(&"state", {}),
		&"state"
	)
	var snapshot: Dictionary = utility.get_debug_snapshot()

	assert_eq(
		error,
		OK,
		"通道发送应成功。"
	)
	assert_eq(
		GFVariantData.get_option_int(backend.sent_options, "channel"),
		2,
		"通道编号应写入后端发送选项。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.sent_options,
			"transfer_mode",
			-1
		),
		MultiplayerPeer.TRANSFER_MODE_UNRELIABLE,
		"通道可靠性应写入后端发送选项。"
	)
	assert_eq(
		GFVariantData.get_option_array(snapshot, "channels").size(),
		1,
		"调试快照应包含已注册通道。"
	)


func test_network_direct_send_applies_matching_channel_policy() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	channel.transfer_channel = 2
	channel.transfer_mode = MultiplayerPeer.TRANSFER_MODE_UNRELIABLE
	channel.max_packet_size = 8
	utility.register_channel(channel)

	var error: Error = utility.send_message(
		3,
		GFNetworkMessage.new(
			&"state",
			{ "payload": "too large" }
		)
	)

	assert_eq(
		error,
		ERR_INVALID_DATA,
		"direct send 不得绕过同名通道的包体上限。"
	)
	assert_true(
		backend.sent_bytes.is_empty(),
		"被通道策略拒绝的消息不应到达后端。"
	)

	channel.max_packet_size = 0
	error = utility.send_message(
		3,
		GFNetworkMessage.new(
			&"other",
			{},
			0,
			0,
			-1,
			&"state"
		)
	)
	assert_eq(
		error,
		OK,
		"合法 direct send 应成功。"
	)
	assert_eq(
		GFVariantData.get_option_int(backend.sent_options, "channel"),
		2,
		"channel_id 命中时应合并通道发送选项。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			backend.sent_options,
			"transfer_mode",
			-1
		),
		MultiplayerPeer.TRANSFER_MODE_UNRELIABLE,
		"direct send 应使用通道可靠性。"
	)


func test_network_dirty_state_tracker_filters_priority_and_approximate_values() -> void:
	var tracker: GFNetworkDirtyStateTracker = GFNetworkDirtyStateTracker.new()
	tracker.epsilon = 0.01
	tracker.set_baseline(
		{
			"position": Vector2.ZERO,
			"hp": 10,
			"spawn": "initial",
			"local_note": "old",
		}
	)
	tracker.set_field_priority(&"position", GFNetworkDirtyStateTracker.Priority.REALTIME)
	tracker.set_field_priority(&"hp", GFNetworkDirtyStateTracker.Priority.HIGH)
	tracker.set_field_priority(&"spawn", GFNetworkDirtyStateTracker.Priority.HIGH)
	tracker.set_field_scope(&"spawn", GFNetworkDirtyStateTracker.Scope.SPAWN_ONLY)
	tracker.set_field_scope(&"local_note", GFNetworkDirtyStateTracker.Scope.LOCAL_ONLY)

	var state: Dictionary = {
		"position": Vector2(0.005, 0.0),
		"hp": 8,
		"spawn": "changed",
		"local_note": "changed",
	}
	var default_report: Dictionary = tracker.get_dirty_report(state)
	var high_only_report: Dictionary = tracker.get_dirty_report(
		state,
		{
			"priorities": [GFNetworkDirtyStateTracker.Priority.HIGH],
		}
	)
	var spawn_report: Dictionary = tracker.get_dirty_report(
		state,
		{
			"include_spawn_only": true,
			"priorities": [GFNetworkDirtyStateTracker.Priority.HIGH],
		}
	)

	assert_false(
		tracker.is_field_dirty(state, &"position"),
		"小于 epsilon 的向量变化不应标记 dirty。"
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(default_report, "dirty_fields"),
		PackedStringArray(["hp"]),
		"默认报告应排除 spawn/local 并只包含真实变化字段。"
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(high_only_report, "dirty_fields"),
		PackedStringArray(["hp"]),
		"优先级过滤应只保留指定级别字段。"
	)
	assert_true(
		GFVariantData.get_option_packed_string_array(spawn_report, "dirty_fields").has("spawn"),
		"显式 include_spawn_only 时应包含出生字段。"
	)

	var updated_count: int = tracker.update_baseline(
		state,
		PackedStringArray(["hp"])
	)
	assert_eq(
		updated_count,
		1,
		"更新指定字段基线应返回更新数量。"
	)
	assert_false(
		tracker.is_field_dirty(state, &"hp"),
		"更新基线后字段不应继续 dirty。"
	)


## 验证按通道发送会写入消息通道元信息，且不修改原始消息 payload。
func test_send_message_on_channel_serializes_channel_id_metadata() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	utility.register_channel(channel)
	var message: GFNetworkMessage = GFNetworkMessage.new(
		&"state_delta",
		{ "value": 1 }
	)

	var error: Error = utility.send_message_on_channel(
		3,
		message,
		&"state"
	)
	var decoded: GFNetworkMessage = utility.serializer.deserialize_message(backend.sent_bytes)

	assert_eq(
		error,
		OK,
		"通道发送应成功。"
	)
	assert_eq(
		decoded.channel_id,
		&"state",
		"发送副本应包含逻辑通道。"
	)
	assert_false(
		message.payload.has("channel_id"),
		"通道元信息不应污染业务 payload。"
	)


## 验证入站消息会按 message_type 匹配通道包体上限。
func test_network_utility_rejects_inbound_packet_over_channel_limit() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	channel.max_packet_size = 8
	utility.register_channel(channel)
	watch_signals(utility)

	var bytes: PackedByteArray = utility.serializer.serialize_message(
		GFNetworkMessage.new(
			&"state",
			{ "payload": "too large" }
		)
	)
	backend.message_received.emit(1, bytes)

	assert_signal_emitted(
		utility,
		"message_rejected",
		"超过通道上限的入站消息应被拒绝。"
	)
	assert_signal_not_emitted(
		utility,
		"message_received",
		"被拒绝的入站消息不应继续广播。"
	)


## 验证入站消息可按 channel_id 元信息匹配通道包体上限。
func test_network_utility_rejects_inbound_packet_over_channel_id_limit() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	channel.max_packet_size = 8
	utility.register_channel(channel)
	watch_signals(utility)

	var bytes: PackedByteArray = utility.serializer.serialize_message(
		GFNetworkMessage.new(
			&"state_delta",
			{ "payload": "too large" },
			0,
			0,
			-1,
			&"state"
		)
	)
	backend.message_received.emit(1, bytes)

	assert_signal_emitted(
		utility,
		"message_rejected",
		"超过通道上限的入站消息应被拒绝。"
	)
	assert_signal_not_emitted(
		utility,
		"message_received",
		"被拒绝的入站消息不应继续广播。"
	)


func test_network_utility_rejects_conflicting_channel_id_bypass() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var strict_channel: GFNetworkChannel = GFNetworkChannel.new()
	strict_channel.channel_id = &"state"
	strict_channel.max_packet_size = 8
	var loose_channel: GFNetworkChannel = GFNetworkChannel.new()
	loose_channel.channel_id = &"bulk"
	loose_channel.max_packet_size = 0
	utility.register_channel(strict_channel)
	utility.register_channel(loose_channel)
	watch_signals(utility)

	var bytes: PackedByteArray = utility.serializer.serialize_message(
		GFNetworkMessage.new(
			&"state",
			{ "payload": "too large" },
			0,
			0,
			-1,
			&"bulk"
		)
	)
	backend.message_received.emit(1, bytes)

	assert_signal_emitted(
		utility,
		"message_rejected",
		"message_type 匹配的严格通道不能被 conflicting channel_id 绕过。"
	)
	assert_signal_not_emitted(
		utility,
		"message_received",
		"被拒绝的入站消息不应继续广播。"
	)


## 验证入站通道匹配不再读取业务 payload.channel_id。
func test_network_utility_does_not_resolve_channel_from_payload_field() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	channel.max_packet_size = 8
	utility.register_channel(channel)
	watch_signals(utility)

	var message: GFNetworkMessage = GFNetworkMessage.new(
		&"state_delta",
		{ "channel_id": "state", "payload": "too large" }
	)
	var bytes: PackedByteArray = utility.serializer.serialize_message(message)
	backend.message_received.emit(1, bytes)

	assert_signal_not_emitted(
		utility,
		"message_rejected",
		"业务 payload.channel_id 不应触发通道级包体限制。"
	)
	assert_signal_emitted(
		utility,
		"message_received",
		"未携带通道元信息的消息应按普通消息广播。"
	)


## 验证 ENet endpoint 解析支持带括号 IPv6 和 options.port。
func test_enet_endpoint_parser_supports_ipv6_forms() -> void:
	var backend: GFENetNetworkBackend = GFENetNetworkBackend.new()

	var bracketed: Dictionary = backend._parse_endpoint("[::1]:9000", {})
	var option_port: Dictionary = backend._parse_endpoint(
		"2001:db8::1",
		{ "port": 9001 }
	)

	assert_eq(
		GFVariantData.get_option_string(bracketed, "address"),
		"::1",
		"带括号 IPv6 应去掉括号。"
	)
	assert_eq(
		GFVariantData.get_option_int(bracketed, "port"),
		9000,
		"带括号 IPv6 应解析端口。"
	)
	assert_eq(
		GFVariantData.get_option_string(option_port, "address"),
		"2001:db8::1",
		"未带端口的 IPv6 应保持完整地址。"
	)
	assert_eq(
		GFVariantData.get_option_int(option_port, "port"),
		9001,
		"IPv6 可通过 options.port 指定端口。"
	)


func test_websocket_backend_rejects_missing_port() -> void:
	var backend: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()

	assert_eq(
		backend.host({}),
		ERR_INVALID_PARAMETER,
		"WebSocket 主机必须显式提供端口。"
	)


func test_websocket_backend_rejects_non_positive_host_capacity() -> void:
	var backend: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()

	assert_eq(
		backend.host({ "port": 1, "max_clients": 0 }),
		ERR_INVALID_PARAMETER,
		"WebSocket 主机容量必须使用有限正整数。"
	)
	assert_eq(
		backend.host({ "port": 1, "max_peers": -1 }),
		ERR_INVALID_PARAMETER,
		"max_peers 别名也不得关闭主机容量边界。"
	)
	assert_eq(
		backend.host({ "port": 1, "max_clients": GFWebSocketNetworkBackend.ABSOLUTE_MAX_CLIENTS + 1, }),
		ERR_INVALID_PARAMETER,
		"WebSocket 主机容量不得越过公开绝对上限。"
	)
	assert_eq(
		backend.host({ "port": 1, "max_clients": "32" }),
		ERR_INVALID_PARAMETER,
		"容量不得宽松接受字符串或其他非 int 类型。"
	)


func test_websocket_backend_rejects_invalid_handshake_timeout() -> void:
	var backend: FactoryTrackingWebSocketBackend = FactoryTrackingWebSocketBackend.new()
	var invalid_values: Array = [
		0,
		-1,
		1.0,
		"5000",
		GFWebSocketNetworkBackend.ABSOLUTE_MAX_HANDSHAKE_TIMEOUT_MSEC + 1,
	]

	for invalid_value: Variant in invalid_values:
		assert_eq(
			backend.host({ "port": 65_535, "handshake_timeout_msec": invalid_value, }),
			ERR_INVALID_PARAMETER,
			"握手超时必须是公开上限内的精确正 int。"
		)
	assert_eq(
		backend.tcp_server_create_count,
		0,
		"非法握手超时必须在创建 TCPServer 前失败。"
	)


func test_websocket_backend_poll_budgets_cannot_be_disabled_or_unbounded() -> void:
	var backend: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()

	backend.max_accepts_per_poll = 0
	backend.max_packets_per_peer_per_poll = -1
	backend.max_packets_per_poll = 0
	backend.max_service_peers_per_poll = -1
	backend.handshake_timeout_msec = 0
	assert_eq(backend.max_accepts_per_poll, 1)
	assert_eq(backend.max_packets_per_peer_per_poll, 1)
	assert_eq(backend.max_packets_per_poll, 1)
	assert_eq(backend.max_service_peers_per_poll, 1)
	assert_eq(backend.handshake_timeout_msec, 1)

	backend.max_accepts_per_poll = GFWebSocketNetworkBackend.ABSOLUTE_MAX_ACCEPTS_PER_POLL + 1
	backend.max_packets_per_peer_per_poll = (GFWebSocketNetworkBackend.ABSOLUTE_MAX_PACKETS_PER_PEER_PER_POLL + 1)
	backend.max_packets_per_poll = (GFWebSocketNetworkBackend.ABSOLUTE_MAX_PACKETS_PER_POLL + 1)
	backend.max_service_peers_per_poll = (GFWebSocketNetworkBackend.ABSOLUTE_MAX_SERVICE_PEERS_PER_POLL + 1)
	backend.handshake_timeout_msec = (GFWebSocketNetworkBackend.ABSOLUTE_MAX_HANDSHAKE_TIMEOUT_MSEC + 1)
	assert_eq(backend.max_accepts_per_poll, GFWebSocketNetworkBackend.ABSOLUTE_MAX_ACCEPTS_PER_POLL)
	assert_eq(backend.max_packets_per_peer_per_poll, GFWebSocketNetworkBackend.ABSOLUTE_MAX_PACKETS_PER_PEER_PER_POLL)
	assert_eq(backend.max_packets_per_poll, GFWebSocketNetworkBackend.ABSOLUTE_MAX_PACKETS_PER_POLL)
	assert_eq(backend.max_service_peers_per_poll, GFWebSocketNetworkBackend.ABSOLUTE_MAX_SERVICE_PEERS_PER_POLL)
	assert_eq(backend.handshake_timeout_msec, GFWebSocketNetworkBackend.ABSOLUTE_MAX_HANDSHAKE_TIMEOUT_MSEC)


func test_websocket_backend_rejects_peer_queue_options_before_reconfiguration() -> void:
	var option_specs: Array[Dictionary] = [
		{ "name": &"inbound_buffer_size", "absolute_maximum": GFWebSocketNetworkBackend.ABSOLUTE_MAX_INBOUND_BUFFER_SIZE, },
		{ "name": &"outbound_buffer_size", "absolute_maximum": GFWebSocketNetworkBackend.ABSOLUTE_MAX_OUTBOUND_BUFFER_SIZE, },
		{ "name": &"max_queued_packets", "absolute_maximum": GFWebSocketNetworkBackend.ABSOLUTE_MAX_QUEUED_PACKETS, },
	]
	for option_spec: Dictionary in option_specs:
		var option_name: StringName = GFVariantData.to_string_name(option_spec.get("name"))
		var absolute_maximum: int = GFVariantData.get_option_int(option_spec, "absolute_maximum")
		var invalid_values: Array = [
			0,
			-1,
			1.0,
			true,
			"64",
			absolute_maximum + 1,
		]
		for invalid_value: Variant in invalid_values:
			var backend: FactoryTrackingWebSocketBackend = FactoryTrackingWebSocketBackend.new()
			var existing_peer: WebSocketPeer = WebSocketPeer.new()
			backend.configure_existing_client_for_test(existing_peer, "ws://existing.test/socket")
			var options: Dictionary = {}
			options[option_name] = invalid_value

			var connect_error: Error = backend.connect_to_endpoint("ws://replacement.test/socket", options)
			var snapshot: Dictionary = backend.get_debug_snapshot()

			assert_eq(
				connect_error,
				ERR_INVALID_PARAMETER,
				"%s 必须拒绝越界或非精确 int。" % option_name
			)
			assert_same(
				backend._client,
				existing_peer,
				"非法 peer 配置不得关闭或替换当前连接。"
			)
			assert_eq(
				backend.websocket_peer_create_count,
				0,
				"非法 peer 配置必须在创建 WebSocketPeer 前失败。"
			)
			assert_eq(
				GFVariantData.get_option_int(snapshot, "mode"),
				GFWebSocketNetworkBackend.Mode.CLIENT
			)
			assert_eq(
				GFVariantData.get_option_int(snapshot, "peer_option_rejection_count"),
				1
			)
			backend.disconnect_backend()


func test_websocket_host_rejects_peer_queue_options_before_server_creation() -> void:
	var backend: FactoryTrackingWebSocketBackend = FactoryTrackingWebSocketBackend.new()

	var host_error: Error = backend.host({ "port": 65_535, "inbound_buffer_size": 0, })

	assert_eq(host_error, ERR_INVALID_PARAMETER)
	assert_eq(
		backend.tcp_server_create_count,
		0,
		"非法 peer 配置必须在创建或监听 TCPServer 前失败。"
	)


func test_websocket_backend_rejects_unbounded_or_invalid_protocol_options() -> void:
	var too_many_protocols: PackedStringArray = PackedStringArray()
	for index: int in range(GFWebSocketNetworkBackend.ABSOLUTE_MAX_SUPPORTED_PROTOCOL_COUNT + 1):
		var _protocol_appended: bool = too_many_protocols.append("gf.protocol.%d" % index)
	var excessive_total_protocols: PackedStringArray = PackedStringArray()
	for index: int in range(32):
		var _protocol_appended: bool = excessive_total_protocols.append(
			"%s.%d"
			% ["p".repeat(128), index]
		)
	var invalid_options: Array[Dictionary] = [
		{ "supported_protocols": too_many_protocols },
		{
			"supported_protocols": PackedStringArray(["a".repeat(GFWebSocketNetworkBackend.ABSOLUTE_MAX_SUPPORTED_PROTOCOL_BYTES + 1),]),
		},
		{ "supported_protocols": excessive_total_protocols },
		{
			"supported_protocols": ["valid", 7],
		},
		{
			"supported_protocols": ["chat protocol"],
		},
		{
			"supported_protocols": ["duplicate", "duplicate"],
		},
		{ "no_delay": 1 },
	]

	for options: Dictionary in invalid_options:
		var backend: FactoryTrackingWebSocketBackend = FactoryTrackingWebSocketBackend.new()
		var existing_peer: WebSocketPeer = WebSocketPeer.new()
		backend.configure_existing_client_for_test(existing_peer, "ws://existing.test/socket")

		var connect_error: Error = backend.connect_to_endpoint("ws://replacement.test/socket", options)

		assert_eq(
			connect_error,
			ERR_INVALID_PARAMETER,
			"子协议与 bool 选项必须使用有界、精确、合法的协议值。"
		)
		assert_same(
			backend._client,
			existing_peer,
			"非法子协议配置不得关闭当前连接。"
		)
		assert_eq(
			backend.websocket_peer_create_count,
			0,
			"非法子协议配置必须在创建 peer 前失败。"
		)
		backend.disconnect_backend()


func test_websocket_backend_rotates_bounded_server_peer_service_fairly() -> void:
	var backend: ScriptedPacketWebSocketBackend = ScriptedPacketWebSocketBackend.new()
	backend.max_service_peers_per_poll = 2
	backend.configure_for_test(
		[
			2,
			3,
			4,
			5,
			6,
		],
		0
	)

	backend.poll(0.016)
	backend.poll(0.016)
	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.serviced_peer_ids,
		[
			2,
			3,
			4,
			5,
			6,
			2,
		],
		"服务预算必须从上轮游标继续，不能长期饿死尾部 peer。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_service_peer_count"),
		2
	)
	assert_true(GFVariantData.get_option_bool(snapshot, "last_poll_service_peer_budget_exhausted"))
	assert_eq(
		GFVariantData.get_option_int(snapshot, "service_peer_budget_exhaustion_count"),
		3
	)


func test_websocket_backend_services_every_peer_once_when_budget_allows() -> void:
	var backend: ScriptedPacketWebSocketBackend = ScriptedPacketWebSocketBackend.new()
	backend.max_service_peers_per_poll = 5
	backend.configure_for_test(
		[
			2,
			3,
			4,
			5,
			6,
		],
		0
	)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.serviced_peer_ids,
		[
			2,
			3,
			4,
			5,
			6,
		],
		"存活 peer 每次 service 后都必须推进游标，单轮不得重复扫描头部 peer。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_service_peer_count"),
		5
	)
	assert_false(GFVariantData.get_option_bool(snapshot, "last_poll_service_peer_budget_exhausted"))


func test_websocket_backend_enforces_global_packet_budget_across_peers() -> void:
	var backend: ScriptedPacketWebSocketBackend = ScriptedPacketWebSocketBackend.new()
	backend.max_service_peers_per_poll = 3
	backend.max_packets_per_peer_per_poll = 4
	backend.max_packets_per_poll = 6
	backend.configure_for_test(
		[
			2,
			3,
			4,
		],
		5
	)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.serviced_peer_ids,
		[2, 3]
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		6,
		"所有 peer 的派发总量必须共享同一个全局预算。"
	)
	assert_true(GFVariantData.get_option_bool(snapshot, "last_poll_packet_budget_exhausted"))
	assert_eq(
		GFVariantData.get_option_int(snapshot, "packet_budget_exhaustion_count"),
		1,
		"同一 poll 即使多个 peer 仍有积压，也只能记录一次全局预算耗尽。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "peer_packet_budget_exhaustion_count"),
		1,
		"先达到单 peer 上限的 peer 应产生独立诊断。"
	)


func test_websocket_backend_rotates_packet_budget_before_tail_starvation() -> void:
	var backend: ScriptedPacketWebSocketBackend = ScriptedPacketWebSocketBackend.new()
	backend.max_service_peers_per_poll = 12
	backend.max_packets_per_peer_per_poll = 4
	backend.max_packets_per_poll = 4
	backend.configure_for_test(
		[
			2,
			3,
			4,
			5,
			6,
			7,
			8,
			9,
			10,
			11,
			12,
			13,
		],
		8
	)

	backend.poll(0.016)
	backend.poll(0.016)
	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.serviced_peer_ids,
		[
			2,
			3,
			4,
		],
		"全局包预算用尽后必须从下一 peer 继续，不能零预算扫一圈后回到头部。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		4
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "packet_budget_exhaustion_count"),
		3
	)


func test_websocket_backend_freezes_work_budgets_for_each_poll() -> void:
	var backend: ScriptedPacketWebSocketBackend = ScriptedPacketWebSocketBackend.new()
	backend.max_service_peers_per_poll = 3
	backend.max_packets_per_peer_per_poll = 2
	backend.max_packets_per_poll = 2
	backend.expand_budgets_on_first_service = true
	backend.configure_for_test(
		[
			2,
			3,
			4,
		],
		8
	)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.serviced_peer_ids,
		[2],
		"回调中扩大公开预算只能影响后续 poll，不能扩大当前工作集。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		2
	)
	assert_eq(
		backend.max_packets_per_poll,
		GFWebSocketNetworkBackend.ABSOLUTE_MAX_PACKETS_PER_POLL,
		"测试应确认回调确实修改了后续 poll 的配置。"
	)


func test_websocket_nested_poll_callbacks_cannot_reset_work_budgets() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	backend.max_packets_per_peer_per_poll = 1
	backend.max_packets_per_poll = 1
	var pending_packets: Array = [
		PackedByteArray([1]),
		PackedByteArray([2]),
	]
	backend.start_scripted_client("ws://nested-poll.test/socket", pending_packets)
	var connected_events: Array[bool] = []
	var connected_peer_ids: Array[int] = []
	var received_packets: Array[PackedByteArray] = []
	var observed_packet_counts: Array[int] = []
	var connected_callback: Callable = func() -> void:
		connected_events.append(true)
		backend.poll(0.016)
	var peer_connected_callback: Callable = func(peer_id: int) -> void:
		connected_peer_ids.append(peer_id)
		backend.poll(0.016)
	var message_callback: Callable = func(_peer_id: int, packet_bytes: PackedByteArray) -> void:
		received_packets.append(packet_bytes)
		observed_packet_counts.append(
			GFVariantData.get_option_int(
				backend.get_debug_snapshot(),
				"last_poll_packet_count"
			)
		)
		backend.poll(0.016)
	var _connected_result: Variant = backend.connected.connect(connected_callback)
	var _peer_connected_result: Variant = backend.peer_connected.connect(peer_connected_callback)
	var _message_result: Variant = backend.message_received.connect(message_callback)

	backend.poll(0.016)
	var first_snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		connected_events.size(),
		1,
		"connected 回调内 poll 必须是无副作用 no-op。"
	)
	assert_eq(
		connected_peer_ids,
		[GFWebSocketNetworkBackend.SERVER_PEER_ID],
		"peer_connected 回调内 poll 不得重复派发生命周期信号。"
	)
	assert_eq(
		received_packets,
		[
			PackedByteArray([1]),
		],
		"message_received 回调不得通过嵌套 poll 扩大当前收包预算。"
	)
	assert_eq(
		pending_packets.size(),
		1,
		"当轮硬预算后必须保留下一包。"
	)
	assert_eq(
		observed_packet_counts,
		[1],
		"已交付包必须在 message_received 发出前计入当轮工作量。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_snapshot, "last_poll_packet_count"),
		1,
		"嵌套 no-op 不得重置或覆盖最外层工作统计。"
	)

	backend.poll(0.016)
	var second_snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		connected_events.size(),
		1
	)
	assert_eq(
		connected_peer_ids,
		[GFWebSocketNetworkBackend.SERVER_PEER_ID]
	)
	assert_eq(
		received_packets,
		[
			PackedByteArray([1]),
			PackedByteArray([2]),
		],
		"最外层 poll 返回后，下一轮应继续正常处理。"
	)
	assert_true(pending_packets.is_empty())
	assert_eq(
		observed_packet_counts,
		[1, 1]
	)
	assert_eq(
		GFVariantData.get_option_int(second_snapshot, "last_poll_packet_count"),
		1
	)
	backend.connected.disconnect(connected_callback)
	backend.peer_connected.disconnect(peer_connected_callback)
	backend.message_received.disconnect(message_callback)
	backend.disconnect_backend()


func test_websocket_client_connected_reconnect_stops_old_poll() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	var old_packets: Array = [
		PackedByteArray([1]),
	]
	var replacement_packets: Array = [
		PackedByteArray([9]),
	]
	backend.start_scripted_client("ws://old.test/socket", old_packets)
	var old_generation: int = GFVariantData.get_option_int(
		backend.get_debug_snapshot(),
		"session_generation"
	)
	var connected_events: Array[bool] = []
	var connected_peer_ids: Array[int] = []
	var connected_callback: Callable = func() -> void:
		connected_events.append(true)
		if connected_events.size() == 1:
			backend.start_scripted_client("ws://replacement.test/socket", replacement_packets)
	var peer_connected_callback: Callable = func(peer_id: int) -> void:
		connected_peer_ids.append(peer_id)
	var _connected_result: Variant = backend.connected.connect(connected_callback)
	var _peer_connected_result: Variant = backend.peer_connected.connect(peer_connected_callback)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		connected_events.size(),
		1
	)
	assert_true(
		connected_peer_ids.is_empty(),
		"connected 回调替换会话后，旧 poll 不得继续发 peer_connected。"
	)
	assert_eq(
		old_packets.size(),
		1,
		"旧会话的排队包不得被继续消费。"
	)
	assert_eq(
		GFVariantData.get_option_string(snapshot, "endpoint"),
		"ws://replacement.test/socket"
	)
	assert_gt(
		GFVariantData.get_option_int(snapshot, "session_generation"),
		old_generation,
		"重连必须分配单调递增的会话 generation。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_service_peer_count"),
		0,
		"旧 poll 不得覆盖新会话重置后的工作统计。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		0
	)
	backend.poll(0.016)
	var replacement_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		connected_events.size(),
		2,
		"会话替换导致的早退必须释放 poll guard。"
	)
	assert_eq(
		connected_peer_ids,
		[GFWebSocketNetworkBackend.SERVER_PEER_ID],
		"后续最外层 poll 应能完成 replacement 会话生命周期。"
	)
	assert_true(
		replacement_packets.is_empty(),
		"guard 释放后 replacement 会话应能继续收包。"
	)
	assert_eq(
		GFVariantData.get_option_int(replacement_snapshot, "last_poll_packet_count"),
		1
	)
	backend.connected.disconnect(connected_callback)
	backend.peer_connected.disconnect(peer_connected_callback)
	backend.disconnect_backend()


func test_websocket_client_peer_connected_disconnect_stops_old_packets() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	var old_packets: Array = [
		PackedByteArray([1]),
		PackedByteArray([2]),
	]
	backend.start_scripted_client("ws://disconnect.test/socket", old_packets)
	var received_packets: Array[PackedByteArray] = []
	var disconnected_reasons: PackedStringArray = PackedStringArray()
	var peer_connected_callback: Callable = func(_peer_id: int) -> void:
		backend.disconnect_backend()
	var message_callback: Callable = func(_peer_id: int, packet_bytes: PackedByteArray) -> void:
		received_packets.append(packet_bytes)
	var disconnected_callback: Callable = func(reason: String) -> void:
		var _reason_appended: bool = disconnected_reasons.append(reason)
	var _peer_connected_result: Variant = backend.peer_connected.connect(peer_connected_callback)
	var _message_result: Variant = backend.message_received.connect(message_callback)
	var _disconnected_result: Variant = backend.disconnected.connect(disconnected_callback)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_true(
		received_packets.is_empty(),
		"peer_connected 回调断开后不得消费任何旧会话包。"
	)
	assert_eq(
		old_packets.size(),
		2
	)
	assert_eq(
		disconnected_reasons,
		PackedStringArray(["closed"])
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "mode"),
		GFWebSocketNetworkBackend.Mode.DISCONNECTED
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_service_peer_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		0
	)
	backend.peer_connected.disconnect(peer_connected_callback)
	backend.message_received.disconnect(message_callback)
	backend.disconnected.disconnect(disconnected_callback)
	backend.disconnect_backend()


func test_websocket_server_peer_connected_rehost_stops_old_peer_work() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	var old_packets: Array = [
		PackedByteArray([3]),
	]
	backend.start_scripted_server(
		"old-host:19090",
		2,
		old_packets
	)
	var old_generation: int = GFVariantData.get_option_int(
		backend.get_debug_snapshot(),
		"session_generation"
	)
	var connected_peer_ids: Array[int] = []
	var peer_connected_callback: Callable = func(peer_id: int) -> void:
		connected_peer_ids.append(peer_id)
		backend.start_scripted_server("replacement-host:19091")
	var _peer_connected_result: Variant = backend.peer_connected.connect(peer_connected_callback)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		connected_peer_ids,
		[2]
	)
	assert_eq(
		old_packets.size(),
		1,
		"server mark-open 回调 rehost 后不得继续读取旧 peer。"
	)
	assert_eq(
		GFVariantData.get_option_string(snapshot, "endpoint"),
		"replacement-host:19091"
	)
	assert_gt(
		GFVariantData.get_option_int(snapshot, "session_generation"),
		old_generation
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "peer_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_service_peer_count"),
		0,
		"旧 peer service 不得写回新 host 的工作统计。"
	)
	backend.peer_connected.disconnect(peer_connected_callback)
	backend.disconnect_backend()


func test_websocket_server_message_rehost_stops_after_current_packet() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	var old_packets: Array = [
		PackedByteArray([4]),
		PackedByteArray([5]),
	]
	backend.start_scripted_server(
		"old-host:19100",
		2,
		old_packets,
		true
	)
	var received_packets: Array[PackedByteArray] = []
	var message_callback: Callable = func(_peer_id: int, packet_bytes: PackedByteArray) -> void:
		received_packets.append(packet_bytes)
		if received_packets.size() == 1:
			backend.start_scripted_server("replacement-host:19101")
	var _message_result: Variant = backend.message_received.connect(message_callback)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()
	var metrics: GFNetworkTransportMetrics = backend.get_transport_metrics()

	assert_eq(
		received_packets,
		[
			PackedByteArray([4]),
		]
	)
	assert_eq(
		old_packets.size(),
		1,
		"message 回调 rehost 后只允许已派发的当前包离开旧队列。"
	)
	assert_eq(
		GFVariantData.get_option_string(snapshot, "endpoint"),
		"replacement-host:19101"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		0,
		"旧包不得写回新 host 的 packet 统计。"
	)
	assert_eq(
		metrics.get_metric(GFNetworkTransportMetrics.PACKETS_RECEIVED),
		0.0,
		"新会话 transport metrics 不得包含触发 rehost 的旧包。"
	)
	backend.message_received.disconnect(message_callback)
	backend.disconnect_backend()


func test_websocket_client_message_reconnect_stops_after_current_packet() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	var old_packets: Array = [
		PackedByteArray([6]),
		PackedByteArray([7]),
	]
	var replacement_packets: Array = [
		PackedByteArray([8]),
	]
	backend.start_scripted_client(
		"ws://old-message.test/socket",
		old_packets,
		true
	)
	var received_packets: Array[PackedByteArray] = []
	var message_callback: Callable = func(_peer_id: int, packet_bytes: PackedByteArray) -> void:
		received_packets.append(packet_bytes)
		if received_packets.size() == 1:
			backend.start_scripted_client("ws://replacement-message.test/socket", replacement_packets)
	var _message_result: Variant = backend.message_received.connect(message_callback)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		received_packets,
		[
			PackedByteArray([6]),
		]
	)
	assert_eq(
		old_packets.size(),
		1
	)
	assert_eq(
		GFVariantData.get_option_string(snapshot, "endpoint"),
		"ws://replacement-message.test/socket"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_packet_count"),
		0,
		"旧 client poll 不得写回 replacement 会话统计。"
	)
	backend.message_received.disconnect(message_callback)
	backend.disconnect_backend()


func test_websocket_peer_disconnected_rehost_stops_old_close_signals() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	backend.start_scripted_server(
		"old-close-host:19110",
		2,
		[],
		true
	)
	var old_generation: int = GFVariantData.get_option_int(
		backend.get_debug_snapshot(),
		"session_generation"
	)
	var disconnected_peer_ids: Array[int] = []
	var disconnected_reasons: PackedStringArray = PackedStringArray()
	var peer_disconnected_callback: Callable = func(peer_id: int) -> void:
		disconnected_peer_ids.append(peer_id)
		backend.start_scripted_server("replacement-close-host:19111")
	var disconnected_callback: Callable = func(reason: String) -> void:
		var _reason_appended: bool = disconnected_reasons.append(reason)
	var _peer_disconnected_result: Variant = backend.peer_disconnected.connect(peer_disconnected_callback)
	var _disconnected_result: Variant = backend.disconnected.connect(disconnected_callback)

	backend.disconnect_backend()
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		disconnected_peer_ids,
		[2]
	)
	assert_true(
		disconnected_reasons.is_empty(),
		"peer_disconnected 回调 rehost 后不得再发旧会话 disconnected。"
	)
	assert_eq(
		GFVariantData.get_option_string(snapshot, "endpoint"),
		"replacement-close-host:19111"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "mode"),
		GFWebSocketNetworkBackend.Mode.SERVER
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "session_generation"),
		old_generation + 2,
		"关闭旧会话与创建 replacement 会话必须分别推进 generation。"
	)
	backend.peer_disconnected.disconnect(peer_disconnected_callback)
	backend.disconnected.disconnect(disconnected_callback)
	backend.disconnect_backend()


func test_websocket_nested_redundant_disconnect_preserves_close_notifications() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	backend.start_scripted_server_with_open_peers(
		"nested-close-host:19112",
		[2, 3]
	)
	var old_generation: int = GFVariantData.get_option_int(
		backend.get_debug_snapshot(),
		"session_generation"
	)
	var disconnected_peer_ids: Array[int] = []
	var disconnected_reasons: PackedStringArray = PackedStringArray()
	var nested_generations: Array[int] = []
	var peer_disconnected_callback: Callable = func(peer_id: int) -> void:
		disconnected_peer_ids.append(peer_id)
		if disconnected_peer_ids.size() == 1:
			nested_generations.append(
				GFVariantData.get_option_int(
					backend.get_debug_snapshot(),
					"session_generation"
				)
			)
			backend.disconnect_backend()
			nested_generations.append(
				GFVariantData.get_option_int(
					backend.get_debug_snapshot(),
					"session_generation"
				)
			)
	var disconnected_callback: Callable = func(reason: String) -> void:
		var _reason_appended: bool = disconnected_reasons.append(reason)
	var _peer_disconnected_result: Variant = backend.peer_disconnected.connect(peer_disconnected_callback)
	var _disconnected_result: Variant = backend.disconnected.connect(disconnected_callback)

	backend.disconnect_backend()
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		disconnected_peer_ids.size(),
		2
	)
	assert_true(disconnected_peer_ids.has(2))
	assert_true(disconnected_peer_ids.has(3))
	assert_eq(
		disconnected_reasons,
		PackedStringArray(["closed"]),
		"冗余嵌套 disconnect 不得抑制最终 disconnected。"
	)
	assert_eq(
		nested_generations.size(),
		2
	)
	assert_eq(
		nested_generations[1],
		nested_generations[0],
		"完全断开的嵌套 no-op 不得推进 generation。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "session_generation"),
		old_generation + 1,
		"只有外层真实关闭应推进一次 generation。"
	)
	backend.peer_disconnected.disconnect(peer_disconnected_callback)
	backend.disconnected.disconnect(disconnected_callback)
	backend.disconnect_backend()


func test_websocket_closed_client_peer_callback_reconnects_atomically() -> void:
	var backend: ReentrantLifecycleWebSocketBackend = ReentrantLifecycleWebSocketBackend.new()
	backend.start_scripted_client(
		"ws://old-close.test/socket",
		[],
		true
	)
	backend.client_ready_state = WebSocketPeer.STATE_CLOSED
	var disconnected_peer_ids: Array[int] = []
	var disconnected_reasons: PackedStringArray = PackedStringArray()
	var peer_disconnected_callback: Callable = func(peer_id: int) -> void:
		disconnected_peer_ids.append(peer_id)
		backend.start_scripted_client("ws://replacement-close.test/socket", [])
	var disconnected_callback: Callable = func(reason: String) -> void:
		var _reason_appended: bool = disconnected_reasons.append(reason)
	var _peer_disconnected_result: Variant = backend.peer_disconnected.connect(peer_disconnected_callback)
	var _disconnected_result: Variant = backend.disconnected.connect(disconnected_callback)

	backend.poll(0.016)
	var snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		disconnected_peer_ids,
		[GFWebSocketNetworkBackend.SERVER_PEER_ID]
	)
	assert_true(
		disconnected_reasons.is_empty(),
		"peer_disconnected 回调 reconnect 后不得再发旧会话 disconnected。"
	)
	assert_eq(
		GFVariantData.get_option_string(snapshot, "endpoint"),
		"ws://replacement-close.test/socket"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "mode"),
		GFWebSocketNetworkBackend.Mode.CLIENT
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_poll_service_peer_count"),
		0,
		"旧关闭路径不得覆盖 replacement 会话重置后的工作统计。"
	)
	backend.peer_disconnected.disconnect(peer_disconnected_callback)
	backend.disconnected.disconnect(disconnected_callback)
	backend.disconnect_backend()


func test_websocket_backend_rejects_non_websocket_endpoint_before_connect() -> void:
	var backend: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()

	assert_eq(
		backend.connect_to_endpoint("http://example.test/socket"),
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		backend.connect_to_endpoint("ws:///missing-host"),
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		backend.connect_to_endpoint("ws://example.test/socket\nforged"),
		ERR_INVALID_PARAMETER
	)


func test_websocket_backend_charges_failed_accept_attempts_to_poll_budget() -> void:
	var backend: ScriptedAcceptWebSocketBackend = ScriptedAcceptWebSocketBackend.new()
	backend.max_accepts_per_poll = 3
	backend.configure_for_test(2, 7)

	backend.poll(0.016)
	var first_snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.pending_accept_attempts,
		4,
		"首次 poll 只能尝试三次 accept。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_snapshot, "last_poll_accept_attempt_count"),
		3,
		"失败的 accept 也必须消耗当帧预算。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_snapshot, "accept_attempt_count"),
		3,
		"累计统计应记录全部 take_connection 尝试。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_snapshot, "accept_failure_count"),
		3,
		"握手启动失败应产生明确统计。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_snapshot, "accepted_connection_count"),
		0,
		"失败尝试不得占用 peer 容量。"
	)

	backend.poll(0.016)
	backend.poll(0.016)
	var final_snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		backend.pending_accept_attempts,
		0,
		"后续 poll 应按预算继续处理剩余连接。"
	)
	assert_eq(
		GFVariantData.get_option_int(final_snapshot, "last_poll_accept_attempt_count"),
		1,
		"最后一帧只应记录实际发生的一次尝试。"
	)
	assert_eq(
		GFVariantData.get_option_int(final_snapshot, "accept_attempt_count"),
		7,
		"累计尝试数不得只统计成功连接。"
	)
	assert_eq(
		GFVariantData.get_option_int(final_snapshot, "accept_failure_count"),
		7,
		"所有失败尝试都应进入诊断。"
	)

	backend.disconnect_backend()
	var closed_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "server_capacity"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "accept_attempt_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "accept_failure_count"),
		0
	)


func test_websocket_backend_counts_handshakes_against_capacity() -> void:
	var backend: ScriptedAcceptWebSocketBackend = ScriptedAcceptWebSocketBackend.new()
	backend.max_accepts_per_poll = 2
	backend.configure_for_test(
		1,
		2,
		OK
	)

	backend.poll(0.016)
	var full_snapshot: Dictionary = backend.get_debug_snapshot()

	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "server_capacity_used"),
		1,
		"已启动但尚未打开的握手必须占用主机容量。"
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "open_peer_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "handshaking_peer_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "accepted_connection_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "capacity_rejection_count"),
		1,
		"握手占满容量后，同帧下一连接也必须被拒绝。"
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "last_poll_accept_attempt_count"),
		2,
		"成功与容量拒绝都必须消耗 accept 工作预算。"
	)

	backend.poll(0.016)
	var released_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(released_snapshot, "server_capacity_used"),
		0,
		"未完成的失败握手关闭后必须释放容量。"
	)
	assert_eq(
		GFVariantData.get_option_int(released_snapshot, "handshake_failure_count"),
		1,
		"打开前关闭的 peer 应产生握手失败统计。"
	)
	backend.disconnect_backend()


func test_websocket_backend_expires_slow_handshakes_within_peer_budget() -> void:
	var backend: ScriptedHandshakeWebSocketBackend = ScriptedHandshakeWebSocketBackend.new()
	backend.max_accepts_per_poll = 2
	backend.max_service_peers_per_poll = 1
	backend.handshake_timeout_msec = 10
	backend.now_msec = 1_000
	backend.configure_for_test(
		2,
		2,
		OK
	)

	backend.poll(0.016)
	var accepted_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(accepted_snapshot, "server_capacity_used"),
		2,
		"两个慢握手应先占满主机容量。"
	)

	backend.now_msec = 1_010
	backend.poll(0.016)
	var first_timeout_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(first_timeout_snapshot, "server_capacity_used"),
		1,
		"单轮只能在 peer 服务预算内回收一个超时握手。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_timeout_snapshot, "handshake_timeout_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(first_timeout_snapshot, "last_poll_service_peer_count"),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(first_timeout_snapshot, "last_poll_service_peer_budget_exhausted"),
		"仍有握手待检查时应报告服务预算耗尽。"
	)

	backend.poll(0.016)
	var released_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(released_snapshot, "server_capacity_used"),
		0,
		"公平服务游标应在下一轮释放剩余超时握手。"
	)
	assert_eq(
		GFVariantData.get_option_int(released_snapshot, "handshake_timeout_count"),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(released_snapshot, "handshake_failure_count"),
		2,
		"超时也是握手失败，两个诊断计数应保持包含关系。"
	)

	backend.pending_accept_attempts = 1
	backend.poll(0.016)
	var replacement_snapshot: Dictionary = backend.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(replacement_snapshot, "server_capacity_used"),
		1,
		"释放慢握手后 accept 阶段应能重新使用容量。"
	)
	assert_eq(
		GFVariantData.get_option_int(replacement_snapshot, "accepted_connection_count"),
		3
	)
	backend.disconnect_backend()


## 断开通知内成功创建的新主机必须保留端点、角色和连接状态。
func test_enet_close_preserves_host_started_by_peer_disconnect_callback() -> void:
	for restart_from_host: bool in [false, true]:
		var backend: GFENetNetworkBackend = GFENetNetworkBackend.new()
		var opened_port: int = 0
		for offset: int in range(20):
			var candidate_port: int = 19820 + offset
			if backend.host({ "port": candidate_port }) == OK:
				opened_port = candidate_port
				break
		assert_gt(
			opened_port,
			0,
			"必须实际创建 ENet 主机，避免端口占用掩盖重入缺陷。"
		)
		if opened_port == 0:
			return
		backend._on_peer_connected(2)
		backend._on_peer_connected(3)
		var restart_errors: Array[int] = []
		var _disconnected_connection: int = backend.peer_disconnected.connect(
			func(_peer_id: int) -> void:
				restart_errors.append(backend.host({ "port": opened_port })),
			CONNECT_ONE_SHOT
		)
		watch_signals(backend)
		if restart_from_host:
			assert_eq(
				backend.host({ "port": opened_port }),
				ERR_UNAVAILABLE
			)
		else:
			backend.disconnect_backend()
		assert_eq(
			restart_errors,
			[OK]
		)
		var snapshot: Dictionary = backend.get_debug_snapshot()
		assert_true(GFVariantData.get_option_bool(snapshot, "available"))
		assert_true(GFVariantData.get_option_bool(snapshot, "is_server"))
		assert_eq(
			GFVariantData.get_option_string(snapshot, "endpoint"),
			"*:%d" % opened_port
		)
		assert_true(backend.is_backend_connected())
		assert_signal_not_emitted(backend, "disconnected")
		assert_signal_emit_count(
			backend,
			"peer_disconnected",
			1
		)
		backend.disconnect_backend()


func test_host_disconnects_one_connection_and_rejects_its_token_after_id_reuse() -> void:
	var host_backend: GFENetNetworkBackend = GFENetNetworkBackend.new()
	host_backend.max_packets_per_poll = 1
	var survivor: GFNetworkBackend = GFENetNetworkBackend.new()
	var client: ENetConnection = ENetConnection.new()
	var port_probe: PacketPeerUDP = PacketPeerUDP.new()
	assert_eq(
		port_probe.bind(0, "127.0.0.1"),
		OK
	)
	var port: int = port_probe.get_local_port()
	port_probe.close()
	assert_eq(
		host_backend.host({ "port": port, "max_clients": 2 }),
		OK
	)
	var endpoint: String = "127.0.0.1:%d" % port
	assert_eq(
		survivor.connect_to_endpoint(endpoint),
		OK
	)
	assert_eq(
		client.create_host(1, 3),
		OK
	)
	# 固定测试客户端的传输编号，使重新占用同一编号和同一容量槽可以真实复现。
	var fixed_id: int = 27001
	var remote: ENetPacketPeer = client.connect_to_host(
		"127.0.0.1",
		port,
		3,
		fixed_id
	)
	var joined: Array[int] = []
	var departed: Array[int] = []
	var receipts: Array[PackedByteArray] = []
	var _join: int = host_backend.peer_connected.connect(
		func(id: int) -> void:
			joined.append(id)
	)
	var _leave: int = host_backend.peer_disconnected.connect(
		func(id: int) -> void:
			departed.append(id)
	)
	var _receive: int = survivor.message_received.connect(
		func(_id: int, data: PackedByteArray) -> void:
			receipts.append(data)
	)
	var both_connected: bool = _poll_enet_until(
		host_backend,
		survivor,
		client,
		func() -> bool:
			return joined.size() == 2 and survivor.is_backend_connected()
	)
	assert_true(both_connected)
	if both_connected:
		var token: RefCounted = host_backend.get_peer_connection_token(fixed_id)
		var other_id: int = joined[0] if joined[1] == fixed_id else joined[1]
		var other_token: RefCounted = host_backend.get_peer_connection_token(other_id)
		assert_not_null(token)
		assert_null(survivor.get_peer_connection_token(1))
		assert_eq(
			survivor.disconnect_peer(fixed_id, token),
			ERR_UNAUTHORIZED
		)
		assert_eq(
			GFNetworkBackend.new().disconnect_peer(fixed_id, token),
			ERR_UNAVAILABLE
		)
		assert_eq(
			host_backend.disconnect_peer(other_id, token),
			ERR_DOES_NOT_EXIST
		)
		assert_eq(
			host_backend.disconnect_peer(-1, token),
			ERR_INVALID_PARAMETER
		)

		var messages: Array[PackedByteArray] = []
		var _close_on_first: int = host_backend.message_received.connect(
			func(_id: int, data: PackedByteArray) -> void:
				messages.append(data)
				if messages.size() == 1:
					# 两端各有尚未派发的包；关闭只能撤下指定连接的余包。
					assert_eq(
						GFVariantData.get_option_int(
							host_backend.get_debug_snapshot(),
							"available_packet_count"
						),
						4
					)
					assert_eq(
						host_backend.disconnect_peer(fixed_id, token),
						OK
					)
		)
		for payload: String in [
			"first",
			"retired",
			"retired",
		]:
			assert_eq(
				remote.send(
					1,
					payload.to_utf8_buffer(),
					ENetPacketPeer.FLAG_RELIABLE
				),
				OK
			)
		client.flush()
		for queued_text: String in ["queued-1", "queued-2"]:
			assert_eq(
				survivor.send_bytes(
					1,
					queued_text.to_utf8_buffer()
				),
				OK
			)
		survivor.poll(0.0)
		# 仅在夹具准备阶段单独推进原生接收，使两个端点的数据都已入队再经由 GF 派发。
		var stage_deadline: int = Time.get_ticks_msec() + 3000
		while Time.get_ticks_msec() < stage_deadline:
			host_backend._peer.poll()
			if host_backend._peer.get_available_packet_count() == 5:
				break
			OS.delay_msec(1)
		var host_reported_close: Callable = func() -> bool:
			return not departed.is_empty()
		assert_true(
			_poll_enet_until(
				host_backend,
				survivor,
				client,
				host_reported_close
			)
		)
		assert_eq(
			departed,
			[fixed_id]
		)
		assert_null(host_backend.get_peer_connection_token(fixed_id))
		assert_eq(
			host_backend.disconnect_peer(fixed_id, token),
			ERR_DOES_NOT_EXIST
		)
		assert_eq(
			host_backend.send_bytes(
				fixed_id,
				"late".to_utf8_buffer()
			),
			ERR_INVALID_PARAMETER
		)

		# 旧客户端保持存活并停止轮询。满容量房主必须在它确认断开前接纳替代连接。
		var rejoining_client: ENetConnection = ENetConnection.new()
		assert_eq(
			rejoining_client.create_host(1, 3),
			OK
		)
		var replacement_remote: ENetPacketPeer = rejoining_client.connect_to_host(
			"127.0.0.1",
			port,
			3,
			fixed_id
		)
		var rejoined: Callable = func() -> bool:
			return joined.size() == 3 and replacement_remote.get_state() == ENetPacketPeer.STATE_CONNECTED
		assert_true(
			_poll_enet_until(
				host_backend,
				survivor,
				rejoining_client,
				rejoined
			)
		)
		var replacement: RefCounted = host_backend.get_peer_connection_token(fixed_id)
		assert_not_null(replacement)
		assert_ne(replacement, token)
		assert_eq(
			host_backend.disconnect_peer(fixed_id, token),
			ERR_DOES_NOT_EXIST
		)
		assert_eq(
			host_backend.get_peer_connection_token(other_id),
			other_token
		)
		assert_eq(
			replacement_remote.send(
				1,
				"new".to_utf8_buffer(),
				ENetPacketPeer.FLAG_RELIABLE
			),
			OK
		)
		rejoining_client.flush()
		assert_eq(
			survivor.send_bytes(
				1,
				"survivor".to_utf8_buffer()
			),
			OK
		)
		assert_eq(
			host_backend.send_bytes(
				other_id,
				"reply".to_utf8_buffer()
			),
			OK
		)
		var exchanged: Callable = func() -> bool:
			return (
				messages.has("new".to_utf8_buffer())
				and messages.has("survivor".to_utf8_buffer())
				and not receipts.is_empty()
			)
		assert_true(
			_poll_enet_until(
				host_backend,
				survivor,
				rejoining_client,
				exchanged
			)
		)
		assert_eq(
			messages.count("retired".to_utf8_buffer()),
			0
		)
		assert_true(messages.has("new".to_utf8_buffer()))
		assert_true(messages.has("survivor".to_utf8_buffer()))
		assert_true(messages.has("queued-1".to_utf8_buffer()))
		assert_gt(
			messages.find("queued-2".to_utf8_buffer()),
			messages.find("queued-1".to_utf8_buffer())
		)
		assert_eq(
			receipts,
			["reply".to_utf8_buffer()]
		)
		assert_eq(
			departed,
			[fixed_id]
		)
		assert_true(host_backend.is_backend_connected())
		var remote_reported_close: Callable = func() -> bool:
			var event: Array = client.service(0)
			return event[0] == ENetConnection.EVENT_DISCONNECT
		assert_true(
			_poll_enet_until(
				host_backend,
				survivor,
				rejoining_client,
				remote_reported_close
			)
		)
		rejoining_client.destroy()
	client.destroy()
	survivor.disconnect_backend()
	host_backend.disconnect_backend()


func test_enet_close_emits_disconnect_for_each_tracked_peer() -> void:
	var backend: GFENetNetworkBackend = GFENetNetworkBackend.new()
	var disconnected_peer_ids: Array[int] = []
	var _connected: Error = (
		backend.peer_disconnected.connect(
			func(peer_id: int) -> void:
				disconnected_peer_ids.append(peer_id),
		) as Error
	)
	backend._peer = ENetMultiplayerPeer.new()
	backend._on_peer_connected(4)
	backend._on_peer_connected(2)

	var _closed_peer: bool = backend._close_peer(true)
	disconnected_peer_ids.sort()

	assert_eq(
		disconnected_peer_ids,
		[2, 4],
		"关闭 ENet 后端应逐个清理已跟踪 peer。"
	)


func test_multiplayer_peer_backend_enforces_explicit_peer_ownership() -> void:
	var borrowed_peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var borrowed_port: int = 0
	var borrowed_error: Error = ERR_UNAVAILABLE
	for offset: int in range(20):
		borrowed_port = 19400 + offset
		borrowed_error = borrowed_peer.create_server(borrowed_port, 2)
		if borrowed_error == OK:
			break
	assert_eq(
		borrowed_error,
		OK,
		"测试应能创建 borrowed ENet Peer。"
	)
	if borrowed_error != OK:
		return

	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	var adopt_error: Error = backend.adopt_peer(
		borrowed_peer,
		{
			"ownership": GFMultiplayerPeerNetworkBackend.Ownership.BORROWED,
			"role": GFMultiplayerPeerNetworkBackend.Role.SERVER,
			"endpoint": "enet://user:secret@127.0.0.1:%d?token=hidden" % borrowed_port,
		}
	)
	var debug_text: String = JSON.stringify(backend.get_debug_snapshot())

	assert_eq(
		adopt_error,
		OK,
		"已初始化 Peer 应可被接管。"
	)
	assert_eq(
		backend.adopt_peer(
			borrowed_peer,
			{ "ownership": GFMultiplayerPeerNetworkBackend.Ownership.BORROWED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
		),
		ERR_ALREADY_IN_USE,
		"同一 Peer 不得被重复接管并触发意外关闭。"
	)
	assert_eq(
		backend.get_peer(),
		borrowed_peer,
		"get_peer 应返回借用引用。"
	)
	assert_false(
		backend.owns_peer(),
		"BORROWED Peer 不应转移关闭责任。"
	)
	assert_false(
		debug_text.contains("secret"),
		"调试快照应移除 endpoint userinfo。"
	)
	assert_false(
		debug_text.contains("hidden"),
		"调试快照应移除 endpoint query。"
	)

	backend.disconnect_backend()
	assert_eq(
		borrowed_peer.get_connection_status(),
		MultiplayerPeer.CONNECTION_CONNECTED,
		"释放 BORROWED Peer 不得关闭外部连接。"
	)
	borrowed_peer.close()

	var owned_peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var owned_error: Error = ERR_UNAVAILABLE
	for offset: int in range(20):
		owned_error = owned_peer.create_server(
			19420 + offset,
			2
		)
		if owned_error == OK:
			break
	assert_eq(
		owned_error,
		OK,
		"测试应能创建 owned ENet Peer。"
	)
	if owned_error != OK:
		return
	var owned_adopt_error: Error = backend.adopt_peer(
		owned_peer,
		{ "ownership": GFMultiplayerPeerNetworkBackend.Ownership.OWNED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
	)
	assert_eq(
		owned_adopt_error,
		OK,
		"OWNED Peer 应可被接管。"
	)
	assert_true(
		backend.owns_peer(),
		"OWNED Peer 应由 Backend 负责关闭。"
	)
	backend.disconnect_backend()
	assert_eq(
		owned_peer.get_connection_status(),
		MultiplayerPeer.CONNECTION_DISCONNECTED,
		"释放 OWNED Peer 必须关闭底层连接。"
	)


func test_multiplayer_peer_backend_take_transfers_owned_lifecycle() -> void:
	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var host_error: Error = ERR_UNAVAILABLE
	for offset: int in range(20):
		host_error = peer.create_server(
			19460 + offset,
			2
		)
		if host_error == OK:
			break
	assert_eq(
		host_error,
		OK,
		"测试应能创建 Owned Peer。"
	)
	if host_error != OK:
		return
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	assert_eq(
		backend.adopt_peer(
			peer,
			{ "ownership": GFMultiplayerPeerNetworkBackend.Ownership.OWNED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
		),
		OK
	)

	var transferred: MultiplayerPeer = backend.take_peer()
	backend.disconnect_backend()

	assert_eq(
		transferred,
		peer,
		"take_peer 应返回原 Peer。"
	)
	assert_null(
		backend.get_peer(),
		"转移后 Backend 不得继续持有 Peer。"
	)
	assert_eq(
		peer.get_connection_status(),
		MultiplayerPeer.CONNECTION_CONNECTED,
		"所有权转移后 Backend 不得关闭 Peer。"
	)
	peer.close()


func test_network_utility_bootstraps_already_connected_multiplayer_peer() -> void:
	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var host_error: Error = ERR_UNAVAILABLE
	var port: int = 0
	for offset: int in range(20):
		port = 19480 + offset
		host_error = peer.create_server(port, 2)
		if host_error == OK:
			break
	assert_eq(
		host_error,
		OK,
		"测试应能创建已连接 Peer。"
	)
	if host_error != OK:
		return
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	assert_eq(
		backend.adopt_peer(
			peer,
			{
				"ownership": GFMultiplayerPeerNetworkBackend.Ownership.BORROWED,
				"role": GFMultiplayerPeerNetworkBackend.Role.SERVER,
				"endpoint": "enet://127.0.0.1:%d" % port,
			}
		),
		OK
	)
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	watch_signals(utility)

	utility.backend = backend

	assert_true(utility.session.is_active, "接管时应创建 Session。")
	assert_true(utility.session.has_connection, "已连接 Backend 应立即同步连接终态。")
	assert_eq(utility.session.mode, GFNetworkSession.Mode.HOST)
	assert_eq(
		utility.session.endpoint,
		"enet://127.0.0.1:%d" % port
	)
	assert_eq(
		utility.session.local_peer_id,
		peer.get_unique_id()
	)
	assert_signal_emit_count(
		utility,
		"connected",
		1,
		"采用已连接 Backend 应转发一次连接事件。"
	)
	utility.dispose()
	assert_eq(
		peer.get_connection_status(),
		MultiplayerPeer.CONNECTION_CONNECTED,
		"Utility 释放 Borrowed Peer 时不得关闭外部连接。"
	)
	peer.close()


func test_multiplayer_peer_backend_rejects_unsupported_send_features() -> void:
	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var host_error: Error = ERR_UNAVAILABLE
	for offset: int in range(20):
		host_error = peer.create_server(
			19440 + offset,
			2
		)
		if host_error == OK:
			break
	assert_eq(
		host_error,
		OK,
		"测试应能创建 ENet Peer。"
	)
	if host_error != OK:
		return
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	assert_eq(
		backend.adopt_peer(peer),
		ERR_INVALID_PARAMETER,
		"接管必须显式声明 ownership 和 role。"
	)
	assert_eq(
		backend.adopt_peer(
			peer,
			{ "ownership": 999, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
		),
		ERR_INVALID_PARAMETER,
		"未知 ownership 不得静默降级为 BORROWED。"
	)
	assert_eq(
		backend.adopt_peer(
			peer,
			{ "ownership": "0", "role": GFMultiplayerPeerNetworkBackend.Role.SERVER, }
		),
		ERR_INVALID_PARAMETER,
		"ownership 必须使用明确的枚举整数类型。"
	)
	assert_eq(
		backend.adopt_peer(
			peer,
			{ "ownership": GFMultiplayerPeerNetworkBackend.Ownership.BORROWED, "role": "1", }
		),
		ERR_INVALID_PARAMETER,
		"role 必须使用明确的枚举整数类型。"
	)
	var adopt_error: Error = backend.adopt_peer(
		peer,
		{
			"ownership": GFMultiplayerPeerNetworkBackend.Ownership.OWNED,
			"role": GFMultiplayerPeerNetworkBackend.Role.SERVER,
			"supports_channels": false,
			"supports_transfer_modes": false,
		}
	)

	assert_eq(
		adopt_error,
		OK,
		"Peer 应可按能力声明接管。"
	)
	assert_eq(
		backend.send_bytes(
			-1,
			PackedByteArray([1]),
			{ "channel": 1 }
		),
		ERR_UNAVAILABLE,
		"不支持 channel 的 Peer 必须明确拒绝非默认 channel。"
	)
	assert_eq(
		backend.send_bytes(
			-1,
			PackedByteArray([1]),
			{ "transfer_mode": MultiplayerPeer.TRANSFER_MODE_RELIABLE }
		),
		ERR_UNAVAILABLE,
		"不支持 transfer mode 的 Peer 必须明确拒绝可靠性覆盖。"
	)
	backend.disconnect_backend()


func test_network_transport_metrics_distinguish_unknown_values_and_bound_history() -> void:
	var metrics: GFNetworkTransportMetrics = GFNetworkTransportMetrics.new()
	assert_false(metrics.has_metric(&"unknown_metric"))
	assert_eq(
		metrics.get_metric(&"unknown_metric", -1.0),
		-1.0,
		"未知指标必须保留调用方提供的 unknown 哨兵值。"
	)
	var _rtt_set: bool = metrics.set_metric(GFNetworkTransportMetrics.ROUND_TRIP_TIME_MSEC, 24.5)
	assert_true(metrics.has_metric(GFNetworkTransportMetrics.ROUND_TRIP_TIME_MSEC))
	assert_eq(
		metrics.get_metric(GFNetworkTransportMetrics.ROUND_TRIP_TIME_MSEC),
		24.5
	)
	assert_false(
		metrics.set_metric(GFNetworkTransportMetrics.PACKET_LOSS_RATIO, 1.5),
		"非法丢包率不得进入指标快照。"
	)
	assert_false(
		metrics.set_metric(&"bad", NAN),
		"NaN 不得进入指标快照。"
	)
	assert_true(
		metrics.set_metric(&" custom_metric ", 7.0),
		"自定义指标 ID 应规范化后写入。"
	)
	assert_true(
		metrics.has_metric(&" custom_metric "),
		"查询应使用与写入一致的 ID 规范化。"
	)
	assert_eq(
		metrics.get_metric(&" custom_metric "),
		7.0
	)
	assert_true(
		metrics.clear_metric(&" custom_metric "),
		"移除应使用与写入一致的 ID 规范化。"
	)
	assert_false(
		metrics.has_metric(&"custom_metric"),
		"移除后规范化指标不应继续存在。"
	)
	assert_false(
		metrics.set_metric(
			StringName("x".repeat(GFNetworkTransportMetrics.ABSOLUTE_MAX_METRIC_ID_LENGTH + 1)),
			1.0
		),
		"超长自定义指标 ID 必须失败关闭。"
	)
	var oversized_edge_padded_id: String = (" ".repeat(GFNetworkTransportMetrics.ABSOLUTE_MAX_METRIC_ID_LENGTH + 1) + "x")
	assert_false(
		metrics.set_metric(
			StringName(oversized_edge_padded_id),
			1.0
		),
		"指标 ID 必须在 strip_edges 前先按原始长度失败关闭。"
	)
	var padded_import_values: Dictionary = {}
	padded_import_values[oversized_edge_padded_id] = 7.0
	padded_import_values["bounded_import"] = 8.0
	var padded_import: GFNetworkTransportMetrics = GFNetworkTransportMetrics.from_dict({ "metrics": padded_import_values, })
	assert_false(
		padded_import.has_metric(&"x"),
		"外部字典中的超长 edge padding 不得在规范化后绕过 ID 工作预算。"
	)
	assert_eq(
		padded_import.get_metric(&"bounded_import", -1.0),
		8.0,
		"拒绝超长 ID 后仍应处理预算内的后续指标。"
	)

	var bounded_metrics: GFNetworkTransportMetrics = GFNetworkTransportMetrics.new()
	for index: int in range(GFNetworkTransportMetrics.ABSOLUTE_MAX_CUSTOM_METRIC_COUNT):
		assert_true(
			bounded_metrics.set_metric(
				StringName("bounded_%02d" % index),
				float(index)
			)
		)
	assert_false(
		bounded_metrics.set_metric(&"custom_overflow", 1.0),
		"超过自定义指标绝对上限的新 ID 必须失败关闭。"
	)
	assert_true(
		bounded_metrics.set_metric(&"bounded_00", 99.0),
		"达到上限后仍应允许更新已知指标。"
	)
	assert_true(
		bounded_metrics.set_metric(GFNetworkTransportMetrics.BYTES_SENT, 1.0),
		"自定义指标不能占用内置指标的保留容量。"
	)
	assert_lte(
		bounded_metrics.get_metric_ids().size(),
		GFNetworkTransportMetrics.ABSOLUTE_MAX_METRIC_COUNT,
		"输出指标数量不得突破绝对上限。"
	)

	var oversized_metric_values: Dictionary = {}
	for index: int in range(GFNetworkTransportMetrics.ABSOLUTE_MAX_METRIC_COUNT * 16):
		oversized_metric_values["imported_%02d" % index] = index
	oversized_metric_values[String(GFNetworkTransportMetrics.BYTES_SENT)] = 999
	var imported_metrics: GFNetworkTransportMetrics = GFNetworkTransportMetrics.from_dict({ "metrics": oversized_metric_values, })
	assert_lte(
		imported_metrics.get_metric_ids().size(),
		GFNetworkTransportMetrics.ABSOLUTE_MAX_CUSTOM_METRIC_COUNT,
		"外部字典不得绕过自定义指标容量。"
	)
	assert_false(
		imported_metrics.has_metric(GFNetworkTransportMetrics.BYTES_SENT),
		"超过前 64 项读取预算的字段不得被访问或导入。"
	)

	var backend: FakeBackend = FakeBackend.new()
	backend.mark_connected_at_zero_for_test()
	var _send_error: Error = backend.send_bytes(
		1,
		PackedByteArray(
			[
				1,
				2,
				3,
			]
		)
	)
	backend.emit_packet_for_test(
		1,
		PackedByteArray([4, 5])
	)
	var backend_metrics: GFNetworkTransportMetrics = backend.get_transport_metrics()
	assert_eq(
		backend_metrics.get_metric(GFNetworkTransportMetrics.BYTES_SENT),
		3.0
	)
	assert_eq(
		backend_metrics.get_metric(GFNetworkTransportMetrics.BYTES_RECEIVED),
		2.0
	)
	assert_false(
		backend_metrics.has_metric(GFNetworkTransportMetrics.ROUND_TRIP_TIME_MSEC),
		"不支持 RTT 的 Backend 不得伪造零值。"
	)
	assert_true(
		backend_metrics.has_metric(GFNetworkTransportMetrics.CONNECTION_AGE_MSEC),
		"零毫秒连接起点仍应产生连接时长指标。"
	)

	var bounded_backend: BoundedMetricsBackend = BoundedMetricsBackend.new()
	var bounded_backend_metrics: GFNetworkTransportMetrics = bounded_backend.get_transport_metrics()
	assert_eq(
		bounded_backend.rejected_metric_count,
		1,
		"Backend hook 必须观察并停止于指标容量拒绝。"
	)
	assert_lte(
		bounded_backend_metrics.get_metric_ids().size(),
		GFNetworkTransportMetrics.ABSOLUTE_MAX_METRIC_COUNT,
		"Backend 指标输出必须遵守绝对容量。"
	)

	var violating_backend: BudgetViolatingMetricsBackend = BudgetViolatingMetricsBackend.new()
	var violating_metrics: GFNetworkTransportMetrics = violating_backend.get_transport_metrics()
	assert_false(
		violating_metrics.has_metric(&"must_be_discarded"),
		"补充钩子违反执行预算时必须回退到基础指标。"
	)
	assert_true(
		violating_metrics.has_metric(GFNetworkTransportMetrics.BYTES_SENT),
		"预算失败不得丢失基础传输指标。"
	)

	var unbudgeted_backend: UnbudgetedMetricsBackend = UnbudgetedMetricsBackend.new()
	var unbudgeted_metrics: GFNetworkTransportMetrics = unbudgeted_backend.get_transport_metrics()
	assert_false(
		unbudgeted_metrics.has_metric(&"unbudgeted_metric"),
		"未消费预算的新指标必须让本次补充结果失败关闭。"
	)

	var replacing_backend: ReplacingBaseMetricsBackend = ReplacingBaseMetricsBackend.new()
	var replacing_metrics: GFNetworkTransportMetrics = replacing_backend.get_transport_metrics()
	assert_true(
		replacing_metrics.has_metric(GFNetworkTransportMetrics.BYTES_SENT),
		"补充 Hook 不得移除基础传输指标。"
	)
	assert_false(
		replacing_metrics.has_metric(&"replacement_metric"),
		"移除基础指标再替换为自定义指标必须让整次补充失败关闭。"
	)

	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.max_transport_metric_samples = 2
	utility.set_backend(backend)
	var _first_sample: GFNetworkTransportMetrics = utility.capture_transport_metrics()
	var _second_sample: GFNetworkTransportMetrics = utility.capture_transport_metrics()
	var _third_sample: GFNetworkTransportMetrics = utility.capture_transport_metrics()
	var samples: Array[GFNetworkTransportMetrics] = utility.get_transport_metric_samples()
	assert_eq(
		samples.size(),
		2,
		"指标历史必须遵守固定容量。"
	)
	utility.max_transport_metric_samples = 1
	assert_eq(
		utility.get_transport_metric_samples().size(),
		1,
		"降低容量应立即裁剪既有历史。"
	)
	var _mutated: bool = samples[0].set_metric(&"external_mutation", 1.0)
	assert_false(
		utility.get_transport_metric_samples()[0].has_metric(&"external_mutation"),
		"返回的指标历史必须与内部快照隔离。"
	)
	utility.max_transport_metric_samples = 0
	assert_true(
		utility.get_transport_metric_samples().is_empty(),
		"容量归零应立即释放指标历史。"
	)


func test_websocket_backend_round_trips_bytes() -> void:
	var server: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	var client: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	var port: int = 0
	var host_error: Error = ERR_UNAVAILABLE
	for offset: int in range(20):
		port = 19300 + offset
		host_error = server.host(
			{
				"port": port,
				"bind_address": "127.0.0.1",
				"inbound_buffer_size": 128 * 1024,
				"outbound_buffer_size": 128 * 1024,
				"max_queued_packets": 128,
			}
		)
		if host_error == OK:
			break
	assert_eq(
		host_error,
		OK,
		"测试应能启动本地 WebSocket 主机。"
	)
	if host_error != OK:
		return
	assert_eq(
		GFVariantData.get_option_int(
			server.get_debug_snapshot(),
			"server_capacity"
		),
		GFWebSocketNetworkBackend.DEFAULT_MAX_CLIENTS,
		"未配置容量时应采用与 ENet 一致的有限默认值。"
	)

	var server_peer_ids: Array[int] = []
	var server_messages: Array[PackedByteArray] = []
	var _connect_result_432: Variant = server.peer_connected.connect(
		func(peer_id: int) -> void:
			server_peer_ids.append(peer_id)
	)
	var _connect_result_435: Variant = server.message_received.connect(
		func(_peer_id: int, packet_bytes: PackedByteArray) -> void:
			server_messages.append(packet_bytes)
	)

	var connect_error: Error = client.connect_to_endpoint(
		"ws://127.0.0.1:%d" % port,
		{
			"inbound_buffer_size": 128 * 1024,
			"outbound_buffer_size": 128 * 1024,
			"max_queued_packets": 128,
		}
	)
	assert_eq(
		connect_error,
		OK,
		"客户端应能开始连接本地 WebSocket 主机。"
	)

	for _step: int in range(120):
		server.poll(0.016)
		client.poll(0.016)
		if not server_peer_ids.is_empty():
			break
		await get_tree().process_frame

	assert_gt(
		server_peer_ids.size(),
		0,
		"服务器应收到 WebSocket peer 连接。"
	)
	if server_peer_ids.is_empty():
		server.disconnect_backend()
		client.disconnect_backend()
		return

	var bytes: PackedByteArray = PackedByteArray(
		[
			1,
			2,
			3,
			4,
		]
	)
	var send_error: Error = client.send_bytes(GFWebSocketNetworkBackend.SERVER_PEER_ID, bytes)
	assert_eq(
		send_error,
		OK,
		"客户端应能发送二进制包。"
	)

	for _step: int in range(120):
		server.poll(0.016)
		client.poll(0.016)
		if not server_messages.is_empty():
			break
		await get_tree().process_frame

	assert_gt(
		server_messages.size(),
		0,
		"服务器应收到客户端发送的原始 bytes。"
	)
	if server_messages.is_empty():
		server.disconnect_backend()
		client.disconnect_backend()
		return
	assert_eq(
		server_messages[0],
		bytes,
		"服务器应收到客户端发送的原始 bytes。"
	)
	server.disconnect_backend()
	client.disconnect_backend()


func test_websocket_backend_enforces_exact_capacity_and_releases_slots() -> void:
	var server: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	var first_client: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	var rejected_client: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	var replacement_client: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	var port: int = 0
	var host_error: Error = ERR_UNAVAILABLE
	for offset: int in range(20):
		port = 19500 + offset
		host_error = server.host(
			{
				"port": port,
				"bind_address": "127.0.0.1",
				"max_peers": 1,
			}
		)
		if host_error == OK:
			break
	assert_eq(
		host_error,
		OK,
		"测试应能启动受容量约束的本地 WebSocket 主机。"
	)
	if host_error != OK:
		return

	var connect_error: Error = first_client.connect_to_endpoint("ws://127.0.0.1:%d" % port)
	assert_eq(
		connect_error,
		OK,
		"第一个客户端应能开始连接。"
	)
	if connect_error != OK:
		server.disconnect_backend()
		return
	for _step: int in range(120):
		server.poll(0.016)
		first_client.poll(0.016)
		if (
			(
				GFVariantData.get_option_int(
					server.get_debug_snapshot(),
					"open_peer_count"
				)
			)
			== 1
		):
			break
		await get_tree().process_frame

	var full_snapshot: Dictionary = server.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "server_capacity"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "server_capacity_used"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "open_peer_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(full_snapshot, "handshaking_peer_count"),
		0
	)

	connect_error = rejected_client.connect_to_endpoint("ws://127.0.0.1:%d" % port)
	assert_eq(
		connect_error,
		OK,
		"第二个客户端应能到达主机容量门禁。"
	)
	if connect_error == OK:
		for _step: int in range(120):
			server.poll(0.016)
			first_client.poll(0.016)
			rejected_client.poll(0.016)
			if (
				(
					GFVariantData.get_option_int(
						server.get_debug_snapshot(),
						"capacity_rejection_count"
					)
				)
				== 1
			):
				break
			await get_tree().process_frame

	var rejected_snapshot: Dictionary = server.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(rejected_snapshot, "server_capacity_used"),
		1,
		"容量拒绝不得改变已占用 peer 数。"
	)
	assert_eq(
		GFVariantData.get_option_int(rejected_snapshot, "capacity_rejection_count"),
		1,
		"超过精确边界的连接应被明确拒绝一次。"
	)
	assert_eq(
		GFVariantData.get_option_int(rejected_snapshot, "accepted_connection_count"),
		1,
		"被容量拒绝的连接不得计为接受成功。"
	)

	first_client.disconnect_backend()
	for _step: int in range(120):
		server.poll(0.016)
		rejected_client.poll(0.016)
		if (
			(
				GFVariantData.get_option_int(
					server.get_debug_snapshot(),
					"server_capacity_used"
				)
			)
			== 0
		):
			break
		await get_tree().process_frame
	assert_eq(
		GFVariantData.get_option_int(
			server.get_debug_snapshot(),
			"server_capacity_used"
		),
		0,
		"已断开的 peer 必须释放容量槽位。"
	)

	connect_error = replacement_client.connect_to_endpoint("ws://127.0.0.1:%d" % port)
	assert_eq(
		connect_error,
		OK,
		"释放槽位后替代客户端应能开始连接。"
	)
	if connect_error == OK:
		for _step: int in range(120):
			server.poll(0.016)
			replacement_client.poll(0.016)
			if (
				(
					GFVariantData.get_option_int(
						server.get_debug_snapshot(),
						"open_peer_count"
					)
				)
				== 1
			):
				break
			await get_tree().process_frame

	var replacement_snapshot: Dictionary = server.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(replacement_snapshot, "open_peer_count"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(replacement_snapshot, "accepted_connection_count"),
		2,
		"释放的槽位应能被新连接复用。"
	)
	assert_eq(
		GFVariantData.get_option_int(replacement_snapshot, "capacity_rejection_count"),
		1,
		"槽位复用不得重置本次主机生命周期内的拒绝统计。"
	)

	rejected_client.disconnect_backend()
	replacement_client.disconnect_backend()
	server.disconnect_backend()
	var closed_snapshot: Dictionary = server.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "server_capacity"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "server_capacity_used"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "accepted_connection_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(closed_snapshot, "capacity_rejection_count"),
		0
	)

	var restart_port: int = 0
	host_error = ERR_UNAVAILABLE
	for offset: int in range(20):
		restart_port = 19520 + offset
		host_error = server.host(
			{
				"port": restart_port,
				"bind_address": "127.0.0.1",
				"max_clients": 2,
				"max_peers": 1,
			}
		)
		if host_error == OK:
			break
	assert_eq(
		host_error,
		OK,
		"关闭后的 WebSocket 主机应能重新启动。"
	)
	if host_error == OK:
		var restarted_snapshot: Dictionary = server.get_debug_snapshot()
		assert_eq(
			GFVariantData.get_option_int(restarted_snapshot, "server_capacity"),
			2,
			"max_clients 应优先于 max_peers 别名。"
		)
		assert_eq(
			GFVariantData.get_option_int(restarted_snapshot, "accepted_connection_count"),
			0,
			"重启必须从零开始统计连接。"
		)
		assert_eq(
			GFVariantData.get_option_int(restarted_snapshot, "capacity_rejection_count"),
			0,
			"重启必须从零开始统计容量拒绝。"
		)
	server.disconnect_backend()


## 验证消息校验器会拒绝不合规消息。
func test_network_message_validator_rejects_invalid_message() -> void:
	var validator: GFNetworkMessageValidator = GFNetworkMessageValidator.new()

	var report: Dictionary = validator.validate_message(GFNetworkMessage.new(&"", {}))

	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"默认校验器不应允许空消息类型。"
	)
	assert_true(
		GFVariantData.get_option_packed_string_array(report, "errors").has("empty_message_type"),
		"校验报告应包含 empty_message_type。"
	)


func test_network_message_validator_accepts_string_name_required_payload_keys() -> void:
	var validator: GFNetworkMessageValidator = GFNetworkMessageValidator.new()
	validator.required_payload_keys = PackedStringArray(["entity_id"])

	var report: Dictionary = validator.validate_message(
		GFNetworkMessage.new(
			&"spawn",
			{ &"entity_id": 7 }
		)
	)

	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"required_payload_keys 应接受 StringName payload key。"
	)


## 验证消息校验器默认启用全局包体上限。
func test_network_message_validator_rejects_large_packet_by_default() -> void:
	var validator: GFNetworkMessageValidator = GFNetworkMessageValidator.new()
	var bytes: PackedByteArray = PackedByteArray()
	var _resize_result_490: Variant = bytes.resize(GFNetworkMessageValidator.DEFAULT_MAX_PACKET_SIZE + 1)

	var report: Dictionary = validator.validate_bytes(bytes)
	var snapshot: Dictionary = validator.get_debug_snapshot()

	assert_eq(
		GFVariantData.get_option_int(snapshot, "max_packet_size"),
		GFNetworkMessageValidator.DEFAULT_MAX_PACKET_SIZE,
		"2.0 默认应启用全局包体上限。"
	)
	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"超过默认全局上限的包体应被拒绝。"
	)
	assert_true(
		GFVariantData.get_option_packed_string_array(report, "errors").has("packet_too_large"),
		"校验报告应包含 packet_too_large。"
	)


## 验证项目可显式关闭全局包体上限。
func test_network_message_validator_can_disable_global_packet_limit() -> void:
	var validator: GFNetworkMessageValidator = GFNetworkMessageValidator.new()
	validator.max_packet_size = 0
	var bytes: PackedByteArray = PackedByteArray()
	var _resize_result_505: Variant = bytes.resize(GFNetworkMessageValidator.DEFAULT_MAX_PACKET_SIZE + 1)

	var report: Dictionary = validator.validate_bytes(bytes)

	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"显式设置 0 后应允许项目自定义大包策略。"
	)


## 验证 NetworkUtility 会维护通用会话状态。
func test_network_utility_tracks_session_state() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(FakeBackend.new())

	var host_error: Error = utility.host({ "port": 9000, "max_clients": 8 })
	var host_snapshot: Dictionary = utility.get_debug_snapshot()
	utility.disconnect_network()
	var _connect_to_endpoint_result_520: Variant = utility.connect_to_endpoint("127.0.0.1:9000")
	var client_snapshot: Dictionary = utility.get_debug_snapshot()

	assert_eq(
		host_error,
		OK,
		"主机会话启动应成功。"
	)
	var host_session: Dictionary = GFVariantData.get_option_dictionary(host_snapshot, "session")
	var client_session: Dictionary = GFVariantData.get_option_dictionary(client_snapshot, "session")
	assert_eq(
		GFVariantData.get_option_string(host_session, "mode_name"),
		"host",
		"主机会话应记录 host 模式。"
	)
	assert_eq(
		GFVariantData.get_option_int(host_session, "max_peers"),
		8,
		"主机会话应记录最大连接数。"
	)
	assert_eq(
		GFVariantData.get_option_string(client_session, "mode_name"),
		"client",
		"客户端连接应记录 client 模式。"
	)


func test_network_utility_times_out_silent_client_connect() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var backend: FakeBackend = FakeBackend.new()
	utility.set_backend(backend)
	utility.connect_timeout_msec = 1
	watch_signals(utility)

	var error: Error = utility.connect_to_endpoint("127.0.0.1:9000")
	utility.tick(0.002)

	assert_eq(
		error,
		OK,
		"后端接受异步连接请求时应先返回 OK。"
	)
	assert_false(utility.session.is_active, "静默连接超过超时时间后应关闭 session。")
	assert_true(backend.disconnected_by_utility, "连接超时应关闭后端资源。")
	assert_signal_emitted(
		utility,
		"disconnected",
		"连接超时应发出断开信号。"
	)


func test_network_session_warns_and_ignores_non_dictionary_metadata() -> void:
	var session: GFNetworkSession = GFNetworkSession.new()

	session.start_host({ "metadata": "invalid" })

	assert_true(
		session.metadata.is_empty(),
		"非 Dictionary metadata 应被忽略。"
	)
	assert_push_warning("[GFNetworkSession][network_session.invalid_metadata] metadata must be a Dictionary; the value was ignored.")


## 验证后端在 host() 内立即报告 connected 时，会话已经带有主机 peer 信息且不会重复派发。
func test_network_utility_host_session_is_ready_before_eager_backend_connected() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(EagerConnectedBackend.new())
	var connected_peer_ids: Array[int] = []
	var _connect_result_545: Variant = utility.session.session_connected.connect(
		func(local_peer_id: int) -> void:
			connected_peer_ids.append(local_peer_id)
	)

	var error: Error = utility.host({ "port": 9000, "local_peer_id": 9 })

	assert_eq(
		error,
		OK,
		"主机会话启动应成功。"
	)
	assert_eq(
		connected_peer_ids,
		[9],
		"后端立即 connected 不应造成 session_connected 重复或使用默认 peer。"
	)
	assert_eq(
		utility.session.local_peer_id,
		9,
		"会话应保留配置的本地 peer。"
	)


## 启动通知中清除或替换后端后，旧请求不能调用新后端，也不能补发 connected。
func test_network_utility_start_notification_cancels_stale_backend_request() -> void:
	for use_client: bool in [false, true]:
		for replace_backend: bool in [false, true]:
			var utility: GFNetworkUtility = GFNetworkUtility.new()
			var original: FakeBackend = FakeBackend.new()
			var replacement: FakeBackend = FakeBackend.new()
			utility.set_backend(original)
			var _started_connection: int = utility.session.session_started.connect(
				func(_mode: int, _endpoint: String) -> void:
					utility.set_backend(replacement if replace_backend else null),
				CONNECT_ONE_SHOT
			)
			watch_signals(utility.session)
			var error: Error = utility.connect_to_endpoint("localhost:9000") if use_client else utility.host()
			assert_eq(error, ERR_UNAVAILABLE)
			assert_eq(
				original.host_call_count + original.connect_call_count,
				0
			)
			assert_eq(
				replacement.host_call_count + replacement.connect_call_count,
				0
			)
			assert_false(utility.session.is_active)
			assert_signal_not_emitted(utility.session, "session_connected")
			utility.dispose()


func test_network_utility_start_notification_can_reassign_current_backend() -> void:
	for use_client: bool in [false, true]:
		var utility: GFNetworkUtility = GFNetworkUtility.new()
		var current: FakeBackend = FakeBackend.new()
		utility.set_backend(current)
		var _started_connection: int = utility.session.session_started.connect(
			func(_mode: int, _endpoint: String) -> void:
				utility.set_backend(current),
			CONNECT_ONE_SHOT
		)
		var error: Error = utility.connect_to_endpoint("localhost:9000") if use_client else utility.host()
		assert_eq(error, OK)
		assert_same(utility.backend, current)
		assert_eq(
			current.host_call_count,
			0 if use_client else 1
		)
		assert_eq(
			current.connect_call_count,
			1 if use_client else 0
		)
		assert_true(utility.session.is_active)
		assert_eq(
			utility.session.mode,
			GFNetworkSession.Mode.CLIENT if use_client else GFNetworkSession.Mode.HOST
		)
		assert_eq(utility.session.has_connection, not use_client)
		utility.dispose()


func test_network_utility_clear_from_session_closed_cancels_pending_backend() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(FakeBackend.new())
	assert_eq(
		utility.host(),
		OK
	)
	assert_not_null(utility.capture_transport_metrics())
	var _closed_connection: int = utility.session.session_closed.connect(
		func(_reason: String) -> void:
			utility.set_backend(null),
		CONNECT_ONE_SHOT
	)
	watch_signals(utility.session)
	utility.set_backend(FakeBackend.new())
	assert_null(utility.backend)
	assert_false(utility.session.is_active)
	assert_true(utility.get_transport_metric_samples().is_empty())
	assert_signal_emit_count(
		utility.session,
		"session_closed",
		1
	)
	utility.dispose()


func test_network_utility_backend_disconnect_listener_replaces_pending_backend() -> void:
	for callback_action: String in [
		"clear",
		"disconnect",
		"replace",
		"replace_session",
	]:
		var utility: GFNetworkUtility = GFNetworkUtility.new()
		var original_session: GFNetworkSession = utility.session
		var original: FakeBackend = FakeBackend.new()
		var replacement: ReentrantBootstrapBackend = null
		if callback_action in ["replace", "replace_session"]:
			replacement = ReentrantBootstrapBackend.new()
		utility.set_backend(original)
		assert_eq(
			utility.connect_to_endpoint("original-client"),
			OK
		)
		assert_not_null(utility.capture_transport_metrics())
		var _disconnected_connection: int = original.disconnected.connect(
			func(_reason: String) -> void:
				if callback_action == "disconnect":
					utility.disconnect_network()
				else:
					if callback_action == "replace_session":
						utility.session = GFNetworkSession.new()
					utility.set_backend(replacement),
			CONNECT_ONE_SHOT
		)
		watch_signals(original_session)
		utility.set_backend(FakeBackend.new())
		assert_signal_emit_count(
			original_session,
			"session_closed",
			1
		)
		assert_true(utility.get_transport_metric_samples().is_empty())
		if callback_action == "replace_session":
			assert_false(original_session.is_active)
			assert_not_same(utility.session, original_session)
		if replacement != null:
			assert_same(utility.backend, replacement)
			assert_true(utility.session.is_active)
			assert_eq(utility.session.mode, GFNetworkSession.Mode.HOST)
			assert_eq(utility.session.endpoint, "old-bootstrap")
		else:
			assert_null(utility.backend)
			assert_false(utility.session.is_active)
		utility.dispose()


## 旧会话关闭回调安装第三个后端时，外层替换不能再把它覆盖成第二个。
func test_network_utility_backend_replacement_preserves_callback_replacement() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var first: FakeBackend = FakeBackend.new()
	var second: FakeBackend = FakeBackend.new()
	var third: FakeBackend = FakeBackend.new()
	utility.set_backend(first)
	assert_eq(
		utility.host(),
		OK
	)
	var _closed_connection: int = utility.session.session_closed.connect(
		func(_reason: String) -> void:
			utility.set_backend(third),
		CONNECT_ONE_SHOT
	)
	utility.set_backend(second)
	assert_same(utility.backend, third)
	utility.dispose()


## 自定义接管信息读取也会执行项目代码；替换后不得应用旧后端的会话信息。
func test_network_utility_bootstrap_callback_cannot_start_stale_session() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var original: ReentrantBootstrapBackend = ReentrantBootstrapBackend.new()
	var replacement: FakeBackend = FakeBackend.new()
	original.bootstrap_callback = func() -> void:
		utility.set_backend(replacement)
	watch_signals(utility.session)
	utility.set_backend(original)
	assert_same(utility.backend, replacement)
	assert_false(utility.session.is_active)
	assert_signal_not_emitted(utility.session, "session_started")
	utility.dispose()


func test_network_utility_connected_probe_cannot_publish_after_backend_clear() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var original: ReentrantBootstrapBackend = ReentrantBootstrapBackend.new()
	original.connected_probe_callback = func() -> void:
		utility.set_backend(null)
	watch_signals(utility)
	watch_signals(utility.session)
	utility.set_backend(original)
	assert_null(utility.backend)
	assert_false(utility.session.is_active)
	assert_false(utility.session.has_connection)
	assert_signal_not_emitted(utility, "connected")
	assert_signal_not_emitted(utility.session, "session_connected")
	utility.dispose()


func test_network_utility_host_failure_does_not_emit_session_connected() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(FailingHostBackend.new())
	var connected_peer_ids: Array[int] = []
	var _connect_result_560: Variant = utility.session.session_connected.connect(
		func(local_peer_id: int) -> void:
			connected_peer_ids.append(local_peer_id)
	)

	var error: Error = utility.host({ "port": 9000, "local_peer_id": 9 })

	assert_eq(
		error,
		ERR_CANT_CREATE,
		"后端 host 失败时应返回错误。"
	)
	assert_true(
		connected_peer_ids.is_empty(),
		"host 失败不应短暂发出 session_connected。"
	)
	assert_false(utility.session.is_active, "host 失败后会话应关闭。")
	assert_false(utility.session.has_connection, "host 失败后不应保留 connected 状态。")


func test_network_utility_replacing_backend_closes_previous_backend() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	var first_backend: FakeBackend = FakeBackend.new()
	var second_backend: FakeBackend = FakeBackend.new()
	utility.set_backend(first_backend)
	var _host_result_577: Variant = utility.host({ "port": 9000 })

	utility.backend = second_backend

	assert_true(first_backend.disconnected_by_utility, "替换后端时应关闭旧后端资源。")
	assert_false(utility.session.is_active, "替换后端应清理旧会话状态。")
	assert_eq(
		utility.backend,
		second_backend,
		"NetworkUtility 应切换到新后端。"
	)


## 验证网络工具与可选 ENet 后端提供调试快照。
func test_network_debug_snapshots_are_available() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(FakeBackend.new())

	var utility_snapshot: Dictionary = utility.get_debug_snapshot()
	var enet_snapshot: Dictionary = GFENetNetworkBackend.new().get_debug_snapshot()

	assert_true(
		GFVariantData.get_option_bool(utility_snapshot, "backend_configured"),
		"设置后端后快照应标记已配置。"
	)
	assert_eq(
		GFVariantData.get_option_string(enet_snapshot, "connection_status_name"),
		"disconnected",
		"未连接 ENet 后端应报告 disconnected。"
	)
	assert_eq(
		GFVariantData.get_option_int(enet_snapshot, "max_packets_per_poll"),
		64,
		"ENet 快照应包含每帧收包预算。"
	)


## 验证 Network 扩展会从扩展侧向 Diagnostics 贡献网络快照。
func test_network_utility_contributes_diagnostics_snapshot() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	var diagnostics: GFDiagnosticsUtility = GFDiagnosticsUtility.new()
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(FakeBackend.new())
	await arch.register_utility_instance(diagnostics)
	await arch.register_utility_instance(utility)
	await arch.init()

	var snapshot: Dictionary = diagnostics.collect_snapshot({ "include_recent_logs": false, })
	var network: Dictionary = GFVariantData.get_option_dictionary(snapshot, "network")

	assert_true(
		network.has("backend_configured"),
		"Network 扩展应通过通用注册入口贡献 network 快照。"
	)
	assert_true(
		GFVariantData.get_option_bool(network, "backend_configured"),
		"贡献的 network 快照应来自当前 NetworkUtility。"
	)

	arch.dispose()


func test_network_debug_snapshot_redacts_endpoint_and_secret_metadata() -> void:
	var utility: GFNetworkUtility = GFNetworkUtility.new()
	utility.set_backend(FakeBackend.new())
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.channel_id = &"state"
	channel.metadata = { "auth_token": "abc", "region": "asia", }
	utility.register_channel(channel)

	var _connect_result_661: Variant = utility.connect_to_endpoint(
		"wss://user:pass@example.test/game?token=abc",
		{
			"metadata": { "auth_token": "abc", "region": "asia", },
		}
	)
	var snapshot_text: String = JSON.stringify(utility.get_debug_snapshot())

	assert_false(
		snapshot_text.contains("abc"),
		"诊断快照不应包含 token 原文。"
	)
	assert_false(
		snapshot_text.contains("user:pass"),
		"诊断快照不应包含 URL userinfo。"
	)
	assert_false(
		snapshot_text.contains("token=abc"),
		"诊断快照不应包含 URL query token。"
	)
	assert_true(
		snapshot_text.contains("asia"),
		"非敏感 metadata 应保留调试价值。"
	)


func test_network_direct_debug_entries_redact_sensitive_values() -> void:
	var session: GFNetworkSession = GFNetworkSession.new()
	session.start_client(
		"wss://user:pass@example.test/game?token=abc",
		{
			"metadata": { "auth_token": "abc", "region": "asia", },
		}
	)
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	channel.metadata = { "secret": "abc", "region": "asia", }
	var websocket: GFWebSocketNetworkBackend = GFWebSocketNetworkBackend.new()
	websocket._mode = GFWebSocketNetworkBackend.Mode.CLIENT
	websocket._endpoint = "wss://user:pass@example.test/game?token=abc"

	var snapshot_text: String = JSON.stringify(
		{
			"session": session.get_debug_snapshot(),
			"channel": channel.describe(),
			"backend": websocket.get_debug_snapshot(),
		}
	)

	assert_false(
		snapshot_text.contains("abc"),
		"直接调试入口不应泄露敏感值。"
	)
	assert_false(
		snapshot_text.contains("user:pass"),
		"直接调试入口不应泄露 URL userinfo。"
	)
	assert_false(
		snapshot_text.contains("token=abc"),
		"直接调试入口不应泄露 URL query token。"
	)
	assert_true(
		snapshot_text.contains("asia"),
		"非敏感 metadata 应保留。"
	)


func test_network_debug_redaction_normalizes_common_key_styles() -> void:
	var sanitized: Dictionary = GFNetworkDebugTools.sanitize_debug_dictionary(
		{
			"apiKey": "api-secret",
			"access-key": "access-secret",
			"sessionId": "session-secret",
			"clientSecretValue": "client-secret",
			"private-key-pem": "private-secret",
			"displayKeyframe": "visible",
			"secretaryName": "ordinary-secretary",
			"monkeyIsland": "ordinary-monkey",
		}
	)
	var snapshot_text: String = JSON.stringify(sanitized)

	assert_false(
		snapshot_text.contains("api-secret"),
		"camelCase apiKey 应被脱敏。"
	)
	assert_false(
		snapshot_text.contains("access-secret"),
		"kebab-case access-key 应被脱敏。"
	)
	assert_false(
		snapshot_text.contains("session-secret"),
		"squashed sessionId 应被脱敏。"
	)
	assert_false(
		snapshot_text.contains("client-secret"),
		"camelCase 中间敏感 token 应被脱敏。"
	)
	assert_false(
		snapshot_text.contains("private-secret"),
		"规范化 private-key 复合字段应被脱敏。"
	)
	assert_true(
		snapshot_text.contains("visible"),
		"普通包含 key 字样的字段不应被过度脱敏。"
	)
	assert_true(
		snapshot_text.contains("ordinary-secretary"),
		"secretary 等普通词不得因子串 secret 被误杀。"
	)
	assert_true(
		snapshot_text.contains("ordinary-monkey"),
		"普通词内部的 key 字符串不得被误杀。"
	)


## 验证固定 tick 时钟按预算推进并保留插值 alpha。
func test_fixed_tick_clock_advances_with_budget() -> void:
	var clock: GFFixedTickClock = GFFixedTickClock.new(10.0)
	clock.max_steps_per_update = 2
	var started_ticks: Array[int] = []
	var finished_ticks: Array[int] = []
	var exhausted_reports: Array[Dictionary] = []
	var _connect_result_627: Variant = clock.tick_started.connect(
		func(tick: int, _tick_seconds: float) -> void:
			started_ticks.append(tick)
	)
	var _connect_result_630: Variant = clock.tick_finished.connect(
		func(tick: int, _tick_seconds: float) -> void:
			finished_ticks.append(tick)
	)
	var _connect_result_633: Variant = clock.tick_budget_exhausted.connect(
		func(
			available_steps: int,
			processed_steps: int,
			remaining_seconds: float
		) -> void:
			exhausted_reports.append(
				{
					"available_steps": available_steps,
					"processed_steps": processed_steps,
					"remaining_seconds": remaining_seconds,
				}
			)
	)

	var steps: int = clock.advance(0.35)

	assert_eq(
		steps,
		2,
		"单次推进应受最大步数限制。"
	)
	assert_eq(
		clock.current_tick,
		2,
		"当前 tick 应推进两步。"
	)
	assert_eq(
		started_ticks,
		[1, 2],
		"固定时钟应按单 tick 发出开始信号。"
	)
	assert_eq(
		finished_ticks,
		[1, 2],
		"固定时钟应按单 tick 发出结束信号。"
	)
	assert_eq(
		exhausted_reports.size(),
		1,
		"预算不足时应发出诊断信号。"
	)
	assert_true(
		clock.get_interpolation_alpha() <= 1.0,
		"插值 alpha 应保持在 0 到 1。"
	)
	assert_eq(
		clock.get_tick_factor(),
		clock.get_interpolation_alpha(),
		"tick_factor 应作为插值比例别名。"
	)


func test_fixed_tick_clock_rejects_non_finite_configuration_and_state() -> void:
	var clock: GFFixedTickClock = GFFixedTickClock.new(NAN)
	var initial_tick_rate: float = clock.tick_rate
	clock.accumulator_seconds = INF
	var steps: int = clock.advance(NAN)
	clock.configure(INF)
	clock.from_dict(
		{
			"tick_rate": NAN,
			"current_tick": 7,
			"accumulator_seconds": INF,
		}
	)

	assert_false(
		is_nan(initial_tick_rate) or is_inf(initial_tick_rate),
		"构造后的 tick_rate 必须有限。"
	)
	assert_eq(
		steps,
		0,
		"非有限 delta 不应推进 tick。"
	)
	assert_false(
		is_nan(clock.tick_rate) or is_inf(clock.tick_rate),
		"配置和恢复不得污染 tick_rate。"
	)
	assert_false(
		is_nan(clock.accumulator_seconds) or is_inf(clock.accumulator_seconds),
		"恢复后的 accumulator 必须有限。"
	)
	assert_eq(
		clock.current_tick,
		7,
		"合法整数状态仍应恢复。"
	)


func test_fixed_tick_clock_rejects_recursive_advance_during_signal_dispatch() -> void:
	var clock: GFFixedTickClock = GFFixedTickClock.new(10.0)
	var started_ticks: Array[int] = []
	var nested_step_results: Array[int] = []
	var nested_advance_results: Array[int] = []
	var tick_started_callback: Callable = func(tick: int, _tick_seconds: float) -> void:
		started_ticks.append(tick)
		if not nested_step_results.is_empty():
			return
		nested_step_results.append(-1)
		nested_advance_results.append(-1)
		nested_step_results[0] = clock.step_once()
		nested_advance_results[0] = clock.advance(1.0)
	var _connected: Variant = clock.tick_started.connect(tick_started_callback)

	var outer_result: int = clock.step_once()

	assert_eq(
		started_ticks,
		[1],
		"同一时钟的 nested step 必须在发出第二组 tick 信号前拒绝。"
	)
	assert_eq(
		nested_step_results,
		[0],
		"被拒绝的 nested step 应返回调用时的 current_tick。"
	)
	assert_eq(
		nested_advance_results,
		[0],
		"被拒绝的 nested advance 应返回零步且不得累积时间。"
	)
	assert_eq(
		outer_result,
		1,
		"外层 step 应保持单一事务结果。"
	)
	assert_eq(
		clock.current_tick,
		1,
		"拒绝 nested step 后只应推进一个 tick。"
	)
	assert_eq(
		clock.accumulator_seconds,
		0.0,
		"被拒绝的 nested advance 不得污染 accumulator。"
	)
	clock.tick_started.disconnect(tick_started_callback)


## 验证网络快照可以生成并应用浅层差量。
func test_network_snapshot_delta_round_trips_state() -> void:
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		10,
		{ "hp": 10, "mana": 3 },
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		12,
		{ "hp": 8, "position": Vector2(1.0, 2.0) },
		2
	)

	var delta: Dictionary = start.make_delta_to(target)
	var applied: GFNetworkSnapshot = start.apply_delta(delta)

	assert_true(
		GFVariantData.get_option_bool(delta, "ok"),
		"有效目标快照应生成差量。"
	)
	assert_eq(
		applied.tick,
		12,
		"应用差量后 tick 应更新。"
	)
	assert_eq(
		GFVariantData.to_int(applied.get_value(&"hp")),
		8,
		"变更字段应被应用。"
	)
	assert_false(
		applied.has_value(&"mana"),
		"目标中不存在的字段应被删除。"
	)
	assert_eq(
		GFVariantData.to_vector2(applied.get_value(&"position")),
		Vector2(1.0, 2.0),
		"新增字段应被应用。"
	)


## 验证网络快照差量会保留非字符串删除键。
func test_network_snapshot_delta_preserves_variant_erase_keys() -> void:
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		1,
		{ 7: "old", "hp": 10 },
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		{ "hp": 10 },
		2
	)

	var delta: Dictionary = start.make_delta_to(target)
	var applied: GFNetworkSnapshot = start.apply_delta(delta)

	assert_true(
		GFVariantData.get_option_bool(delta, "ok"),
		"有效目标快照应生成差量。"
	)
	assert_false(
		applied.state.has(7),
		"Variant 删除键应按原类型删除。"
	)


func test_network_snapshot_patch_round_trips_nested_state() -> void:
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		10,
		{
			"entity": {
				"hp": 10,
				"mana": 3,
				"status": { "burning": true, },
			},
			"stale": 1,
		},
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		12,
		{
			"entity": {
				"hp": 8,
				"status": { "frozen": true, },
			},
			"position": Vector2(1.0, 2.0),
		},
		2,
		{ "source": "server" }
	)

	var patch: Dictionary = start.make_patch_to(target)
	var applied: GFNetworkSnapshot = start.apply_patch(patch)
	var entity: Dictionary = GFVariantData.get_option_dictionary(applied.state, "entity")
	var status: Dictionary = GFVariantData.get_option_dictionary(entity, "status")

	assert_true(
		GFVariantData.get_option_bool(patch, "ok"),
		"有效目标快照应生成 patch。"
	)
	assert_gt(
		GFVariantData.get_option_array(patch, "set").size(),
		0,
		"嵌套变更应产生 set 操作。"
	)
	assert_gt(
		GFVariantData.get_option_array(patch, "erase").size(),
		0,
		"嵌套删除应产生 erase 操作。"
	)
	assert_eq(
		applied.tick,
		12,
		"应用 patch 后 tick 应更新。"
	)
	assert_eq(
		GFVariantData.get_option_int(entity, "hp"),
		8,
		"嵌套字段应被更新。"
	)
	assert_false(
		entity.has("mana"),
		"目标中不存在的嵌套字段应被删除。"
	)
	assert_true(
		GFVariantData.get_option_bool(status, "frozen"),
		"新增嵌套字段应被写入。"
	)
	assert_false(
		status.has("burning"),
		"嵌套状态中不存在的字段应被删除。"
	)
	assert_false(
		applied.state.has("stale"),
		"顶层删除仍应生效。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(applied.state, "position"),
		Vector2(1.0, 2.0),
		"新增顶层字段应被写入。"
	)
	assert_eq(
		GFVariantData.get_option_string(applied.metadata, "source"),
		"server",
		"目标元数据应随 patch 更新。"
	)


func test_network_snapshot_patch_preserves_empty_dictionary_set() -> void:
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		1,
		{},
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		{ "entity": {} },
		2
	)

	var patch: Dictionary = start.make_patch_to(target)
	var applied: GFNetworkSnapshot = start.apply_patch(patch)

	assert_eq(
		GFVariantData.get_option_array(patch, "set").size(),
		1,
		"新增空字典字段应作为整体 set。"
	)
	assert_true(
		applied.state.has("entity"),
		"应用 patch 后应保留空字典字段。"
	)
	assert_true(
		GFVariantData.get_option_dictionary(applied.state, "entity").is_empty(),
		"空字典字段不应丢失。"
	)


func test_network_snapshot_patch_generator_stays_within_consumer_depth_limit() -> void:
	var start_state: Dictionary = {}
	var target_state: Dictionary = {}
	var start_cursor: Dictionary = start_state
	var target_cursor: Dictionary = target_state
	for index: int in range(9):
		var start_child: Dictionary = {}
		var target_child: Dictionary = {}
		start_cursor["level_%d" % index] = start_child
		target_cursor["level_%d" % index] = target_child
		start_cursor = start_child
		target_cursor = target_child
	start_cursor["value"] = 1
	target_cursor["value"] = 2
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		1,
		start_state,
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		target_state,
		2
	)

	var patch: Dictionary = start.make_patch_to(
		target,
		{ "max_depth": 9 }
	)
	var applied: GFNetworkSnapshot = start.apply_patch(patch)

	assert_true(
		GFVariantData.get_option_bool(patch, "ok"),
		"生成器应把请求深度限制在 consumer 可应用范围。"
	)
	assert_eq(
		applied.to_dict(),
		target.to_dict(),
		"生成器标记成功的深层 patch 必须精确重建 target。"
	)


func test_network_snapshot_patch_generator_rejects_operation_budget_overflow() -> void:
	var target_state: Dictionary = {}
	for index: int in range(4097):
		target_state["field_%d" % index] = index
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		1,
		{},
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		target_state,
		2
	)

	var patch: Dictionary = start.make_patch_to(target)

	assert_false(
		GFVariantData.get_option_bool(patch, "ok"),
		"超出 consumer 操作预算的 patch 不得标记成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(patch, "error"),
		"patch_operation_budget_exceeded"
	)


func test_network_snapshot_patch_generator_rejects_consumer_invalid_content() -> void:
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		1,
		{},
		2
	)
	var invalid_value_target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		{ "object": RefCounted.new() },
		2
	)
	var invalid_key_target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		{ Vector2(1.0, 2.0): "value" },
		2
	)
	var invalid_metadata_target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		{},
		2,
		{ "object": RefCounted.new() }
	)

	var invalid_value_patch: Dictionary = start.make_patch_to(invalid_value_target)
	var invalid_key_patch: Dictionary = start.make_patch_to(invalid_key_target)
	var invalid_metadata_patch: Dictionary = start.make_patch_to(invalid_metadata_target)

	assert_false(
		GFVariantData.get_option_bool(invalid_value_patch, "ok"),
		"consumer 拒绝的 set value 不得生成成功 patch。"
	)
	assert_false(
		GFVariantData.get_option_bool(invalid_key_patch, "ok"),
		"consumer 拒绝的 path key 不得生成成功 patch。"
	)
	assert_false(
		GFVariantData.get_option_bool(invalid_metadata_patch, "ok"),
		"consumer 拒绝的 metadata 不得生成成功 patch。"
	)
	assert_eq(
		GFVariantData.get_option_string(invalid_value_patch, "error"),
		"generated_patch_not_applicable"
	)
	assert_eq(
		GFVariantData.get_option_string(invalid_key_patch, "error"),
		"generated_patch_not_applicable"
	)
	assert_eq(
		GFVariantData.get_option_string(invalid_metadata_patch, "error"),
		"generated_patch_not_applicable"
	)


func test_network_snapshot_rejects_malformed_or_over_budget_patch_atomically() -> void:
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		10,
		{ "hp": 10 },
		2
	)
	var wrong_format: Dictionary = {
		"ok": true,
		"format": &"wrong",
		"version": 1,
		"from_tick": 10,
		"to_tick": 11,
		"set": [
			{
				"path": ["hp"],
				"value": 1,
			},
		],
		"erase": [],
		"metadata": {},
	}
	var deep_path: Array = []
	for index: int in range(10):
		deep_path.append("level_%d" % index)
	var over_budget: Dictionary = {
		"ok": true,
		"format": &"gf_network_snapshot_patch",
		"version": 1,
		"from_tick": 10,
		"to_tick": 11,
		"set": [
			{ "path": deep_path, "value": 1 },
		],
		"erase": [],
		"metadata": {},
	}

	var wrong_result: GFNetworkSnapshot = start.apply_patch(wrong_format)
	var deep_result: GFNetworkSnapshot = start.apply_patch(over_budget)

	assert_eq(
		wrong_result.to_dict(),
		start.to_dict(),
		"错误 format 的 patch 必须原子拒绝。"
	)
	assert_eq(
		deep_result.to_dict(),
		start.to_dict(),
		"超深 path 的 patch 必须原子拒绝。"
	)


## 验证网络历史缓冲按容量保留最新快照并可查询最近 tick。
func test_network_history_buffer_prunes_by_capacity() -> void:
	var history: GFNetworkHistoryBuffer = GFNetworkHistoryBuffer.new(2)
	var _add_state_result_733: Variant = history.add_state(
		1,
		{ "value": 1 }
	)
	var _add_state_result_734: Variant = history.add_state(
		2,
		{ "value": 2 }
	)
	var _add_state_result_735: Variant = history.add_state(
		3,
		{ "value": 3 }
	)

	var closest: GFNetworkSnapshot = history.get_closest_snapshot(2)
	var latest: GFNetworkSnapshot = history.get_latest_snapshot()

	assert_false(
		history.has_snapshot(1),
		"超过容量后最旧快照应被裁剪。"
	)
	assert_eq(
		history.size(),
		2,
		"历史数量应受 capacity 限制。"
	)
	assert_eq(
		closest.tick,
		2,
		"应能查询最接近的快照。"
	)
	assert_eq(
		latest.tick,
		3,
		"最新快照应为最大 tick。"
	)


func test_network_history_buffer_queries_ranges_and_surrounding_snapshots() -> void:
	var history: GFNetworkHistoryBuffer = GFNetworkHistoryBuffer.new(0)
	var _add_state_result_748: Variant = history.add_state(
		1,
		{ "value": 1 }
	)
	var _add_state_result_749: Variant = history.add_state(
		3,
		{ "value": 3 }
	)
	var _add_state_result_750: Variant = history.add_state(
		5,
		{ "value": 5 }
	)

	var range_snapshots: Array[GFNetworkSnapshot] = history.get_snapshots_between(
		1,
		5,
		false
	)
	var surrounding: Dictionary = history.get_surrounding_snapshots(4)
	var previous: GFNetworkSnapshot = _snapshot_from_dictionary(surrounding, "previous")
	var next: GFNetworkSnapshot = _snapshot_from_dictionary(surrounding, "next")

	assert_eq(
		range_snapshots.size(),
		1,
		"开区间查询应只返回边界内快照。"
	)
	assert_eq(
		range_snapshots[0].tick,
		3,
		"范围查询应按 tick 升序返回快照。"
	)
	assert_eq(
		previous.tick,
		3,
		"包围查询应返回前序快照。"
	)
	assert_eq(
		next.tick,
		5,
		"包围查询应返回后序快照。"
	)


func test_network_snapshot_schema_encodes_and_decodes_fields() -> void:
	var serializer: GFNetworkFieldSerializer = GFNetworkFieldSerializer.new()
	serializer.value_type = GFNetworkFieldSerializer.ValueType.VECTOR2
	serializer.quantize_decimals = 1
	var schema: GFNetworkSnapshotSchema = GFNetworkSnapshotSchema.new()
	schema.set_field_serializer(&"position", serializer)
	var snapshot: GFNetworkSnapshot = GFNetworkSnapshot.new(
		7,
		{ &"position": Vector2(1.24, 2.26), "name": "unit", },
		4
	)

	var encoded: Dictionary = schema.encode_snapshot(snapshot)
	var decoded: GFNetworkSnapshot = schema.decode_snapshot(encoded)
	var encoded_state: Dictionary = GFVariantData.get_option_dictionary(encoded, "state")

	assert_eq(
		GFVariantData.get_option_array(encoded_state, &"position"),
		[1.2, 2.3],
		"Schema 应按字段编码 Vector2。"
	)
	assert_eq(
		decoded.tick,
		7,
		"Schema 解码应保留 tick。"
	)
	assert_eq(
		decoded.peer_id,
		4,
		"Schema 解码应保留 peer。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(decoded.state, &"position"),
		Vector2(1.2, 2.3),
		"Schema 应恢复字段类型。"
	)
	assert_eq(
		GFVariantData.get_option_string(decoded.state, "name"),
		"unit",
		"未注册字段应按配置原样保留。"
	)


func test_network_snapshot_schema_encodes_and_decodes_patch_values() -> void:
	var serializer: GFNetworkFieldSerializer = GFNetworkFieldSerializer.new()
	serializer.value_type = GFNetworkFieldSerializer.ValueType.VECTOR2
	serializer.quantize_decimals = 1
	var schema: GFNetworkSnapshotSchema = GFNetworkSnapshotSchema.new()
	schema.set_field_serializer(&"position", serializer)
	var start: GFNetworkSnapshot = GFNetworkSnapshot.new(
		1,
		{ "position": Vector2.ZERO },
		2
	)
	var target: GFNetworkSnapshot = GFNetworkSnapshot.new(
		2,
		{ "position": Vector2(1.24, 2.26), "name": "unit", },
		2
	)

	var patch: Dictionary = start.make_patch_to(target)
	var encoded: Dictionary = schema.encode_patch(patch)
	var decoded: Dictionary = schema.decode_patch(encoded)
	var applied: GFNetworkSnapshot = start.apply_patch(decoded)
	var encoded_position: Variant = null
	var set_ops: Array = GFVariantData.get_option_array(encoded, "set")
	for op: Dictionary in set_ops:
		var path: Array = GFVariantData.get_option_array(op, "path")
		if not path.is_empty() and GFVariantData.to_text(path[0]) == "position":
			encoded_position = op["value"]

	assert_eq(
		GFVariantData.as_array(encoded_position),
		[1.2, 2.3],
		"Schema 应按字段编码 patch set 值。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(applied.state, "position"),
		Vector2(1.2, 2.3),
		"Schema 应恢复 patch set 字段类型。"
	)
	assert_eq(
		GFVariantData.get_option_string(applied.state, "name"),
		"unit",
		"未注册 patch 字段应按配置原样保留。"
	)


func _find_report_issue(report: Dictionary, kind: String) -> Dictionary:
	for issue_value: Variant in GFVariantData.get_option_array(report, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_value)
		if GFVariantData.get_option_string(issue, "kind") == kind:
			return issue
	return {}


func _configure_committed_generator_failure() -> void:
	GFGeneratedArtifactReport._configure_test_after_final_replace(Callable(self, "_corrupt_committed_generator_output"))


func _corrupt_committed_generator_output(
	output_path: String,
	_temp_path: String,
	_backup_path: String
) -> void:
	_GENERATOR_OUTPUT_TEST_SUPPORT.overwrite_committed_output(self, output_path)


func _remove_generated_test_file(path: String) -> void:
	_GENERATOR_OUTPUT_TEST_SUPPORT.remove_generated_file(self, path)


func _make_lobby_network_contract() -> GFNetworkContract:
	var slot_field: GFNetworkContractField = GFNetworkContractField.new()
	slot_field.field_name = &"slot"
	slot_field.value_type = GFNetworkContractField.ValueType.INT
	var ready_field: GFNetworkContractField = GFNetworkContractField.new()
	ready_field.field_name = &"ready"
	ready_field.value_type = GFNetworkContractField.ValueType.BOOL
	ready_field.required = false
	ready_field.default_value = false
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"player_ready"
	message_contract.channel_id = &"lobby"
	message_contract.fields = [slot_field, ready_field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = &"lobby"
	contract.messages = [message_contract]
	return contract


func _make_invalid_default_network_contract(contract_id: StringName) -> GFNetworkContract:
	var field: GFNetworkContractField = GFNetworkContractField.new()
	field.field_name = &"count"
	field.value_type = GFNetworkContractField.ValueType.INT
	field.required = false
	field.default_value = "invalid"
	var message_contract: GFNetworkContractMessage = GFNetworkContractMessage.new()
	message_contract.message_type = &"update"
	message_contract.fields = [field]
	var contract: GFNetworkContract = GFNetworkContract.new()
	contract.contract_id = contract_id
	contract.messages = [message_contract]
	return contract


func _poll_enet_until(
	host_backend: GFNetworkBackend,
	survivor: GFNetworkBackend,
	fixed_client: ENetConnection,
	observed: Callable
) -> bool:
	var deadline: int = Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		var _event: Array = fixed_client.service(0)
		survivor.poll(0.0)
		host_backend.poll(0.0)
		if GFVariantData.to_bool(observed.call()):
			return true
		OS.delay_msec(1)
	return false


func _snapshot_from_dictionary(source: Dictionary, key: Variant) -> GFNetworkSnapshot:
	var value: Variant = GFVariantData.get_option_value(source, key)
	if value is GFNetworkSnapshot:
		return value
	return null


func test_network_transfer_mode_inherits_and_each_override_is_local() -> void:
	var channel: GFNetworkChannel = GFNetworkChannel.new()
	assert_false(channel.build_send_options().has("transfer_mode"))
	channel.transfer_mode = MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED
	assert_eq(
		GFVariantData.get_option_int(
			channel.build_send_options(),
			"transfer_mode"
		),
		int(MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)
	)
	var options: Dictionary = channel.build_send_options({ "transfer_mode": MultiplayerPeer.TRANSFER_MODE_UNRELIABLE })
	assert_eq(
		GFVariantData.get_option_int(options, "transfer_mode"),
		int(MultiplayerPeer.TRANSFER_MODE_UNRELIABLE)
	)
	var peer: OfflineMultiplayerPeer = OfflineMultiplayerPeer.new()
	var backend: GFMultiplayerPeerNetworkBackend = GFMultiplayerPeerNetworkBackend.new()
	assert_eq(
		backend.adopt_peer(
			peer,
			{ "ownership": GFMultiplayerPeerNetworkBackend.Ownership.BORROWED, "role": GFMultiplayerPeerNetworkBackend.Role.SERVER }
		),
		OK
	)
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	assert_eq(
		backend.send_bytes(
			0,
			PackedByteArray([1]),
			options
		),
		OK
	)
	assert_eq(peer.transfer_mode, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	assert_eq(
		backend.send_bytes(
			0,
			PackedByteArray([2])
		),
		OK
	)
	assert_eq(peer.transfer_mode, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	backend.disconnect_backend()


func test_enet_listener_validates_bind_address_before_replacing_peer() -> void:
	var finder: PacketPeerUDP = PacketPeerUDP.new()
	assert_eq(
		finder.bind(0, "127.0.0.1"),
		OK
	)
	var port: int = finder.get_local_port()
	finder.close()
	var host: GFENetNetworkBackend = GFENetNetworkBackend.new()
	assert_eq(
		host.host({ "port": port, "bind_ip": "127.0.0.1" }),
		OK
	)
	assert_eq(
		GFVariantData.get_option_string(
			host.get_debug_snapshot(),
			"endpoint"
		),
		"127.0.0.1:%d" % port
	)
	assert_eq(
		host.host({ "port": port, "bind_ip": "not-an-ip" }),
		ERR_INVALID_PARAMETER
	)
	assert_true(
		GFVariantData.get_option_bool(
			host.get_debug_snapshot(),
			"available"
		)
	)
	host.disconnect_backend()
	assert_eq(
		host.host({ "port": port }),
		OK
	)
	assert_eq(
		GFVariantData.get_option_string(
			host.get_debug_snapshot(),
			"endpoint"
		),
		"*:%d" % port
	)
	host.disconnect_backend()


func test_packet_simulator_replays_delay_loss_duplicates_and_reordering() -> void:
	var sent: PackedInt64Array = PackedInt64Array(
		[
			0,
			0,
			1,
			2,
			3,
			4,
			5,
		]
	)
	var duplicated: Dictionary = GFNetworkPacketSimulator.schedule(
		sent,
		42,
		20,
		0,
		0,
		1000
	)
	var deliveries: Array = duplicated.deliveries
	assert_eq(
		deliveries.size(),
		14
	)
	var first_duplicate: Dictionary = deliveries[1]
	var original_index: int = first_duplicate.index
	var copy_number: int = first_duplicate.copy
	var next_time: int = deliveries[2].at_msec
	assert_eq(original_index, 0)
	assert_eq(copy_number, 1)
	assert_eq(next_time, 20)
	var lost: Dictionary = GFNetworkPacketSimulator.schedule(
		sent,
		42,
		20,
		0,
		1000
	)
	var dropped: PackedInt32Array = lost.dropped
	var surviving: Array = lost.deliveries
	assert_eq(
		dropped.size(),
		sent.size()
	)
	assert_true(surviving.is_empty())
	var replay: Dictionary = GFNetworkPacketSimulator.schedule(
		sent,
		42,
		100,
		100
	)
	assert_eq(
		replay,
		GFNetworkPacketSimulator.schedule(
			sent,
			42,
			100,
			100
		)
	)
	var previous: int = 0
	var moved: bool = false
	for index: int in sent.size():
		var row: Dictionary = replay.deliveries[index]
		var delivery_time: int = row.at_msec
		assert_gte(delivery_time, previous)
		assert_gte(
			delivery_time,
			sent[row.index]
		)
		previous = delivery_time
		moved = moved or row.index != index
	assert_true(moved)
	var unordered_ok: bool = GFNetworkPacketSimulator.schedule(
		PackedInt64Array([2, 1]),
		0,
		0
	).ok
	var invalid_loss_ok: bool = GFNetworkPacketSimulator.schedule(
		sent,
		0,
		0,
		0,
		1001
	).ok
	assert_false(unordered_ok)
	assert_false(invalid_loss_ok)
