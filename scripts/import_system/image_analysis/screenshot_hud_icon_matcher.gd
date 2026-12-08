class_name ScreenshotHudIconMatcher
extends RefCounted


# Compare the actual HUD icon with the catalog's static 15x15 icon textures.
# Neither the predicted 5B icon rectangle nor counter order identifies a kind.
const ICON_TEXTURE_SIZE: Vector2i = Vector2i(15, 15)
const MIN_OPAQUE_POINTS: int = 100
const MAX_MEAN_CHANNEL_ERROR: float = 13.0
const MIN_NEXT_KIND_ERROR_MARGIN: float = 5.0
const REFERENCE_ERROR_NORMALIZER: float = 64.0

# The game HUD draws larger icons close to the numbers; the solver panel
# places a help button between a smaller icon and its associated numbers.
# Both positions are merely search hypotheses verified against source pixels.
const GAME_SCALE_FACTORS: Array = [1.20, 1.27, 1.33]
const PANEL_SCALE_FACTORS: Array = [0.96, 1.03, 1.10]
const SEARCH_OFFSETS: Array = [-8, -6, -4, -2, 0, 2, 4, 6, 8]


#region Catalog Preparation

## Builds reference colors from the existing secret-room catalog, not copied asset paths.
## Returns a shared opaque sampling mask and supported icon references.
static func prepare_catalog() -> Dictionary:
	if GameData.room_secret_types == null:
		return {}
	
	# Require enough common source pixels to discriminate the twelve known icons.
	var points: Array[Vector2i] = []
	var references: Array[Dictionary] = []
	var room_types: Array[RoomSecretType] = GameData.room_secret_types.get_all()
	for room_type in room_types:
		if room_type == null or room_type.icon == null:
			continue
		var icon_image: Image = room_type.icon.get_image()
		if icon_image == null or icon_image.is_empty() \
				or icon_image.get_size() != ICON_TEXTURE_SIZE:
			continue
		icon_image.convert(Image.FORMAT_RGBA8)
		
		# The existing HUD icon sheets share the same 121-pixel opaque footprint.
		if points.is_empty():
			for y in range(ICON_TEXTURE_SIZE.y):
				for x in range(ICON_TEXTURE_SIZE.x):
					if icon_image.get_pixel(x, y).a >= 0.95:
						points.append(Vector2i(x, y))
		if points.size() < MIN_OPAQUE_POINTS:
			return {}
		var pixels: PackedColorArray = PackedColorArray()
		var compatible: bool = true
		for point in points:
			var pixel: Color = icon_image.get_pixelv(point)
			if pixel.a < 0.95:
				compatible = false
				break
			pixels.append(pixel)
		if not compatible:
			continue
		references.append({
			"kind": room_type.kind,
			"name": room_type.get_display_name(),
			"colors": pixels,
		})
	
	# One template cannot establish uniqueness; missing assets stay unidentified.
	if references.size() < 2:
		return {}
	return {"points": points, "references": references}

#endregion


#region Icon Matching

## Ranks each distinct catalog kind against icon artwork near an X/Y slash.
## [param image] is the original screenshot, never a scaled preview.
## [param location] supplies a retained slash position, not a trusted icon box.
## [param catalog] is the detached catalog prepared once per recognition attempt.
## [param nominal_slash_height] is an optional consensus height for a damaged slash.
## Returns the accepted kind or NONE and the independently located icon bounds.
static func recognize(
	image: Image, location: ScreenshotHudCounterLocation, catalog: Dictionary,
	nominal_slash_height: int = 0
) -> Dictionary:
	if image == null or image.is_empty() or location == null \
			or not location.slash_rect.has_area() or catalog.is_empty():
		return _unknown("CATALOG_OR_SOURCE_UNAVAILABLE")
	var points: Array[Vector2i] = catalog.get("points", [])
	var references: Array[Dictionary] = catalog.get("references", [])
	if points.size() < MIN_OPAQUE_POINTS or references.size() < 2:
		return _unknown("ICON_REFERENCE_INCOMPLETE")
	
	# Retain the best independent geometric match for every catalog kind.
	var best_by_kind: Dictionary = {}
	var slash: Rect2i = location.slash_rect
	var font_scale: float = float(slash.size.y) / 7.0
	var image_bounds: Rect2i = Rect2i(Vector2i.ZERO, image.get_size())
	var measured_positions: int = 0
	for layout_index in range(2):
		var game_layout: bool = layout_index == 0
		var scales: Array = GAME_SCALE_FACTORS if game_layout else PANEL_SCALE_FACTORS
		var horizontal_offset: float = 21.3 if game_layout else 58.0
		var vertical_offset: float = 5.3 if game_layout else 4.3
		var layout_name: String = "GAME_HUD" if game_layout else "SOLVER_PANEL"
		for scale_factor in scales:
			var icon_scale: float = font_scale * float(scale_factor)
			var center_x: float = float(slash.position.x) - horizontal_offset * icon_scale
			var center_y: float = float(slash.position.y) - vertical_offset * icon_scale
			var edge: int = ceili(float(ICON_TEXTURE_SIZE.x) * icon_scale)
			for offset_x in SEARCH_OFFSETS:
				for offset_y in SEARCH_OFFSETS:
					var x: int = roundi(center_x) + int(offset_x)
					var y: int = roundi(center_y) + int(offset_y)
					var rect: Rect2i = Rect2i(x, y, edge, edge)
					if not image_bounds.encloses(rect):
						continue
					
					# Read screenshot pixels once for all twelve independently scored kinds.
					var observed: PackedColorArray = PackedColorArray()
					for point in points:
						var pixel_x: int = roundi(float(x) + (float(point.x) + 0.5) * icon_scale)
						var pixel_y: int = roundi(float(y) + (float(point.y) + 0.5) * icon_scale)
						if pixel_x < 0 or pixel_y < 0 \
								or pixel_x >= image.get_width() or pixel_y >= image.get_height():
							observed.clear()
							break
						observed.append(image.get_pixel(pixel_x, pixel_y))
					if observed.size() != points.size():
						continue
					measured_positions += 1
					for catalog_entry in references:
						var kind: RoomSecretType.Kind = catalog_entry["kind"]
						var colors: PackedColorArray = catalog_entry["colors"]
						var difference: float = 0.0
						for index in range(observed.size()):
							var actual: Color = observed[index]
							var expected: Color = colors[index]
							difference += (
								absf(actual.r - expected.r)
								+ absf(actual.g - expected.g)
								+ absf(actual.b - expected.b)
							) * (255.0 / 3.0)
						var mean_error: float = difference / float(observed.size())
						if mean_error < float(best_by_kind.get(kind, {}).get("mean_error", INF)):
							best_by_kind[kind] = {
								"kind": kind,
								"name": catalog_entry["name"],
								"mean_error": mean_error,
								"icon_rect": rect,
								"layout": layout_name,
								"icon_scale": icon_scale,
							}
	
	# A single color similarity is not enough; require a distinct second-best kind.
	var ranked: Array[Dictionary] = []
	for candidate in best_by_kind.values():
		ranked.append(candidate)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["mean_error"]) < float(b["mean_error"])
	)
	if ranked.size() < 2:
		return _unknown("INSUFFICIENT_VALID_ICON_REGIONS")
	var first: Dictionary = ranked[0]
	var second: Dictionary = ranked[1]
	var best_error: float = float(first["mean_error"])
	var margin: float = float(second["mean_error"]) - best_error
	var accepted: bool = best_error <= MAX_MEAN_CHANNEL_ERROR \
			and margin >= MIN_NEXT_KIND_ERROR_MARGIN
	
	# Retain the proven first-pass decision before testing any narrower evidence.
	var base_result: Dictionary = {
		"accepted": accepted,
		"kind": first["kind"] if accepted else RoomSecretType.Kind.NONE,
		"icon_rect": first["icon_rect"],
		"score": clampf(1.0 - best_error / REFERENCE_ERROR_NORMALIZER, 0.0, 1.0) if accepted else 0.0,
		"reason": "UNIQUE_SOURCE_PIXEL_ICON_MATCH" if accepted else "ICON_EVIDENCE_INCONCLUSIVE",
		"best_error": best_error,
		"next_kind_margin": margin,
		"layout": first["layout"],
		"positions_examined": measured_positions,
		"ranked_candidates": ranked,
	}
	if accepted:
		return base_result
	
	# Ignore an unrelated runner-up position only if the winning icon is
	# strongly unique among all catalog kinds at that exact source location.
	return ScreenshotHudIconMatchRefiner.refine(
		image, location, catalog, base_result, nominal_slash_height,
		MAX_MEAN_CHANNEL_ERROR, MIN_NEXT_KIND_ERROR_MARGIN, REFERENCE_ERROR_NORMALIZER
	)


## Provides a safe result when reference pixels or source geometry are unavailable.
## [param reason] identifies the missing source of confidence for diagnostics.
static func _unknown(reason: String) -> Dictionary:
	return {
		"accepted": false,
		"kind": RoomSecretType.Kind.NONE,
		"icon_rect": Rect2i(),
		"score": 0.0,
		"reason": reason,
		"best_error": -1.0,
		"next_kind_margin": 0.0,
		"layout": "UNKNOWN",
		"positions_examined": 0,
		"ranked_candidates": [],
	}

#endregion
