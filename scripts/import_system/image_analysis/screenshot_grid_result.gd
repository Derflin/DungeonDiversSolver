class_name ScreenshotGridResult
extends RefCounted


# Source-image dimensions and human-readable analyzer status. The initial text
# is a legacy default; normal analysis replaces it when a result is produced.
var source_size: Vector2i = Vector2i.ZERO
var status_message: String = "Grid geometry detection is not implemented yet."

# Measured repeating-grid geometry, expressed in original source-image pixels.
var has_grid_geometry: bool = false
var grid_spacing_px: Vector2 = Vector2.ZERO
var grid_line_phase_px: Vector2 = Vector2.ZERO
var vertical_lines_px: PackedFloat32Array = PackedFloat32Array()
var horizontal_lines_px: PackedFloat32Array = PackedFloat32Array()
var grid_confidence: float = 0.0

# Each Vector4 stores (start_x, start_y, end_x, end_y) in source pixels.
var warm_grid_segments_px: PackedVector4Array = PackedVector4Array()
var red_grid_segments_px: PackedVector4Array = PackedVector4Array()

# Retain fitted grid-line positions in source pixels for segment-index lookups.
var evidence_vertical_lines_px: PackedFloat32Array = PackedFloat32Array()
var evidence_horizontal_lines_px: PackedFloat32Array = PackedFloat32Array()

# Each entry stores a segment's grid indices, classification, confidence, and endpoints.
var segment_evidence: Array[Dictionary] = []

# Verified red-and-dark marked cells, indexed relative to the visible grid lines.
# Evidence entries include grid_cell, source_rect, confidence, sampling_size,
# qualifying_rows, and diagonal_pairs.
var striped_cell_evidence: Array[Dictionary] = []
var striped_cell_confidence: Dictionary = {}

# Suspected striped cells have partial evidence but do not satisfy verification criteria.
var suspected_striped_cell_evidence: Array[Dictionary] = []
var suspected_striped_cell_confidence: Dictionary = {}

# Count segments affected by masking and individual red samples excluded from evidence.
var masked_red_segment_count: int = 0
var masked_red_sample_count: int = 0

# Ranked independent edge hypotheses; side 0/1/2/3 = left/right/top/bottom.
# A hypothesis is not a confirmed boundary and does not change the active map.
var boundary_hypotheses: Array[Dictionary] = []

# Diagnostic-only: rank-one edges re-evaluated between independent perpendicular
# transition positions. "bands" marks observed support, missing evidence, or
# spatially coherent contradiction; none of this confirms a playable square.
var transition_full_span_evidence: Array[Dictionary] = []
var transition_span_geometry: Dictionary = {}

# Provisional logical square inferred from three independent measured transitions.
# Offscreen indices remain logical and are never mistaken for sampled grid lines.
var three_edge_inference: Dictionary = {}

# Provisional size and draft placement derived from two opposite observed edges.
# The missing-axis offset remains unresolved until explicitly reviewed.
var two_edge_inference: Dictionary = {}

# Keep experimental dim-red observations independent of classified red segments.
var tentative_dim_red_evidence: Array[Dictionary] = []
var dim_red_raw_candidate_count: int = 0

# Keep amber/red conflicts separate from unknown-segment dim-red candidates.
var tentative_warm_red_conflicts: Array[Dictionary] = []
# Observations not supported enough to question their existing amber classification.
var tentative_warm_red_ambiguous: Array[Dictionary] = []
var dim_red_raw_warm_conflict_count: int = 0
var dim_red_warm_color_supported_count: int = 0

# Counters for the boundary detector's supplementary observations (diagnostic only).
var transition_dim_red_used_count: int = 0
var transition_warm_conflicts_discounted_count: int = 0
var transition_dim_red_weight_sum: float = 0.0
var transition_warm_weight_reduction_sum: float = 0.0

# Automatically confirmed playable bounds only. Provisional and review-only
# candidates must never set has_playable_bounds.
var has_playable_bounds: bool = false
var playable_bounds_px: Rect2 = Rect2()
var playable_grid_size: Vector2i = Vector2i.ZERO
var bounds_confidence: float = 0.0

# A selected candidate is not automatically confirmed. Only the acceptance
# gates determine whether it becomes has_playable_bounds.
var has_playable_candidate: bool = false
var candidate_playable_bounds_px: Rect2 = Rect2()
var candidate_playable_grid_size: Vector2i = Vector2i.ZERO
var candidate_score: float = 0.0
var candidate_captured_warm_ratio: float = 0.0
var bounds_rejection_reason: String = ""

# Stores the exhaustive-search candidate and the independently evaluated
# transition-derived candidate without modifying classified grid observations.
var square_fit_legacy_candidate: Dictionary = {}
var square_fit_boundary_candidate: Dictionary = {}
var square_fit_boundary_selected: bool = false
var square_fit_selection_note: String = ""

# Explains whether the selected candidate passed the final acceptance checks.
var square_fit_confirmation_note: String = ""

# Stores distinct square alternatives for review when evidence cannot confirm bounds.
# Review metadata does not modify the active map or override the selected candidate.
var square_fit_review_candidates: Array[Dictionary] = []
var square_fit_review_required: bool = false
var square_fit_review_reason: String = ""

# Adaptive grid-color observations remain independent of primary warm/red evidence.
# Group and candidate scores describe color consistency, not calibrated probabilities.
var adaptive_color_groups: Array[Dictionary] = []
var adaptive_color_segments: Array[Dictionary] = []
var adaptive_color_candidates: Array[Dictionary] = []
var adaptive_color_note: String = ""

# Nonfatal analyzer warnings; a downstream stage must not infer unobserved
# rooms or treat unseen cells as empty because this array is empty.
var warnings: PackedStringArray = PackedStringArray()


#region Preferred Review Proposal

## Returns the best visually presented bounds draft without accepting it.
## Complete inferred squares take precedence, as in the existing bounds-review UI.
## The returned dictionary is detached metadata; it never changes detector evidence.
func get_preferred_bounds_proposal() -> Dictionary:
	if not has_valid_source() or not has_grid_geometry or has_playable_bounds:
		return {}
	
	# The review modal and normal preview already prefer these incomplete-edge
	# reconstructions when a fully confirmed playable square is unavailable.
	var three_edge: Dictionary = three_edge_inference
	if bool(three_edge.get("available", false)) and not bool(three_edge.get("fully_measured", true)):
		var inferred_three: Dictionary = _make_bounds_review_proposal(
			three_edge, "three_edge_inference", true
		)
		if not inferred_three.is_empty():
			return inferred_three
	var two_edge: Dictionary = two_edge_inference
	# The observed opposite sides establish size, but a centered offset may be
	# replaced by a separately supported review candidate without confirmation.
	if bool(two_edge.get("available", false)) \
			and not bool(two_edge.get("review_prefers_measured_offset", false)):
		var inferred_two: Dictionary = _make_bounds_review_proposal(
			two_edge, "two_edge_inference", true
		)
		if not inferred_two.is_empty():
			return inferred_two
	
	# Prefer the detector-selected square when no higher-priority inference exists.
	# Any valid visible proposal can be accepted by an explicit Continue press.lid.
	for candidate in square_fit_review_candidates:
		if not bool(candidate.get("selected", false)):
			continue
		# Preserve the origin of proposals produced by independent color grouping.
		var sources: PackedStringArray = candidate.get("sources", PackedStringArray())
		var adaptive: bool = sources.has("adaptive_color")
		var selected: Dictionary = _make_bounds_review_proposal(
			candidate,
			"adaptive_color" if adaptive else "selected_candidate",
			adaptive or square_fit_boundary_selected
		)
		if not selected.is_empty():
			return selected
	
	# Show the leading valid fallback if no selected candidate is usable.
	# Such an alternative remains explicitly reviewable, not automatically accepted.
	for candidate in square_fit_review_candidates:
		var fallback: Dictionary = _make_bounds_review_proposal(
			candidate, "unselected_alternative", true
		)
		if not fallback.is_empty():
			return fallback
	return {}


## Validates a proposed square while retaining uncertainty as a separate warning.
## [param candidate] is a grid-indexed detector or inferred-square dictionary.
## [param source] identifies how the proposal was chosen, not an accepted source.
## [param recommend_review] marks proposals that deserve closer visual inspection.
## Returns an empty dictionary when the geometry is invalid.
func _make_bounds_review_proposal(
	candidate: Dictionary, source: String, recommend_review: bool
) -> Dictionary:
	if not candidate.has("left") or not candidate.has("top") or not candidate.has("cell_count"):
		return {}
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var count: int = int(candidate["cell_count"])
	var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(self, left, top, count)
	if not bool(geometry.get("valid", false)):
		return {}
	
	var provisional: bool = bool(candidate.get("provisional", false)) \
			or bool(geometry.get("provisional", false))
	var needs_alignment: bool = bool(candidate.get("requires_manual_alignment", false))
	return {
		"left": left,
		"top": top,
		"cell_count": count,
		"bounds": geometry["bounds"],
		"source": source,
		"provisional": provisional,
		"requires_manual_alignment": needs_alignment,
		# Every returned candidate has passed geometry validation. The user can
		# explicitly accept the exact displayed square with Continue.
		"direct_acceptable": true,
		# Uncertainty is informational and must not disappear upon presentation.
		"review_recommended": recommend_review or provisional or needs_alignment,
	}

#endregion


#region Validation

## Returns whether the result describes a nonempty source image.
func has_valid_source() -> bool:
	return source_size.x > 0 and source_size.y > 0

#endregion
