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

# Background-dominant interiors with an incoming neighbor shadow do not
# establish a room without independent room-side boundary evidence.
const SHADOW_BACKGROUND_COLOR_MAX: float = 5.0
const SHADOW_BACKGROUND_TEXTURE_MAX: float = 6.0
const SHADOW_BACKGROUND_DISPERSION_MAX: float = 32.0
const SHADOW_BACKGROUND_SPREAD_MAX: float = 32.0
const SHADOW_BACKGROUND_MATCH_MIN: float = 0.70

# High-contrast content over mostly empty floor does not establish a room
# without independent boundary evidence, even when texture is distinctive.
const UNOWNED_CONTRAST_COLOR_MAX: float = 5.0
const UNOWNED_CONTRAST_BACKGROUND_MATCH_MIN: float = 0.70
const UNOWNED_CONTRAST_TEXTURE_MIN: float = 40.0
const UNOWNED_CONTRAST_DISPERSION_MIN: float = 90.0
const UNOWNED_CONTRAST_SPREAD_MIN: float = 90.0

# Strongly enclosed cells require local interior variation to distinguish
# room dividers from spurious dark lines in a uniform background.
const ENCLOSED_ROOM_MIN_NARROW_EDGES: int = 3
const ENCLOSED_ROOM_MIN_TEXTURE: float = 12.0
const ENCLOSED_ROOM_MIN_DISPERSION: float = 20.0
const ENCLOSED_ROOM_MAX_BACKGROUND_MATCH: float = 0.80

# A measured shadow extending into a verified checked cell supports a possible
# foreground room on the other side without sampling the obscured artwork.
const CHECKED_FACING_ROOM_MIN_EDGES: int = 2

# A distinctive interior with one reliable divider and several verified checked
# neighbors may be a room even when those neighbors conceal the other dividers.
const CHECKED_SURROUNDED_MIN_NEIGHBORS: int = 2
const CHECKED_SURROUNDED_MIN_NARROW_EDGES: int = 1
const CHECKED_SURROUNDED_MIN_TEXTURE: float = 37.0
const CHECKED_SURROUNDED_MIN_DISPERSION: float = 95.0
const CHECKED_SURROUNDED_MIN_SPREAD: float = 95.0
const CHECKED_SURROUNDED_MAX_BACKGROUND_MATCH: float = 0.75

# A framed interior among several checked cells can retain visible texture
# even when the checked artwork hides dividers and one edge is misleading.
const CHECKED_FRAMED_MIN_NEIGHBORS: int = 3
const CHECKED_FRAMED_MAX_EMPTY_EDGES: int = 1
const CHECKED_FRAMED_MIN_BORDER_SCORE: float = 0.55
const CHECKED_FRAMED_MIN_COLOR_DISTANCE: float = 8.0
const CHECKED_FRAMED_MAX_BACKGROUND_MATCH: float = 0.60
const CHECKED_FRAMED_MIN_TEXTURE_GRADIENT: float = 40.0
const CHECKED_FRAMED_MIN_TEXTURE_DISPERSION: float = 25.0

# A fully visible, strongly dark-red interior between verified checked cells
# can remain distinct even when its other two edges suggest empty space.
# This narrow recovery does not generalize contradictory edges to all rooms.
const CHECKED_DARK_RED_MIN_NEIGHBORS: int = 2
const CHECKED_DARK_RED_REQUIRED_EMPTY_EDGES: int = 2
const CHECKED_DARK_RED_MIN_RED: float = 28.0
const CHECKED_DARK_RED_MAX_RED: float = 64.0
const CHECKED_DARK_RED_MAX_OTHER_CHANNEL: float = 12.0
const CHECKED_DARK_RED_MIN_RED_DOMINANCE: float = 24.0
const CHECKED_DARK_RED_MAX_BACKGROUND_MATCH: float = 0.10
const CHECKED_DARK_RED_MAX_BACKGROUND_LUMA_DELTA: float = -18.0

# A dark-gold interior can be close to the screenshot's empty-floor color,
# even when it has a measured rim and two visible dividers. Require both
# independently verified checked neighbors and screenshot-relative gold color.
# This is an occupancy check, not a Black Market identity assignment.
const CHECKED_DARK_GOLD_MIN_NEIGHBORS: int = 2
const CHECKED_DARK_GOLD_MIN_NARROW_EDGES: int = 2
const CHECKED_DARK_GOLD_MIN_BORDER: float = 0.58
const CHECKED_DARK_GOLD_MIN_COLOR_DISTANCE: float = 7.50
const CHECKED_DARK_GOLD_MAX_BACKGROUND_MATCH: float = 0.65
const CHECKED_DARK_GOLD_MIN_TEXTURE: float = 16.0
const CHECKED_DARK_GOLD_MIN_DISPERSION: float = 30.0
const CHECKED_DARK_GOLD_MIN_SPREAD: float = 34.0
const CHECKED_DARK_GOLD_MIN_RED: float = 48.0
const CHECKED_DARK_GOLD_MAX_RED: float = 75.0
const CHECKED_DARK_GOLD_MIN_GREEN: float = 38.0
const CHECKED_DARK_GOLD_MAX_BLUE: float = 32.0
const CHECKED_DARK_GOLD_MIN_RED_BLUE_GAP: float = 24.0
const CHECKED_DARK_GOLD_MIN_GREEN_BLUE_GAP: float = 15.0
const CHECKED_DARK_GOLD_MIN_RED_BACKGROUND_GAP: float = 7.0
const CHECKED_DARK_GOLD_MIN_BACKGROUND_BLUE_GAP: float = 8.0

# A distinctive, framed interior can support occupancy when neighboring
# shadows or textured floors leave the ordinary edge evidence incomplete.
const DISTINCT_ROOM_MIN_BORDER_SCORE: float = 0.50
const DISTINCT_ROOM_MAX_EMPTY_EDGES: int = 1
const DISTINCT_ROOM_COLOR_MIN_BORDER_SCORE: float = 0.60
const DISTINCT_ROOM_COLOR_MAX_BACKGROUND_MATCH: float = 0.40
const DISTINCT_ROOM_TEXTURE_MIN_COLOR_DISTANCE: float = 10.0
const DISTINCT_ROOM_TEXTURE_MIN_DISPERSION: float = 90.0
const DISTINCT_ROOM_TEXTURE_MAX_BACKGROUND_MATCH: float = 0.85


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
		cell.occupancy_evidence["boundary_checked_facing_edges"] = edges["checked_facing"]
		cell.occupancy_evidence["boundary_verified_checked_neighbors"] = edges["checked_neighbors"]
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
## Verified checked neighbors contribute only measured shadow geometry facing
## into the checked side, not raw artwork or an inferred shadow width.
static func _get_edge_support(grid: ScreenshotCellGrid, map_cell: Vector2i) -> Dictionary:
	var support: Dictionary = {
		"room": 0, "empty": 0, "narrow": 0, "bridge": 0,
		"checked_facing": 0, "checked_neighbors": 0,
	}
	for edge in grid.get_shared_edges_for_cell(map_cell):
		if edge.state == ScreenshotSharedEdgeObservation.EvidenceState.UNAVAILABLE:
			continue
		var neighbor_cell: ScreenshotCellObservation = grid.get_cell(edge.get_other_cell(map_cell))
		if neighbor_cell == null:
			continue
		if _is_checked(neighbor_cell):
			support["checked_neighbors"] += 1
			# The band must actually extend into the checked neighbor. A checked
			# marker alone never establishes that the current cell is occupied.
			var spill_toward_checked: bool = (
				map_cell == edge.cell_a
				and edge.band_geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B
			) or (
				map_cell == edge.cell_b
				and edge.band_geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A
			)
			if spill_toward_checked:
				support["checked_facing"] += 1
			continue
		match edge.band_geometry:
			ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A:
				if map_cell == edge.cell_b:
					support["room"] += 1
				else:
					support["empty"] += 1
			ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B:
				if map_cell == edge.cell_a:
					support["room"] += 1
				else:
					support["empty"] += 1
			ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE:
				support["narrow"] += 1
			ScreenshotSharedEdgeObservation.BandGeometry.FULL_EDGE_BRIDGE_CANDIDATE:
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
	
	# Verified checked markers take precedence over structural and interior evidence.
	if _is_checked(cell):
		if current == ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
			keep["reason"] = "verified_checked_empty_constraint"
			return keep
		return _propose(
			ScreenshotCellObservation.Occupancy.CHECKED_EMPTY,
			float(evidence.get("verified_stripe_confidence", 0.0)),
			"verified_checked_marker"
		)
	
	# Pixels from an external overlay cannot independently establish a room.
	if bool(evidence.get("source_overlay_occluded", false)):
		return _propose(
			ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0,
			"source_occluded_by_external_overlay"
		)
	
	var reliable: bool = bool(evidence.get("interior_background_profile_reliable", false))
	var dist: float = float(evidence.get("interior_background_color_distance", 0.0))
	var match_fraction: float = float(evidence.get("interior_background_match_fraction", 0.0))
	var gradient: float = float(evidence.get("interior_texture_gradient", 0.0))
	var dispersion: float = float(evidence.get("interior_color_dispersion", 0.0))
	var spread: float = float(evidence.get("interior_robust_luma_spread", 0.0))
	var border_score: float = float(evidence.get("border_score", 0.0))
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
	var checked_facing_edges: int = int(edges.get("checked_facing", 0))
	var checked_neighbors: int = int(edges.get("checked_neighbors", 0))
	var suspect_stripe: float = float(evidence.get("suspected_stripe_confidence", 0.0))
	
	# An incoming shadow cannot establish an occupied cell when the interior
	# matches the background and no independent room-side boundaries were found.
	if current == ScreenshotCellObservation.Occupancy.ROOM \
			and reliable \
			and dist <= SHADOW_BACKGROUND_COLOR_MAX \
			and gradient <= SHADOW_BACKGROUND_TEXTURE_MAX \
			and dispersion <= SHADOW_BACKGROUND_DISPERSION_MAX \
			and spread <= SHADOW_BACKGROUND_SPREAD_MAX \
			and match_fraction >= SHADOW_BACKGROUND_MATCH_MIN \
			and empty_edges >= 1 and room_edges == 0 \
			and narrow_edges == 0 and bridge_edges == 0 \
			and checked_facing_edges == 0 and suspect_stripe < 0.50:
		return _propose(
			ScreenshotCellObservation.Occupancy.EMPTY, 0.72,
			"background_dominates_incoming_neighbor_shadow"
		)
	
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
	
	# The opposite sides of a dark chromatic room may be obscured by checked
	# neighbors while the remaining two directional edges falsely suggest empty.
	# Require independent screenshot-relative color evidence before recovery.
	if _has_checked_enclosed_dark_red_interior(cell, edges, color_distinct, suspect_stripe):
		return _propose(
			ScreenshotCellObservation.Occupancy.ROOM, 0.70,
			"dark_red_interior_between_checked_neighbors"
		)
	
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
	
	# An independently measured rim can support a distinctive interior when
	# one shared-edge observation is incomplete or misleading. Require a clear
	# color/divider relationship or exceptionally varied interior artwork.
	if current == ScreenshotCellObservation.Occupancy.UNCERTAIN \
			and reliable and suspect_stripe < 0.50 \
			and empty_edges <= DISTINCT_ROOM_MAX_EMPTY_EDGES \
			and border_score >= DISTINCT_ROOM_MIN_BORDER_SCORE:
		var color_with_divider: bool = color_strong \
				and narrow_edges >= 1 and empty_edges == 0 \
				and border_score >= DISTINCT_ROOM_COLOR_MIN_BORDER_SCORE \
				and match_fraction <= DISTINCT_ROOM_COLOR_MAX_BACKGROUND_MATCH
		var textured_with_rim: bool = texture_distinct \
				and dist >= DISTINCT_ROOM_TEXTURE_MIN_COLOR_DISTANCE \
				and dispersion >= DISTINCT_ROOM_TEXTURE_MIN_DISPERSION \
				and match_fraction <= DISTINCT_ROOM_TEXTURE_MAX_BACKGROUND_MATCH
		# A highly distinctive interior and independent rim can outweigh one
		# conflicting directional edge without weakening general edge rules.
		var distinct_color_with_single_edge_conflict: bool = color_distinct \
			and empty_edges == 1 \
			and border_score >= DISTINCT_ROOM_COLOR_MIN_BORDER_SCORE \
			and match_fraction <= DISTINCT_ROOM_COLOR_MAX_BACKGROUND_MATCH
		if distinct_color_with_single_edge_conflict:
			return _propose(
				ScreenshotCellObservation.Occupancy.ROOM, 0.72,
				"distinct_color_and_rim_with_single_edge_conflict"
			)
		if color_with_divider or textured_with_rim:
			return _propose(
				ScreenshotCellObservation.Occupancy.ROOM, 0.72,
				"distinct_interior_supported_by_room_rim"
			)
	
	# Require multiple independent structural observations before using
	# moderate interior variation to resolve an otherwise ambiguous cell.
	if current == ScreenshotCellObservation.Occupancy.UNCERTAIN \
			and suspect_stripe < 0.50 and room_edges == 0 and empty_edges == 0:
		var enclosed_by_dividers: bool = reliable and narrow_edges >= ENCLOSED_ROOM_MIN_NARROW_EDGES \
			and gradient >= ENCLOSED_ROOM_MIN_TEXTURE \
			and dispersion >= ENCLOSED_ROOM_MIN_DISPERSION \
			and match_fraction <= ENCLOSED_ROOM_MAX_BACKGROUND_MATCH
		if enclosed_by_dividers:
			return _propose(
				ScreenshotCellObservation.Occupancy.ROOM, 0.72,
				"enclosed_narrow_dividers_with_interior_variation"
			)
		var checked_side_support: bool = checked_facing_edges >= CHECKED_FACING_ROOM_MIN_EDGES \
			and color_strong and texture_strong
		if checked_side_support:
			return _propose(
				ScreenshotCellObservation.Occupancy.ROOM, 0.72,
				"measured_shadows_toward_checked_neighbors_with_interior_evidence"
			)
		
		# Checked artwork can hide several dividers. Require an independently
		# measured divider AND strong interior variation before using adjacency.
		var checked_surrounded_interior: bool = reliable \
			and checked_neighbors >= CHECKED_SURROUNDED_MIN_NEIGHBORS \
			and narrow_edges >= CHECKED_SURROUNDED_MIN_NARROW_EDGES \
			and gradient >= CHECKED_SURROUNDED_MIN_TEXTURE \
			and dispersion >= CHECKED_SURROUNDED_MIN_DISPERSION \
			and spread >= CHECKED_SURROUNDED_MIN_SPREAD \
			and match_fraction <= CHECKED_SURROUNDED_MAX_BACKGROUND_MATCH
		if checked_surrounded_interior:
			return _propose(
				ScreenshotCellObservation.Occupancy.ROOM, 0.72,
				"textured_interior_and_divider_among_verified_checked_neighbors"
			)
	
	# Checked neighbors can conceal dividers around a framed interior. Require
	# independent border and texture evidence rather than checked adjacency alone.
	if current == ScreenshotCellObservation.Occupancy.UNCERTAIN \
			and reliable and suspect_stripe < 0.50 \
			and checked_neighbors >= CHECKED_FRAMED_MIN_NEIGHBORS \
			and empty_edges <= CHECKED_FRAMED_MAX_EMPTY_EDGES \
			and border_score >= CHECKED_FRAMED_MIN_BORDER_SCORE \
			and dist >= CHECKED_FRAMED_MIN_COLOR_DISTANCE \
			and match_fraction <= CHECKED_FRAMED_MAX_BACKGROUND_MATCH \
			and gradient >= CHECKED_FRAMED_MIN_TEXTURE_GRADIENT \
			and dispersion >= CHECKED_FRAMED_MIN_TEXTURE_DISPERSION:
		return _propose(
			ScreenshotCellObservation.Occupancy.ROOM, 0.72,
			"framed_textured_interior_among_checked_neighbors"
		)
	
	# Some dark-gold icon cells share most of their luminance with empty floor,
	# but have measured dividers and verified checked neighbors. Recover only
	# the jointly corroborated room; let the later type stage assign identity.
	if _has_checked_framed_dark_gold_interior(
			cell, edges, reliable, border_score, suspect_stripe
	):
		return _propose(
			ScreenshotCellObservation.Occupancy.ROOM, 0.69,
			"framed_dark_gold_interior_among_checked_neighbors"
		)
	
	if (strong_structural and supported_foreground) or geometry_with_moderate_interior:
		if empty_edges >= 2 and room_edges == 0:
			return _propose(ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0, "structural_evidence_conflicts")
		return _propose(ScreenshotCellObservation.Occupancy.ROOM, 0.78, "shared_edges_support_foreground")
	# A localized high-contrast artifact may produce extreme texture while most
	# interior samples still match the floor. Without any measured room boundary,
	# that texture alone is insufficient to identify an occupied map cell.
	if reliable and dist <= UNOWNED_CONTRAST_COLOR_MAX \
			and match_fraction >= UNOWNED_CONTRAST_BACKGROUND_MATCH_MIN \
			and gradient >= UNOWNED_CONTRAST_TEXTURE_MIN \
			and dispersion >= UNOWNED_CONTRAST_DISPERSION_MIN \
			and spread >= UNOWNED_CONTRAST_SPREAD_MIN \
			and room_edges == 0 and empty_edges == 0 \
			and narrow_edges == 0 and bridge_edges == 0 \
			and checked_facing_edges == 0 and suspect_stripe < 0.50:
		return _propose(
			ScreenshotCellObservation.Occupancy.EMPTY, 0.68,
			"background_dominates_unowned_high_contrast_content"
		)
	if strong_independent and empty_edges == 0:
		return _propose(ScreenshotCellObservation.Occupancy.ROOM, 0.69, "distinctive_interior_with_ambiguous_edges")
	if room_edges >= 2 and empty_edges == 0 and (color_moderate or texture_moderate):
		return _propose(ScreenshotCellObservation.Occupancy.ROOM, 0.72, "multiple_one_sided_room_edges")
	if current == ScreenshotCellObservation.Occupancy.ROOM and empty_edges >= 2 and not foreground:
		return _propose(ScreenshotCellObservation.Occupancy.UNCERTAIN, 0.0, "existing_room_conflicts_with_edge_spill")
	return keep


## Checks for a strongly dark-red interior enclosed on two sides by verified
## checked cells, when the other two shared edges misleadingly suggest empty.
## The fully visible [param cell] supplies its independent interior measurements;
## [param edges] supplies the precomputed directional evidence.
## [param color_distinct] confirms screenshot-relative color separation, while
## [param suspect_stripe] prevents ambiguous checked-marker recovery.
## Returns whether the narrow recovery conditions are satisfied without
## assigning a secret type or changing the observation.
static func _has_checked_enclosed_dark_red_interior(
		cell: ScreenshotCellObservation, edges: Dictionary,
		color_distinct: bool, suspect_stripe: float
) -> bool:
	if cell == null or cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN:
		return false
	if not cell.is_fully_visible() or not color_distinct or suspect_stripe >= 0.50:
		return false
	if int(edges.get("checked_neighbors", 0)) < CHECKED_DARK_RED_MIN_NEIGHBORS \
			or int(edges.get("empty", 0)) != CHECKED_DARK_RED_REQUIRED_EMPTY_EDGES \
			or int(edges.get("room", 0)) != 0 \
			or int(edges.get("narrow", 0)) != 0 \
			or int(edges.get("bridge", 0)) != 0:
		return false
	
	var evidence: Dictionary = cell.occupancy_evidence
	if not (evidence.get("interior_rgb_median", null) is Vector3):
		return false
	if float(evidence.get("interior_background_match_fraction", 1.0)) > CHECKED_DARK_RED_MAX_BACKGROUND_MATCH:
		return false
	if float(evidence.get("interior_background_luma_delta", 0.0)) > CHECKED_DARK_RED_MAX_BACKGROUND_LUMA_DELTA:
		return false
	
	# The median foreground must be deeply red, rather than a dark neutral
	# shadow or a generic high-contrast artifact outside the room artwork.
	var rgb: Vector3 = evidence["interior_rgb_median"]
	var other_channel: float = maxf(rgb.y, rgb.z)
	return rgb.x >= CHECKED_DARK_RED_MIN_RED \
		and rgb.x <= CHECKED_DARK_RED_MAX_RED \
		and other_channel <= CHECKED_DARK_RED_MAX_OTHER_CHANNEL \
		and rgb.x - other_channel >= CHECKED_DARK_RED_MIN_RED_DOMINANCE


## Checks for a framed, dark-gold interior partly surrounded by verified
## checked cells, without using or assigning a particular secret-room type.
## [param cell] supplies the provisional cell and its interior measurements.
## [param edges] supplies independent shared-edge and checked-neighbor evidence.
## [param reliable] indicates a usable screenshot-local background profile.
## [param border_score] is the separately measured outer-room rim score.
## [param suspect_stripe] prevents a questionable checked cell from recovery.
## Returns true only for the narrow structural and chromatic combination.
static func _has_checked_framed_dark_gold_interior(
		cell: ScreenshotCellObservation, edges: Dictionary,
		reliable: bool, border_score: float, suspect_stripe: float
) -> bool:
	if cell == null or cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN:
		return false
	if not cell.is_fully_visible() or not reliable or suspect_stripe >= 0.50:
		return false
	if border_score < CHECKED_DARK_GOLD_MIN_BORDER:
		return false
	if int(edges.get("checked_neighbors", 0)) < CHECKED_DARK_GOLD_MIN_NEIGHBORS \
			or int(edges.get("narrow", 0)) < CHECKED_DARK_GOLD_MIN_NARROW_EDGES \
			or int(edges.get("room", 0)) != 0 \
			or int(edges.get("empty", 0)) != 0 \
			or int(edges.get("bridge", 0)) != 0:
		return false
	
	var evidence: Dictionary = cell.occupancy_evidence
	if float(evidence.get("interior_background_color_distance", 0.0)) < CHECKED_DARK_GOLD_MIN_COLOR_DISTANCE \
			or float(evidence.get("interior_background_match_fraction", 1.0)) > CHECKED_DARK_GOLD_MAX_BACKGROUND_MATCH \
			or float(evidence.get("interior_texture_gradient", 0.0)) < CHECKED_DARK_GOLD_MIN_TEXTURE \
			or float(evidence.get("interior_color_dispersion", 0.0)) < CHECKED_DARK_GOLD_MIN_DISPERSION \
			or float(evidence.get("interior_robust_luma_spread", 0.0)) < CHECKED_DARK_GOLD_MIN_SPREAD:
		return false
	
	var interior_value: Variant = evidence.get("interior_rgb_median", null)
	var background_value: Variant = evidence.get("interior_background_rgb_median", null)
	if not (interior_value is Vector3) or not (background_value is Vector3):
		return false
	var rgb: Vector3 = interior_value
	var background_rgb: Vector3 = background_value
	return rgb.x >= CHECKED_DARK_GOLD_MIN_RED \
		and rgb.x <= CHECKED_DARK_GOLD_MAX_RED \
		and rgb.y >= CHECKED_DARK_GOLD_MIN_GREEN \
		and rgb.z <= CHECKED_DARK_GOLD_MAX_BLUE \
		and rgb.x - rgb.z >= CHECKED_DARK_GOLD_MIN_RED_BLUE_GAP \
		and rgb.y - rgb.z >= CHECKED_DARK_GOLD_MIN_GREEN_BLUE_GAP \
		and rgb.x - background_rgb.x >= CHECKED_DARK_GOLD_MIN_RED_BACKGROUND_GAP \
		and background_rgb.z - rgb.z >= CHECKED_DARK_GOLD_MIN_BACKGROUND_BLUE_GAP


## Creates a classification proposal without mutating the source observation.
static func _propose(occupancy: int, confidence: float, reason: String) -> Dictionary:
	return {"occupancy": occupancy, "confidence": confidence, "reason": reason}


## Identifies cells with independently verified checked-marker evidence.
static func _is_checked(cell: ScreenshotCellObservation) -> bool:
	return float(cell.occupancy_evidence.get("verified_stripe_confidence", 0.0)) > 0.0

#endregion
