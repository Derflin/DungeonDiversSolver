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
		EvidenceState.AMBIGUOUS:
			return "ambiguous"
		_:
			return "unavailable"

#endregion
