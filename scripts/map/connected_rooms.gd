class_name ConnectedRooms
extends Node2D


# Maintains a read-only, event-driven index of room connection directions and groups.
# RoomInstanceData remains authoritative. This stage does not change any artwork.

signal groups_changed()
signal static_artwork_invalidated(room_coords: Vector2i)


var room_connections: Dictionary[Vector2i, Array] = {}
var room_to_group: Dictionary[Vector2i, Vector2i] = {}
var connected_groups: Dictionary[Vector2i, Array] = {}

var _room_cells: Dictionary[Vector2i, RoomCell] = {}
var _batch_depth: int = 0
var _groups_dirty: bool = false


#region Room Registration

## Suppresses redundant group traversals while several room cells are registered together.
func begin_batch() -> void:
	_batch_depth += 1


## Completes a registration batch, rebuilding group membership once if needed.
func end_batch() -> void:
	if _batch_depth == 0:
		push_warning("ConnectedRooms.end_batch() called without begin_batch().")
		return
	
	_batch_depth -= 1
	if _batch_depth == 0 and _groups_dirty:
		_rebuild_groups()


## Registers a visual room instance and indexes the connection flags in its RoomInstanceData.
func register_room_cell(room_cell: RoomCell) -> void:
	if room_cell == null:
		return
	
	var room_coords := room_cell.room_coords
	_room_cells[room_coords] = room_cell
	_update_room_connection_entry(room_coords)
	_mark_groups_dirty()


## Removes a visual room instance from the index without modifying its RoomInstanceData.
func unregister_room_cell(room_coords: Vector2i) -> void:
	if not _room_cells.has(room_coords):
		return
	
	_room_cells.erase(room_coords)
	room_connections.erase(room_coords)
	_mark_groups_dirty()


## Refreshes one dictionary entry after a room's state or static visuals have changed.
## Also notifies future compositing code even if the connection flags were unchanged.
func notify_room_cell_updated(room_coords: Vector2i) -> void:
	if not _room_cells.has(room_coords):
		return
	
	var index_changed := _update_room_connection_entry(room_coords)
	if index_changed:
		_mark_groups_dirty()
	static_artwork_invalidated.emit(room_coords)


## Rebuilds the index after a wholesale room replacement without changing any room data.
func rebuild_from_room_cells(room_cells: Dictionary[Vector2i, RoomCell]) -> void:
	begin_batch()
	_room_cells.clear()
	room_connections.clear()
	for room_coords in room_cells:
		var room_cell := room_cells[room_coords]
		if room_cell == null:
			continue
		_room_cells[room_coords] = room_cell
		_update_room_connection_entry(room_coords)
	_mark_groups_dirty()
	end_batch()

#endregion


#region Connection Index

## Returns the stored target coordinates, including positions where no room exists yet.
func get_connection_targets(room_coords: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for target in room_connections.get(room_coords, []):
		result.append(target)
	return result


## Updates one index entry based exclusively on the room's authoritative connection mask.
## Returns true when the stored connection targets changed.
func _update_room_connection_entry(room_coords: Vector2i) -> bool:
	var room_cell: RoomCell = _room_cells.get(room_coords)
	var new_targets: Array[Vector2i] = []
	if room_cell != null and room_cell.room_instance_data != null:
		var room_data := room_cell.room_instance_data
		for direction in RoomConnectionDirections.get_all_directions():
			if room_data.has_connection(direction):
				new_targets.append(room_coords + RoomConnectionDirections.get_offset(direction))
	
	var previous_targets: Array = room_connections.get(room_coords, [])
	if new_targets == previous_targets:
		return false
	
	if new_targets.is_empty():
		room_connections.erase(room_coords)
	else:
		room_connections[room_coords] = new_targets
	return true

#endregion


#region Connected Groups

## Returns all existing rooms in the same connected component as the given coordinate.
func get_group_members(room_coords: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not room_to_group.has(room_coords):
		return result
	
	var group_key: Vector2i = room_to_group[room_coords]
	for coords in connected_groups.get(group_key, []):
		result.append(coords)
	return result


## Returns true when the room has at least one enabled connection direction.
func is_indexed(room_coords: Vector2i) -> bool:
	return room_connections.has(room_coords)


## Flags membership as stale and rebuilds immediately unless in a registration batch.
func _mark_groups_dirty() -> void:
	_groups_dirty = true
	if _batch_depth == 0:
		_rebuild_groups()


## Traverses reciprocal edges between existing room cells without following dangling links.
## A room with only outward-facing connections still becomes a one-member group.
func _rebuild_groups() -> void:
	room_to_group.clear()
	connected_groups.clear()
	_groups_dirty = false
	
	var roots: Array = room_connections.keys()
	roots.sort_custom(_coordinates_less)
	var visited: Dictionary[Vector2i, bool] = {}
	
	for root_variant in roots:
		var root: Vector2i = root_variant
		if visited.has(root):
			continue
		
		var queue: Array[Vector2i] = [root]
		var members: Array[Vector2i] = []
		visited[root] = true
		var next_index := 0
		
		while next_index < queue.size():
			var current: Vector2i = queue[next_index]
			next_index += 1
			members.append(current)
			
			for target in room_connections.get(current, []):
				# Only actual, registered room cells may join a connected group.
				if not _room_cells.has(target) or not room_connections.has(target):
					continue
				# Reciprocal flags are required. The state layer enforces them.
				if not room_connections[target].has(current) or visited.has(target):
					continue
				visited[target] = true
				queue.append(target)
		
		members.sort_custom(_coordinates_less)
		connected_groups[root] = members
		for member in members:
			room_to_group[member] = root
	
	groups_changed.emit()


## Orders positions top-to-bottom, then left-to-right for stable diagnostics.
func _coordinates_less(first: Vector2i, second: Vector2i) -> bool:
	if first.y != second.y:
		return first.y < second.y
	return first.x < second.x


## Formats the current graph without modifying sprites, data, or connected groups.
func get_debug_summary() -> String:
	var entries: Array[String] = []
	var roots: Array = connected_groups.keys()
	roots.sort_custom(_coordinates_less)
	for root in roots:
		entries.append("%s: %s" % [str(root), str(connected_groups[root])])
	return "Indexed rooms: %d | Groups: %d\n%s" % [room_connections.size(), connected_groups.size(), "\n".join(entries)]

#endregion
