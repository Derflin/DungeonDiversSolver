class_name ScreenshotSharedEdgeCheckedResolver
extends RefCounted


# A second-pass, read-only interpretation of the existing occupancy outcome.
# Pixel measurements and cell classifications are never changed here.
# ROOM is still provisional; only independently verified CHECKED EMPTY is
# used as a hard-negative constraint on the checked cell itself.


#region Checked-Cell Constraints

## Annotates every shared edge after occupancy analysis has completed.
## Returns false only if the grid does not have complete cell/edge records.
static func resolve(grid: ScreenshotCellGrid) -> bool:
	if grid == null or not grid.is_complete() or not grid.has_complete_shared_edges():
		return false
	
	for edge in grid.get_shared_edges():
		var a: ScreenshotCellObservation = grid.get_cell(edge.cell_a)
		var b: ScreenshotCellObservation = grid.get_cell(edge.cell_b)
		if a == null or b == null:
			return false
		
		# Clear any interpretation from a previous classification attempt.
		edge.checked_relation = ScreenshotSharedEdgeObservation.CheckedRelation.NONE
		edge.checked_relation_reason = "no_verified_checked_neighbor"
		var checked_a: bool = _is_verified_checked(a)
		var checked_b: bool = _is_verified_checked(b)
		if checked_a and checked_b:
			edge.checked_relation = ScreenshotSharedEdgeObservation.CheckedRelation.BOTH_CHECKED
			edge.checked_relation_reason = "two_verified_checked_cells"
		elif checked_a and b.occupancy == ScreenshotCellObservation.Occupancy.ROOM:
			edge.checked_relation = ScreenshotSharedEdgeObservation.CheckedRelation.CHECKED_A_ROOM_B
			edge.checked_relation_reason = "verified_checked_a_and_provisional_room_b"
		elif checked_b and a.occupancy == ScreenshotCellObservation.Occupancy.ROOM:
			edge.checked_relation = ScreenshotSharedEdgeObservation.CheckedRelation.ROOM_A_CHECKED_B
			edge.checked_relation_reason = "provisional_room_a_and_verified_checked_b"
		elif checked_a:
			edge.checked_relation = ScreenshotSharedEdgeObservation.CheckedRelation.CHECKED_A_OTHER_UNRESOLVED
			edge.checked_relation_reason = "verified_checked_a_other_not_confirmed_room"
		elif checked_b:
			edge.checked_relation = ScreenshotSharedEdgeObservation.CheckedRelation.OTHER_UNRESOLVED_CHECKED_B
			edge.checked_relation_reason = "verified_checked_b_other_not_confirmed_room"
	return true


## Requires a genuinely verified stripe classification, not a merely suspected mark.
static func _is_verified_checked(cell: ScreenshotCellObservation) -> bool:
	return cell.occupancy == ScreenshotCellObservation.Occupancy.CHECKED_EMPTY \
		and str(cell.occupancy_evidence.get("reason", "")) == "verified_checked_marker" \
		and float(cell.occupancy_evidence.get("verified_stripe_confidence", 0.0)) > 0.0

#endregion
