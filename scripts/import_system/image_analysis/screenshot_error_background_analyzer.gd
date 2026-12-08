class_name ScreenshotErrorBackgroundAnalyzer
extends RefCounted


# Error background color and animated shapes are independent diagnostic signals.
# Neither observation assigns a room type or modifies the imported map.
const MIN_CELL_SPAN_PX: float = 15.0
const COLOR_GRID_SPAN: int = 9
const COLOR_DISTANCE_LIMIT: float = 0.10
const PREFILTER_COVERAGE: float = 0.18
const STRONG_COLOR_COVERAGE: float = 0.60
const ANIMATED_FRAME_SPAN: int = 19
const STATIC_FRAME_SPAN: int = 15
const FRAME_BORDER_PX: int = 2
const ALIGNMENT_OFFSETS: Array[float] = [-0.025, 0.0, 0.025]

# Catalog assets and their D4 masks are cached, but screenshot measurements are not.
static var _reference_data: Dictionary = {}


#region Error Background Evidence

## Examines an occupied room for a characteristic Error background and known silhouettes.
## [param source] is the original-resolution screenshot image.
## [param cell] is the attempt-owned occupied cell with source-image geometry.
## [param restriction] contains confirmed structural secret-room exclusions.
## Returns diagnostic evidence only; it never chooses an accepted secret-room type.
static func analyze_cell(
	source: Image, cell: ScreenshotCellObservation, restriction: int
) -> Dictionary:
	# Confirmed room connections or barricades prevent secret-room inspection.
	if restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE:
		return _unavailable_result("EXCLUDED", "Confirmed structural properties exclude secret rooms.")
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _unavailable_result("UNAVAILABLE", "The source screenshot or occupied cell is unavailable.")
	if not cell.is_fully_visible() or not cell.has_visible_pixels() \
			or minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < MIN_CELL_SPAN_PX:
		return _unavailable_result("UNAVAILABLE", "The room is cropped or too small for sampling.")
	
	# The reference catalog supplies the palette; the measured cell supplies all scores.
	var reference_data: Dictionary = _get_reference_data()
	if reference_data.is_empty():
		return _unavailable_result("UNAVAILABLE", "The Error Room background resource is unavailable.")
	var palette: Color = reference_data["palette"]
	var coverage: Dictionary = _measure_color_coverage(source, cell.source_rect_px, palette)
	var fraction: float = float(coverage["fraction"])
	var result: Dictionary = {
		"error_background_state": "NOT_OBSERVED",
		"error_background_color_coverage": fraction,
		"error_background_color_hits": int(coverage["hits"]),
		"error_background_reason": "Error-background palette coverage, separate from animated-frame resemblance.",
	}
	
	# Avoid costly frame/orientation comparisons unless the palette is plausible.
	if fraction < PREFILTER_COVERAGE:
		return result
	result["error_background_state"] = "LIKELY_COLOR" if fraction >= STRONG_COLOR_COVERAGE else "POSSIBLE_COLOR"
	
	# Template evidence can corroborate an observed shape, but cannot veto an unseen frame.
	var variants: Array = reference_data.get("variants", [])
	if variants.is_empty():
		result["error_background_reason"] = "Error-like color observed; animation frame references unavailable."
		return result
	var best: Dictionary = _find_best_variant(source, cell.source_rect_px, palette, variants)
	result["error_background_template_score"] = float(best["score"])
	result["error_background_template_frame"] = int(best["frame"])
	result["error_background_template_orientation"] = str(best["orientation"])
	result["error_background_template_shift_x"] = float(best["shift_x"])
	result["error_background_template_shift_y"] = float(best["shift_y"])
	result["error_background_reason"] = "Palette evidence with an independent, optional D4-transformed background-frame comparison."
	return result


## Returns a labeled non-scoring result for unavailable or structurally excluded rooms.
## [param state] distinguishes structural exclusion from unavailable image data.
## [param reason] describes why the background comparison was not performed.
static func _unavailable_result(state: String, reason: String) -> Dictionary:
	return {"error_background_state": state, "error_background_reason": reason}

#endregion


#region Catalog Reference Shapes

## Loads Error Room's palette and optionally collects transformed animation masks.
## Returns an empty dictionary when no trustworthy background palette is available.
static func _get_reference_data() -> Dictionary:
	if not _reference_data.is_empty():
		return _reference_data
	
	# Use the game's catalog instead of adding independent resource or PNG paths.
	var catalog: RoomSecretCatalog = GameData.room_secret_types
	if catalog == null:
		return {}
	var error_room: RoomSecretType = catalog.get_type(RoomSecretType.Kind.ERROR_ROOM)
	if error_room == null or error_room.background == null:
		return {}
	var static_image: Image = error_room.background.get_image()
	if static_image == null or static_image.is_empty():
		return {}
	var center: Vector2i = Vector2i(
		floori(float(static_image.get_width()) / 2.0),
		floori(float(static_image.get_height()) / 2.0)
	)
	var palette: Color = static_image.get_pixelv(center)
	if palette.a < 0.90:
		return {}
	
	# Animated backgrounds can vary independently of the current icon frame.
	var variants: Array[Dictionary] = []
	var animated: SpriteFrames = error_room.animated_background
	if animated != null and animated.has_animation("default"):
		for frame_index in range(animated.get_frame_count("default")):
			var texture: Texture2D = animated.get_frame_texture("default", frame_index)
			if texture == null:
				continue
			var image: Image = texture.get_image()
			if image == null or image.is_empty() or image.get_size() != Vector2i(ANIMATED_FRAME_SPAN, ANIMATED_FRAME_SPAN):
				continue
			variants.append_array(_make_d4_variants(image, frame_index))
	
	# Color-only evidence remains usable when animated resources are unavailable.
	_reference_data = {"palette": palette, "variants": variants}
	return _reference_data


## Builds all eight orientation masks for one known animation-background frame.
## [param image] contains the untransformed frame's alpha channel.
## [param frame_index] identifies this frame in the Error Room resource.
static func _make_d4_variants(image: Image, frame_index: int) -> Array[Dictionary]:
	var output: Array[Dictionary] = []
	for reflected in [false, true]:
		for quarter_turns in range(4):
			var mask: PackedByteArray = PackedByteArray()
			mask.resize(ANIMATED_FRAME_SPAN * ANIMATED_FRAME_SPAN)
			for y in range(ANIMATED_FRAME_SPAN):
				for x in range(ANIMATED_FRAME_SPAN):
					if image.get_pixel(x, y).a < 0.90:
						continue
					var point: Vector2i = _orient_point(Vector2i(x, y), reflected, quarter_turns)
					mask[point.y * ANIMATED_FRAME_SPAN + point.x] = 1
			output.append({
				"frame": frame_index,
				"orientation": "MIRROR_R%d" % (quarter_turns * 90) if reflected else "R%d" % (quarter_turns * 90),
				"mask": mask,
			})
	return output


## Applies a reflection followed by clockwise quarter-turns to one mask pixel.
## [param point] is a position in the original square frame.
## [param reflected] toggles the horizontal reflection before rotation.
## [param quarter_turns] is the clockwise rotation count, from zero to three.
static func _orient_point(point: Vector2i, reflected: bool, quarter_turns: int) -> Vector2i:
	var transformed: Vector2i = point
	if reflected:
		transformed.x = ANIMATED_FRAME_SPAN - 1 - transformed.x
	for turn in range(quarter_turns):
		transformed = Vector2i(ANIMATED_FRAME_SPAN - 1 - transformed.y, transformed.x)
	return transformed

#endregion


#region Original-Image Measurement

## Counts pixels close to the reference palette on a fixed interior grid.
## [param source] is the original screenshot, never a resized preview.
## [param bounds] is the canonical source rectangle for one map cell.
## [param palette] comes from the current GameData Error Room background.
static func _measure_color_coverage(source: Image, bounds: Rect2, palette: Color) -> Dictionary:
	var hits: int = 0
	var total: int = COLOR_GRID_SPAN * COLOR_GRID_SPAN
	for y in range(COLOR_GRID_SPAN):
		for x in range(COLOR_GRID_SPAN):
			var u: float = (float(x) + 0.5) / float(COLOR_GRID_SPAN)
			var v: float = (float(y) + 0.5) / float(COLOR_GRID_SPAN)
			var sample: Color = _sample_source(source, bounds, u, v)
			if _rgb_distance(sample, palette) <= COLOR_DISTANCE_LIMIT:
				hits += 1
	return {"hits": hits, "fraction": float(hits) / float(total)}


## Selects the best known shape and D4 orientation using palette-mask overlap.
## [param source] is the original image with the icon still composited over the room.
## [param bounds] is the canonical source rectangle of the room.
## [param palette] is the Error Room background's opaque reference color.
## [param variants] contains the catalog-derived background-only orientation masks.
static func _find_best_variant(
	source: Image, bounds: Rect2, palette: Color, variants: Array
) -> Dictionary:
	var best: Dictionary = {
		"score": 0.0, "frame": -1, "orientation": "NONE",
		"shift_x": 0.0, "shift_y": 0.0,
	}
	for shift_y: float in ALIGNMENT_OFFSETS:
		for shift_x: float in ALIGNMENT_OFFSETS:
			var observed: PackedByteArray = _sample_animated_mask(
				source, bounds, palette, shift_x, shift_y
			)
			for variant: Dictionary in variants:
				var score: float = _mask_overlap_score(observed, variant["mask"])
				if score > float(best["score"]):
					best = {
						"score": score,
						"frame": int(variant["frame"]),
						"orientation": str(variant["orientation"]),
						"shift_x": shift_x,
						"shift_y": shift_y,
					}
	return best


## Samples an extended 19x19 background footprint centered over a 15x15 room.
## [param source] is the source screenshot.
## [param bounds] is the room's canonical source rectangle.
## [param palette] identifies Error-background-colored pixels.
## [param shift_x] offsets the sprite horizontally in cell-width units.
## [param shift_y] offsets the sprite vertically in cell-height units.
static func _sample_animated_mask(
	source: Image, bounds: Rect2, palette: Color,
	shift_x: float, shift_y: float
) -> PackedByteArray:
	var mask: PackedByteArray = PackedByteArray()
	mask.resize(ANIMATED_FRAME_SPAN * ANIMATED_FRAME_SPAN)
	for y in range(ANIMATED_FRAME_SPAN):
		for x in range(ANIMATED_FRAME_SPAN):
			var u: float = (float(x) - float(FRAME_BORDER_PX) + 0.5) / float(STATIC_FRAME_SPAN) + shift_x
			var v: float = (float(y) - float(FRAME_BORDER_PX) + 0.5) / float(STATIC_FRAME_SPAN) + shift_y
			if _rgb_distance(_sample_source(source, bounds, u, v), palette) <= COLOR_DISTANCE_LIMIT:
				mask[y * ANIMATED_FRAME_SPAN + x] = 1
	return mask


## Measures an overlap F1 score, not a probability that the room is Error.
## [param observed] flags pixels whose screenshot color resembles the Error background.
## [param expected] flags opaque pixels in one transformed reference-background frame.
static func _mask_overlap_score(observed: PackedByteArray, expected: PackedByteArray) -> float:
	var observed_count: int = 0
	var expected_count: int = 0
	var overlap: int = 0
	for index in range(mini(observed.size(), expected.size())):
		var source_hit: bool = observed[index] != 0
		var reference_hit: bool = expected[index] != 0
		if source_hit:
			observed_count += 1
		if reference_hit:
			expected_count += 1
		if source_hit and reference_hit:
			overlap += 1
	if observed_count + expected_count == 0:
		return 0.0
	return 2.0 * float(overlap) / float(observed_count + expected_count)


## Reads a pixel without clamping the extended sprite into the screenshot edges.
## [param source] is the full screenshot image.
## [param bounds] is the cell's canonical source-pixel bounds.
## [param u] is the horizontal position, potentially outside this one cell.
## [param v] is the vertical position, potentially outside this one cell.
static func _sample_source(source: Image, bounds: Rect2, u: float, v: float) -> Color:
	var x: int = roundi(bounds.position.x + bounds.size.x * u)
	var y: int = roundi(bounds.position.y + bounds.size.y * v)
	if x < 0 or y < 0 or x >= source.get_width() or y >= source.get_height():
		return Color(0.0, 0.0, 0.0, 1.0)
	return source.get_pixel(x, y)


## Returns normalized RGB Euclidean distance for color-tolerant sprite comparison.
## [param first] is the sampled screenshot color.
## [param second] is the catalog background color.
static func _rgb_distance(first: Color, second: Color) -> float:
	var dr: float = first.r - second.r
	var dg: float = first.g - second.g
	var db: float = first.b - second.b
	return sqrt(dr * dr + dg * dg + db * db) / sqrt(3.0)

#endregion
