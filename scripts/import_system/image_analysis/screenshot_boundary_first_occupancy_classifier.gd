class_name ScreenshotBoundaryFirstOccupancyClassifier
extends RefCounted


# Shared-edge geometry supplies directional occupancy evidence. Cell interiors
# provide independent foreground and background measurements where edges are
# obscured or ambiguous. All thresholds are heuristic and screenshot-relative.
const STRONG_COLOR_DISTANCE: float = 18.0
const DISTINCT_COLOR_DISTANCE: float = 26.0
const MODERATE_COLOR_DISTANCE: float = 12.0
const STRONG_TEXTURE_GRADIENT: float = 28.0
const STRONG_TEXTURE_SPREAD: float = 45.0
const DISTINCT_TEXTURE_GRADIENT: float = 40.0
const DISTINCT_TEXTURE_SPREAD: float = 90.0
const MODERATE_TEXTURE_GRADIENT: float = 14.0
const BACKGROUND_COLOR_DISTANCE_MAX: float = 8.0
const BACKGROUND_TEXTURE_MAX: float = 7.0
const BACKGROUND_DISPERSION_MAX: float = 10.0
const BACKGROUND_MATCH_MIN: float = 0.90
const STRONG_CHECKED_CONFIDENCE: float = 0.95


#region Classification

## Resolves the occupancy grid from recorded edge and interior observations.
## Evaluates all cells against the same initial state before applying changes.
## Returns a summary with an explicit success flag; no game state is modified.
static func refine_grid(grid: ScreenshotCellGrid) -> Dictionary:
	if grid == null or not grid.is_complete() or not grid.has_complete_shared_edges():
		return {"ok": false, "error": "Incomplete cell or shared-edge observations."}
	
	var decisions: Array[Dictionary] = []
	var before: Dictionary = grid.get_occupancy_counts()
	for cell in grid.get_cells():
		if cell == null:
			return {"ok": false, "error": "A cell observation is missing."}
		var measurements: Dictionary = _get_edge_support(grid, cell.map_cell)
		var proposal: Dictionary = _decide_cell(cell, measurements)
		decisions.append({"cell": cell, "proposal": proposal, "edges": measurements})
	
	var changed: int = 0
	var transitions: Dictionary = {}
	for entry in decisions:
		var cell: ScreenshotCellObservation = entry["cell"]
		var proposal: Dictionary = entry["proposal"]
		var edges: Dictionary = entry["edges"]
		var original: int = cell.occupancy
		var next_state: ScreenshotCellObservation.Occupancy = proposal["occupancy"]
		var original_reason: String = str(cell.occupancy_evidence.get("reason", "not_recorded"))
		cell.occupancy_evidence["initial_occupancy"] = original
		cell.occupancy_evidence["initial_reason"] = original_reason
		cell.occupancy_evidence["boundary_room_edges"] = edges["room"]
		cell.occupancy_evidence["boundary_empty_edges"] = edges["empty"]
		cell.occupancy_evidence["boundary_narrow_edges"] = edges["narrow"]
		cell.occupancy_evidence["boundary_bridge_edges"] = edges["bridge"]
		cell.occupancy_evidence["boundary_decision_reason"] = proposal["reason"]
		cell.occupancy_evidence["boundary_decision_changed"] = next_state != original
		if next_state == original:
			continue
		cell.occupancy = next_state
		cell.occupancy_confidence = float(proposal["confidence"])
		cell.occupancy_evidence["reason"] = proposal["reason"]
		changed += 1
		var key: String = "%d_to_%d" % [original, next_state]
		transitions[key] = int(transitions.get(key, 0)) + 1
	return {
		"ok": true,
		"before": before,
		"after": grid.get_occupancy_counts(),
		"changed": changed,
		"transitions": transitions,
	}


## Collects directional evidence without inheriting provisional cell labels.
## Spill toward a cell supports a possible room on the opposite side.
static func _get_edge_support(grid: ScreenshotCellGrid, map_cell: Vector2i) -> Dictionary:
	var support: Dictionary = {"room": 0, "empty": 0, "narrow": 0, "bridge": 0}
	for edge in grid.get_shared_edges_for_cell(map_cell):
		if edge.state == ScreenshotSharedEdgeObservation.EvidenceState.UNAVAILABLE:
			continue
		var neighbor_cell: ScreenshotCellObservation = grid.get_cell(edge.get_other_cell(map_cell))
		if neighbor_cell == null:
			continue
		var neighbor_checked: bool = _is_checked(neighbor_cell)
		match edge.band_geometry:
			ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A:
				if map_cell == edge.cell_b:
					# Checked artwork can hide the actual shadow profile.
					if not neighbor_checked:
						support["room"] += 1
				else:
					if not neighbor_checked:
						support["empty"] += 1
			ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B:
				if map_cell == edge.cell_a:
					if not neighbor_checked:
						support["room"] += 1
				else:
					if not neighbor_checked:
						support["empty"] += 1
			ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE:
				if not neighbor_checked:
					support["narrow"] += 1
			ScreenshotSharedEdgeObservation.BandGeometry.FULL_EDGE_BRIDGE_CANDIDATE:
				if not neighbor_checked:
					support["bridge"] += 1
			_:
				pass
	return support


## Applies hard checked-cell constraints before evaluating structural evidence.
## Background-like interiors prevent isolated neighboring shadows from
## producing confident room classifications.
static func _decide_cell(cell: ScreenshotCellObservation, edges: Dictionary) -> Dictionary:
	var current: int = cell.occupancy
	var evidence: Dictionary = cell.occupancy_evidence
	var keep: Dictionary = {
		"occupancy": current,
		"confidence": cell.occupancy_confidence,
		"reason": "existing_classification_retained",
	}
	if current == ScreenshotCellObservation.Occupancy.NOT_ANALYZED:
		keep["reason"] = "no_source_pixels"
		return keep
	if current == ScreenshotCellObservation.Occupancy.CHECKED_EMPTY and _is_checked(cell):
		keep["reason"] = "verified_checked_empty_constraint"
		return keep
	var stripe_strength: float = float(evidence.get("verified_stripe_confidence", 0.0))
	if stripe_strength >= STRONG_CHECKED_CONFIDENCE:
		return _propose(ScreenshotCellObservation.Occupancy.CHECKED_EMPTY, 0.90, "verified_checked_marker")
	
	var reliable: bool = bool(evidence.get("interior_background_profile_reliable", false))
	var dist: float = float(evidence.get("interior_background_color_distance", 0.0))
	var match_fraction: float = float(evidence.get("interior_background_match_fraction", 0.0))
	var gradient: float = float(evidence.get("interior_texture_gradient", 0.0))
	var dispersion: float = float(evidence.get("interior_color_dispersion", 0.0))
	var spread: float = float(evidence.get("interior_robust_luma_spread", 0.0))
	var color_strong: bool = reliable and dist >= STRONG_COLOR_DISTANCE and match_fraction <= 0.60
	var color_distinct: bool = reliable and (
		(dist >= DISTINCT_COLOR_DISTANCE and match_fraction <= 0.35)
		or (dist >= 20.0 and match_fraction <= 0.15)
	)
	var color_moderate: bool = reliable and dist >= MODERATE_COLOR_DISTANCE and match_fraction <= 0.70
	var texture_strong: bool = gradient >= STRONG_TEXTURE_GRADIENT and spread >= STRONG_TEXTURE_SPREAD
	var texture_distinct: bool = gradient >= DISTINCT_TEXTURE_GRADIENT and spread >= DISTINCT_TEXTURE_SPREAD
	var texture_moderate: bool = gradient >= MODERATE_TEXTURE_GRADIENT and dispersion >= 14.0
	var foreground: bool = color_strong or texture_strong
	var background_like: bool = reliable and dist <= BACKGROUND_COLOR_DISTANCE_MAX \
		and match_fraction >= BACKGROUND_MATCH_MIN and gradient <= BACKGROUND_TEXTURE_MAX \
		and dispersion <= BACKGROUND_DISPERSION_MAX
	var room_edges: int = int(edges["room"])
	var empty_edges: int = int(edges["empty"])
	var narrow_edges: int = int(edges["narrow"])
	var bridge_edges: int = int(edges["bridge"])
	var suspect_stripe: float = float(evidence.get("suspected_stripe_confidence", 0.0))
	
	# A background-matching interior cannot become a room only because the
	# neighboring room contributes a dark boundary to the shared grid line.
	if background_like:
		if room_edges >= 2 and empty_edges == 0:
			return _propose(ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0, "background_conflicts_with_edges")
		if current == ScreenshotCellObservation.Occupancy.ROOM or empty_edges > 0:
			return _propose(ScreenshotCellObservation.Occupancy.EMPTY, 0.70, "background_matches_empty_cell")
		if current == ScreenshotCellObservation.Occupancy.UNCERTAIN and room_edges == 0:
			return _propose(ScreenshotCellObservation.Occupancy.EMPTY, 0.70, "uniform_background_without_room_edges")
		return keep
	
	# Conflicting directional edges are not resolved through neighbor labels;
	# they require independent interior evidence or remain uncertain.
	if empty_edges >= 2 and room_edges == 0 and not (texture_distinct or color_distinct):
		return _propose(ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0, "opposed_by_multiple_one_sided_edges")
	
	var strong_structural: bool = room_edges >= 1 or bridge_edges >= 1 \
		or narrow_edges >= 2
	var moderate_structural: bool = narrow_edges >= 1 or room_edges >= 1 \
		or bridge_edges >= 1
	var supported_foreground: bool = foreground and moderate_structural
	var strong_independent: bool = texture_distinct or color_distinct
	var geometry_with_moderate_interior: bool = room_edges >= 1 and \
		(color_moderate or texture_moderate or narrow_edges > 0 or bridge_edges > 0)
	if suspect_stripe >= 0.50 and not supported_foreground:
		keep["reason"] = "suspected_checked_pattern_unresolved"
		return keep
	if (strong_structural and supported_foreground) or geometry_with_moderate_interior:
		if empty_edges >= 2 and room_edges == 0:
			return _propose(ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0, "structural_evidence_conflicts")
		return _propose(ScreenshotCellObservation.Occupancy.ROOM, 0.78, "shared_edges_support_foreground")
	if strong_independent and empty_edges == 0:
		return _propose(ScreenshotCellObservation.Occupancy.ROOM, 0.69, "distinctive_interior_with_ambiguous_edges")
	if room_edges >= 2 and empty_edges == 0 and (color_moderate or texture_moderate):
		return _propose(ScreenshotCellObservation.Occupancy.ROOM, 0.72, "multiple_one_sided_room_edges")
	if current == ScreenshotCellObservation.Occupancy.ROOM and empty_edges >= 2 and not foreground:
		return _propose(ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0, "existing_room_conflicts_with_edge_spill")
	return keep


## Creates a classification proposal without mutating the source observation.
static func _propose(occupancy: int, confidence: float, reason: String) -> Dictionary:
	return {"occupancy": occupancy, "confidence": confidence, "reason": reason}


## Identifies verified stripes, including evidence conflicting with an initial decision.
static func _is_checked(cell: ScreenshotCellObservation) -> bool:
	var verified: float = float(cell.occupancy_evidence.get("verified_stripe_confidence", 0.0))
	if verified >= STRONG_CHECKED_CONFIDENCE:
		return true
	return cell.occupancy == ScreenshotCellObservation.Occupancy.CHECKED_EMPTY \
		and str(cell.occupancy_evidence.get("reason", "")) == "verified_checked_marker" \
		and verified > 0.0

#endregion
