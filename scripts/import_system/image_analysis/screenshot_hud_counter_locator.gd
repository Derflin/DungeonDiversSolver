class_name ScreenshotHudCounterLocator
extends RefCounted


# Restrict expensive pixel-component extraction to the upper-right game HUD.
# Bands overlap so a glyph crossing a band edge is examined in full elsewhere.
const BAND_HEIGHT: int = 192
const BAND_OVERLAP: int = 64
const MAX_STORED_COMPONENT_PIXELS: int = 2400


#region Search Geometry

## Estimates the original-image region where right-side HUD counters may appear.
## [param image] is the complete decoded screenshot, not a scaled preview.
static func get_search_region(image: Image) -> Rect2i:
	if image == null or image.is_empty():
		return Rect2i()
	
	# Detect the game's right display boundary instead of assuming image-right.
	# Black letterboxing must not shift the target region out of the picture.
	var right_edge: int = _find_content_right_edge(image)
	var width: int = mini(right_edge, maxi(360, roundi(float(image.get_width()) * 0.27)))
	# The solver's secret-parameter panel can extend almost to the bottom edge.
	var height: int = image.get_height()
	return Rect2i(right_edge - width, 0, width, height)


## Divides the search rectangle into overlapping, frame-yieldable bands.
## [param search] is an original-image search rectangle returned by get_search_region.
static func get_search_bands(search: Rect2i) -> Array[Rect2i]:
	var bands: Array[Rect2i] = []
	if not search.has_area():
		return bands
	
	# The overlap also handles glyphs that begin just before a band boundary.
	var y: int = search.position.y
	var step: int = BAND_HEIGHT - BAND_OVERLAP
	while y < search.end.y:
		var end_y: int = mini(search.end.y, y + BAND_HEIGHT)
		bands.append(Rect2i(search.position.x, y, search.size.x, end_y - y))
		if end_y >= search.end.y:
			break
		y += step
	return bands


## Finds the probable display-right edge using several nonblack source-image rows.
## [param image] is the screenshot whose side margins may be black.
static func _find_content_right_edge(image: Image) -> int:
	var width: int = image.get_width()
	var height: int = image.get_height()
	var ys: Array[int] = [
		roundi(float(height) * 0.18),
		roundi(float(height) * 0.36),
		roundi(float(height) * 0.54),
	]
	
	# Require agreement on two different rows so isolated UI pixels do not qualify.
	for x in range(width - 1, maxi(0, floori(float(width) / 2.0)), -4):
		var visible: int = 0
		for y in ys:
			var color: Color = image.get_pixel(x, clampi(y, 0, height - 1))
			if maxf(color.r, maxf(color.g, color.b)) > 0.085:
				visible += 1
		if visible >= 2:
			return mini(width, x + 4)
	return width

#endregion


#region Pixel Components

## Locates slash-shaped HUD text components inside one original-image band.
## [param image] is the complete decoded screenshot.
## [param band] is a source-pixel band within the selected search region.
## Results contain no decoded digits and no assigned RoomSecretType.Kind.
static func locate_in_band(image: Image, band: Rect2i) -> Array[ScreenshotHudCounterLocation]:
	var locations: Array[ScreenshotHudCounterLocation] = []
	if image == null or image.is_empty() or not band.has_area() \
			or not Rect2i(Vector2i.ZERO, image.get_size()).encloses(band):
		return locations
	
	# Make a local bright-glyph mask; ordinary dark decorations are excluded.
	var width: int = band.size.x
	var height: int = band.size.y
	var mask := PackedByteArray()
	mask.resize(width * height)
	for y in range(height):
		for x in range(width):
			if _is_text_ink(image.get_pixel(band.position.x + x, band.position.y + y)):
				mask[y * width + x] = 1
	
	# Eight-connected components preserve the game's stair-stepped slash glyph.
	var visited := PackedByteArray()
	visited.resize(width * height)
	var components: Array[Dictionary] = []
	for start_index in range(mask.size()):
		if mask[start_index] == 0 or visited[start_index] != 0:
			continue
		var component: Dictionary = _extract_component(mask, visited, width, height, start_index)
		var area: Rect2i = component["rect"]
		if area.size.x >= 7 and area.size.x <= 82 \
				and area.size.y >= 11 and area.size.y <= 90 \
				and int(component["area"]) >= 22:
			components.append(component)
	
	# Slash evidence requires a narrow connected foreground descending leftward.
	for component in components:
		var slash: Rect2i = component["rect"]
		var diagonal_strength: float = _slash_diagonal_strength(component)
		if diagonal_strength < 0.30:
			continue
		var left_found: bool = _has_neighboring_glyph(components, slash, true)
		var right_found: bool = _has_neighboring_glyph(components, slash, false)
		if not left_found and not right_found:
			continue
		
		# Retain partial candidates, since game artwork can overlap a digit.
		var score: float = clampf(0.52 + diagonal_strength * 0.18 \
			+ (0.13 if left_found else 0.0) + (0.13 if right_found else 0.0), 0.0, 1.0)
		var location: ScreenshotHudCounterLocation = _build_location(
			slash, band.position, image.get_size(), left_found, right_found,
			score, diagonal_strength
		)
		if location != null:
			locations.append(location)
	return locations


## Tests whether a source pixel resembles the HUD's light or green glyph ink.
## [param color] is a decoded source-pixel Color, not a premultiplied preview.
static func _is_text_ink(color: Color) -> bool:
	# White text is nearly achromatic; completed counters can use vivid green.
	var high: float = maxf(color.r, maxf(color.g, color.b))
	var low: float = minf(color.r, minf(color.g, color.b))
	var pale: bool = low > 0.55 and (high - low) < 0.25
	var green: bool = color.g > 0.51 and color.g > color.r * 1.25 \
		and color.g > color.b * 1.10
	return pale or green


## Flood-fills a single bright component and retains only bounded shape evidence.
## [param mask] describes bright pixels in the local band.
## [param visited] receives visited flags for the same band.
## [param width] is the band's pixel width.
## [param height] is the band's pixel height.
## [param start_index] is the first unvisited bright pixel in the component.
static func _extract_component(
	mask: PackedByteArray, visited: PackedByteArray,
	width: int, height: int, start_index: int
) -> Dictionary:
	var queue := PackedInt32Array()
	queue.append(start_index)
	visited[start_index] = 1
	var head: int = 0
	var min_x: int = width
	var min_y: int = height
	var max_x: int = 0
	var max_y: int = 0
	var points := PackedVector2Array()
	
	# Collect enough pixels to measure a glyph; ignore overlarge decorative blobs.
	while head < queue.size():
		var index: int = queue[head]
		head += 1
		var y: int = floori(float(index) / float(width))
		var x: int = index - y * width
		min_x = mini(min_x, x)
		max_x = maxi(max_x, x)
		min_y = mini(min_y, y)
		max_y = maxi(max_y, y)
		if points.size() < MAX_STORED_COMPONENT_PIXELS:
			points.append(Vector2(float(x), float(y)))
		
		# Follow diagonally touching pixel-art steps, not only cardinal pixels.
		for dy in range(-1, 2):
			var neighbor_y: int = y + dy
			if neighbor_y < 0 or neighbor_y >= height:
				continue
			for dx in range(-1, 2):
				var neighbor_x: int = x + dx
				if neighbor_x < 0 or neighbor_x >= width:
					continue
				var next_index: int = neighbor_y * width + neighbor_x
				if mask[next_index] == 1 and visited[next_index] == 0:
					visited[next_index] = 1
					queue.append(next_index)
	return {
		"rect": Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1),
		"area": queue.size(),
		"points": points,
	}


## Scores a slash's steep right-to-left diagonal; rejects ordinary digit blobs.
## [param component] contains the source glyph's local rectangle and pixels.
static func _slash_diagonal_strength(component: Dictionary) -> float:
	var rect: Rect2i = component["rect"]
	var area: int = int(component["area"])
	var width: float = float(rect.size.x)
	var height: float = float(rect.size.y)
	if width / height < 0.50 or width / height > 0.90:
		return 0.0
	var density: float = float(area) / (width * height)
	if density < 0.08 or density > 0.34:
		return 0.0
	if area > MAX_STORED_COMPONENT_PIXELS:
		return 0.0
	
	# The slash's upper pixels must sit visibly right of its lower pixels.
	var top_sum: float = 0.0
	var bottom_sum: float = 0.0
	var top_count: int = 0
	var bottom_count: int = 0
	var points: PackedVector2Array = component["points"]
	for point in points:
		var relative_y: float = point.y - float(rect.position.y)
		if relative_y < height * 0.32:
			top_sum += point.x
			top_count += 1
		if relative_y > height * 0.68:
			bottom_sum += point.x
			bottom_count += 1
	if top_count < 6 or bottom_count < 6:
		return 0.0
	var displacement: float = top_sum / float(top_count) - bottom_sum / float(bottom_count)
	if displacement < width * 0.30 or displacement > width * 1.05:
		return 0.0
	return clampf(displacement / width, 0.0, 1.0)


## Checks for glyph-like components immediately beside a slash at the same row.
## [param components] are bright connected components from the same band.
## [param slash] is the local component rectangle being evaluated.
## [param left_side] selects the current-count side when true, maximum side otherwise.
static func _has_neighboring_glyph(
	components: Array[Dictionary], slash: Rect2i, left_side: bool
) -> bool:
	var scale: float = float(slash.size.y) / 33.0
	var min_gap: int = maxi(1, roundi(2.0 * scale))
	var max_gap: int = maxi(5, roundi(18.0 * scale))
	for component in components:
		var other: Rect2i = component["rect"]
		if other == slash:
			continue
		var gap: int = slash.position.x - other.end.x if left_side \
			else other.position.x - slash.end.x
		if gap < min_gap or gap > max_gap:
			continue
		if abs(other.position.y - slash.position.y) > maxi(3, roundi(8.0 * scale)):
			continue
		if other.size.y < slash.size.y * 0.65 or other.size.y > slash.size.y * 1.35:
			continue
		return true
	return false

#endregion


#region Candidate Geometry

## Wraps a detected slash with estimated icon, text and full-counter regions.
## [param slash] is the local glyph rectangle.
## [param origin] is the band's offset in the original screenshot.
## [param image_size] is the complete decoded screenshot's dimensions.
## [param left_found] identifies text beside the current-count side.
## [param right_found] identifies text beside the maximum-count side.
## [param score] measures geometric support and is not a probability.
## [param diagonal_strength] is the slash shape's top-to-bottom displacement.
static func _build_location(
	slash: Rect2i, origin: Vector2i, image_size: Vector2i,
	left_found: bool, right_found: bool, score: float, diagonal_strength: float
) -> ScreenshotHudCounterLocation:
	var source_slash: Rect2i = Rect2i(slash.position + origin, slash.size)
	var scale: float = float(source_slash.size.y) / 33.0
	var x: int = source_slash.position.x
	var y: int = source_slash.position.y
	var full: Rect2i = Rect2i(Vector2i.ZERO, image_size)
	
	# Keep all estimated rectangles inside the source, including cropped HUDs.
	var text: Rect2i = Rect2i(
		x - roundi(34.0 * scale), y - roundi(5.0 * scale),
		roundi(128.0 * scale), roundi(43.0 * scale)
	).intersection(full)
	var icon: Rect2i = Rect2i(
		x - roundi(111.0 * scale), y - roundi(42.0 * scale),
		roundi(74.0 * scale), roundi(85.0 * scale)
	).intersection(full)
	var counter: Rect2i = Rect2i(
		x - roundi(116.0 * scale), y - roundi(43.0 * scale),
		roundi(220.0 * scale), roundi(88.0 * scale)
	).intersection(full)
	return ScreenshotHudCounterLocation.create(
		source_slash, text, icon, counter, left_found, right_found, score,
		{
			"geometry_rule": "BRIGHT_DIAGONAL_SLASH_WITH_ADJACENT_GLYPH",
			"slash_diagonal_strength": snappedf(diagonal_strength, 0.001),
			"estimated_glyph_scale": snappedf(scale, 0.001),
			"digits_analyzed": false,
			"secret_kind_analyzed": false,
		}
	)

#endregion
