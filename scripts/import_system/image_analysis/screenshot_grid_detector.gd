class_name ScreenshotGridDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Low-contrast red observations also feed the transition scorer when its evidence
# toggles are enabled. Leave this on unless the complete boundary corpus is revalidated.
const ENABLE_DIM_RED_DIAGNOSTICS: bool = true

# Optional desktop diagnostics; leave disabled in normal operation and all release exports.
const ENABLE_COLOR_PROFILING: bool = false

const ANALYSIS_MAX_SIDE: int = 1280
const PROFILE_SAMPLE_STEP: int = 3
const PROFILE_PROBE_RADIUS: int = 2
const PROCESS_BATCH_SIZE: int = 12
const MIN_GRID_SPACING: int = 14
const MAX_GRID_SPACING: int = 96
const SPACING_REFINEMENT_STEPS: int = 25
const SPACING_REFINEMENT_STEP: float = 0.1
const PHASE_REFINEMENT_STEP: float = 0.5
const MIN_PERIOD_EVIDENCE: float = 0.02
const MIN_DIVISOR_PERIOD_EVIDENCE_RATIO: float = 0.75
const MIN_LINE_CONTRAST_RATIO: float = 2.2


var _cancel_requested: bool = false
var _bounds_detector: ScreenshotPlayableBoundsDetector = null
var _stripe_detector: ScreenshotStripedCellDetector = null
var _square_fitter: ScreenshotPlayableSquareFitter = null
var _transition_detector: ScreenshotGridBoundaryTransitionDetector = null
var _color_profiler: ScreenshotGridColorProfiler = null
var _dim_red_detector: ScreenshotDimRedGridDetector = null


#region Initialization

## Initializes the grid-analysis helpers and forwards their processing progress.
func _ready() -> void:
	# Keep boundary analysis part of the independent grid-analysis subsystem.
	_bounds_detector = ScreenshotPlayableBoundsDetector.new()
	_bounds_detector.name = "ScreenshotPlayableBoundsDetector"
	add_child(_bounds_detector)
	_bounds_detector.progress_changed.connect(_on_bounds_progress_changed)
	
	# Keep striped-cell recognition separate from grid geometry and boundary colors.
	_stripe_detector = ScreenshotStripedCellDetector.new()
	_stripe_detector.name = "ScreenshotStripedCellDetector"
	add_child(_stripe_detector)
	_stripe_detector.progress_changed.connect(_on_stripe_progress_changed)
	
	# Evaluate map boundaries independently from line-color classification.
	_square_fitter = ScreenshotPlayableSquareFitter.new()
	_square_fitter.name = "ScreenshotPlayableSquareFitter"
	add_child(_square_fitter)
	_square_fitter.progress_changed.connect(_on_square_progress_changed)
	
	# Record independent color-transition hypotheses before choosing a square.
	_transition_detector = ScreenshotGridBoundaryTransitionDetector.new()
	_transition_detector.name = "ScreenshotGridBoundaryTransitionDetector"
	add_child(_transition_detector)
	_transition_detector.progress_changed.connect(_on_transition_progress_changed)
	
	# Create the color profiler only for explicitly enabled desktop debug sessions.
	if ENABLE_COLOR_PROFILING and OS.is_debug_build() and not OS.has_feature("web"):
		_color_profiler = ScreenshotGridColorProfiler.new()
		_color_profiler.name = "ScreenshotGridColorProfiler"
		add_child(_color_profiler)
		_color_profiler.progress_changed.connect(_on_color_profile_progress_changed)
	
	# Keep low-contrast red measurements separate from all production detectors.
	if ENABLE_DIM_RED_DIAGNOSTICS:
		_dim_red_detector = ScreenshotDimRedGridDetector.new()
		_dim_red_detector.name = "ScreenshotDimRedGridDetector"
		add_child(_dim_red_detector)
		_dim_red_detector.progress_changed.connect(_on_dim_red_progress_changed)


## Forwards boundary-analysis progress to the existing screenshot import workflow.
func _on_bounds_progress_changed(stage: String, completed: int, total: int) -> void:
	progress_changed.emit(stage, completed, total)


## Forwards striped-cell analysis progress to the existing import workflow.
func _on_stripe_progress_changed(stage: String, completed: int, total: int) -> void:
	progress_changed.emit(stage, completed, total)


## Forwards square-fitting progress through the existing screenshot import workflow.
func _on_square_progress_changed(stage: String, completed: int, total: int) -> void:
	progress_changed.emit(stage, completed, total)


## Forwards independent boundary-hypothesis progress to the screenshot workflow.
func _on_transition_progress_changed(stage: String, completed: int, total: int) -> void:
	progress_changed.emit(stage, completed, total)


## Forwards optional color-profiling progress through the existing screenshot workflow.
func _on_color_profile_progress_changed(stage: String, completed: int, total: int) -> void:
	progress_changed.emit(stage, completed, total)


## Forwards optional dim-red profiling progress through the screenshot workflow.
func _on_dim_red_progress_changed(stage: String, completed: int, total: int) -> void:
	progress_changed.emit(stage, completed, total)

#endregion


#region Grid Analysis

## Measures source-aligned grid geometry, striped-cell evidence, boundary transitions,
## and ranked playable-square candidates. Does not accept provisional bounds.
func analyze(image: Image) -> ScreenshotGridResult:
	var result := ScreenshotGridResult.new()
	_cancel_requested = false
	
	# Reject invalid images before creating temporary analysis data.
	if image == null or image.is_empty():
		result.status_message = "No screenshot image is available for grid analysis."
		return result
	
	result.source_size = image.get_size()
	
	# Prepare a bounded-resolution copy to reduce image scanning work.
	progress_changed.emit("Preparing grid analysis image", 0, 0)
	await get_tree().process_frame
	if _cancel_requested:
		return null
	
	var sample: Image = image.duplicate() as Image
	var original_size: Vector2i = result.source_size
	var longest_side: int = maxi(original_size.x, original_size.y)
	if longest_side > ANALYSIS_MAX_SIDE:
		var scale_factor: float = float(ANALYSIS_MAX_SIDE) / float(longest_side)
		var scaled_size := Vector2i(
			maxi(1, roundi(float(original_size.x) * scale_factor)),
			maxi(1, roundi(float(original_size.y) * scale_factor)),
		)
		sample.resize(scaled_size.x, scaled_size.y, Image.INTERPOLATE_BILINEAR)
	
	sample.convert(Image.FORMAT_RGBA8)
	var sample_size: Vector2i = sample.get_size()
	if sample_size.x < MIN_GRID_SPACING * 4 or sample_size.y < MIN_GRID_SPACING * 4:
		return _unresolved_result(result, "The screenshot is too small to establish a repeating grid.")
	
	# Extract luminance in batches so the progress display remains responsive.
	var luminance: PackedFloat32Array = await _build_luminance(sample)
	if _cancel_requested:
		return null
	
	# Measure thin bright-line evidence along both image axes.
	var x_profile: PackedFloat32Array = await _build_axis_profile(
		luminance, sample_size, true
	)
	if _cancel_requested:
		return null
	
	var y_profile: PackedFloat32Array = await _build_axis_profile(
		luminance, sample_size, false
	)
	if _cancel_requested:
		return null
	
	# Select a shared grid period and refine its spacing and phase independently.
	progress_changed.emit("Estimating grid spacing and alignment", 0, 0)
	await get_tree().process_frame
	if _cancel_requested:
		return null
	
	var coarse_spacing: int = _estimate_shared_spacing(x_profile, y_profile)
	if coarse_spacing <= 0:
		return _unresolved_result(result, "No sufficiently repeated grid-line pattern was found.")
	
	var x_fit: Dictionary = _fit_axis_phase(x_profile, coarse_spacing)
	var y_fit: Dictionary = _fit_axis_phase(y_profile, coarse_spacing)
	if x_fit.is_empty() or y_fit.is_empty():
		return _unresolved_result(result, "The candidate grid could not be aligned on both axes.")
	
	# Require evidence in both directions before reporting resolved geometry.
	var x_ratio: float = float(x_fit["line_strength_ratio"])
	var y_ratio: float = float(y_fit["line_strength_ratio"])
	if minf(x_ratio, y_ratio) < MIN_LINE_CONTRAST_RATIO:
		return _unresolved_result(result, "Grid-line evidence is too weak for reliable alignment.")
	
	var source_scale_x: float = float(original_size.x) / float(sample_size.x)
	var source_scale_y: float = float(original_size.y) / float(sample_size.y)
	var x_spacing: float = float(x_fit["spacing"])
	var y_spacing: float = float(y_fit["spacing"])
	var x_phase: float = float(x_fit["phase"])
	var y_phase: float = float(y_fit["phase"])
	
	# Store every measurement in full-resolution screenshot pixel coordinates.
	result.has_grid_geometry = true
	result.grid_spacing_px = Vector2(x_spacing * source_scale_x, y_spacing * source_scale_y)
	result.grid_line_phase_px = Vector2(x_phase * source_scale_x, y_phase * source_scale_y)
	result.vertical_lines_px = _make_grid_lines(x_phase, x_spacing, sample_size.x, source_scale_x)
	result.horizontal_lines_px = _make_grid_lines(y_phase, y_spacing, sample_size.y, source_scale_y)
	result.grid_confidence = clampf((minf(x_ratio, y_ratio) - 1.0) / 4.0, 0.0, 1.0)
	
	# Report diagnostic geometry without claiming to know the playable map boundary.
	result.status_message = "Grid spacing: %.1f × %.1f px (confidence: %.0f%%). Playable map boundaries are not detected yet." % [
		result.grid_spacing_px.x,
		result.grid_spacing_px.y,
		result.grid_confidence * 100.0,
	]
	if result.grid_confidence < 0.55:
		result.warnings.append("Grid alignment has limited evidence; verify the blue line overlay.")
	
	# Detect red-and-dark marked cells before interpreting reddish grid-line samples.
	var stripes_completed: bool = await _stripe_detector.analyze(sample, result)
	if not stripes_completed or _cancel_requested:
		return null
	
	# Classify grid-line colors only after reliable spacing and alignment are available.
	var bounds_completed: bool = await _bounds_detector.analyze(sample, result)
	if not bounds_completed or _cancel_requested:
		return null
	
	# Export raw color observations without changing segment evidence or boundary decisions.
	if _color_profiler != null:
		await _color_profiler.analyze(sample, result)
		if _cancel_requested:
			return null
	
	# Collect tentative dim-red runs without changing existing line classifications.
	if _dim_red_detector != null:
		var dim_red_completed: bool = await _dim_red_detector.analyze(sample, result)
		if not dim_red_completed or _cancel_requested:
			return null
	
	# Identify individual red-to-warm transitions without assuming a square exists.
	var transitions_completed: bool = await _transition_detector.analyze(result)
	if not transitions_completed or _cancel_requested:
		return null
	
	# Fit the playable square from the measured segments without changing the current map.
	var fitting_completed: bool = await _square_fitter.analyze(result)
	if not fitting_completed or _cancel_requested:
		return null
	
	# Report detected transition indices independently from the selected square.
	result.status_message += "\n" + _format_transition_summary(result)
	result.status_message += "\n" + _format_full_transition_span_summary(result)
	result.status_message += "\n" + _format_three_edge_inference_summary(result)
	result.status_message += "\n" + _format_two_edge_inference_summary(result)
	result.status_message += "\n" + _format_boundary_aware_square_summary(result)
	if not result.square_fit_confirmation_note.is_empty():
		result.status_message += "\nSquare confirmation: " + result.square_fit_confirmation_note
	result.status_message += "\n" + _format_square_review_summary(result)
	
	if _dim_red_detector != null:
		result.status_message += "\nTentative dim-red grid lines (diagnostic only): %d raw; %d coherent." % [
			result.dim_red_raw_candidate_count,
			result.tentative_dim_red_evidence.size(),
		]
		result.status_message += ("\nAmber/red conflicts (diagnostic only): "
			+ "%d raw; %d color-supported; %d independently supported; %d retained as uncertain."
		) % [
			result.dim_red_raw_warm_conflict_count,
			result.dim_red_warm_color_supported_count,
			result.tentative_warm_red_conflicts.size(),
			result.tentative_warm_red_ambiguous.size(),
		]
	
	# Show how much supplemental evidence reached transition scoring, separately
	# from the unchanged original red/amber classifications and square fitter.
	result.status_message += ("\nTransition supplements: %d coherent dim-red segments "
		+ "(weight %.1f); %d validated amber conflicts discounted "
		+ "(warm weight reduced %.1f)."
	) % [
		result.transition_dim_red_used_count,
		result.transition_dim_red_weight_sum,
		result.transition_warm_conflicts_discounted_count,
		result.transition_warm_weight_reduction_sum,
	]
	
	return result


## Requests cancellation at the next image-scanning checkpoint.
func request_cancel() -> void:
	_cancel_requested = true
	
	# Stop cell-color analysis when the import workflow is cancelled.
	if _bounds_detector != null:
		_bounds_detector.request_cancel()
	if _stripe_detector != null:
		_stripe_detector.request_cancel()
	if _square_fitter != null:
		_square_fitter.request_cancel()
	if _transition_detector != null:
		_transition_detector.request_cancel()
	if _color_profiler != null:
		_color_profiler.request_cancel()
	if _dim_red_detector != null:
		_dim_red_detector.request_cancel()

#endregion


#region Diagnostic Summaries

## Summarizes the strongest transition on each side using zero-based visible-grid indices.
func _format_transition_summary(result: ScreenshotGridResult) -> String:
	var side_labels: PackedStringArray = PackedStringArray(["L", "R", "T", "B"])
	var entries: PackedStringArray = PackedStringArray()
	
	# A missing rank-one hypothesis must be shown explicitly, not inferred from the overlay.
	for side in range(4):
		var best: Dictionary = {}
		for hypothesis in result.boundary_hypotheses:
			if int(hypothesis["side"]) == side and int(hypothesis["rank"]) == 1:
				best = hypothesis
				break
		
		if best.is_empty():
			entries.append("%s: none" % side_labels[side])
		else:
			# An image-edge-only hypothesis has no observable exterior and remains provisional.
			var edge_note: String = ""
			if bool(best.get("visible_grid_edge", false)):
				edge_note = ", visible-grid edge; provisional"
			entries.append("%s: #%d (%.0f%%%s)" % [
				side_labels[side],
				int(best["line_index"]),
				100.0 * float(best["score"]),
				edge_note,
			])
	
	return "Transitions (visible-grid line, heuristic score): %s | %s\n%s | %s" % [
		entries[0], entries[1], entries[2], entries[3],
	]


## Reports full corner-to-corner support separately from partial transition-window scores.
func _format_full_transition_span_summary(result: ScreenshotGridResult) -> String:
	if result.transition_full_span_evidence.is_empty():
		return "Transition full spans: unavailable (perpendicular transition pairs missing or diagnostic disabled)."
	
	var labels: PackedStringArray = PackedStringArray(["L", "R", "T", "B"])
	var entries: PackedStringArray = PackedStringArray()
	for side in range(4):
		var match_span: Dictionary = {}
		for span in result.transition_full_span_evidence:
			if int(span["side"]) == side:
				match_span = span
				break
		if match_span.is_empty():
			entries.append("%s: n/a" % labels[side])
		else:
			var provisional: String = "*" if bool(match_span["provisional"]) else ""
			entries.append("%s: %d/%d supported, %d contradicted%s" % [
				labels[side], int(match_span["supported_bands"]),
				int(match_span["total_bands"]), int(match_span["contradicted_bands"]),
				provisional,
			])
	
	var geometry_note: String = "Geometry: incomplete"
	var geometry: Dictionary = result.transition_span_geometry
	if bool(geometry.get("has_four_sides", false)):
		if bool(geometry.get("valid", false)):
			geometry_note = "Geometry: %d x %d cells%s%s; corners %d/4 supported (%d contradicted); unconfirmed" % [
				int(geometry["width_cells"]), int(geometry["height_cells"]),
				" square" if bool(geometry["square"]) else " rectangle",
				", provisional side" if bool(geometry["provisional"]) else "",
				int(geometry.get("corners_supported", 0)),
				int(geometry.get("corners_contradicted", 0)),
			]
		else:
			geometry_note = "Geometry: inconsistent rank-one edge ordering"
	
	# Explain the asterisk only when a selected full-span side is provisional.
	var visible_edge_note: String = " *Visible-grid edge." if bool(geometry.get("provisional", false)) else ""
	return "Transition full spans (observed/total; coherent contradictions): %s | %s\n%s | %s. %s.%s" % [
		entries[0], entries[1], entries[2], entries[3], geometry_note, visible_edge_note,
	]


## Reports the inferred fourth edge without presenting it as an observed transition.
func _format_three_edge_inference_summary(result: ScreenshotGridResult) -> String:
	var inference: Dictionary = result.three_edge_inference
	if not bool(inference.get("available", false)):
		return "Three-edge inference: unavailable (%s)." % str(inference.get("reason", "No valid three-edge geometry."))
	var side_labels := PackedStringArray(["left", "right", "top", "bottom"])
	var missing_side: int = int(inference["missing_side"])
	var weak_hint: Dictionary = inference.get("weak_side_hint", {})
	var weak_hint_text: String = ""
	if not weak_hint.is_empty():
		weak_hint_text = " Weak edge hint #%d (%.0f%%), %s inferred position." % [
			int(weak_hint.get("line_index", -1)),
			float(weak_hint.get("score", 0.0)) * 100.0,
			"agrees with" if bool(weak_hint.get("agrees_with_inference", false)) else "differs from",
		]
	return ("Three-edge inference: %dx%d at (%d,%d), unverified %s line #%d inferred, "
		+ "cross-edge support %.0f%%, %d visible grid cells; %s; provisional.%s") % [
		int(inference["cell_count"]), int(inference["cell_count"]),
		int(inference["left"]), int(inference["top"]),
		side_labels[missing_side], int(inference["inferred_line_index"]),
		float(inference["cross_edge_support_ratio"]) * 100.0,
		int(inference["visible_cell_count"]),
		"fully measurable" if bool(inference["fully_measured"]) else "partially offscreen (not selectable until D4D)",
		weak_hint_text,
	]


## Reports the size inferred from opposite boundaries without claiming the missing position is verified.
func _format_two_edge_inference_summary(result: ScreenshotGridResult) -> String:
	var inference: Dictionary = result.two_edge_inference
	if not bool(inference.get("available", false)):
		return "Two-edge inference: unavailable (%s)." % str(inference.get("reason", "No valid opposite-edge pair."))
	
	var known_edges: PackedInt32Array = inference["observed_lines"]
	var pair_text: String = (
		"L #%d / R #%d" % [known_edges[0], known_edges[1]]
		if str(inference["orientation"]) == "left_right"
		else "T #%d / B #%d" % [known_edges[2], known_edges[3]]
	)
	var placement_text: String = str(inference["placement_source"]).replace("_", " ")
	var extent_text: String = (
		"fully measured" if bool(inference["fully_measured"])
		else "partially offscreen"
	)
	return ("Two-edge inference: %s implies %dx%d; suggested (%d,%d) from %s "
		+ "(%d weak hints); %s, %d visible cells; placement unresolved, "
		+ "diagnostic only until manual offscreen review.") % [
		pair_text,
		int(inference["cell_count"]), int(inference["cell_count"]),
		int(inference["left"]), int(inference["top"]),
		placement_text, (inference["weak_hints"] as Array).size(),
		extent_text, int(inference["visible_cell_count"]),
	]


## Compares the selected square with the highest-scoring exhaustive-search candidate.
## Values are heuristic ranking diagnostics, not calibrated probabilities.
func _format_boundary_aware_square_summary(result: ScreenshotGridResult) -> String:
	var baseline: Dictionary = result.square_fit_legacy_candidate
	var boundary: Dictionary = result.square_fit_boundary_candidate
	
	if baseline.is_empty():
		return "Square comparison: no legacy candidate was available."
	
	var legacy_text: String = "legacy %dx%d at (%d,%d), raw %.0f%%" % [
		int(baseline["cell_count"]), int(baseline["cell_count"]),
		int(baseline["left"]), int(baseline["top"]),
		float(baseline["score"]) * 100.0,
	]
	
	if not boundary.has("candidate"):
		return "Square comparison: %s; boundary alternative unavailable (%s)." % [
			legacy_text, result.square_fit_selection_note,
		]
	
	if bool(boundary.get("three_edge_reconstructed", false)):
		return ("Square comparison: %s | three-edge reconstructed %dx%d at (%d,%d), "
			+ "raw %.2f%%, selected provisionally; %s") % [
			legacy_text,
			int(boundary["cell_count"]), int(boundary["cell_count"]),
			int(boundary["left"]), int(boundary["top"]),
			float(boundary["legacy_score"]) * 100.0,
			result.square_fit_selection_note,
		]
	
	# Report three-edge selections separately from complete four-sided boundary comparisons.
	if bool(boundary.get("three_edge_near_tie", false)):
		return ("Square comparison: %s | three-edge near-tie %dx%d at (%d,%d), "
			+ "raw %.2f%%, selected provisionally; %s") % [
			legacy_text,
			int(boundary["cell_count"]), int(boundary["cell_count"]),
			int(boundary["left"]), int(boundary["top"]),
			float(boundary["legacy_score"]) * 100.0,
			result.square_fit_selection_note,
		]
	
	return ("Square comparison: %s | transition %dx%d at (%d,%d), raw %.0f%%, "
		+ "boundary bonus %.0f points, rank %.0f%%, supported %.0f%%, "
		+ "corners %d/4%s; %s") % [
		legacy_text,
		int(boundary["cell_count"]), int(boundary["cell_count"]),
		int(boundary["left"]), int(boundary["top"]),
		float(boundary["legacy_score"]) * 100.0,
		float(boundary["bonus"]) * 100.0,
		float(boundary["ranking_score"]) * 100.0,
		float(boundary["support_ratio"]) * 100.0,
		int(boundary["corners_supported"]),
		" (provisional edge)" if bool(boundary["provisional"]) else "",
		result.square_fit_selection_note,
	]


## Formats distinct candidate alternatives without changing the image-analysis decision.
func _format_square_review_summary(result: ScreenshotGridResult) -> String:
	if not result.square_fit_review_required:
		return "Square review: not required; selected bounds are confirmed."
	var alternatives := PackedStringArray()
	for candidate in result.square_fit_review_candidates:
		var label: String = "%dx%d at (%d,%d)" % [
			int(candidate["cell_count"]), int(candidate["cell_count"]),
			int(candidate["left"]), int(candidate["top"]),
		]
		if bool(candidate["selected"]):
			label += " (selected)"
		if bool(candidate["provisional"]):
			label += " (provisional)"
		alternatives.append(label)
	var details: String = "; ".join(alternatives) if not alternatives.is_empty() else "none"
	return "Square review required: %s. Square candidates: %s." % [
		result.square_fit_review_reason, details,
	]

#endregion


#region Image Sampling

## Builds a luminance buffer from an RGBA8 analysis image without altering the source.
func _build_luminance(image: Image) -> PackedFloat32Array:
	var width: int = image.get_width()
	var height: int = image.get_height()
	var rgba: PackedByteArray = image.get_data()
	var luminance := PackedFloat32Array()
	luminance.resize(width * height)
	
	# Process each scanline separately to bound uninterrupted main-thread work.
	for y in range(height):
		var row_start: int = y * width
		for x in range(width):
			var offset: int = (row_start + x) * 4
			luminance[row_start + x] = (
				float(rgba[offset]) * 0.6
				+ float(rgba[offset + 1]) * 0.3
				+ float(rgba[offset + 2]) * 0.1
			)
		
		if (y + 1) % PROCESS_BATCH_SIZE == 0 or y == height - 1:
			progress_changed.emit("Sampling screenshot brightness", y + 1, height)
			await get_tree().process_frame
			if _cancel_requested:
				return PackedFloat32Array()
	
	return luminance


## Measures long-axis line evidence using localized brightness contrast.
func _build_axis_profile(
	luminance: PackedFloat32Array,
	image_size: Vector2i,
	vertical_lines: bool
) -> PackedFloat32Array:
	var width: int = image_size.x
	var axis_length: int = width if vertical_lines else image_size.y
	var cross_length: int = image_size.y if vertical_lines else width
	var neighbor_stride: int = PROFILE_PROBE_RADIUS if vertical_lines else PROFILE_PROBE_RADIUS * width
	var stage: String = "Scanning vertical grid evidence" if vertical_lines else "Scanning horizontal grid evidence"
	var profile := PackedFloat32Array()
	profile.resize(axis_length)
	
	# Accumulate consistent thin-line contrast across widely spaced cross-axis samples.
	for axis_position in range(PROFILE_PROBE_RADIUS, axis_length - PROFILE_PROBE_RADIUS):
		var contrast_sum: float = 0.0
		var sample_count: int = 0
		for cross_position in range(PROFILE_PROBE_RADIUS, cross_length - PROFILE_PROBE_RADIUS, PROFILE_SAMPLE_STEP):
			var pixel_index: int = (
				cross_position * width + axis_position
				if vertical_lines
				else axis_position * width + cross_position
			)
			var neighbor_mean: float = (
				luminance[pixel_index - neighbor_stride]
				+ luminance[pixel_index + neighbor_stride]
			) * 0.5
			contrast_sum += maxf(0.0, luminance[pixel_index] - neighbor_mean)
			sample_count += 1
		
		if sample_count > 0:
			profile[axis_position] = contrast_sum / float(sample_count)
		
		if (axis_position + 1) % PROCESS_BATCH_SIZE == 0 or axis_position == axis_length - PROFILE_PROBE_RADIUS - 1:
			progress_changed.emit(stage, axis_position + 1, axis_length)
			await get_tree().process_frame
			if _cancel_requested:
				return PackedFloat32Array()
	
	# Suppress isolated pixel noise and remove the typical profile background level.
	return _normalize_profile(profile)


## Smooths a contrast profile and removes its median baseline.
func _normalize_profile(profile: PackedFloat32Array) -> PackedFloat32Array:
	var smoothed := PackedFloat32Array()
	smoothed.resize(profile.size())
	for index in range(1, profile.size() - 1):
		smoothed[index] = (
			profile[index - 1] * 0.125
			+ profile[index] * 0.75
			+ profile[index + 1] * 0.125
		)
	
	var sorted_values: PackedFloat32Array = smoothed.duplicate()
	sorted_values.sort()
	var baseline: float = sorted_values[floori(float(sorted_values.size()) / 2.0)]
	for index in range(smoothed.size()):
		smoothed[index] = maxf(0.0, smoothed[index] - baseline)
	
	return smoothed

#endregion


#region Grid Period Estimation

## Estimates the fundamental cell spacing from shared grid periodicity.
func _estimate_shared_spacing(x_profile: PackedFloat32Array, y_profile: PackedFloat32Array) -> int:
	var max_lag: int = mini(
		MAX_GRID_SPACING, floori(float(mini(x_profile.size(), y_profile.size())) / 3.0)
	)
	if max_lag < MIN_GRID_SPACING:
		return 0
	
	# Calculate repeating-pattern evidence for both grid directions.
	var x_scores: PackedFloat32Array = _calculate_period_scores(x_profile, max_lag)
	var y_scores: PackedFloat32Array = _calculate_period_scores(y_profile, max_lag)
	var max_x: float = 0.0
	var max_y: float = 0.0
	
	for lag in range(MIN_GRID_SPACING, max_lag + 1):
		max_x = maxf(max_x, x_scores[lag])
		max_y = maxf(max_y, y_scores[lag])
	
	if max_x < MIN_PERIOD_EVIDENCE or max_y < MIN_PERIOD_EVIDENCE:
		return 0
	
	# Find the strongest repeating interval supported by both grid directions.
	var strongest_lag: int = 0
	var strongest_score: float = -1.0
	
	for lag in range(MIN_GRID_SPACING, max_lag + 1):
		var shared_score: float = (
			x_scores[lag] / max_x
			+ y_scores[lag] / max_y
		) * 0.5
		
		if shared_score > strongest_score:
			strongest_lag = lag
			strongest_score = shared_score
	
	# Examine integer divisors to identify a smaller fundamental grid period.
	var max_divisor: int = floori(float(strongest_lag) / float(MIN_GRID_SPACING))
	
	for divisor in range(max_divisor, 1, -1):
		var candidate_center: int = roundi(float(strongest_lag) / float(divisor))
		var candidate_lag: int = 0
		var candidate_score: float = -1.0
		
		# Allow small deviations caused by fractional spacing and pixel rounding.
		for lag in range(
			maxi(MIN_GRID_SPACING, candidate_center - 1),
			mini(max_lag, candidate_center + 1) + 1
		):
			var x_ratio: float = x_scores[lag] / max_x
			var y_ratio: float = y_scores[lag] / max_y
			
			# Reject smaller periods without sufficient evidence on both axes.
			if minf(x_ratio, y_ratio) < MIN_DIVISOR_PERIOD_EVIDENCE_RATIO:
				continue
			
			var shared_score: float = (x_ratio + y_ratio) * 0.5
			
			# Retain the strongest supported candidate near the expected divisor.
			if shared_score > candidate_score:
				candidate_lag = lag
				candidate_score = shared_score
		
		if candidate_lag > 0:
			return candidate_lag
	
	return strongest_lag


## Scores candidate spacings by their repeated contrast-profile evidence.
func _calculate_period_scores(profile: PackedFloat32Array, max_lag: int) -> PackedFloat32Array:
	var scores := PackedFloat32Array()
	scores.resize(max_lag + 1)
	for lag in range(MIN_GRID_SPACING, max_lag + 1):
		var evidence: float = 0.0
		for position in range(profile.size() - lag):
			evidence += profile[position] * profile[position + lag]
		scores[lag] = evidence / float(profile.size())
	
	return scores

#endregion


#region Grid Phase Fitting

## Refines the line spacing and fractional alignment of one grid direction.
func _fit_axis_phase(profile: PackedFloat32Array, coarse_spacing: int) -> Dictionary:
	var baseline_strength: float = _profile_mean(profile)
	if baseline_strength <= 0.0:
		return {}
	
	var best_strength: float = -1.0
	var best_spacing: float = 0.0
	var best_phase: float = 0.0
	
	# Find the periodic line pattern that concentrates the most evidence on its lines.
	for spacing_step in range(SPACING_REFINEMENT_STEPS):
		var spacing: float = (
			float(coarse_spacing) - 1.2
			+ float(spacing_step) * SPACING_REFINEMENT_STEP
		)
		if spacing < float(MIN_GRID_SPACING):
			continue
		
		for phase_step in range(ceili(spacing / PHASE_REFINEMENT_STEP)):
			var phase: float = float(phase_step) * PHASE_REFINEMENT_STEP
			var evidence_sum: float = 0.0
			var line_count: int = 0
			var position: float = phase
			while position < float(profile.size() - 2):
				if position >= 2.0:
					var first_index: int = floori(position)
					var fraction: float = position - float(first_index)
					evidence_sum += lerpf(profile[first_index], profile[first_index + 1], fraction)
					line_count += 1
				position += spacing
			
			if line_count < 4:
				continue
			var strength: float = evidence_sum / float(line_count)
			if strength > best_strength:
				best_strength = strength
				best_spacing = spacing
				best_phase = phase
	
	if best_spacing <= 0.0:
		return {}
	return {
		"spacing": best_spacing,
		"phase": best_phase,
		"line_strength_ratio": best_strength / baseline_strength,
	}


## Returns the mean contrast evidence across an axis profile.
func _profile_mean(profile: PackedFloat32Array) -> float:
	var total: float = 0.0
	for value in profile:
		total += value
	return total / float(maxi(1, profile.size()))


## Generates source-image positions for the fitted grid-line candidates.
func _make_grid_lines(phase: float, spacing: float, sample_length: int, source_scale: float) -> PackedFloat32Array:
	var lines := PackedFloat32Array()
	var position: float = phase
	while position < float(sample_length):
		lines.append(position * source_scale)
		position += spacing
	return lines

#endregion


#region Unresolved Results

## Reports insufficient grid evidence without inventing spacing or map boundaries.
func _unresolved_result(result: ScreenshotGridResult, reason: String) -> ScreenshotGridResult:
	result.status_message = "Grid geometry unresolved. " + reason
	result.warnings.append("Check screenshot visibility, zoom, and overlapping interface elements.")
	return result

#endregion
