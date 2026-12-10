class_name ScreenshotHudPartialSlashRecovery
extends RefCounted


# A secondary, geometry-only pass for HUD rows partly covered by foreground art.
# Only confirmed slash rows can establish column alignment and row spacing.
const COLUMN_X_TOLERANCE: int = 8
const ROW_Y_TOLERANCE: int = 7
const MIN_CONFIRMED_COLUMN_ROWS: int = 3
const MIN_SLASH_PATTERN_COVERAGE: float = 0.30
const MIN_TEXT_INK_AT_REFERENCE_SCALE: float = 60.0


#region Row Recovery

## Finds one-step missing HUD row locations supported by a repeated column and surviving text ink.
## [param image] is the complete, unchanged original screenshot.
## [param confirmed] contains directly located, unmodified slash candidates from the current attempt.
## [param search] is the source-pixel region actually scanned by the primary locator.
## Returns additional *tentative locations*, never decoded digits, maximum values, or secret kinds.
static func find_partial_rows(
	image: Image,
	confirmed: Array[ScreenshotHudCounterLocation],
	search: Rect2i
) -> Array[ScreenshotHudCounterLocation]:
	var recovered: Array[ScreenshotHudCounterLocation] = []
	if image == null or image.is_empty() or confirmed.is_empty() \
			or not search.has_area() \
			or not Rect2i(Vector2i.ZERO, image.get_size()).encloses(search):
		return recovered
	
	# Process each sufficiently populated slash column only once.
	var processed_column_x: Array[int] = []
	for primary in confirmed:
		var column_x: int = primary.slash_rect.position.x
		var processed: bool = false
		for recorded_x in processed_column_x:
			if abs(recorded_x - column_x) <= COLUMN_X_TOLERANCE:
				processed = true
				break
		if processed:
			continue
		processed_column_x.append(column_x)
		
		# Only the same observed column can establish a repeated HUD row interval.
		var column: Array[ScreenshotHudCounterLocation] = []
		for candidate in confirmed:
			if abs(candidate.slash_rect.position.x - column_x) <= COLUMN_X_TOLERANCE:
				column.append(candidate)
		if column.size() < MIN_CONFIRMED_COLUMN_ROWS:
			continue
		column.sort_custom(_less_by_y)
		var row_step: int = _find_reliable_row_step(column)
		if row_step <= 0:
			continue
		
		# Probe at most one row interval beyond each confirmed observation.
		# A missing slot is never accepted from spacing alone.
		for anchor in column:
			var proposed_slash: Rect2i = Rect2i(
				anchor.slash_rect.position + Vector2i(0, row_step),
				anchor.slash_rect.size
			)
			if not search.encloses(proposed_slash):
				continue
			if _has_existing_row(confirmed, recovered, proposed_slash):
				continue
			
			# The surviving slash pixels must agree with the source-row slash shape.
			var partial_support: float = _retained_slash_ink_fraction(
				image, anchor.slash_rect, proposed_slash
			)
			if partial_support < MIN_SLASH_PATTERN_COVERAGE:
				continue
			
			# Independently require glyph-sized, bright text evidence near the slash.
			var scale: float = float(proposed_slash.size.y) / 33.0
			var left_probe: Rect2i = Rect2i(
				proposed_slash.position + Vector2i(roundi(-34.0 * scale), roundi(-5.0 * scale)),
				Vector2i(maxi(1, roundi(30.0 * scale)), maxi(1, roundi(43.0 * scale)))
			)
			var right_probe: Rect2i = Rect2i(
				Vector2i(proposed_slash.end.x, proposed_slash.position.y + roundi(-5.0 * scale)),
				Vector2i(maxi(1, roundi(31.0 * scale)), maxi(1, roundi(43.0 * scale)))
			)
			var left_ink: int = _count_text_ink(image, left_probe)
			var right_ink: int = _count_text_ink(image, right_probe)
			var min_ink: int = maxi(12, roundi(MIN_TEXT_INK_AT_REFERENCE_SCALE * scale * scale))
			var left_supported: bool = left_ink >= min_ink
			var right_supported: bool = right_ink >= min_ink
			if not left_supported and not right_supported:
				continue
			
			# Copy geometries from the source row instead of claiming the slash is intact.
			var shift: Vector2i = Vector2i(0, row_step)
			var source_bounds: Rect2i = Rect2i(Vector2i.ZERO, image.get_size())
			var proposed_text: Rect2i = Rect2i(anchor.text_rect.position + shift, anchor.text_rect.size)
			var proposed_icon: Rect2i = Rect2i(anchor.icon_rect.position + shift, anchor.icon_rect.size)
			var proposed_counter: Rect2i = Rect2i(anchor.counter_rect.position + shift, anchor.counter_rect.size)
			if not source_bounds.encloses(proposed_text) or not source_bounds.encloses(proposed_counter) \
					or not source_bounds.encloses(proposed_icon):
				continue
			
			# Explicitly identify row-aligned fallback evidence as lower-confidence geometry.
			var support_score: float = minf(0.74, 0.55 + partial_support * 0.15 \
				+ (0.04 if left_supported else 0.0) + (0.04 if right_supported else 0.0))
			var location: ScreenshotHudCounterLocation = ScreenshotHudCounterLocation.create(
				proposed_slash, proposed_text, proposed_icon, proposed_counter,
				left_supported, right_supported, support_score,
				{
					"geometry_rule": "PARTIAL_SLASH_ROW_ALIGNMENT",
					"reference_slash_y": anchor.slash_rect.position.y,
					"inferred_row_step": row_step,
					"partial_slash_template_coverage": snappedf(partial_support, 0.001),
					"left_text_ink_pixels": left_ink,
					"right_text_ink_pixels": right_ink,
					"digits_analyzed": false,
					"secret_kind_analyzed": false,
				}
			)
			if location != null:
				recovered.append(location)
	return recovered


## Compares two candidate rows by the original-image Y coordinate.
## [param first] is the first source-pixel location to order.
## [param second] is the second source-pixel location to order.
static func _less_by_y(first: ScreenshotHudCounterLocation, second: ScreenshotHudCounterLocation) -> bool:
	return first.slash_rect.position.y < second.slash_rect.position.y


## Finds a stable row interval and rejects columns without repeated spacing evidence.
## [param column] contains source-pixel candidates sorted by vertical position.
## Returns zero when a regular interval is not supported by at least two neighbors.
static func _find_reliable_row_step(column: Array[ScreenshotHudCounterLocation]) -> int:
	var intervals: Array[int] = []
	for index in range(column.size() - 1):
		var delta: int = column[index + 1].slash_rect.position.y \
			- column[index].slash_rect.position.y
		if delta >= 40 and delta <= 150:
			intervals.append(delta)
	if intervals.size() < 2:
		return 0
	intervals.sort()
	var typical: int = intervals[floori(float(intervals.size()) / 2.0)]
	var matching: int = 0
	for delta in intervals:
		if abs(delta - typical) <= 5:
			matching += 1
	if matching < maxi(2, ceili(float(intervals.size()) * 0.70)):
		return 0
	return typical


## Checks for an already stored row at approximately the proposed slash position.
## [param confirmed] contains direct primary-locator observations.
## [param recovered] contains supplementary rows already accepted by this pass.
## [param proposed] is the candidate slot inferred from column spacing.
static func _has_existing_row(
	confirmed: Array[ScreenshotHudCounterLocation],
	recovered: Array[ScreenshotHudCounterLocation], proposed: Rect2i
) -> bool:
	for candidate in confirmed:
		if abs(candidate.slash_rect.position.x - proposed.position.x) <= COLUMN_X_TOLERANCE \
				and abs(candidate.slash_rect.position.y - proposed.position.y) <= ROW_Y_TOLERANCE:
			return true
	for candidate in recovered:
		if abs(candidate.slash_rect.position.x - proposed.position.x) <= COLUMN_X_TOLERANCE \
				and abs(candidate.slash_rect.position.y - proposed.position.y) <= ROW_Y_TOLERANCE:
			return true
	return false

#endregion


#region Partial Pixel Evidence

## Measures how much of a confirmed source slash's bright pixel pattern survives at a predicted row.
## [param image] contains the source RGB pixels without diagnostic drawing.
## [param reference_rect] encloses a directly located slash used as the shape reference.
## [param proposed] encloses the same-sized expected slash at a missing row position.
## Returns a diagnostic fraction, not a calibrated probability of a counter.
static func _retained_slash_ink_fraction(image: Image, reference_rect: Rect2i, proposed: Rect2i) -> float:
	if reference_rect.size != proposed.size:
		return 0.0
	var bounds: Rect2i = Rect2i(Vector2i.ZERO, image.get_size())
	if not bounds.encloses(reference_rect) or not bounds.encloses(proposed):
		return 0.0
	var reference_ink: int = 0
	var retained_ink: int = 0
	for y in range(reference_rect.size.y):
		for x in range(reference_rect.size.x):
			if not _is_text_ink(image.get_pixel(reference_rect.position.x + x, reference_rect.position.y + y)):
				continue
			reference_ink += 1
			if _is_text_ink(image.get_pixel(proposed.position.x + x, proposed.position.y + y)):
				retained_ink += 1
	if reference_ink < 20:
		return 0.0
	return float(retained_ink) / float(reference_ink)


## Counts bright white/green source pixels in a small expected digit area.
## [param image] is the complete original screenshot.
## [param requested] is the proposed left- or right-text evidence rectangle.
static func _count_text_ink(image: Image, requested: Rect2i) -> int:
	var bounded: Rect2i = requested.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	var count: int = 0
	for y in range(bounded.position.y, bounded.end.y):
		for x in range(bounded.position.x, bounded.end.x):
			if _is_text_ink(image.get_pixel(x, y)):
				count += 1
	return count


## Applies the same narrow white/green ink definition as the primary HUD slash locator.
## [param color] is one original-image pixel, not a processed preview color.
static func _is_text_ink(color: Color) -> bool:
	var high: float = maxf(color.r, maxf(color.g, color.b))
	var low: float = minf(color.r, minf(color.g, color.b))
	var pale: bool = low > 0.55 and (high - low) < 0.25
	var green: bool = color.g > 0.51 and color.g > color.r * 1.25 \
		and color.g > color.b * 1.10
	return pale or green

#endregion
