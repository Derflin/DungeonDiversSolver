class_name MapState
extends RefCounted


## Signal for communicating that a room instance inside a map state has been created along with it's [param room_coords] coordinates and the [param room_instance_data] itself.
signal room_created(room_coords: Vector2i, room_instance_data: RoomInstanceData)
## Signal for communicating that a room instance inside a map state has been deleted along with it's [param room_coords] coordinates.
signal room_deleted(room_coords: Vector2i)
## Signal for communicating that a room instance inside a map state has been updated along with it's [param room_coords] coordinates.
signal room_updated(room_coords: Vector2i)
## Signal for communicating that a room state has been changed.
signal room_state_changed()


var room_instances: Dictionary[Vector2i, RoomInstanceData] = {}


func _init(ignore_default_init: bool = false) -> void:
	if ignore_default_init:
		return
	
	# Connect internal signal for updating map state
	room_state_changed.connect(_on_room_state_changed)
	
	# Connect game settings map_grid_size_parameter_changed signal
	GameSettings.map_grid_size_parameter_changed.connect(_on_game_settings_map_grid_size_parameter_changed)


func copy() -> MapState:
	# Create a clean new map state for copying data into without any handles/signals
	var result := MapState.new(true)
	
	# Deep copy all existing room instances 
	for cur_coords in room_instances:
		var room_instance_data := room_instances[cur_coords]
		result.room_instances[cur_coords] = room_instance_data.copy()
	
	return result


## Checks if the room instance exists for the provided [param room_coords] coordinates.
func has_room_coords(room_coords: Vector2i) -> bool:
	return room_coords in room_instances and room_instances[room_coords] != null


## Returns a list of all room coords for which a room instance exists.
func get_all_room_coords() -> Array[Vector2i]:
	var all_room_coords: Array[Vector2i] = room_instances.keys()
	return all_room_coords


## Returns room instance for the provided [param room_coords] coordinates if it exists, otherwise returns [code]null[/code].
func get_room_instance(room_coords: Vector2i) -> RoomInstanceData:
	if not has_room_coords(room_coords):
		return null
	
	return room_instances[room_coords]


## Creates an empty default room instance for the provided [param room_coords] coordinates.
func create_and_save_empty_room(room_coords: Vector2i) -> void:
	var default_room_instance_data = RoomInstanceData.new()
	create_room(room_coords, default_room_instance_data)


## Creates an empty default room instance for the provided [param room_coords] coordinates and assigns secret room type to it based on the provided [param secret_type_kind] kind.
## If the [param secret_type_kind] kind wouldn't be found inside the GameData catalogue, then it will fallback to calling [method create_and_save_empty_room] function with the provided [param room_coords].
func create_and_save_secret_room(room_coords: Vector2i, secret_type_kind: RoomSecretType.Kind) -> void:
	# Collect selected room secret type kind
	var room_secret_type = GameData.room_secret_types.get_type(secret_type_kind)
	if room_secret_type == null:
		create_and_save_empty_room(room_coords)
		return
	
	# Initialize the secret room instance data
	var secret_room_instance_data = RoomInstanceData.new()
	secret_room_instance_data.secret_type = room_secret_type
	create_room(room_coords, secret_room_instance_data)


## Create a room for the provided [param room_coords] coordinates using the provided [param room_instance_data].
## If [param replace] is [code]true[/code], then if the room already exists, it will first delete it and then create a new one, otherwise it will skip processing.
## If [param trigger_room_state_changed_signal] is [code]true[/code], then it will emit a [signal room_state_changed] signal.
## If [param synchronize_connections] is [code]true[/code], reciprocal connections are reconciled against already existing neighbors while outward-facing connections are preserved.
## Set [param synchronize_connections] to [code]false[/code] during bulk restoration and call [method reconcile_all_room_connections] afterward
func create_room(room_coords: Vector2i, room_instance_data: RoomInstanceData, replace: bool = false, trigger_room_state_changed_signal: bool = true, synchronize_connections: bool = true) -> void:
	# Validate the incoming room data and handle optional replacement.
	if room_instance_data == null:
		return
	if has_room_coords(room_coords):
		if not replace:
			return
		delete_room(room_coords, false)
	
	# Register the authoritative data before reconciling neighboring connections.
	room_instances[room_coords] = room_instance_data
	var changed_neighbors: Array[Vector2i] = []
	if synchronize_connections:
		changed_neighbors = _synchronize_connections_for_created_room(room_coords)
	
	# Notify visual owners after all relevant connection flags have been updated.
	room_created.emit(room_coords, room_instance_data)
	for neighbor_coords in changed_neighbors:
		room_updated.emit(neighbor_coords)
	if trigger_room_state_changed_signal:
		room_state_changed.emit()


## Delete an existing room for the provided [param room_coords] coordinates.
## If [param trigger_room_state_changed_signal] is [code]true[/code], then it will emit a [signal room_state_changed] signal.
func delete_room(room_coords: Vector2i, trigger_room_state_changed_signal: bool = true) -> void:
	if not has_room_coords(room_coords):
		return
	
	room_instances.erase(room_coords)
	
	room_deleted.emit(room_coords)
	if trigger_room_state_changed_signal:
		room_state_changed.emit()


## Delete all existing rooms.
func delete_all_rooms() -> void:
	for room_coords: Vector2i in room_instances.keys():
		room_instances.erase(room_coords)
		room_deleted.emit(room_coords)
	room_state_changed.emit()


## Updates an existing room for the provided [param room_coords] coordinates by modifying it's barricades configuration.
## Uses [param barricade_direction] and [param state] to determine, which barricade direction flag should be set and in which state.
func update_room_set_barricade(room_coords: Vector2i, barricade_direction: RoomInstanceData.BarricadeDirectionFlags, state: bool) -> void:
	var room_instance_data := get_room_instance(room_coords)
	if room_instances == null:
		return
	
	var changed: bool = false
	if state and not room_instance_data.has_barricade(barricade_direction):
		room_instance_data.enable_barricade(barricade_direction)
		changed = true
	elif not state and room_instance_data.has_barricade(barricade_direction):
		room_instance_data.disable_barricade(barricade_direction)
		changed = true
	
	if changed:
		room_updated.emit(room_coords)
		room_state_changed.emit()


## Updates an existing room for the provided [param room_coords] coordinates by modifying it's connections configuration.
## Also sets the opposite room connection direction for the neighbouring room set in the the connection direction if it exists.
## Uses [param connection_direction] and [param state] to determine, which connection direction flag should be set and in which state.
func update_room_set_connection(room_coords: Vector2i, connection_direction: RoomInstanceData.ConnectionDirectionFlags, state: bool) -> void:
	# Validate the requested room and ensure exactly one direction was specified.
	var room_data := get_room_instance(room_coords)
	if room_data == null or not RoomConnectionDirections.is_single_direction(connection_direction):
		return
	
	# Resolve the opposite endpoint, if a neighboring room exists.
	var neighbor_coords := room_coords + RoomConnectionDirections.get_offset(connection_direction)
	var neighbor_data := get_room_instance(neighbor_coords)
	if state and neighbor_data != null and neighbor_data.has_secret_type():
		push_warning("Cannot enable a connection into an existing secret room at %s." % str(neighbor_coords))
		return
	
	# Change the source flag and the neighbor's reciprocal flag as one operation.
	var source_changed := _set_connection_flag_if_needed(room_data, connection_direction, state)
	var neighbor_changed := false
	if neighbor_data != null:
		var opposite := RoomConnectionDirections.get_opposite(connection_direction)
		neighbor_changed = _set_connection_flag_if_needed(neighbor_data, opposite, state)
	
	# Emit notifications only for rooms whose saved data actually changed.
	if source_changed:
		room_updated.emit(room_coords)
	if neighbor_changed:
		room_updated.emit(neighbor_coords)
	if source_changed or neighbor_changed:
		room_state_changed.emit()


#region Connection State Synchronization

## Sets [param direction] on [param room_data] to the requested [param state], without emitting signals or modifying neighboring rooms.
## Returns [code]true[/code] only when the stored connection flag changed.
func _set_connection_flag_if_needed(room_data: RoomInstanceData, direction: int, state: bool) -> bool:
	# Avoid redundant writes and unnecessary room-update notifications.
	if room_data.has_connection(direction) == state:
		return false
	
	# Apply the requested change to the authoritative room data.
	if state:
		room_data.enable_connection(direction)
	else:
		room_data.disable_connection(direction)
	return true


## Reconciles the newly created room at [param room_coords] with existing adjacent rooms in every supported direction.
## For ordinary rooms, an enabled connection on either side enables both reciprocal flags; connections toward empty cells remain unchanged.
## Existing secret rooms take precedence over incoming connections and remain disconnected.
## Returns the coordinates of existing neighboring rooms whose flags changed, so their visuals can be updated after creation.
func _synchronize_connections_for_created_room(room_coords: Vector2i) -> Array[Vector2i]:
	var changed_neighbors: Array[Vector2i] = []
	var room_data := get_room_instance(room_coords)
	if room_data == null:
		return changed_neighbors
	
	# Ensure a newly created secret room does not retain incompatible connections or barricades.
	if room_data.has_secret_type():
		room_data.disable_connections_all()
		room_data.disable_barricades_all()
	
	# Check only the eight adjacent positions; do not modify links to missing rooms.
	for direction in RoomConnectionDirections.get_all_directions():
		var neighbor_coords := room_coords + RoomConnectionDirections.get_offset(direction)
		var neighbor_data := get_room_instance(neighbor_coords)
		if neighbor_data == null:
			continue
		
		# Resolve the reciprocal direction and apply the secret-room restriction.
		var opposite := RoomConnectionDirections.get_opposite(direction)
		var should_connect := false
		if not room_data.has_secret_type() and not neighbor_data.has_secret_type():
			should_connect = room_data.has_connection(direction) or neighbor_data.has_connection(opposite)
		
		# Record only changed neighbors; the newly created room emits room_created separately.
		_set_connection_flag_if_needed(room_data, direction, should_connect)
		if _set_connection_flag_if_needed(neighbor_data, opposite, should_connect):
			changed_neighbors.append(neighbor_coords)
	return changed_neighbors


## Reconciles reciprocal connection flags between all existing neighboring room pairs, independently of creation or restoration order.
## For ordinary rooms, an enabled connection on either side enables both; secret rooms block links on both sides.
## Outward-facing connections toward missing cells are preserved.
## Emits [signal room_updated] for changed rooms and optionally [signal room_state_changed] when [param trigger_room_state_changed_signal] is [code]true[/code].
func reconcile_all_room_connections(trigger_room_state_changed_signal: bool = true) -> void:
	var changed_coords: Dictionary[Vector2i, bool] = {}
	var room_coords_list := get_all_room_coords()
	
	# Normalize secret-room flags before comparing neighboring connections.
	for room_coords in room_coords_list:
		var room_data := get_room_instance(room_coords)
		if room_data != null and room_data.has_secret_type() and room_data.connection_directions_mask != RoomInstanceData.ConnectionDirectionFlags.NONE:
			room_data.disable_connections_all()
			changed_coords[room_coords] = true
	
	# Visit each existing neighboring pair only once and reconcile both directions.
	for room_coords in room_coords_list:
		var room_data := get_room_instance(room_coords)
		for direction in RoomConnectionDirections.get_all_directions():
			var neighbor_coords := room_coords + RoomConnectionDirections.get_offset(direction)
			var neighbor_data := get_room_instance(neighbor_coords)
			if neighbor_data == null:
				continue
			
			# Skip pairs already handled from the other endpoint.
			if neighbor_coords.x < room_coords.x or (neighbor_coords.x == room_coords.x and neighbor_coords.y <= room_coords.y):
				continue
			
			# Honor both existing connection flags, except when either endpoint is secret.
			var opposite := RoomConnectionDirections.get_opposite(direction)
			var should_connect := false
			if not room_data.has_secret_type() and not neighbor_data.has_secret_type():
				should_connect = room_data.has_connection(direction) or neighbor_data.has_connection(opposite)
			if _set_connection_flag_if_needed(room_data, direction, should_connect):
				changed_coords[room_coords] = true
			if _set_connection_flag_if_needed(neighbor_data, opposite, should_connect):
				changed_coords[neighbor_coords] = true
	
	# Defer all notifications until the data model has reached a consistent state.
	for room_coords in changed_coords:
		room_updated.emit(room_coords)
	if trigger_room_state_changed_signal and not changed_coords.is_empty():
		room_state_changed.emit()

#endregion


## Updates an existing room for the provided [param room_coords] coordinates by modifying it's special type configuration.
## Uses [param special_room_kind] and [param state] to determine, which room special type should be set and in which state.
func update_room_set_special_type(room_coords: Vector2i, special_room_kind: RoomSpecialType.Kind, state: bool) -> void:
	var room_instance_data := get_room_instance(room_coords)
	if room_instances == null:
		return
	
	var changed: bool = false
	changed = room_instance_data.set_special_type(RoomSpecialType.Kind.NONE if not state else special_room_kind)
	
	if changed:
		room_updated.emit(room_coords)
		room_state_changed.emit()


## Updates an existing room for the provided [param room_coords] coordinates by modifying it's secret type configuration.
## If the room becomes a secret room, then it also removes incoming neighboring connections to keep them synced.
## Uses [param secret_room_kind] and [param state] to determine, which room secret type should be set and in which state.
func update_room_set_secret_type(room_coords: Vector2i, secret_room_kind: RoomSecretType.Kind, state: bool) -> void:
	# Apply the requested secret type to the authoritative room instance.
	var room_data := get_room_instance(room_coords)
	if room_data == null:
		return
	
	var changed := room_data.set_secret_type(RoomSecretType.Kind.NONE if not state else secret_room_kind)
	if not changed:
		return
	
	# Secret rooms cannot have connections; clear any incoming flags from existing neighbors.
	var changed_neighbors: Array[Vector2i] = []
	if room_data.has_secret_type():
		for direction in RoomConnectionDirections.get_all_directions():
			var neighbor_coords := room_coords + RoomConnectionDirections.get_offset(direction)
			var neighbor_data := get_room_instance(neighbor_coords)
			if neighbor_data == null:
				continue
			if _set_connection_flag_if_needed(neighbor_data, RoomConnectionDirections.get_opposite(direction), false):
				changed_neighbors.append(neighbor_coords)
	
	# Notify the modified room and all neighboring rooms whose flags were cleared.
	room_updated.emit(room_coords)
	for neighbor_coords in changed_neighbors:
		room_updated.emit(neighbor_coords)
	room_state_changed.emit()


## Updates the game state by updating it's members, which currently include current map secrets counts.  
func _update_game_state() -> void:
	# Count instances of all secret room types currently set in any of the existing rooms in map
	var secret_count: Dictionary[RoomSecretType.Kind, int] = {}
	for room_coords in room_instances:
		var room_instance_data: RoomInstanceData = room_instances[room_coords]
		var room_secret_type_kind = room_instance_data.get_secret_type_kind()
		if room_secret_type_kind != null and room_secret_type_kind != RoomSecretType.Kind.NONE:
			if room_secret_type_kind in secret_count:
				secret_count[room_secret_type_kind] += 1
			else:
				secret_count[room_secret_type_kind] = 1
	
	# Save counted room secret types inside game state and for all other room secret types that didn't occur while counting, set them to 0
	var all_secret_type_kinds = GameData.room_secret_types.get_all_kinds()
	for room_secret_type_kind in all_secret_type_kinds:
		if room_secret_type_kind in secret_count:
			GameState.set_map_secrets_count_current(room_secret_type_kind, secret_count[room_secret_type_kind])
		else:
			GameState.set_map_secrets_count_current(room_secret_type_kind, 0)


func _on_room_state_changed() -> void:
	_update_game_state()


## After detecting [signal GameSettings.map_grid_size_parameter_changed] signal, check if grid size change didn't cause some rooms to be out of grid, if yes then delete them.
func _on_game_settings_map_grid_size_parameter_changed() -> void:
	# Check which rooms would be placed out of the current grid
	var _map_grid_size = GameSettings.map_grid_size
	var room_coords_deletion_queue: Array[Vector2i] = []
	for room_coords in room_instances:
		if room_coords.x >= _map_grid_size.x or room_coords.y >= _map_grid_size.y:
			room_coords_deletion_queue.append(room_coords)
	
	# Delete any room that would be placed outside the map grid and don't propage it's room_state_changed signal
	for room_coords in room_coords_deletion_queue:
		delete_room(room_coords, false)
	
	# If any of the room was set to be deleted, then emit the room_state_changed signal
	if room_coords_deletion_queue.size() > 0:
		room_state_changed.emit()


#region Save Provider
# These functions expose this object's persistent state to the save system.

## Returns the unique key used to identify this Save Provider in save data.
func get_save_key() -> StringName:
	return &"map_state"


## Captures this Save Provider's current persistent state as serializable save data.
func capture_save_data() -> Dictionary:
	var saved_room_instances: Dictionary = {}
	for room_coords in room_instances.keys():
		saved_room_instances[room_coords] = room_instances[room_coords].capture_save_data()
	
	return {
		"room_instances": saved_room_instances,
	}


## Restores this Save Provider's persistent state from previously captured save data.
## Creates all rooms without incremental synchronization, then reconciles reciprocal connections once to keep the result independent of restore order.
## Emits [signal room_state_changed] after reconciliation; [method delete_all_rooms] also emits while clearing the previous map.
func restore_save_data(data: Dictionary) -> void:
	# Remove the previous map and restore every room's saved resource before resolving links.
	delete_all_rooms()
	for saved_room_data_coords in data["room_instances"].keys():
		var saved_room_data = data["room_instances"][saved_room_data_coords]
		var room_instance_data = RoomInstanceData.new()
		room_instance_data.restore_save_data(saved_room_data)
		
		create_room(saved_room_data_coords, room_instance_data)
	
	# Normalize reciprocal connections only after all potential neighbors have been created.
	reconcile_all_room_connections(false)
	room_state_changed.emit()


## Captures this Save Provider's current persistant state in form of summary metadata for save data.
func capture_save_metadata() -> Array[Dictionary]:
	var save_metadata: Array[Dictionary] = [
		{
			"key": &"room_count",
			"value": str(room_instances.size()),
		},
	]
	
	return save_metadata

#endregion
