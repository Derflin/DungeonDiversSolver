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

# Composite sprites store presentation only; RoomInstanceData owns connection state.
# Both textures share the same local image rectangle and transform.
var _group_sprites: Dictionary[Vector2i, Sprite2D] = {}
var _barricade_sprites: Dictionary[Vector2i, Sprite2D] = {}
var _composited_members: Dictionary[Vector2i, Array] = {}
var _compositing_enabled: bool = false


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


#region Connected Group Artwork

## Switches composite rendering for [param room_cells] on or off. The state dictionary
## and [param connection_layer] are preserved, so disabling restores the old rendering.
func set_compositing_enabled(enabled: bool, room_cells: Dictionary, connection_layer: SharedRoomConnectionLayer) -> void:
	if _compositing_enabled == enabled:
		return
	_compositing_enabled = enabled
	if enabled:
		sync_composites(room_cells, connection_layer)
	else:
		_apply_visual_ownership(room_cells, connection_layer)


## Returns whether static floor and barricade artwork is handled by composites.
func is_compositing_enabled() -> bool:
	return _compositing_enabled


## Returns how many valid floor composites exist, including standalone barricaded rooms.
func get_composite_count() -> int:
	return _group_sprites.size()


## Retrieves an existing group texture for offline inspection or optional diagnostics.
func get_composite_texture(group_root: Vector2i) -> Texture2D:
	var sprite: Sprite2D = _group_sprites.get(group_root, null)
	return sprite.texture if is_instance_valid(sprite) else null


## Rebuilds changed static composites from [param room_cells] and [param connection_layer].
## [param changed_room_coords] may be omitted for a complete refresh after grid repositioning.
## Connected group membership remains independent from standalone barricaded rooms.
func sync_composites(room_cells: Dictionary, connection_layer: SharedRoomConnectionLayer, changed_room_coords: Variant = null) -> void:
	if not _compositing_enabled:
		return
	
	# Calculate presentation targets without adding standalone rooms to the connection index.
	var render_groups: Dictionary[Vector2i, Array] = _collect_render_groups(room_cells)
	
	# Remove obsolete graphics before determining which existing groups need rebuilding.
	for previous_root in _group_sprites.keys():
		if render_groups.has(previous_root):
			continue
		_remove_composite(previous_root)
	
	# Preserve unrelated cached composites when only one room has changed.
	var roots: Array = render_groups.keys()
	roots.sort_custom(_coordinates_less)
	for root_variant in roots:
		var group_root: Vector2i = root_variant
		var members: Array = render_groups[group_root]
		var was_composited: bool = _group_sprites.has(group_root) and _barricade_sprites.has(group_root)
		var membership_changed: bool = not was_composited or _composited_members.get(group_root, []) != members
		var edited_member: bool = changed_room_coords != null and members.has(changed_room_coords)
		if changed_room_coords != null and not membership_changed and not edited_member:
			continue
		
		# Compose both layers before claiming ownership of any RoomCell artwork.
		var floor_result: Dictionary = ConnectedRoomGroupCompositor.compose_group(
			members,
			room_connections,
			room_cells,
			connection_layer,
			self,
		)
		if floor_result.has("error"):
			_remove_composite(group_root)
			push_warning("ConnectedRooms floor fallback for %s: %s" % [str(group_root), str(floor_result["error"])])
			continue
		
		var barricade_result: Dictionary = ConnectedRoomGroupCompositor.compose_barricade_image(
			members,
			room_cells,
			self,
			floor_result["rect"],
		)
		if barricade_result.has("error"):
			_remove_composite(group_root)
			push_warning("ConnectedRooms barricade fallback for %s: %s" % [str(group_root), str(barricade_result["error"])])
			continue
		
		# Commit the matching images together so there is no half-composited group.
		var floor_sprite: Sprite2D = _group_sprites.get(group_root, null)
		if not is_instance_valid(floor_sprite):
			floor_sprite = Sprite2D.new()
			floor_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			add_child(floor_sprite)
			floor_sprite.name = "ConnectedGroup_%d_%d" % [group_root.x, group_root.y]
			_group_sprites[group_root] = floor_sprite
		
		var barricade_sprite: Sprite2D = _barricade_sprites.get(group_root, null)
		if not is_instance_valid(barricade_sprite):
			barricade_sprite = Sprite2D.new()
			barricade_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			# Draw above room backgrounds but below their foreground icons.
			barricade_sprite.z_as_relative = false
			barricade_sprite.z_index = 15
			add_child(barricade_sprite)
			barricade_sprite.name = "BarricadesGroup_%d_%d" % [group_root.x, group_root.y]
			_barricade_sprites[group_root] = barricade_sprite
		
		floor_sprite.texture = ImageTexture.create_from_image(floor_result["image"])
		floor_sprite.position = floor_result["position"]
		floor_sprite.visible = true
		barricade_sprite.texture = ImageTexture.create_from_image(barricade_result["image"])
		barricade_sprite.position = floor_sprite.position
		barricade_sprite.centered = floor_sprite.centered
		barricade_sprite.scale = floor_sprite.scale
		barricade_sprite.offset = floor_sprite.offset
		barricade_sprite.visible = true
		_composited_members[group_root] = members.duplicate()
	
	_apply_visual_ownership(room_cells, connection_layer)


## Constructs the render targets from existing connected groups plus rooms whose
## barricades need a standalone 15x15 composite. Does not mutate group membership.
## [param room_cells] contains the current visual instances and their RoomInstanceData.
func _collect_render_groups(room_cells: Dictionary) -> Dictionary[Vector2i, Array]:
	var result: Dictionary[Vector2i, Array] = {}
	
	# Existing connection groups remain authoritative for all connected graphics.
	for root_variant in connected_groups:
		var group_root: Vector2i = root_variant
		result[group_root] = connected_groups[group_root].duplicate()
	
	# An unconnected room with barricades receives a local-sized composite only.
	for coords_variant in room_cells:
		var room_coords: Vector2i = coords_variant
		if room_to_group.has(room_coords):
			continue
		var room_cell: RoomCell = room_cells[room_coords]
		if not is_instance_valid(room_cell) or room_cell.room_instance_data == null:
			continue
		if room_cell.room_instance_data.barricade_directions_mask == RoomInstanceData.BarricadeDirectionFlags.NONE:
			continue
		result[room_coords] = [room_coords]
	
	return result


## Discards both cached images for [param group_root] without changing any room data.
func _remove_composite(group_root: Vector2i) -> void:
	var floor_sprite: Sprite2D = _group_sprites.get(group_root, null)
	var barricade_sprite: Sprite2D = _barricade_sprites.get(group_root, null)
	_group_sprites.erase(group_root)
	_barricade_sprites.erase(group_root)
	_composited_members.erase(group_root)
	
	# Hide both old textures immediately, before the queued nodes are freed.
	for sprite in [floor_sprite, barricade_sprite]:
		if is_instance_valid(sprite):
			sprite.visible = false
			sprite.queue_free()


## Assigns floor and barricade display to either matching composites or RoomCell.
## Also hides any [param connection_layer] sprites already included in a valid image.
func _apply_visual_ownership(room_cells: Dictionary, connection_layer: SharedRoomConnectionLayer) -> void:
	var hidden_connection_ids: Dictionary = {}
	
	# Mark connection graphics represented by committed composite textures.
	if _compositing_enabled:
		for group_root in _group_sprites:
			for coords_variant in _composited_members.get(group_root, []):
				var room_coords: Vector2i = coords_variant
				for target_variant in room_connections.get(room_coords, []):
					var target_coords: Vector2i = target_variant
					var connection_sprite := connection_layer.get_connection_sprite(room_coords, target_coords)
					if is_instance_valid(connection_sprite):
						hidden_connection_ids[connection_sprite.get_instance_id()] = true
	
	# Rooms without connections may be indexed by their own coordinates when barricaded.
	for room_coords in room_cells:
		var room_cell: RoomCell = room_cells[room_coords]
		if not is_instance_valid(room_cell):
			continue
		var group_root: Vector2i = room_to_group.get(room_coords, room_coords)
		var external_artwork: bool = (
			_compositing_enabled
			and _group_sprites.has(group_root)
			and _barricade_sprites.has(group_root)
			and _composited_members.get(group_root, []).has(room_coords)
		)
		room_cell.set_static_visuals_composited(external_artwork)
	
	# Keep legacy connection sprites available for groups that could not be composed.
	for connection_sprite_variant in connection_layer.connection_sprites.values():
		var connection_sprite := connection_sprite_variant as Sprite2D
		if is_instance_valid(connection_sprite):
			connection_sprite.visible = (
				connection_sprite.texture != null
				and not hidden_connection_ids.has(connection_sprite.get_instance_id())
			)
	
	# Both layers must share the same visibility state.
	for group_root in _group_sprites:
		var floor_sprite: Sprite2D = _group_sprites[group_root]
		var barricade_sprite: Sprite2D = _barricade_sprites.get(group_root, null)
		if is_instance_valid(floor_sprite):
			floor_sprite.visible = _compositing_enabled
		if is_instance_valid(barricade_sprite):
			barricade_sprite.visible = _compositing_enabled

#endregion
