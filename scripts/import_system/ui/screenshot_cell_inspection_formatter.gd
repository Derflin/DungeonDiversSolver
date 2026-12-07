class_name ScreenshotCellInspectionFormatter
extends RefCounted


# Read-only diagnostic presentation. No pixel sampling, threshold decisions,
# scene dependencies, or mutations of stored occupancy evidence are allowed.


#region Cell Report

## Describes one logical cell using its recorded occupancy and image evidence.
## [param cell] is the selected logical cell observation.
## [param grid] supplies optional shared-edge evidence for that same cell.
## [param types] supplies optional room-type and structural eligibility results.
## Displayed confidence is a heuristic score, not a calibrated probability.
static func format_cell(
	cell: ScreenshotCellObservation, grid: ScreenshotCellGrid = null,
	types: ScreenshotRoomTypeGrid = null
) -> String:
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
	_append_interior_color_report(lines, evidence)
	_append_overlay_occlusion_report(lines, evidence)
	_append_boundary_decision_report(lines, evidence)
	# Show type eligibility separately from occupancy and pixel measurements.
	_append_room_type_report(lines, cell, types)
	lines.append("Source rect (px): %s" % str(cell.source_rect_px))
	lines.append("Visible rect (px): %s" % str(cell.visible_rect_px))
	
	# Shared-edge measurements are displayed separately from occupancy decisions.
	if grid != null and grid.has_complete_shared_edges():
		lines.append("")
		lines.append("Shared-edge shadow geometry (measurement only):")
		for edge in grid.get_shared_edges_for_cell(cell.map_cell):
			lines.append(_format_shared_edge(cell.map_cell, edge))
	
	return "\n".join(lines)


## Adds visual-classification status and confirmed-structure secret restrictions.
## [param lines] receives the inspector report lines.
## [param cell] is the selected logical cell observation.
## [param types] is the optional completed room-type result grid.
static func _append_room_type_report(
	lines: PackedStringArray, cell: ScreenshotCellObservation,
	types: ScreenshotRoomTypeGrid
) -> void:
	# Empty, checked, and unknown occupancy cells have no room-type result.
	if types == null:
		return
	var result: ScreenshotRoomTypeResult = types.get_result(cell.map_cell)
	if result == null:
		return
	
	# Keep structural restrictions separate from actual visual classification.
	lines.append("")
	lines.append("Room-type recognition:")
	lines.append("Classification: %s" % result.get_state_label())
	
	# Show an accepted catalog identity only when the stored state contains one.
	if result.state == ScreenshotRoomTypeResult.State.SPECIAL:
		var special_catalog: RoomSpecialCatalog = GameData.room_special_types
		var special_type: RoomSpecialType = special_catalog.get_type(result.special_kind) if special_catalog != null else null
		lines.append("Recognized type: %s" % (special_type.get_display_name() if special_type != null else str(result.special_kind)))
	elif result.state == ScreenshotRoomTypeResult.State.SECRET:
		var secret_catalog: RoomSecretCatalog = GameData.room_secret_types
		var secret_type: RoomSecretType = secret_catalog.get_type(result.secret_kind) if secret_catalog != null else null
		lines.append("Recognized type: %s" % (secret_type.get_display_name() if secret_type != null else str(result.secret_kind)))
	elif result.state == ScreenshotRoomTypeResult.State.NONE:
		lines.append("Recognized type: Ordinary room (no special or secret type)")
	
	# Preserve candidate scores separately from the classification explanation.
	if result.state != ScreenshotRoomTypeResult.State.NOT_ANALYZED:
		lines.append("Decision score: %.3f (heuristic; not a probability)" % result.confidence)
		lines.append("Decision rule: %s" % str(result.evidence.get("type_decision_rule", "not recorded")))
		lines.append("Decision reason: %s" % str(result.evidence.get("type_decision_reason", "not recorded")))
	match types.get_secret_restriction(cell.map_cell):
		ScreenshotRoomTypeGrid.SecretRestriction.NONE:
			lines.append("Secret candidates: allowed (no confirmed connection/barricade)")
		ScreenshotRoomTypeGrid.SecretRestriction.CONNECTION:
			lines.append("Secret candidates: excluded (confirmed connection)")
		ScreenshotRoomTypeGrid.SecretRestriction.BARRICADE:
			lines.append("Secret candidates: excluded (confirmed barricade)")
		ScreenshotRoomTypeGrid.SecretRestriction.CONNECTION_AND_BARRICADE:
			lines.append("Secret candidates: excluded (confirmed connection and barricade)")
		_:
			lines.append("Secret candidates: unavailable")
	
	# The provisional pattern score is not a classified secret identity.
	if not result.evidence.has("secret_signature_state"):
		return
	lines.append("Secret pattern: %s" % str(result.evidence["secret_signature_state"]))
	lines.append("Pattern score: %.3f (heuristic; not a probability)" % float(result.evidence.get("secret_signature_score", 0.0)))
	lines.append("Pattern reason: %s" % str(result.evidence.get("secret_signature_reason", "not recorded")))
	if result.evidence.has("secret_signature_contrast"):
		lines.append("Outer/inner RGB contrast: %.3f" % float(result.evidence["secret_signature_contrast"]))
		lines.append("Region noise/contrast: %.3f" % float(result.evidence.get("secret_signature_noise_ratio", 0.0)))
		lines.append("Alignment offset (cell units): (%.3f, %.3f)" % [
			float(result.evidence.get("secret_signature_shift_x", 0.0)),
			float(result.evidence.get("secret_signature_shift_y", 0.0))
		])
	
	# Report shape evidence independently of the shared two-tone background signature.
	if result.evidence.has("secret_glyph_state"):
		lines.append("Secret glyph: %s" % str(result.evidence["secret_glyph_state"]))
		lines.append("Glyph reason: %s" % str(result.evidence.get("secret_glyph_reason", "not recorded")))
		if result.evidence.has("secret_glyph_score"):
			lines.append("Glyph score: %.3f (heuristic; not a probability)" % float(result.evidence["secret_glyph_score"]))
			lines.append("Glyph alignment (cell units): (%.3f, %.3f)" % [
				float(result.evidence.get("secret_glyph_shift_x", 0.0)),
				float(result.evidence.get("secret_glyph_shift_y", 0.0))
			])
			lines.append("Glyph geometry reference: %s (not a type identity)" % str(result.evidence.get("secret_glyph_reference", "unknown")))
	
	# Keep independent Error-background evidence visible even when static type matching fails.
	if result.evidence.has("error_background_state"):
		lines.append("Error background: %s" % str(result.evidence["error_background_state"]))
		lines.append("Error background reason: %s" % str(result.evidence.get("error_background_reason", "not recorded")))
		if result.evidence.has("error_background_color_coverage"):
			lines.append("Error palette coverage: %.1f%% (%d / 81 samples)" % [
				float(result.evidence["error_background_color_coverage"]) * 100.0,
				int(result.evidence.get("error_background_color_hits", 0))
			])
		if result.evidence.has("error_background_template_score"):
			lines.append("Error background-frame match: %.3f (supporting evidence only)" % float(result.evidence["error_background_template_score"]))
			lines.append("Best known background: frame %d, %s, shift (%.3f, %.3f) cells" % [
				int(result.evidence.get("error_background_template_frame", -1)),
				str(result.evidence.get("error_background_template_orientation", "NONE")),
				float(result.evidence.get("error_background_template_shift_x", 0.0)),
				float(result.evidence.get("error_background_template_shift_y", 0.0))
			])
	
	# Show Error animated foreground evidence separately from its background evidence.
	if result.evidence.has("error_icon_state"):
		lines.append("Error icon: %s" % str(result.evidence["error_icon_state"]))
		lines.append("Error icon reason: %s" % str(result.evidence.get("error_icon_reason", "not recorded")))
		if result.evidence.has("error_icon_score"):
			lines.append("Error icon match: %.3f (white %.3f; dark %.3f; heuristic only)" % [
				float(result.evidence["error_icon_score"]),
				float(result.evidence.get("error_icon_white_score", 0.0)),
				float(result.evidence.get("error_icon_dark_score", 0.0))
			])
			lines.append("Best known Error icon: frame %d, %s, shift (%.3f, %.3f) cells" % [
				int(result.evidence.get("error_icon_frame", -1)),
				str(result.evidence.get("error_icon_orientation", "NONE")),
				float(result.evidence.get("error_icon_shift_x", 0.0)),
				float(result.evidence.get("error_icon_shift_y", 0.0))
			])
	
	# Ranked artwork comparisons are diagnostic, not accepted room-type identities.
	if not result.evidence.has("secret_candidate_state"):
		return
	lines.append("Static secret candidates: %s" % str(result.evidence["secret_candidate_state"]))
	lines.append("Candidate reason: %s" % str(result.evidence.get("secret_candidate_reason", "not recorded")))
	# Show score details for both layered-artwork and explicitly glyph-only comparisons.
	var candidate_state: String = str(result.evidence["secret_candidate_state"])
	if candidate_state == "RANKED" or candidate_state == "GLYPH_ONLY":
		if candidate_state == "GLYPH_ONLY":
			lines.append("Glyph-only candidate ranks are not reliable room-type identities.")
		lines.append("Best score: %.3f (heuristic; not a probability)" % float(result.evidence.get("secret_candidate_score", 0.0)))
		lines.append("Best-versus-second score gap: %.3f" % float(result.evidence.get("secret_candidate_margin", 0.0)))
		
		# Display each candidate's matching path and independently scored evidence.
		for candidate in result.evidence.get("secret_candidate_top", []):
			var details: String = ""
			if candidate.has("accent_score"):
				details = " (base %.3f; accent %.3f)" % [
					float(candidate.get("legacy_score", 0.0)),
					float(candidate.get("accent_score", 0.0))
				]
			if candidate.has("icon_score"):
				# Report the original static score only when that comparison was performed.
				if candidate.has("unshifted_score"):
					details += " (icon %.3f; static %.3f)" % [
						float(candidate.get("icon_score", 0.0)),
						float(candidate.get("unshifted_score", 0.0))
					]
				else:
					details += " (icon %.3f)" % float(candidate.get("icon_score", 0.0))
			lines.append("  %s [kind %d]: %.3f [%s]%s" % [
				str(candidate.get("name", "Unknown")), int(candidate.get("kind", -1)),
				float(candidate.get("score", 0.0)),
				str(candidate.get("comparison_mode", "STATIC")), details
			])
	
	# Report special icon silhouettes independently of secret-room eligibility.
	if not result.evidence.has("special_candidate_state"):
		return
	lines.append("Static special candidates: %s" % str(result.evidence["special_candidate_state"]))
	lines.append("Special candidate reason: %s" % str(result.evidence.get("special_candidate_reason", "not recorded")))
	if str(result.evidence["special_candidate_state"]) == "RANKED":
		lines.append("Best special score: %.3f (heuristic; not a probability)" % float(result.evidence.get("special_candidate_score", 0.0)))
		lines.append("Best-versus-second special gap: %.3f" % float(result.evidence.get("special_candidate_margin", 0.0)))
		
		# Display the leading candidates with their independently measured icon evidence.
		for candidate in result.evidence.get("special_candidate_top", []):
			lines.append("  %s [kind %d]: %.3f (shape %.3f; luminance %.3f)" % [
				str(candidate.get("name", "Unknown")), int(candidate.get("kind", -1)),
				float(candidate.get("score", 0.0)),
				float(candidate.get("silhouette_score", 0.0)),
				float(candidate.get("luminance_pattern_score", 0.0))
			])


## Formats one shared-edge measurement without changing its stored decision.
## [param map_cell] identifies the selected cell endpoint.
## [param edge] is the stored measurement shared by neighboring cells.
static func _format_shared_edge(
	map_cell: Vector2i, edge: ScreenshotSharedEdgeObservation
) -> String:
	var side: String = ""
	if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL:
		side = "right" if edge.cell_a == map_cell else "left"
	else:
		side = "bottom" if edge.cell_a == map_cell else "top"
	var neighbor: Vector2i = edge.get_other_cell(map_cell)
	if edge.state == ScreenshotSharedEdgeObservation.EvidenceState.UNAVAILABLE:
		return "%s -> (%d,%d): unavailable (%s)" % [
			side, neighbor.x, neighbor.y, edge.reason
		]
	
	# A is left/top and B is right/bottom. NEVER interpret spill as a room
	# occupying the side into which the shadow happens to extend.
	var template: String = "%s -> (%d,%d): raw %s | dark %d/%d, ambiguous %d, bridge %d | " \
		+ "mean measured width %.1f px, spill A/B %.1f/%.1f px | %s"
	var raw_text: String = template % [
		side, neighbor.x, neighbor.y, edge.get_state_label(),
		edge.dark_band_samples, edge.valid_samples,
		edge.ambiguous_dark_samples, edge.bridge_candidate_samples,
		edge.mean_band_width_px, edge.mean_spill_a_px, edge.mean_spill_b_px,
		edge.reason
	]
	
	# Keep raw measurement, geometric interpretation, and occupancy constraint
	# as separate diagnostic lines. Neither geometry nor constraints are proof
	# of a room in the direction where a shadow visually extends.
	var geometry_text: String = "\n    Geometry: %s | width %.1f%% of cell (cell %.1f px), spill asymmetry %.2f | %s" % [
		edge.get_band_geometry_label(), edge.measured_band_width_ratio * 100.0,
		edge.grid_cell_span_px, edge.measured_spill_asymmetry, edge.band_geometry_reason
	]
	var profile_text: String = ""
	if edge.profile_refined:
		profile_text = "\n    Foreground separation: width %.1f -> %.1f px, spill A/B %.1f/%.1f -> %.1f/%.1f px" % [
			edge.profile_initial_band_width_px, edge.mean_band_width_px,
			edge.profile_initial_spill_a_px, edge.profile_initial_spill_b_px,
			edge.mean_spill_a_px, edge.mean_spill_b_px
		]
		profile_text += "\n    Geometry before refinement: %s (%s)" % [
			edge.profile_initial_geometry_label, edge.profile_refinement_reason
		]
	
	if edge.checked_relation != ScreenshotSharedEdgeObservation.CheckedRelation.NONE:
		return raw_text + geometry_text + profile_text + "\n    Inferred: " + edge.get_checked_relation_label()
	return raw_text + geometry_text + profile_text


## Adds the screenshot-adaptive color and texture measurements, without
## presenting a weak background profile as confirmed empty-cell evidence.
static func _append_interior_color_report(lines: PackedStringArray, evidence: Dictionary) -> void:
	if not evidence.has("interior_color_reason"):
		return
	lines.append("")
	lines.append("Adaptive interior evidence — measurements only:")
	lines.append("Sampling: %s" % str(evidence["interior_color_reason"]))
	if not evidence.has("interior_rgb_median"):
		return
	lines.append("Interior median RGB (0..255): %s" % _format_rgb(evidence["interior_rgb_median"]))
	_append_measurement(lines, evidence, "interior_color_chroma", "Interior channel chroma")
	_append_measurement(lines, evidence, "interior_color_dispersion", "Interior color dispersion")
	_append_measurement(lines, evidence, "interior_texture_gradient", "Interior neighboring-sample texture")
	_append_measurement(lines, evidence, "interior_robust_luma_spread", "Interior robust luminance spread")
	var reliable: bool = bool(evidence.get("interior_background_profile_reliable", false))
	lines.append("Adaptive background profile reliable: %s" % str(reliable))
	lines.append("Background anchor cells: %d / %d candidate cells" % [
		int(evidence.get("interior_background_reference_count", 0)),
		int(evidence.get("interior_background_candidate_count", 0)),
	])
	if not reliable:
		lines.append("Background color comparison unavailable (weak reference).")
		return
	lines.append("Background median RGB (0..255): %s" % _format_rgb(evidence["interior_background_rgb_median"]))
	_append_measurement(lines, evidence, "interior_background_color_distance", "Background color distance")
	_append_measurement(lines, evidence, "interior_background_chroma_delta", "Interior minus background chroma")
	_append_measurement(lines, evidence, "interior_background_luma_delta", "Interior minus background luminance (RGB profile)")
	_append_measurement(lines, evidence, "interior_background_match_fraction", "Sample fraction matching background")


## Reports evidence of external artwork obscuring a perimeter map cell.
static func _append_overlay_occlusion_report(lines: PackedStringArray, evidence: Dictionary) -> void:
	if not evidence.has("source_overlay_continuity_fraction"):
		return
	lines.append("")
	lines.append("External overlay continuity (perimeter only):")
	lines.append("Occlusion candidate: %s" % str(bool(evidence.get("source_overlay_occluded", false))))
	lines.append("Outer boundary: %s" % str(evidence.get("source_overlay_boundary", "not measured")))
	lines.append("Foreground continuity: %.1f%% (%d of %d sampled paths)" % [
		float(evidence.get("source_overlay_continuity_fraction", 0.0)) * 100.0,
		int(evidence.get("source_overlay_continuous_samples", 0)),
		int(evidence.get("source_overlay_valid_samples", 0)),
	])
	if bool(evidence.get("source_overlay_occluded", false)):
		lines.append("Occlusion reason: %s" % str(evidence.get("source_overlay_reason", "not recorded")))


## Displays the final decision alongside the initial cell classification.
## Directional edge counts exclude evidence masked by verified checked cells.
static func _append_boundary_decision_report(lines: PackedStringArray, evidence: Dictionary) -> void:
	if not evidence.has("boundary_decision_reason"):
		return
	lines.append("")
	lines.append("Boundary-first occupancy decision:")
	lines.append("Initial occupancy: %s" % _occupancy_label(int(evidence.get("initial_occupancy", -1))))
	lines.append("Initial reason: %s" % str(evidence.get("initial_reason", "not_recorded")))
	lines.append("Final decision: %s" % str(evidence["boundary_decision_reason"]))
	lines.append("Classification changed: %s" % str(bool(evidence.get("boundary_decision_changed", false))))
	lines.append("Directional edges — room: %d, empty: %d" % [
		int(evidence.get("boundary_room_edges", 0)),
		int(evidence.get("boundary_empty_edges", 0)),
	])
	lines.append("Shared edges — narrow: %d, bridge: %d" % [
		int(evidence.get("boundary_narrow_edges", 0)),
		int(evidence.get("boundary_bridge_edges", 0)),
	])
	if evidence.has("boundary_checked_facing_edges"):
		lines.append("Measured shadows toward checked neighbors: %d" % int(
			evidence["boundary_checked_facing_edges"]
		))
	if evidence.has("boundary_verified_checked_neighbors"):
		lines.append("Adjacent verified checked cells: %d" % int(
			evidence["boundary_verified_checked_neighbors"]
		))


## Renders 0..255 median RGB without implying color-profile calibration.
static func _format_rgb(rgb: Vector3) -> String:
	return "(%.1f, %.1f, %.1f)" % [rgb.x, rgb.y, rgb.z]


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
