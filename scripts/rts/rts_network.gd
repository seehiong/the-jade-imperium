extends Node
## LAN Multiplayer session, lobby, handshake, and Host-authoritative command router.
## Autoloaded as `RTSNetwork` (no `class_name RTSNetwork` to avoid autoload collision).

signal lobby_updated(lobby: Dictionary)
signal connection_state_changed(state: String, detail: String)
signal match_starting(payload: Dictionary)
signal all_peers_ready
signal peer_disconnected_in_match(reason: String)
signal reconnect_state_changed(active: bool, title: String, detail: String, can_retry: bool)
signal command_feedback(msg: String, good: bool)
signal ping_updated(ms: int)
## A chat line from either player (is_local: sent from this machine).
signal chat_received(text: String, color: Color, is_local: bool)
## A map ping from the other player (kind: PingMarker.Kind).
signal map_ping_received(pos: Vector3, kind: int)

const DEFAULT_PORT := 28960
const PROTOCOL_VERSION := 1
## Both players must run the same build: the version in project.godot plus a hash of every
## data file and map, so two builds that differ only in balance or a map never meet.
static var _build_id := ""


static func game_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))


## "0.1.0+3fa2c1d9": version + first 8 hex of SHA-256 over data/*.json and every .rtsmap.
static func build_id() -> String:
	if not _build_id.is_empty():
		return _build_id
	if OS.has_environment("JADE_TEST_BUILD_ID"):  # tests only: pretend to be another build
		_build_id = OS.get_environment("JADE_TEST_BUILD_ID")
		return _build_id
	var files: Array[String] = []
	for dir in ["res://data", "res://maps", "res://maps/campaign"]:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json") or f.ends_with(".rtsmap"):
				files.append(dir + "/" + f)
	files.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for f in files:
		ctx.update(f.to_utf8_buffer())
		ctx.update(FileAccess.get_file_as_bytes(f))
	_build_id = "%s+%s" % [game_version(), ctx.finish().hex_encode().substr(0, 8)]
	return _build_id
const RECONNECT_GRACE_SEC := 60.0
const RECONNECT_RETRY_INTERVAL := 2.0
const RECONNECT_CONNECT_STALL_SEC := 4.5
const ENET_TIMEOUT_LIMIT := 32
const ENET_TIMEOUT_MIN_MS := 10000
const ENET_TIMEOUT_MAX_MS := 25000
const ENET_PING_INTERVAL_MS := 500

enum Role { NONE, HOST, CLIENT }

var role: Role = Role.NONE
var peer: ENetMultiplayerPeer = null
var remote_peer_id: int = 0
var port: int = DEFAULT_PORT
var host_address: String = "127.0.0.1"
var match_active: bool = false
var match_seed: int = 0
var host_scene_ready: bool = false
var client_scene_ready: bool = false
var both_ready: bool = false
var ping_ms: int = -1
var _ping_timer: float = 0.0
var _active_game: Node = null
var _next_cmd_seq: int = 1
var _pending_exec_cmds: Array[Dictionary] = []
var _pending_state_events: Array[Dictionary] = []
var reconnect_grace_sec: float = RECONNECT_GRACE_SEC
var reconnect_active: bool = false
var _reconnect_remaining: float = 0.0
var _reconnect_retry_t: float = 0.0
var _reconnect_connect_t: float = 0.0
var _reconnect_ui_t: float = 0.0
var _reconnect_attempts: int = 0
var _saved_host_addr: String = "127.0.0.1"
var _saved_port: int = DEFAULT_PORT
var _saved_match_seed: int = 0
var _host_ended_deliberately: bool = false
var _draining_peers: Array[Dictionary] = []
var lobby: Dictionary = {}
var room_code: String = ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	lobby = _default_lobby()


func _exit_tree() -> void:
	_close_draining_peers()


func _close_draining_peers() -> void:
	for item in _draining_peers:
		var dp: ENetMultiplayerPeer = item.get("peer", null)
		if dp != null:
			dp.close()
	_draining_peers.clear()


func _default_lobby(p_map: String = "res://maps/jade_river_basin.rtsmap") -> Dictionary:
	return {
		"map_path": p_map,
		"start_age": 1,
		"start_resources": "standard",
		"host_settlement": "chinese",
		"host_sigil": "sigil_cn_qin",
		"host_color": Color(0.14, 0.28, 0.56),
		"host_ready": false,
		"client_connected": false,
		"client_settlement": "european",
		"client_sigil": "sigil_eu_lion",
		"client_color": Color(0.68, 0.16, 0.15),
		"client_ready": false,
	}


func is_multiplayer() -> bool:
	return role != Role.NONE and (peer != null or reconnect_active)


func is_host() -> bool:
	return role == Role.HOST


func is_client() -> bool:
	return role == Role.CLIENT


func local_team() -> int:
	return TeamColors.ENEMY if role == Role.CLIENT else TeamColors.PLAYER


func is_match_running() -> bool:
	return is_multiplayer() and match_active


func local_lan_ips() -> PackedStringArray:
	var out: PackedStringArray = []
	for addr in IP.get_local_addresses():
		if addr.contains(".") and not addr.begins_with("127.") and not addr.begins_with("169.254."):
			if not out.has(addr):
				out.append(addr)
	return out


func _wire_multiplayer_signals() -> void:
	var mp := multiplayer
	if not mp.peer_connected.is_connected(_on_peer_connected):
		mp.peer_connected.connect(_on_peer_connected)
	if not mp.peer_disconnected.is_connected(_on_peer_disconnected):
		mp.peer_disconnected.connect(_on_peer_disconnected)
	if not mp.connected_to_server.is_connected(_on_connected_to_server):
		mp.connected_to_server.connect(_on_connected_to_server)
	if not mp.connection_failed.is_connected(_on_connection_failed):
		mp.connection_failed.connect(_on_connection_failed)
	if not mp.server_disconnected.is_connected(_on_server_disconnected):
		mp.server_disconnected.connect(_on_server_disconnected)


func host_lan(listen_port: int = DEFAULT_PORT, p_map_path: String = "res://maps/jade_river_basin.rtsmap") -> Error:
	_close_draining_peers()
	disconnect_session(false)
	_wire_multiplayer_signals()
	var ep := ENetMultiplayerPeer.new()
	var err := ep.create_server(listen_port, 1)
	if err != OK:
		connection_state_changed.emit("error", "Could not listen on port %d (%s)" % [listen_port, error_string(err)])
		return err
	peer = ep
	role = Role.HOST
	port = listen_port
	host_address = "127.0.0.1"
	remote_peer_id = 0
	match_active = false
	multiplayer.multiplayer_peer = ep
	lobby = _default_lobby(p_map_path)
	connection_state_changed.emit("hosting", "Listening on port %d" % listen_port)
	lobby_updated.emit(lobby.duplicate(true))
	return OK


func join_lan(addr: String = "127.0.0.1", connect_port: int = DEFAULT_PORT) -> Error:
	_close_draining_peers()
	disconnect_session(false)
	_wire_multiplayer_signals()
	var clean_addr := addr.strip_edges()
	if clean_addr.is_empty():
		clean_addr = "127.0.0.1"
	var ep := ENetMultiplayerPeer.new()
	var err := ep.create_client(clean_addr, connect_port)
	if err != OK:
		connection_state_changed.emit("error", "Could not connect to %s:%d (%s)" % [clean_addr, connect_port, error_string(err)])
		return err
	peer = ep
	role = Role.CLIENT
	port = connect_port
	host_address = clean_addr
	remote_peer_id = 0
	match_active = false
	multiplayer.multiplayer_peer = ep
	lobby = _default_lobby()
	connection_state_changed.emit("connecting", "Connecting to %s:%d..." % [clean_addr, connect_port])
	lobby_updated.emit(lobby.duplicate(true))
	return OK


func disconnect_session(emit_notice: bool = true) -> void:
	var draining_host_peer: ENetMultiplayerPeer = null
	if is_host() and match_active and remote_peer_id != 0 and peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_rpc_host_ended_match.rpc_id(remote_peer_id)
		multiplayer.poll()
		if peer.host != null:
			peer.host.flush()
		draining_host_peer = peer
	if peer != null and peer != draining_host_peer:
		peer.close()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer = null
	peer = null
	if draining_host_peer != null:
		_draining_peers.append({"peer": draining_host_peer, "t": 0.18})
	role = Role.NONE
	remote_peer_id = 0
	match_active = false
	room_code = ""
	match_seed = 0
	host_scene_ready = false
	client_scene_ready = false
	both_ready = false
	ping_ms = -1
	_ping_timer = 0.0
	_active_game = null
	_next_cmd_seq = 1
	_pending_exec_cmds.clear()
	_pending_state_events.clear()
	reconnect_active = false
	_reconnect_remaining = 0.0
	_reconnect_retry_t = 0.0
	_reconnect_connect_t = 0.0
	_reconnect_ui_t = 0.0
	_reconnect_attempts = 0
	_saved_match_seed = 0
	_host_ended_deliberately = false
	if get_tree() != null:
		get_tree().paused = false
	reconnect_state_changed.emit(false, "", "", false)
	lobby = _default_lobby()
	if emit_notice:
		connection_state_changed.emit("idle", "")


func _tune_enet_peer(peer_id: int) -> void:
	if peer == null:
		return
	var ep: ENetPacketPeer = peer.get_peer(peer_id)
	if ep != null:
		ep.set_timeout(ENET_TIMEOUT_LIMIT, ENET_TIMEOUT_MIN_MS, ENET_TIMEOUT_MAX_MS)
		ep.ping_interval(ENET_PING_INTERVAL_MS)


func host_set_map(path: String) -> void:
	if not is_host() or match_active:
		return
	lobby["map_path"] = path
	lobby["host_ready"] = false
	lobby["client_ready"] = false
	lobby_updated.emit(lobby.duplicate(true))
	if remote_peer_id != 0:
		_rpc_sync_lobby.rpc_id(remote_peer_id, lobby)


## Host only: match options (starting Age 1..5, starting resources preset id).
func host_set_options(p_start_age: int, p_start_resources: String) -> void:
	if not is_host() or match_active:
		return
	lobby["start_age"] = clampi(p_start_age, 1, 5)
	lobby["start_resources"] = p_start_resources
	lobby["host_ready"] = false
	lobby["client_ready"] = false
	lobby_updated.emit(lobby.duplicate(true))
	if remote_peer_id != 0:
		_rpc_sync_lobby.rpc_id(remote_peer_id, lobby)


func set_local_profile(settlement: String, sigil: String, color: Color) -> void:
	if is_host():
		if remote_peer_id != 0 and color.is_equal_approx(lobby["client_color"]):
			return  # taken by the guest (the lobby greys it out)
		if remote_peer_id != 0 and settlement == str(lobby["client_settlement"]) and sigil == str(lobby["client_sigil"]):
			return
		lobby["host_settlement"] = settlement
		lobby["host_sigil"] = sigil
		lobby["host_color"] = color
		lobby["host_ready"] = false
		lobby_updated.emit(lobby.duplicate(true))
		if remote_peer_id != 0:
			_rpc_sync_lobby.rpc_id(remote_peer_id, lobby)
	elif is_client():
		lobby["client_settlement"] = settlement
		lobby["client_sigil"] = sigil
		lobby["client_color"] = color
		lobby["client_ready"] = false
		lobby_updated.emit(lobby.duplicate(true))
		if peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			_rpc_client_profile.rpc_id(1, settlement, sigil, color, false)


func set_local_ready(ready: bool) -> void:
	if is_host():
		lobby["host_ready"] = ready
		lobby_updated.emit(lobby.duplicate(true))
		if remote_peer_id != 0:
			_rpc_sync_lobby.rpc_id(remote_peer_id, lobby)
	elif is_client():
		lobby["client_ready"] = ready
		lobby_updated.emit(lobby.duplicate(true))
		if peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			_rpc_client_profile.rpc_id(1, str(lobby["client_settlement"]), str(lobby["client_sigil"]), lobby["client_color"], ready)


func host_start_match() -> String:
	if not is_host():
		return "Only Host can start the match"
	if remote_peer_id == 0 or not bool(lobby.get("client_connected", false)):
		return "Waiting for a Guest to connect"
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var seed_val := maxi(1, int(rng.randi() & 0x7FFFFFFF))
	var payload := lobby.duplicate(true)
	payload["match_seed"] = seed_val
	payload["protocol"] = PROTOCOL_VERSION
	_rpc_start_match.rpc(payload)
	return ""


const CHAT_MAX_LEN := 120


## Sends a chat line to the other player and echoes it locally. Returns false if not sent.
func send_chat(text: String) -> bool:
	var t := text.strip_edges().substr(0, CHAT_MAX_LEN)
	if t.is_empty():
		return false
	var col: Color = lobby.get("client_color" if is_client() else "host_color", Color.WHITE)
	chat_received.emit(t, col, true)
	if is_multiplayer() and remote_peer_id != 0 and peer != null:
		_rpc_chat.rpc_id(remote_peer_id, t)
	return true


func send_map_ping(pos: Vector3, kind: int) -> void:
	if is_multiplayer() and remote_peer_id != 0 and peer != null:
		_rpc_map_ping.rpc_id(remote_peer_id, pos, clampi(kind, 0, 2))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_map_ping(pos: Vector3, kind: int) -> void:
	if multiplayer.get_remote_sender_id() != remote_peer_id:
		return
	map_ping_received.emit(pos, clampi(kind, 0, 2))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_chat(text: String) -> void:
	if multiplayer.get_remote_sender_id() != remote_peer_id:
		return  # only the peer in this session may talk
	var t := text.strip_edges().substr(0, CHAT_MAX_LEN)
	if t.is_empty():
		return
	var col: Color = lobby.get("host_color" if is_client() else "client_color", Color.WHITE)
	chat_received.emit(t, col, false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hello(proto_ver: int, build: String) -> void:
	if not is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	if proto_ver != PROTOCOL_VERSION or build != build_id():
		_reject(sender, build)
		return
	if sender == remote_peer_id:
		_rpc_sync_lobby.rpc_id(sender, lobby)


## Tell a guest on another build why, then drop it (after a moment, so the message arrives).
func _reject(sender: int, their_build: String) -> void:
	var why := "Game versions differ: the host runs %s, you run %s. Both players need the same build." % [build_id(), their_build]
	_rpc_rejected.rpc_id(sender, why)
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		if peer != null and sender != remote_peer_id:
			peer.disconnect_peer(sender, false))
	if sender == remote_peer_id:
		remote_peer_id = 0
		lobby["client_connected"] = false
		lobby_updated.emit(lobby)
	push_warning("Rejected a guest on build %s (ours %s)" % [their_build, build_id()])


@rpc("authority", "call_remote", "reliable")
func _rpc_rejected(reason: String) -> void:
	connection_state_changed.emit("error", reason)
	disconnect_session(false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_profile(settlement: String, sigil: String, color: Color, ready: bool) -> void:
	if not is_host() or match_active:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != remote_peer_id:
		return
	# Colours are unique per player (sigils too in a mirror match): a guest asking for the
	# host's gets the first free one instead.
	if color.is_equal_approx(lobby["host_color"]):
		color = TeamColors.free_choice(lobby["host_color"])
	lobby["client_settlement"] = settlement
	lobby["client_sigil"] = sigil
	lobby["client_color"] = color
	lobby["client_ready"] = ready
	lobby_updated.emit(lobby.duplicate(true))
	_rpc_sync_lobby.rpc_id(sender, lobby)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_lobby(state: Dictionary) -> void:
	if not is_client():
		return
	lobby = state.duplicate(true)
	lobby_updated.emit(lobby.duplicate(true))


@rpc("authority", "call_local", "reliable")
func _rpc_start_match(payload: Dictionary) -> void:
	lobby = payload.duplicate(true)
	match_active = true
	match_seed = int(payload.get("match_seed", 1))
	_saved_host_addr = host_address
	_saved_port = port
	_saved_match_seed = match_seed
	_host_ended_deliberately = false
	reconnect_active = false
	host_scene_ready = false
	client_scene_ready = false
	both_ready = false
	ping_ms = -1
	_ping_timer = 0.0
	_next_cmd_seq = 1
	_pending_exec_cmds.clear()
	_pending_state_events.clear()

	RTSGame.reset_launch_config()
	RTSGame.map_path = str(payload.get("map_path", "res://maps/jade_river_basin.rtsmap"))
	RTSGame.launch_config["start_age"] = int(payload.get("start_age", 1))
	RTSGame.launch_config["start_resources"] = str(payload.get("start_resources", "standard"))
	RTSGame.player_settlement = str(payload.get("host_settlement", "chinese"))
	RTSGame.player_sigil = str(payload.get("host_sigil", "sigil_cn_qin"))
	RTSGame.player_color = payload.get("host_color", Color(0.14, 0.28, 0.56))
	RTSGame.enemy_settlement = str(payload.get("client_settlement", "european"))
	RTSGame.enemy_sigil = str(payload.get("client_sigil", "sigil_eu_lion"))
	RTSGame.enemy_color = payload.get("client_color", Color(0.68, 0.16, 0.15))
	RTSGame.local_team = local_team()
	TeamColors.local_team = RTSGame.local_team
	RTSGame.side2_is_human = true
	RTSGame.player_ai_enabled = false
	RTSGame.multiplayer_mode = true
	RTSGame.match_seed = match_seed
	match_starting.emit(payload.duplicate(true))


func bind_game(game: Node) -> void:
	_active_game = game
	if _active_game != null:
		if not _pending_exec_cmds.is_empty():
			var queued := _pending_exec_cmds.duplicate()
			_pending_exec_cmds.clear()
			for c in queued:
				_active_game.call("apply_network_command", c, false)
		if not _pending_state_events.is_empty():
			var evs := _pending_state_events.duplicate()
			_pending_state_events.clear()
			for ev in evs:
				_active_game.call("apply_network_event", ev)


func unbind_game(game: Node) -> void:
	if _active_game == game:
		_active_game = null


func notify_game_scene_ready() -> void:
	if not is_multiplayer():
		return
	if is_host():
		host_scene_ready = true
		_check_both_ready()
	elif is_client():
		_rpc_client_scene_ready.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_scene_ready() -> void:
	if not is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != remote_peer_id:
		return
	client_scene_ready = true
	_check_both_ready()


func _check_both_ready() -> void:
	if is_host() and host_scene_ready and client_scene_ready and not both_ready:
		_rpc_all_peers_ready.rpc()


@rpc("authority", "call_local", "reliable")
func _rpc_all_peers_ready() -> void:
	both_ready = true
	_ping_timer = 0.0
	if is_client() and peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_rpc_ping.rpc_id(1, Time.get_ticks_msec(), ping_ms)
	all_peers_ready.emit()


func _process(delta: float) -> void:
	if not _draining_peers.is_empty():
		var keep: Array[Dictionary] = []
		for item in _draining_peers:
			var dp: ENetMultiplayerPeer = item.get("peer", null)
			var t: float = float(item.get("t", 0.0)) - delta
			if dp != null:
				if dp.host != null:
					dp.host.service(0)
				if t <= 0.0:
					dp.close()
				else:
					item["t"] = t
					keep.append(item)
		_draining_peers = keep
	if reconnect_active:
		_reconnect_remaining -= delta
		if _reconnect_remaining <= 0.0:
			_abort_reconnect_timeout()
			return
		if is_client() and match_active:
			if peer == null:
				_reconnect_retry_t -= delta
				if _reconnect_retry_t <= 0.0:
					_attempt_client_reconnect()
			elif peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING:
				_reconnect_connect_t += delta
				if _reconnect_connect_t >= RECONNECT_CONNECT_STALL_SEC:
					_attempt_client_reconnect()
		_reconnect_ui_t += delta
		if _reconnect_ui_t >= 0.5:
			_reconnect_ui_t = 0.0
			var title := "Connection Lost — Waiting for Opponent" if is_host() else "Connection Lost — Reconnecting..."
			reconnect_state_changed.emit(true, title, _format_reconnect_body(), is_client() and (peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED))
		return
	if is_client() and is_match_running() and both_ready and peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_ping_timer += delta
		if _ping_timer >= 1.0:
			_ping_timer = 0.0
			_rpc_ping.rpc_id(1, Time.get_ticks_msec(), ping_ms)


func _format_reconnect_body() -> String:
	var secs := maxi(0, ceili(_reconnect_remaining))
	if is_host():
		return "Waiting for opponent to reconnect... (%ds remaining)\nThe match is paused and will resume automatically." % secs
	return "Attempting to reconnect to %s:%d (Attempt %d · %ds remaining)\nThe match is paused and will resume automatically." % [_saved_host_addr, _saved_port, maxi(1, _reconnect_attempts), secs]


func _enter_reconnect_pause(as_host: bool) -> void:
	reconnect_active = true
	_reconnect_remaining = reconnect_grace_sec
	_reconnect_ui_t = 0.0
	_reconnect_connect_t = 0.0
	_reconnect_retry_t = 0.4 if not as_host else 0.0
	_reconnect_attempts = 0
	if get_tree() != null:
		get_tree().paused = true
	var title := "Connection Lost — Waiting for Opponent" if as_host else "Connection Lost — Reconnecting..."
	reconnect_state_changed.emit(true, title, _format_reconnect_body(), not as_host)


func _attempt_client_reconnect() -> void:
	if not is_client() or not reconnect_active:
		return
	if peer != null:
		peer.close()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer = null
	peer = null
	_reconnect_attempts += 1
	_reconnect_connect_t = 0.0
	_reconnect_retry_t = RECONNECT_RETRY_INTERVAL
	var ep := ENetMultiplayerPeer.new()
	var err := ep.create_client(_saved_host_addr, _saved_port)
	if err == OK:
		peer = ep
		multiplayer.multiplayer_peer = ep
	reconnect_state_changed.emit(true, "Connection Lost — Reconnecting...", _format_reconnect_body(), true)


func retry_reconnect_now() -> void:
	if is_client() and reconnect_active:
		_attempt_client_reconnect()


func _abort_reconnect_timeout() -> void:
	var was_host := is_host()
	var secs := int(reconnect_grace_sec)
	reconnect_active = false
	_reconnect_remaining = 0.0
	if get_tree() != null:
		get_tree().paused = false
	reconnect_state_changed.emit(false, "", "", false)
	if was_host:
		match_active = false
		peer_disconnected_in_match.emit("Opponent failed to reconnect within %d seconds." % secs)
	else:
		disconnect_session(false)
		peer_disconnected_in_match.emit("Could not reconnect to Host within %d seconds." % secs)


## Test / diagnostic helper: drops the client's ENet link cleanly mid-match to exercise auto-reconnect.
func simulate_client_drop() -> void:
	if not is_client() or not match_active:
		return
	if peer != null:
		var ep: ENetPacketPeer = peer.get_peer(1)
		if ep != null:
			ep.peer_disconnect_now(0)
			if peer.host != null:
				peer.host.flush()
		peer.close()
		peer = null
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer = null
	_on_server_disconnected()


func submit_command(cmd: Dictionary) -> String:
	if not is_multiplayer():
		return "Not in multiplayer"
	if is_host():
		return _host_validate_and_dispatch(TeamColors.PLAYER, cmd)
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return "Not connected to Host"
	_rpc_client_command.rpc_id(1, cmd.duplicate(true))
	return ""


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_command(cmd: Dictionary) -> void:
	if not is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != remote_peer_id:
		return
	_host_validate_and_dispatch(TeamColors.ENEMY, cmd)


func _host_validate_and_dispatch(sender_team: int, raw_cmd: Dictionary) -> String:
	if _active_game == null or not is_instance_valid(_active_game):
		return "Match not ready"
	var cmd := raw_cmd.duplicate(true)
	cmd["team"] = sender_team
	cmd["seq"] = _next_cmd_seq
	var res: Variant = _active_game.call("apply_network_command", cmd, true)
	if not (res is Dictionary):
		return "Command error"
	var res_dict := res as Dictionary
	if not bool(res_dict.get("ok", false)):
		var err := str(res_dict.get("err", "Command rejected"))
		if sender_team == TeamColors.ENEMY and remote_peer_id != 0 and not err.is_empty():
			_rpc_command_feedback.rpc_id(remote_peer_id, err, false)
		return err
	_next_cmd_seq += 1
	if remote_peer_id != 0:
		var toast_msg := str(res_dict.get("toast", ""))
		if sender_team == TeamColors.ENEMY and not toast_msg.is_empty():
			_rpc_command_feedback.rpc_id(remote_peer_id, toast_msg, bool(res_dict.get("toast_good", true)))
	return ""


func send_unit_snapshot(snap: Dictionary) -> void:
	if is_host() and both_ready and remote_peer_id != 0:
		_rpc_unit_snapshot.rpc_id(remote_peer_id, snap)


func send_world_snapshot(snap: Dictionary) -> void:
	if is_host() and both_ready and remote_peer_id != 0:
		_rpc_world_snapshot.rpc_id(remote_peer_id, snap)


func send_state_event(ev: Dictionary) -> void:
	if is_host() and match_active and remote_peer_id != 0:
		_rpc_state_event.rpc_id(remote_peer_id, ev)


func send_fx_event(fx: Dictionary) -> void:
	if is_host() and both_ready and remote_peer_id != 0:
		_rpc_fx_event.rpc_id(remote_peer_id, fx)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_unit_snapshot(snap: Dictionary) -> void:
	if is_client() and _active_game != null and is_instance_valid(_active_game):
		_active_game.call("apply_unit_snapshot", snap)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_world_snapshot(snap: Dictionary) -> void:
	if is_client() and _active_game != null and is_instance_valid(_active_game):
		_active_game.call("apply_world_snapshot", snap)


@rpc("authority", "call_remote", "reliable")
func _rpc_state_event(ev: Dictionary) -> void:
	if not is_client():
		return
	if _active_game == null or not is_instance_valid(_active_game):
		_pending_state_events.append(ev)
		return
	_active_game.call("apply_network_event", ev)


@rpc("authority", "call_remote", "unreliable")
func _rpc_fx_event(fx: Dictionary) -> void:
	if is_client() and _active_game != null and is_instance_valid(_active_game):
		_active_game.call("apply_fx_event", fx)


@rpc("any_peer", "call_remote", "unreliable")
func _rpc_ping(client_msec: int, client_last_ping: int) -> void:
	if not is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != remote_peer_id:
		return
	if client_last_ping >= 0:
		ping_ms = client_last_ping
		ping_updated.emit(ping_ms)
	_rpc_pong.rpc_id(sender, client_msec)


@rpc("authority", "call_remote", "unreliable")
func _rpc_pong(client_msec: int) -> void:
	if not is_client():
		return
	var rtt := maxi(0, Time.get_ticks_msec() - client_msec)
	ping_ms = rtt if ping_ms < 0 else roundi(lerpf(float(ping_ms), float(rtt), 0.35))
	ping_updated.emit(ping_ms)


@rpc("authority", "call_remote", "reliable")
func _rpc_exec_command(cmd: Dictionary) -> void:
	if not is_client():
		return
	if _active_game == null or not is_instance_valid(_active_game):
		_pending_exec_cmds.append(cmd)
		return
	_active_game.call("apply_network_command", cmd, false)


@rpc("authority", "call_remote", "reliable")
func _rpc_host_ended_match() -> void:
	if not is_client():
		return
	_host_ended_deliberately = true
	var was_match := match_active
	disconnect_session(false)
	if was_match:
		peer_disconnected_in_match.emit("Host ended the session.")


@rpc("any_peer", "call_remote", "reliable")
func _rpc_rejoin_match(proto_ver: int, seed_val: int, build: String) -> void:
	if not is_host() or not match_active or not reconnect_active or remote_peer_id != 0:
		return
	var sender := multiplayer.get_remote_sender_id()
	if proto_ver != PROTOCOL_VERSION or seed_val != _saved_match_seed or build != build_id():
		if peer != null:
			peer.disconnect_peer(sender, false)
		return
	remote_peer_id = sender
	lobby["client_connected"] = true
	_tune_enet_peer(sender)
	_reconnect_remaining = maxf(_reconnect_remaining, 15.0)
	reconnect_state_changed.emit(true, "Opponent Reconnected", "Synchronizing match state...", false)
	if _active_game != null and is_instance_valid(_active_game):
		var full_snap: Dictionary = _active_game.call("build_full_resync_snapshot")
		_rpc_full_resync.rpc_id(sender, full_snap)
	else:
		_rpc_resume_after_reconnect.rpc()


@rpc("authority", "call_remote", "reliable")
func _rpc_full_resync(full_snap: Dictionary) -> void:
	if not is_client() or not match_active:
		return
	if _active_game != null and is_instance_valid(_active_game):
		_active_game.call("apply_full_resync", full_snap)
	_rpc_rejoin_ready.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_rejoin_ready() -> void:
	if not is_host() or not match_active or multiplayer.get_remote_sender_id() != remote_peer_id:
		return
	_rpc_resume_after_reconnect.rpc()


@rpc("authority", "call_local", "reliable")
func _rpc_resume_after_reconnect() -> void:
	reconnect_active = false
	both_ready = true
	client_scene_ready = true
	_reconnect_remaining = 0.0
	_ping_timer = 0.0
	if get_tree() != null:
		get_tree().paused = false
	reconnect_state_changed.emit(false, "", "", false)
	if is_client() and peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_rpc_ping.rpc_id(1, Time.get_ticks_msec(), ping_ms)
	if _active_game != null and is_instance_valid(_active_game):
		_active_game.call("on_network_resumed")


@rpc("authority", "call_remote", "reliable")
func _rpc_command_feedback(msg: String, good: bool) -> void:
	command_feedback.emit(msg, good)


func _on_peer_connected(id: int) -> void:
	if not is_host():
		return
	if remote_peer_id != 0 or (match_active and not reconnect_active):
		if peer != null:
			peer.disconnect_peer(id, true)
		return
	_tune_enet_peer(id)
	if match_active and reconnect_active:
		return
	remote_peer_id = id
	lobby["client_connected"] = true
	lobby["client_ready"] = false
	connection_state_changed.emit("connected", "Guest connected (Peer %d)" % id)
	lobby_updated.emit(lobby.duplicate(true))
	_rpc_sync_lobby.rpc_id(id, lobby)


func _on_peer_disconnected(id: int) -> void:
	if is_host() and id == remote_peer_id:
		remote_peer_id = 0
		lobby["client_connected"] = false
		lobby["client_ready"] = false
		if match_active:
			client_scene_ready = false
			both_ready = false
			ping_ms = -1
			_enter_reconnect_pause(true)
		else:
			connection_state_changed.emit("hosting", "Guest left. Listening on port %d" % port)
			lobby_updated.emit(lobby.duplicate(true))


func _on_connected_to_server() -> void:
	if not is_client():
		return
	_tune_enet_peer(1)
	if match_active and reconnect_active:
		remote_peer_id = 1
		reconnect_state_changed.emit(true, "Reconnected — Synchronizing", "Connected to Host. Restoring match state...", false)
		_rpc_rejoin_match.rpc_id(1, PROTOCOL_VERSION, _saved_match_seed, build_id())
		return
	remote_peer_id = 1
	connection_state_changed.emit("connected", "Connected to %s:%d" % [host_address, port])
	_rpc_hello.rpc_id(1, PROTOCOL_VERSION, build_id())
	_rpc_client_profile.rpc_id(1, str(lobby["client_settlement"]), str(lobby["client_sigil"]), lobby["client_color"], bool(lobby["client_ready"]))


func _on_connection_failed() -> void:
	if not is_client():
		return
	if reconnect_active and match_active:
		if peer != null:
			peer.close()
			peer = null
		if multiplayer.multiplayer_peer != null:
			multiplayer.multiplayer_peer = null
		_reconnect_retry_t = RECONNECT_RETRY_INTERVAL
		_reconnect_connect_t = 0.0
		reconnect_state_changed.emit(true, "Connection Lost — Reconnecting...", _format_reconnect_body(), true)
		return
	var target := "%s:%d" % [host_address, port]
	disconnect_session(false)
	connection_state_changed.emit("error", "Could not connect to %s" % target)


func _on_server_disconnected() -> void:
	if not is_client():
		return
	if match_active and not _host_ended_deliberately:
		if peer != null:
			peer.close()
			peer = null
		if multiplayer.multiplayer_peer != null:
			multiplayer.multiplayer_peer = null
		remote_peer_id = 0
		both_ready = false
		ping_ms = -1
		if not reconnect_active:
			_enter_reconnect_pause(false)
		else:
			_reconnect_retry_t = RECONNECT_RETRY_INTERVAL
			_reconnect_connect_t = 0.0
			reconnect_state_changed.emit(true, "Connection Lost — Reconnecting...", _format_reconnect_body(), true)
		return
	var was_match := match_active
	disconnect_session(false)
	if was_match:
		peer_disconnected_in_match.emit("Host ended the session.")
	else:
		connection_state_changed.emit("error", "Disconnected from Host.")
