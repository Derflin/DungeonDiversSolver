class_name SharedConnectionCoverageDiagnostic
extends RefCounted


# Stores one read-only report for each captured map view.
const OUTPUT_DIRECTORY := "user://import_diagnostics/shared_connections"
const CORE_STATIONS := 15


#region Snapshot Export

## Records all visible shared connections without modifying map or room data.
## A viewport image may be supplied to associate the measurements with an exact camera state.
static func export_snapshot(room_cells: Dictionary, layer: SharedRoomConnectionLayer, viewport_image: Image = null) -> Dictionary:
	if layer == null or layer.get_parent() == null:
		return {"error": "Shared connection layer is unavailable"}
	
	var output_path := ProjectSettings.globalize_path(OUTPUT_DIRECTORY)
	var directory_status := DirAccess.make_dir_recursive_absolute(output_path)
	if directory_status != OK:
		return {"error": "Could not create diagnostic directory: %s" % output_path}
	
	var timestamp := Time.get_datetime_string_from_system().replace(":", "-")
	var prefix := "%s_%d" % [timestamp, Time.get_ticks_msec()]
	var reports: Array[Dictionary] = []
	var seen_pairs: Dictionary = {}
	var missing_core_samples := 0
	var cardinal_pairs := 0
	
	# Inspect existing pair graphics; missing rooms and disabled connections are not rendered.
	for coords: Vector2i in room_cells:
		for definition: Dictionary in SharedRoomConnectionLayer.PAIR_DIRECTIONS:
			var neighbor: Vector2i = coords + definition["offset"]
			if not room_cells.has(neighbor):
				continue
			var key := _pair_key(coords, neighbor)
			if seen_pairs.has(key):
				continue
			seen_pairs[key] = true
			var connection_sprite := layer.get_connection_sprite(coords, neighbor)
			if connection_sprite == null or connection_sprite.texture == null:
				continue
			var first_room := room_cells[coords] as RoomCell
			var second_room := room_cells[neighbor] as RoomCell
			if first_room == null or second_room == null:
				continue
			var report := inspect_pair(first_room, second_room, connection_sprite, definition["offset"], layer)
			report["pair_key"] = key
			report["first_coords_0_based"] = [coords.x, coords.y]
			report["second_coords_0_based"] = [neighbor.x, neighbor.y]
			report["first_row_column_1_based"] = [coords.y + 1, coords.x + 1]
			report["second_row_column_1_based"] = [neighbor.y + 1, neighbor.x + 1]
			reports.append(report)
			if report["orientation"] != "diagonal":
				cardinal_pairs += 1
				missing_core_samples += report["missing_core_samples"]
	
	var payload := {
		"captured_at": timestamp,
		"diagnostic": "shared_connection_native_coverage",
		"scene_path": layer.get_tree().current_scene.scene_file_path if layer.get_tree().current_scene != null else "",
		"room_count": room_cells.size(),
		"pair_count": reports.size(),
		"cardinal_pairs": cardinal_pairs,
		"missing_core_samples": missing_core_samples,
		"notes": "Cardinal core samples are the 15 native-pixel centers along the 1-pixel inter-room gap. Diagonal masks are not expected to fill a full edge.",
		"pairs": reports,
	}
	var json_path := "%s/%s_coverage.json" % [output_path, prefix]
	var csv_path := "%s/%s_coverage.csv" % [output_path, prefix]
	if not _write_text(json_path, JSON.stringify(payload, "\t")):
		return {"error": "Could not write JSON report: %s" % json_path}
	if not _write_text(csv_path, _build_csv(reports)):
		return {"error": "Could not write CSV report: %s" % csv_path}
	
	var paths := [json_path, csv_path]
	if viewport_image != null and not viewport_image.is_empty():
		var screenshot_path := "%s/%s_viewport.png" % [output_path, prefix]
		if viewport_image.save_png(screenshot_path) == OK:
			paths.append(screenshot_path)
	
	return {
		"paths": paths,
		"pair_count": reports.size(),
		"cardinal_pairs": cardinal_pairs,
		"missing_core_samples": missing_core_samples,
	}


## Reads the native geometry and the actual generated pixels for one shared room pair.
## No camera rasterization or shadow pixels are included in the coverage decision.
static func inspect_pair(first_room: RoomCell, second_room: RoomCell, connection: Sprite2D, offset: Vector2i, layer: SharedRoomConnectionLayer) -> Dictionary:
	var grid_root := layer.get_parent() as Node2D
	if grid_root == null:
		return {"error": "Shared layer requires a Node2D parent"}
	
	var first_floor := first_room.get_node_or_null("Content/Floor") as Sprite2D
	var second_floor := second_room.get_node_or_null("Content/Floor") as Sprite2D
	var first_image := _get_sprite_frame(first_floor)
	var second_image := _get_sprite_frame(second_floor)
	var connection_image := _get_sprite_frame(connection)
	var first_center := grid_root.to_local(first_room.global_position)
	var second_center := grid_root.to_local(second_room.global_position)
	var expected_center := (first_center + second_center) * 0.5
	var actual_center := grid_root.to_local(connection.global_position)
	var canvas_transform := grid_root.get_global_transform_with_canvas()
	var screen_center := canvas_transform * actual_center
	var cardinal := offset.x == 0 or offset.y == 0
	var stations: Array[Dictionary] = []
	var missing_count := 0
	var actual_connection_count := 0
	var first_edge_count := 0
	var second_edge_count := 0
	
	# Test source-pixel coverage at each gap center, with one neighboring floor pixel on either side.
	if cardinal:
		var axis := Vector2(float(offset.x), float(offset.y))
		var tangent := Vector2(-axis.y, axis.x)
		for station in range(CORE_STATIONS):
			var center := expected_center + tangent * float(station - 7)
			var first_edge := center - axis
			var second_edge := center + axis
			var floor_a_at_core := _sample_sprite(first_floor, first_image, grid_root, center)
			var floor_b_at_core := _sample_sprite(second_floor, second_image, grid_root, center)
			var connection_at_core := _sample_sprite(connection, connection_image, grid_root, center)
			var first_edge_pixel := _sample_sprite(first_floor, first_image, grid_root, first_edge)
			var second_edge_pixel := _sample_sprite(second_floor, second_image, grid_root, second_edge)
			var is_covered := maxf(maxf(floor_a_at_core.a, floor_b_at_core.a), connection_at_core.a) > 0.0
			if not is_covered:
				missing_count += 1
			if connection_at_core.a > 0.0:
				actual_connection_count += 1
			if first_edge_pixel.a > 0.0:
				first_edge_count += 1
			if second_edge_pixel.a > 0.0:
				second_edge_count += 1
			stations.append({
				"station": station + 1,
				"grid_position": [center.x, center.y],
				"floor_a_core_alpha": floor_a_at_core.a,
				"floor_b_core_alpha": floor_b_at_core.a,
				"connection_core_alpha": connection_at_core.a,
				"connection_core_rgb": _rgb(connection_at_core),
				"floor_a_edge_alpha": first_edge_pixel.a,
				"floor_b_edge_alpha": second_edge_pixel.a,
				"native_core_covered": is_covered,
			})
	
	var orientation := "diagonal"
	if offset.x != 0 and offset.y == 0:
		orientation = "horizontal"
	elif offset.y != 0 and offset.x == 0:
		orientation = "vertical"
	
	return {
		"orientation": orientation,
		"connection_node_name": connection.name,
		"connection_texture_size": _size_array(connection.texture.get_size()) if connection.texture != null else [0, 0],
		"connection_scale": [connection.scale.x, connection.scale.y],
		"connection_centered": connection.centered,
		"floor_a_texture_size": _size_array(first_floor.texture.get_size()) if first_floor != null and first_floor.texture != null else [0, 0],
		"floor_b_texture_size": _size_array(second_floor.texture.get_size()) if second_floor != null and second_floor.texture != null else [0, 0],
		"expected_center_grid": [expected_center.x, expected_center.y],
		"actual_center_grid": [actual_center.x, actual_center.y],
		"center_error_grid": [actual_center.x - expected_center.x, actual_center.y - expected_center.y],
		"center_screen": [screen_center.x, screen_center.y],
		"screen_fraction": [screen_center.x - floorf(screen_center.x), screen_center.y - floorf(screen_center.y)],
		"global_canvas_transform": str(canvas_transform),
		"canvas_scale": [canvas_transform.x.length(), canvas_transform.y.length()],
		"canvas_translation": [canvas_transform.origin.x, canvas_transform.origin.y],
		"native_core_stations": CORE_STATIONS if cardinal else 0,
		"connection_opaque_core_samples": actual_connection_count if cardinal else -1,
		"first_floor_opaque_edge_samples": first_edge_count if cardinal else -1,
		"second_floor_opaque_edge_samples": second_edge_count if cardinal else -1,
		"missing_core_samples": missing_count if cardinal else -1,
		"stations": stations,
		"diagonal_note": "Only position and texture size are audited; diagonal masks are sparse by design" if not cardinal else "",
	}


## Produces stable pair identifiers independently of which side is visited first.
static func _pair_key(first: Vector2i, second: Vector2i) -> String:
	if first.y > second.y or (first.y == second.y and first.x > second.x):
		var previous := first
		first = second
		second = previous
	return "%d_%d__%d_%d" % [first.x, first.y, second.x, second.y]

#endregion


#region Sprite Pixel Inspection

## Extracts the currently displayed sprite frame, preserving any sheet-frame selection.
static func _get_sprite_frame(sprite: Sprite2D) -> Image:
	if sprite == null or sprite.texture == null or not sprite.visible:
		return null
	var image := sprite.texture.get_image()
	if image == null or image.is_empty():
		return null
	var frame_width := floori(float(image.get_width()) / float(maxi(sprite.hframes, 1)))
	var frame_height := floori(float(image.get_height()) / float(maxi(sprite.vframes, 1)))
	if frame_width <= 0 or frame_height <= 0:
		return null
	var frame_x := sprite.frame_coords.x * frame_width
	var frame_y := sprite.frame_coords.y * frame_height
	return image.get_region(Rect2i(frame_x, frame_y, frame_width, frame_height))


## Returns the source RGBA value at a GridSpace point or transparent outside the displayed frame.
static func _sample_sprite(sprite: Sprite2D, frame_image: Image, grid_root: Node2D, grid_position: Vector2) -> Color:
	if sprite == null or frame_image == null:
		return Color.TRANSPARENT
	var local_position := sprite.to_local(grid_root.to_global(grid_position))
	var sprite_rect := sprite.get_rect()
	var px := floori(local_position.x - sprite_rect.position.x)
	var py := floori(local_position.y - sprite_rect.position.y)
	if px < 0 or py < 0 or px >= frame_image.get_width() or py >= frame_image.get_height():
		return Color.TRANSPARENT
	if sprite.flip_h:
		px = frame_image.get_width() - 1 - px
	if sprite.flip_v:
		py = frame_image.get_height() - 1 - py
	return frame_image.get_pixel(px, py)


## Creates a compact RGB triple for comparing differently colored floor variants.
static func _rgb(color: Color) -> Array:
	return [roundi(color.r * 255.0), roundi(color.g * 255.0), roundi(color.b * 255.0)]


static func _size_array(value: Vector2i) -> Array:
	return [value.x, value.y]

#endregion


#region File Output

## Writes a UTF-8 diagnostic file to the already created output directory.
static func _write_text(path: String, contents: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Cannot write connection diagnostic file: %s" % path)
		return false
	file.store_string(contents)
	file.close()
	return true


## Builds one summary row per shared pair; the JSON retains all native sample details.
static func _build_csv(reports: Array[Dictionary]) -> String:
	var lines: PackedStringArray = ["pair_key,orientation,first_x,first_y,second_x,second_y,first_row,first_col,second_row,second_col,node_name,core_stations,missing_core,connection_opaque,first_floor_edge,second_floor_edge,center_error_x,center_error_y,screen_fraction_x,screen_fraction_y,canvas_scale_x,canvas_scale_y"]
	for report: Dictionary in reports:
		var first_xy: Array = report["first_coords_0_based"]
		var second_xy: Array = report["second_coords_0_based"]
		var first: Array = report["first_row_column_1_based"]
		var second: Array = report["second_row_column_1_based"]
		var error: Array = report["center_error_grid"]
		var fraction: Array = report["screen_fraction"]
		var canvas_scale: Array = report["canvas_scale"]
		var values := [
			report["pair_key"], report["orientation"], first_xy[0], first_xy[1], second_xy[0], second_xy[1],
			first[0], first[1], second[0], second[1],
			report["connection_node_name"], report["native_core_stations"], report["missing_core_samples"],
			report["connection_opaque_core_samples"], report["first_floor_opaque_edge_samples"],
			report["second_floor_opaque_edge_samples"], error[0], error[1], fraction[0], fraction[1],
			canvas_scale[0], canvas_scale[1],
		]
		var fields: PackedStringArray = []
		for value in values:
			fields.append(str(value))
		lines.append(",".join(fields))
	return "\n".join(lines) + "\n"

#endregion
