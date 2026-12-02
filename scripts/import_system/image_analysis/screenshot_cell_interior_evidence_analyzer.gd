class_name ScreenshotCellInteriorEvidenceAnalyzer
extends RefCounted


# Milestone 3A.5B: read-only color and texture features. This object holds
# a screenshot-local background profile; it NEVER assigns room occupancy.
# Colors are sampled from the original screenshot, not the solver's assets.
const PATCH_FRACTIONS := [0.20, 0.39, 0.61, 0.80]
const MIN_CELL_COVERAGE: float = 0.90
const MIN_CELL_SIDE: float = 12.0
const MAX_REFERENCE_LUMA_DISTANCE: float = 18.0
const MAX_REFERENCE_LUMA_SPREAD: float = 14.0
const MAX_REFERENCE_COLOR_DISPERSION: float = 16.0
const MAX_REFERENCE_TEXTURE_DELTA: float = 16.0
const BACKGROUND_BUCKET_SIZE: float = 16.0
const BACKGROUND_MATCH_COLOR_DISTANCE: float = 18.0
const MIN_REFERENCE_COUNT: int = 3
const MIN_REFERENCE_SHARE: float = 0.08


var _prepared: bool = false
var _profile_reliable: bool = false
var _background_rgb: Vector3 = Vector3.ZERO
var _background_luma: float = 0.0
var _reference_count: int = 0
var _candidate_count: int = 0
var _eligible_count: int = 0


#region Background Reference

## Finds a dominant, fairly uniform background color among complete cells.
## `prior_background_luma` is the EXISTING detector's screenshot percentile:
## it restricts candidate selection but is not treated as absolute truth.
## The profile may remain unreliable; individual raw features still work.
func prepare(source: Image, grid: ScreenshotCellGrid, prior_background_luma: float) -> bool:
	_prepared = false
	_profile_reliable = false
	_background_rgb = Vector3.ZERO
	_background_luma = prior_background_luma
	_reference_count = 0
	_candidate_count = 0
	_eligible_count = 0
	if source == null or source.is_empty() or grid == null or not grid.is_complete():
		return false
	if source.get_size() != grid.source_image_size:
		return false
	
	# Cluster visually uniform cell interiors by their median RGB. A repeated
	# background should form a large cluster, unlike decorative room tiles.
	# Reject candidates far from the pre-existing background-luma estimate.
	var buckets: Dictionary = {}
	for cell in grid.get_cells():
		if not _can_measure(source, cell):
			continue
		_eligible_count += 1
		var features: Dictionary = _sample_patch(source, cell.source_rect_px)
		if float(features["luma_spread"]) > MAX_REFERENCE_LUMA_SPREAD:
			continue
		if float(features["color_dispersion"]) > MAX_REFERENCE_COLOR_DISPERSION:
			continue
		if float(features["texture_delta"]) > MAX_REFERENCE_TEXTURE_DELTA:
			continue
		if absf(float(features["median_luma"]) - prior_background_luma) > MAX_REFERENCE_LUMA_DISTANCE:
			continue
		_candidate_count += 1
		var rgb: Vector3 = features["median_rgb"]
		var key: String = "%d,%d,%d" % [
			floori(rgb.x / BACKGROUND_BUCKET_SIZE),
			floori(rgb.y / BACKGROUND_BUCKET_SIZE),
			floori(rgb.z / BACKGROUND_BUCKET_SIZE),
		]
		if not buckets.has(key):
			buckets[key] = []
		var members: Array = buckets[key]
		members.append(rgb)
	
	var best: Array = []
	# Use a deterministic order so tie-breaking doesn't depend on Dictionary
	# iteration order, which can differ between executions/platforms.
	var keys: Array = buckets.keys()
	keys.sort()
	for key in keys:
		var members: Array = buckets[key]
		if members.size() > best.size():
			best = members
	_reference_count = best.size()
	if _reference_count >= MIN_REFERENCE_COUNT and _eligible_count > 0:
		_profile_reliable = float(_reference_count) / float(_eligible_count) >= MIN_REFERENCE_SHARE
	if _profile_reliable:
		_background_rgb = _median_rgb(best)
		_background_luma = _rgb_luma(_background_rgb)
	_prepared = true
	return true


## Returns the current attempt's background profile for deterministic tests.
## The caller must not treat a weak profile as proof that any cell is empty.
func get_profile() -> Dictionary:
	return {
		"prepared": _prepared,
		"reliable": _profile_reliable,
		"median_rgb": _background_rgb,
		"luma": _background_luma,
		"reference_count": _reference_count,
		"candidate_count": _candidate_count,
		"eligible_count": _eligible_count,
	}

#endregion


#region Cell Measurements

## Produces additive evidence for one logical cell, without updating its state.
## Keys are intentionally separate from the existing 3A.2 score fields.
func measure_cell(source: Image, cell: ScreenshotCellObservation) -> Dictionary:
	if not _prepared or not _can_measure(source, cell):
		return {"interior_color_reason": "not_measurable"}
	var features: Dictionary = _sample_patch(source, cell.source_rect_px)
	var rgb: Vector3 = features["median_rgb"]
	var evidence: Dictionary = {
		"interior_color_reason": "measured_without_reliable_background",
		"interior_rgb_median": rgb,
		"interior_color_chroma": _chroma(rgb),
		"interior_color_dispersion": features["color_dispersion"],
		"interior_texture_gradient": features["texture_delta"],
		"interior_robust_luma_spread": features["luma_spread"],
		"interior_background_profile_reliable": _profile_reliable,
		"interior_background_reference_count": _reference_count,
		"interior_background_candidate_count": _candidate_count,
	}
	if not _profile_reliable:
		return evidence
	
	# Color difference captures unusual red/green/dark floors which may be
	# close to the ordinary background in *luminance* alone. This is measured
	# evidence, NOT a room score or calibrated likelihood.
	var reference_samples: Array[Vector3] = features["samples"]
	var matched: int = 0
	for sample in reference_samples:
		if _weighted_color_distance(sample, _background_rgb) <= BACKGROUND_MATCH_COLOR_DISTANCE:
			matched += 1
	evidence["interior_color_reason"] = "measured_against_adaptive_background"
	evidence["interior_background_rgb_median"] = _background_rgb
	evidence["interior_background_color_distance"] = _weighted_color_distance(rgb, _background_rgb)
	evidence["interior_background_chroma_delta"] = _chroma(rgb) - _chroma(_background_rgb)
	evidence["interior_background_luma_delta"] = _rgb_luma(rgb) - _background_luma
	evidence["interior_background_match_fraction"] = float(matched) / float(reference_samples.size())
	return evidence


## Requires a complete, reasonably sized source-image region; an offscreen
## or mostly cropped cell cannot be assumed to match the background.
static func _can_measure(source: Image, cell: ScreenshotCellObservation) -> bool:
	return source != null and not source.is_empty() and cell != null \
		and cell.visible_area_ratio >= MIN_CELL_COVERAGE \
		and minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) >= MIN_CELL_SIDE \
		and Rect2(Vector2.ZERO, Vector2(source.get_size())).encloses(cell.source_rect_px)


## Samples a distributed 4x4 interior patch, excluding grid-line edges and
## limiting the influence of a single icon. All measurements use 0..255 RGB.
static func _sample_patch(source: Image, rect: Rect2) -> Dictionary:
	var samples: Array[Vector3] = []
	var lumas: Array[float] = []
	for fy in PATCH_FRACTIONS:
		for fx in PATCH_FRACTIONS:
			var pos: Vector2 = rect.position + rect.size * Vector2(fx, fy)
			var x: int = clampi(roundi(pos.x), 0, source.get_width() - 1)
			var y: int = clampi(roundi(pos.y), 0, source.get_height() - 1)
			var color: Color = source.get_pixel(x, y)
			var rgb: Vector3 = Vector3(color.r, color.g, color.b) * 255.0
			samples.append(rgb)
			lumas.append(_rgb_luma(rgb))
	var median_rgb: Vector3 = _median_rgb(samples)
	lumas.sort()
	var deviations: Array[float] = []
	for rgb in samples:
		deviations.append(_weighted_color_distance(rgb, median_rgb))
	deviations.sort()
	
	# Changes between adjacent sampling locations capture spatial texture,
	# while a wide contrast between two solid areas also remains visible.
	var adjacent_total: float = 0.0
	var adjacent_count: int = 0
	for row in range(4):
		for col in range(4):
			var index: int = row * 4 + col
			if col < 3:
				adjacent_total += _weighted_color_distance(samples[index], samples[index + 1])
				adjacent_count += 1
			if row < 3:
				adjacent_total += _weighted_color_distance(samples[index], samples[index + 4])
				adjacent_count += 1
	return {
		"samples": samples,
		"median_rgb": median_rgb,
		"median_luma": _rgb_luma(median_rgb),
		"luma_spread": lumas[14] - lumas[1],
		"color_dispersion": deviations[14],
		"texture_delta": adjacent_total / float(maxi(1, adjacent_count)),
	}


## Returns a robust per-channel median, independent of sample order.
static func _median_rgb(samples: Array) -> Vector3:
	var reds: Array[float] = []
	var greens: Array[float] = []
	var blues: Array[float] = []
	for sample in samples:
		var rgb: Vector3 = sample
		reds.append(rgb.x)
		greens.append(rgb.y)
		blues.append(rgb.z)
	reds.sort()
	greens.sort()
	blues.sort()
	var mid: int = floori(float(reds.size()) * 0.5)
	if reds.size() % 2 == 0:
		return Vector3(
			(reds[mid - 1] + reds[mid]) * 0.5,
			(greens[mid - 1] + greens[mid]) * 0.5,
			(blues[mid - 1] + blues[mid]) * 0.5
		)
	return Vector3(reds[mid], greens[mid], blues[mid])


## Weighted RGB distance in approximately 0..255; not a probability.
static func _weighted_color_distance(a: Vector3, b: Vector3) -> float:
	var d: Vector3 = a - b
	return sqrt(0.25 * d.x * d.x + 0.50 * d.y * d.y + 0.25 * d.z * d.z)


## RGB channel spread, useful when similar luminance hides colored interiors.
static func _chroma(rgb: Vector3) -> float:
	return maxf(rgb.x, maxf(rgb.y, rgb.z)) - minf(rgb.x, minf(rgb.y, rgb.z))


## Standard weighted luminance on the screenshot's native pixel values.
static func _rgb_luma(rgb: Vector3) -> float:
	return 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z

#endregion
