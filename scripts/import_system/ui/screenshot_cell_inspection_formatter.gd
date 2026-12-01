class_name ScreenshotCellInspectionFormatter
extends RefCounted


# Read-only diagnostic presentation. No pixel sampling, threshold decisions,
# scene dependencies, or mutations of stored occupancy evidence are allowed.


#region Cell Report

## Describes one logical cell using exactly the evidence already recorded by 3A.2.
## Displayed confidence is a heuristic score, not a calibrated probability.
static func format_cell(cell: ScreenshotCellObservation) -> String:
	if cell == null:
		return "No cell selected."
	
	var evidence: Dictionary = cell.occupancy_evidence
	var lines: PackedStringArray = PackedStringArray()
	lines.append("Row %d, Column %d (1-based)" % [cell.map_cell.y + 1, cell.map_cell.x + 1])
	lines.append("Map cell (x, y): (%d, %d) — 0-based" % [cell.map_cell.x, cell.map_cell.y])
	lines.append("Measured grid cell (x, y): (%d, %d)" % [cell.measured_grid_cell.x, cell.measured_grid_cell.y])
	lines.append("Visibility: %s (%.1f%% source coverage)" % [
		_visibility_label(cell.visibility), cell.visible_area_ratio * 100.0
	])
	lines.append("Occupancy: %s" % _occupancy_label(cell.occupancy))
	lines.append("Confidence: %.3f (heuristic; not a probability)" % cell.occupancy_confidence)
	lines.append("Reason: %s" % str(evidence.get("reason", "not recorded (default rule)")))
	
	# Print only measurements actually stored by the detector. Missing values
	# must never be shown as zero, which would disguise unavailable evidence.
	_append_measurement(lines, evidence, "border_score", "Border score")
	_append_measurement(lines, evidence, "interior_score", "Interior score")
	_append_measurement(lines, evidence, "room_score", "Combined room score")
	_append_measurement(lines, evidence, "interior_luma", "Interior luminance")
	_append_measurement(lines, evidence, "interior_spread", "Interior luminance spread")
	_append_measurement(lines, evidence, "background_reference_luma", "Background luminance reference")
	_append_measurement(lines, evidence, "background_luma_delta", "Interior minus background")
	_append_measurement(lines, evidence, "verified_stripe_confidence", "Verified stripe evidence")
	_append_measurement(lines, evidence, "suspected_stripe_confidence", "Suspected stripe evidence")
	if evidence.has("bright_interior_support"):
		lines.append("Strong interior-only support: %s" % str(bool(evidence["bright_interior_support"])))
	if evidence.has("background_like_luma"):
		lines.append("Background-like luminance: %s" % str(bool(evidence["background_like_luma"])))
	lines.append("Source rect (px): %s" % str(cell.source_rect_px))
	lines.append("Visible rect (px): %s" % str(cell.visible_rect_px))
	return "\n".join(lines)


## Adds a numeric field only if the classifier actually measured it.
static func _append_measurement(lines: PackedStringArray, evidence: Dictionary, key: String, title: String) -> void:
	if not evidence.has(key):
		return
	lines.append("%s: %.3f" % [title, float(evidence[key])])


## Converts visibility enum values to stable labels for inspection reports.
static func _visibility_label(value: int) -> String:
	match value:
		ScreenshotCellObservation.Visibility.FULLY_VISIBLE:
			return "fully visible"
		ScreenshotCellObservation.Visibility.PARTIALLY_VISIBLE:
			return "partially visible"
		_:
			return "not visible"


## Converts occupancy enum values without making unknown cells appear empty.
static func _occupancy_label(value: int) -> String:
	match value:
		ScreenshotCellObservation.Occupancy.ROOM:
			return "ROOM (provisional)"
		ScreenshotCellObservation.Occupancy.EMPTY:
			return "EMPTY (provisional)"
		ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
			return "CHECKED EMPTY (provisional)"
		ScreenshotCellObservation.Occupancy.UNCERTAIN:
			return "UNCERTAIN"
		_:
			return "NOT ANALYZED"

#endregion
