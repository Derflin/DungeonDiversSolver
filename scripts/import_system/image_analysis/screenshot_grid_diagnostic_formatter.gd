class_name ScreenshotGridDiagnosticFormatter
extends RefCounted


#region Diagnostic Report

## Formats the post-analysis diagnostic supplement in the original message order.
## Returns a leading-newline-prefixed String; never modifies grid results or scores.
## The caller decides whether dim-red observations were enabled for this analysis.
static func format_final_diagnostics(
	result: ScreenshotGridResult,
	include_dim_red: bool,
) -> String:
	var report: String = ""
	
	# Report detected transition indices independently from the selected square.
	report += "\n" + _format_transition_summary(result)
	report += "\n" + _format_full_transition_span_summary(result)
	report += "\n" + _format_three_edge_inference_summary(result)
	report += "\n" + _format_two_edge_inference_summary(result)
	report += "\n" + _format_boundary_aware_square_summary(result)
	if not result.square_fit_confirmation_note.is_empty():
		report += "\nSquare confirmation: " + result.square_fit_confirmation_note
	report += "\n" + _format_square_review_summary(result)
	report += "\n" + _format_adaptive_color_summary(result)
	
	if include_dim_red:
		report += "\nTentative dim-red grid lines (diagnostic only): %d raw; %d coherent." % [
			result.dim_red_raw_candidate_count,
			result.tentative_dim_red_evidence.size(),
		]
		report += ("\nAmber/red conflicts (diagnostic only): "
			+ "%d raw; %d color-supported; %d independently supported; %d retained as uncertain."
		) % [
			result.dim_red_raw_warm_conflict_count,
			result.dim_red_warm_color_supported_count,
			result.tentative_warm_red_conflicts.size(),
			result.tentative_warm_red_ambiguous.size(),
		]
	
	# Show how much supplemental evidence reached transition scoring, separately
	# from the unchanged original red/amber classifications and square fitter.
	report += ("\nTransition supplements: %d coherent dim-red segments "
		+ "(weight %.1f); %d validated amber conflicts discounted "
		+ "(warm weight reduced %.1f)."
	) % [
		result.transition_dim_red_used_count,
		result.transition_dim_red_weight_sum,
		result.transition_warm_conflicts_discounted_count,
		result.transition_warm_weight_reduction_sum,
	]
	
	return report

#endregion


#region Diagnostic Summaries

## Summarizes adaptive line-color grouping without interpreting its scores as probabilities.
## [param result] contains the measurements and any review-only square proposal.
static func _format_adaptive_color_summary(result: ScreenshotGridResult) -> String:
	if result.adaptive_color_note.is_empty():
		return "Adaptive bounds: not evaluated."
	var groups := PackedStringArray()
	for group in result.adaptive_color_groups:
		var center: Vector2 = group["center"]
		groups.append("#%d %d segments (G/R %.3f, B/R %.3f)" % [
			int(group["group"]), int(group["segments"]), center.x, center.y,
		])
	var details: String = "; ".join(groups) if not groups.is_empty() else "none"
	return "Adaptive bounds: %s Color groups: %s." % [result.adaptive_color_note, details]


## Summarizes the strongest transition on each side using zero-based visible-grid indices.
static func _format_transition_summary(result: ScreenshotGridResult) -> String:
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
static func _format_full_transition_span_summary(result: ScreenshotGridResult) -> String:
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
static func _format_three_edge_inference_summary(result: ScreenshotGridResult) -> String:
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
static func _format_two_edge_inference_summary(result: ScreenshotGridResult) -> String:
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
static func _format_boundary_aware_square_summary(result: ScreenshotGridResult) -> String:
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
static func _format_square_review_summary(result: ScreenshotGridResult) -> String:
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
