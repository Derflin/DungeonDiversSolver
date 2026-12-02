class_name ScreenshotSharedEdgeObservation
extends RefCounted


## Orientation of the grid line separating two orthogonally adjacent cells.
enum EdgeOrientation  {
	VERTICAL,
	HORIZONTAL,
}

## Measurement-only outcomes. None asserts the occupancy of either cell.
enum EvidenceState {
	UNAVAILABLE,
	AMBIGUOUS,
	DARK_BAND_OBSERVED,
	BRIDGE_CANDIDATE,
	NO_CLEAR_STRUCTURE,
	PARTIAL_DARK_BAND,
}

## Known-checked occupancy constraints derived after cell classification.
## These are logical inferences, not new pixel measurements.
enum CheckedRelation {
	NONE,
	BOTH_CHECKED,
	ROOM_A_CHECKED_B,
	CHECKED_A_ROOM_B,
	CHECKED_A_OTHER_UNRESOLVED,
	OTHER_UNRESOLVED_CHECKED_B,
}


## Geometry categories based only on strong, measurable source-image evidence.
## They do not prove room occupancy or identify a confirmed connection.
enum BandGeometry {
	UNRESOLVED,
	NARROW_DIVIDER_CANDIDATE,
	WIDE_SPILL_INTO_A,
	WIDE_SPILL_INTO_B,
	WIDE_BAND_UNATTRIBUTED,
	INTERMEDIATE_BAND,
	FULL_EDGE_BRIDGE_CANDIDATE,
}


# The A cell is always left (vertical edge) or above (horizontal edge).
# The B cell is always right (vertical edge) or below (horizontal edge).
var orientation: EdgeOrientation  = EdgeOrientation .VERTICAL
var cell_a: Vector2i = Vector2i.ZERO
var cell_b: Vector2i = Vector2i.ZERO
var source_line_px: float = 0.0
var source_span_start_px: float = 0.0
var source_span_end_px: float = 0.0

# Availability and sampling. An offscreen edge must never imply an empty cell.
var state: EvidenceState = EvidenceState.UNAVAILABLE
var reason: String = "not_measured"
var sample_count: int = 0
var valid_samples: int = 0
var ambiguous_dark_samples: int = 0
var dark_band_samples: int = 0
var bridge_candidate_samples: int = 0

# Aggregated, read-only-by-convention measurements in original source pixels.
# Spill A/B measure the observed dark run extending to the corresponding side.
# A dark run on the empty side may belong to a room in the OPPOSITE cell.
var dark_band_fraction: float = 0.0
var bridge_candidate_fraction: float = 0.0
var mean_band_width_px: float = 0.0
var mean_spill_a_px: float = 0.0
var mean_spill_b_px: float = 0.0
var mean_dark_threshold: float = 0.0

# Original geometry is retained when a dark-foreground profile is refined.
var profile_refined: bool = false
var profile_refinement_reason: String = "not_refined"
var profile_initial_band_width_px: float = 0.0
var profile_initial_spill_a_px: float = 0.0
var profile_initial_spill_b_px: float = 0.0
var profile_initial_geometry_label: String = ""

# Raw band shape, interpreted independently of cell occupancy and checked overlays.
# A is the left/top cell; B is the right/bottom cell. A wide band extending
# toward A is NOT evidence that A itself contains a room.
var grid_cell_span_px: float = 0.0
var measured_band_width_ratio: float = 0.0
var measured_spill_asymmetry: float = 0.0
var band_geometry: BandGeometry = BandGeometry.UNRESOLVED
var band_geometry_reason: String = "not_classified"

# Second-pass interpretation. A verified checked cell cannot contain a room.
# If the opposite cell is provisionally ROOM, the room shadow must spill
# into the checked side, but its actual pixel width may be fully masked.
var checked_relation: CheckedRelation = CheckedRelation.NONE
var checked_relation_reason: String = "no_verified_checked_neighbor"


#region Queries

## Returns the map-local position of the cell across the requested edge.
func get_other_cell(map_cell: Vector2i) -> Vector2i:
	if map_cell == cell_a:
		return cell_b
	if map_cell == cell_b:
		return cell_a
	return Vector2i(-1, -1)


## Names the measurement state without asserting that either side has a room.
func get_state_label() -> String:
	match state:
		EvidenceState.DARK_BAND_OBSERVED:
			return "dark band measured"
		EvidenceState.BRIDGE_CANDIDATE:
			return "possible full-edge foreground continuity"
		EvidenceState.NO_CLEAR_STRUCTURE:
			return "no clear shadow/foreground pattern"
		EvidenceState.PARTIAL_DARK_BAND:
			return "partial dark-band evidence"
		EvidenceState.AMBIGUOUS:
			return "ambiguous"
		_:
			return "unavailable"


## Labels a *measured* band shape without inferring which cell owns a room.
func get_band_geometry_label() -> String:
	match band_geometry:
		BandGeometry.NARROW_DIVIDER_CANDIDATE:
			return "narrow divider candidate"
		BandGeometry.WIDE_SPILL_INTO_A:
			return "wide one-sided band into A (left/top)"
		BandGeometry.WIDE_SPILL_INTO_B:
			return "wide one-sided band into B (right/bottom)"
		BandGeometry.WIDE_BAND_UNATTRIBUTED:
			return "wide band; spill direction unresolved"
		BandGeometry.INTERMEDIATE_BAND:
			return "intermediate band width; unresolved"
		BandGeometry.FULL_EDGE_BRIDGE_CANDIDATE:
			return "full-edge foreground continuity candidate"
		_:
			return "band shape not established"


func get_checked_relation_label() -> String:
	match checked_relation:
		CheckedRelation.BOTH_CHECKED:
			return "both verified checked empty: neither cell owns a room shadow"
		CheckedRelation.ROOM_A_CHECKED_B:
			return "A provisionally room, B verified checked: wide shadow spill expected into B (masked)"
		CheckedRelation.CHECKED_A_ROOM_B:
			return "A verified checked, B provisionally room: wide shadow spill expected into A (masked)"
		CheckedRelation.CHECKED_A_OTHER_UNRESOLVED:
			return "A verified checked: B occupancy unresolved; shadow width cannot yet be inferred"
		CheckedRelation.OTHER_UNRESOLVED_CHECKED_B:
			return "B verified checked: A occupancy unresolved; shadow width cannot yet be inferred"
		_:
			return "no verified checked-cell constraint"

#endregion
