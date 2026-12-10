class_name ScreenshotSharedEdgeBandClassifier
extends RefCounted


# Interpret the existing RAW shared-edge pixel measurements relative to grid size.
# This class does not resample pixels, change occupancy, or infer room ownership.
# All cutoffs are provisional and intentionally include an unresolved interval.
const NARROW_WIDTH_MAX_RATIO: float = 0.095
const WIDE_WIDTH_MIN_RATIO: float = 0.120
const MIN_ONE_SIDED_ASYMMETRY: float = 0.50
const MIN_DOMINANT_SPILL_RATIO: float = 0.060


#region Classification

## Classifies the shape of each recorded edge without touching its raw state.
## The grid must already contain a complete measurement pass.
static func classify_grid(grid: ScreenshotCellGrid) -> bool:
	if grid == null or not grid.has_complete_shared_edges():
		return false
	
	for edge in grid.get_shared_edges():
		if edge == null:
			return false
		classify_edge(edge)
	return true


## Converts one strong raw observation into a tentative geometric category.
## A/B are spatial directions (left/top and right/bottom), NOT room ownership.
static func classify_edge(edge: ScreenshotSharedEdgeObservation) -> void:
	if edge == null:
		return
	
	# Reset derived fields so repeated runs do not preserve old interpretations.
	edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.UNRESOLVED
	edge.band_geometry_reason = "raw_evidence_inconclusive"
	edge.measured_band_width_ratio = 0.0
	edge.measured_spill_asymmetry = 0.0
	
	if edge.state == ScreenshotSharedEdgeObservation.EvidenceState.BRIDGE_CANDIDATE:
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.FULL_EDGE_BRIDGE_CANDIDATE
		edge.band_geometry_reason = "full_edge_continuity_candidate_only"
		return
	
	# Partial/mixed/checked-obscured edges retain their raw measurements but
	# do not gain confident narrow/wide interpretations based on few samples.
	if edge.state != ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED:
		return
	if edge.grid_cell_span_px <= 0.0 or edge.mean_band_width_px <= 0.0:
		edge.band_geometry_reason = "missing_cell_size_or_band_width"
		return
	
	edge.measured_band_width_ratio = edge.mean_band_width_px / edge.grid_cell_span_px
	var spill_sum: float = edge.mean_spill_a_px + edge.mean_spill_b_px
	if spill_sum > 0.0:
		edge.measured_spill_asymmetry = absf(
			edge.mean_spill_a_px - edge.mean_spill_b_px
		) / spill_sum
	
	# Thin dividers are measured geometry; two actual rooms still require
	# independent occupancy/foreground evidence in a later milestone.
	if edge.measured_band_width_ratio <= NARROW_WIDTH_MAX_RATIO:
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE
		edge.band_geometry_reason = "thin_dark_band_relative_to_grid_spacing"
		return
	
	# Do not force medium-width or symmetric dark artwork into one-sided spill.
	if edge.measured_band_width_ratio < WIDE_WIDTH_MIN_RATIO:
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.INTERMEDIATE_BAND
		edge.band_geometry_reason = "between_narrow_and_wide_calibration_bands"
		return
	
	var dominant_spill: float = maxf(edge.mean_spill_a_px, edge.mean_spill_b_px)
	if edge.measured_spill_asymmetry < MIN_ONE_SIDED_ASYMMETRY or 			dominant_spill / edge.grid_cell_span_px < MIN_DOMINANT_SPILL_RATIO:
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.WIDE_BAND_UNATTRIBUTED
		edge.band_geometry_reason = "wide_band_but_direction_ambiguous"
		return
	
	if edge.mean_spill_a_px > edge.mean_spill_b_px:
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A
		edge.band_geometry_reason = "strong_wide_band_extending_toward_cell_a"
	else:
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B
		edge.band_geometry_reason = "strong_wide_band_extending_toward_cell_b"

#endregion
