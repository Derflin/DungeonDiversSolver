class_name ScreenshotRoomTypeDecisionAnalyzer
extends RefCounted


# Heuristic acceptance limits are deliberately more restrictive than candidate ranking.
# Scores are similarities, not calibrated probabilities of correct classification.
const SECRET_MIN_SCORE: float = 0.78
const SECRET_MIN_MARGIN: float = 0.035
const SPECIAL_MIN_SCORE: float = 0.78
const SPECIAL_MIN_MARGIN: float = 0.07

# A barricaded Library icon can narrowly miss the generic candidate margin.
# Require a leading Library ranking plus page and blue-binding reference colors.
const LIBRARY_BOOK_MIN_CANDIDATE_SCORE: float = 0.82
const LIBRARY_BOOK_MIN_CANDIDATE_MARGIN: float = 0.05
const LIBRARY_BOOK_MIN_SILHOUETTE_SCORE: float = 0.84
const LIBRARY_BOOK_MIN_COLOR_SCORE: float = 0.92
const LIBRARY_BOOK_MIN_REFERENCE_PIXELS: int = 38
const LIBRARY_BOOK_MIN_BLUE_MATCHES: int = 5
const LIBRARY_BOOK_MIN_PAGE_MATCHES: int = 16

# Distinctive Devil coloring can resolve a narrowly separated Devil/Red ranking.
const DEVIL_RED_MIN_ACCENT_DELTA: float = 0.07
const DEVIL_RED_MIN_OVERALL_MARGIN: float = 0.01

# Strong layered artwork and a stable glyph can justify a narrow candidate margin.
const SECRET_STRONG_MIN_SCORE: float = 0.87
const SECRET_STRONG_MIN_MARGIN: float = 0.025
const SECRET_STRONG_MIN_PATTERN_SCORE: float = 0.82
const SECRET_STRONG_MIN_GLYPH_SCORE: float = 0.95

# Independent red-foreground contrast may resolve a near-tied Devil/Red ranking.
const DEVIL_RED_PAIR_MIN_SCORE: float = 0.72
const DEVIL_RED_PAIR_MAX_SCORE_GAP: float = 0.02
const DEVIL_RED_PAIR_MIN_CONTRAST_MARGIN: float = 0.04

# Strong reference luminance can support a slightly weaker overall special score.
const SPECIAL_PATTERN_MIN_SCORE: float = 0.74
const SPECIAL_PATTERN_MIN_MARGIN: float = 0.09
const SPECIAL_PATTERN_MIN_LUMINANCE: float = 0.90

# A high-quality icon silhouette can justify a small overall runner-up gap.
const SPECIAL_STRONG_MIN_SCORE: float = 0.90
const SPECIAL_STRONG_MIN_MARGIN: float = 0.06
const SPECIAL_STRONG_MIN_SILHOUETTE: float = 0.90

# A distinctive broad gold emblem can distinguish Treasure from a Shop-like
# silhouette even when Treasure is not ranked first by the generic matcher.
# These limits apply only to the guarded Treasure recovery below.
const TREASURE_GOLD_MIN_CANDIDATE_SCORE: float = 0.70
const TREASURE_GOLD_MIN_SHAPE_SCORE: float = 0.82
const TREASURE_GOLD_MIN_ADVANTAGE_OVER_SHOP: float = 0.10
const TREASURE_GOLD_MIN_OBSERVED_PIXELS: int = 30
const TREASURE_GOLD_MAX_CANDIDATE_RANK: int = 3

# A Shop coin can have a weak generic luminance margin despite matching its
# catalog highlight/gold/shadow palette exactly at a coherent alignment.
# Require the Shop to rank first and independently corroborate its shape.
const SHOP_COLOR_MIN_CANDIDATE_SCORE: float = 0.69
const SHOP_COLOR_MIN_SILHOUETTE_SCORE: float = 0.82
const SHOP_COLOR_MIN_REFERENCE_SCORE: float = 0.88
const SHOP_COLOR_MIN_SHAPE_SCORE: float = 0.67
const SHOP_COLOR_MIN_SHAPE_ADVANTAGE: float = 0.025

# A barricaded Boss icon can resemble a Treasure icon in overall ranking.
# Require convincing Boss evidence and distinct relative luminance before
# accepting this specific pair of candidates with a small total-score gap.
const BOSS_TREASURE_MIN_SCORE: float = 0.80
const BOSS_TREASURE_MIN_SILHOUETTE: float = 0.90
const BOSS_TREASURE_MIN_LUMINANCE: float = 0.45
const BOSS_TREASURE_MIN_LUMINANCE_ADVANTAGE: float = 0.06

# A distinct Arena icon can be recovered when its silhouette and separation
# from other special types are strong, despite modest luminance similarity.
# These thresholds apply only to the separate, guarded Arena fallback.
const ARENA_CORROBORATED_MIN_SCORE: float = 0.73
const ARENA_CORROBORATED_MIN_MARGIN: float = 0.12
const ARENA_CORROBORATED_MIN_SILHOUETTE: float = 0.82
const ARENA_CORROBORATED_MIN_LUMINANCE: float = 0.50

# Combined icon luminance and silhouette evidence can support a weaker overall match.
const SPECIAL_CORROBORATED_MIN_SCORE: float = 0.70
const SPECIAL_CORROBORATED_MIN_MARGIN: float = 0.06
const SPECIAL_CORROBORATED_MIN_LUMINANCE: float = 0.89
const SPECIAL_CORROBORATED_MIN_SILHOUETTE: float = 0.60

# Barricaded Entrance images require multiple strong independent icon measurements.
const ENTRANCE_BARRICADE_MIN_SCORE: float = 0.86
const ENTRANCE_BARRICADE_MIN_MARGIN: float = 0.20
const ENTRANCE_BARRICADE_MIN_SILHOUETTE: float = 0.84
const ENTRANCE_BARRICADE_MIN_LUMINANCE: float = 0.92

# A distinct runner-up gap can corroborate an Entrance when barricade interference
# weakens its luminance-pattern score but leaves the icon silhouette recognizable.
const ENTRANCE_BARRICADE_CORROBORATED_MIN_SCORE: float = 0.88
const ENTRANCE_BARRICADE_CORROBORATED_MIN_MARGIN: float = 0.23
const ENTRANCE_BARRICADE_CORROBORATED_MIN_SILHOUETTE: float = 0.88
const ENTRANCE_BARRICADE_CORROBORATED_MIN_LUMINANCE: float = 0.89

# Permit strong special-icon evidence when secret-glyph evidence is only ambiguous.
const SPECIAL_GLYPH_OVERRIDE_MIN_SCORE: float = 0.85
const SPECIAL_GLYPH_OVERRIDE_MIN_MARGIN: float = 0.25

# Ordinary-room classification requires independent negative visual evidence.
const ORDINARY_MAX_SPECIAL_SCORE: float = 0.60
const ORDINARY_MAX_SPECIAL_MARGIN: float = 0.12

# Error Room requires its distinctive background plus independent foreground evidence.
const ERROR_MIN_BACKGROUND_COVERAGE: float = 0.65
const ERROR_MIN_FRAGMENT_COVERAGE: float = 0.25
const ERROR_MIN_FRAGMENT_FRAME_SCORE: float = 0.80
const ERROR_MIN_ICON_SCORE: float = 0.80
const ERROR_MIN_BACKGROUND_FRAME_SCORE: float = 0.75

# Permit partial icon matches only when the independent Error background
# palette and known-frame geometry strongly corroborate the same identity.
const ERROR_CORROBORATED_MIN_BACKGROUND_COVERAGE: float = 0.75
const ERROR_CORROBORATED_MIN_BACKGROUND_FRAME_SCORE: float = 0.80
const ERROR_CORROBORATED_MIN_ICON_SCORE: float = 0.65
const ERROR_CORROBORATED_MIN_ICON_WHITE_SCORE: float = 0.60
const ERROR_CORROBORATED_MIN_ICON_DARK_SCORE: float = 0.70


#region Classification

## Converts completed room-artwork observations into one reviewable classification.
## [param cell] is the confirmed occupied cell and its original visibility record.
## [param types] owns the completed structural restrictions and room-type results.
## [param evidence] contains shared-pattern, shared-glyph, and ranked-candidate observations.
## Returns a state, optional catalog kind, heuristic score, and decision explanation.
static func classify_cell(
	cell: ScreenshotCellObservation, types: ScreenshotRoomTypeGrid,
	evidence: Dictionary
) -> Dictionary:
	# Reject unavailable source geometry and unowned or non-room observations.
	if cell == null or types == null or types.get_result(cell.map_cell) == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _uncertain("No confirmed occupied room is available for classification.", "INVALID_SOURCE")
	if not cell.is_fully_visible() or not cell.has_visible_pixels():
		return _uncertain("The room is not fully visible in the screenshot.", "PARTIAL_VISIBILITY")
	
	# The shared question-mark glyph is strong secret evidence, but an ambiguous
	# individual candidate or glyph-only fallback must never become a guessed type.
	var restriction: int = types.get_secret_restriction(cell.map_cell)
	if restriction < 0:
		return _uncertain("Structural secret eligibility is unavailable.", "STRUCTURE_UNAVAILABLE")
	var pattern: String = str(evidence.get("secret_signature_state", "UNAVAILABLE"))
	var glyph: String = str(evidence.get("secret_glyph_state", "UNAVAILABLE"))
	var secret_state: String = str(evidence.get("secret_candidate_state", "UNAVAILABLE"))
	
	# Inspect Error-specific animation evidence before the static secret fallback.
	var error_decision: Dictionary = _classify_error_candidate(
		restriction, pattern, glyph, evidence
	)
	if not error_decision.is_empty():
		return error_decision
	
	if restriction == ScreenshotRoomTypeGrid.SecretRestriction.NONE and glyph == "LIKELY":
		if secret_state != "RANKED":
			return _uncertain("A secret glyph is visible, but its individual type is unresolved.", "SECRET_GLYPH_UNRESOLVED")
		if pattern != "LIKELY" and pattern != "AMBIGUOUS":
			return _uncertain("The secret glyph has no supported layered-artwork comparison.", "SECRET_PATTERN_UNSUPPORTED")
		var secret_candidates: Array = evidence.get("secret_candidate_all", [])
		if secret_candidates.is_empty():
			return _uncertain("No secret reference was available for this glyph.", "SECRET_CANDIDATES_MISSING")
		var secret_best: Dictionary = secret_candidates[0]
		var secret_score: float = float(secret_best.get("score", 0.0))
		var secret_margin: float = float(evidence.get("secret_candidate_margin", 0.0))
		var secret_kind: int = int(secret_best.get("kind", -1))
		
		# Compare distinct foreground accents only for the two static red-toned types.
		var devil_accent_supported: bool = false
		if secret_kind == RoomSecretType.Kind.DEVIL_ROOM \
				and secret_candidates.size() >= 2 \
				and str(secret_best.get("comparison_mode", "")) == "STATIC":
			var secret_second: Dictionary = secret_candidates[1]
			if int(secret_second.get("kind", -1)) == RoomSecretType.Kind.RED_ROOM \
					and str(secret_second.get("comparison_mode", "")) == "STATIC":
				var devil_accent: float = float(secret_best.get("accent_score", -1.0))
				var red_accent: float = float(secret_second.get("accent_score", -1.0))
				devil_accent_supported = devil_accent >= 0.0 and red_accent >= 0.0 \
						and devil_accent - red_accent >= DEVIL_RED_MIN_ACCENT_DELTA \
						and secret_margin >= DEVIL_RED_MIN_OVERALL_MARGIN
		
		# Keep the ordinary acceptance rule for sufficiently separated static matches.
		var standard_secret_match: bool = secret_score >= SECRET_MIN_SCORE \
				and (secret_margin >= SECRET_MIN_MARGIN or devil_accent_supported)
		
		# Independently convincing glyph and layered-artwork evidence can support
		# a narrowly separated high-scoring candidate without weakening all margins.
		var strong_secret_match: bool = pattern == "LIKELY" \
				and secret_score >= SECRET_STRONG_MIN_SCORE \
				and secret_margin >= SECRET_STRONG_MIN_MARGIN \
				and float(evidence.get("secret_signature_score", 0.0)) >= SECRET_STRONG_MIN_PATTERN_SCORE \
				and float(evidence.get("secret_glyph_score", 0.0)) >= SECRET_STRONG_MIN_GLYPH_SCORE
		if (standard_secret_match or strong_secret_match) \
				and RoomSecretType.Kind.values().has(secret_kind) \
				and secret_kind != RoomSecretType.Kind.NONE:
			var secret_reason: String = "A shared secret glyph and layered artwork support a distinct static type."
			var secret_rule: String = "STATIC_SECRET_MATCH"
			if devil_accent_supported and secret_margin < SECRET_MIN_MARGIN:
				secret_reason = "The Devil icon's foreground accents distinguish it from the Red reference."
				secret_rule = "DEVIL_RED_ACCENT_MATCH"
			elif strong_secret_match and not standard_secret_match:
				secret_reason = "Strong independent glyph and layered artwork support the leading secret type."
				secret_rule = "STRONG_SECRET_MATCH"
			return _decision(
				ScreenshotRoomTypeResult.State.SECRET,
				RoomSpecialType.Kind.NONE, secret_kind, secret_score,
				secret_reason, secret_rule
			)
		
		# A close Red/Devil ranking may be resolved by independently observed
		# bright icon detail, but must never override an already accepted Red match.
		if secret_kind == RoomSecretType.Kind.RED_ROOM and secret_candidates.size() >= 2:
			var devil_score: float = -1.0
			for candidate in secret_candidates:
				if int(candidate.get("kind", -1)) == RoomSecretType.Kind.DEVIL_ROOM \
						and str(candidate.get("comparison_mode", "")) == "STATIC":
					devil_score = float(candidate.get("score", 0.0))
					break
			var red_pair_evidence: Dictionary = evidence.get("secret_red_pair_evidence", {})
			var contrast_margin: float = float(red_pair_evidence.get("contrast_margin", -1.0))
			var devil_contrast_supported: bool = devil_score >= DEVIL_RED_PAIR_MIN_SCORE \
					and secret_score - devil_score <= DEVIL_RED_PAIR_MAX_SCORE_GAP \
					and contrast_margin >= DEVIL_RED_PAIR_MIN_CONTRAST_MARGIN \
					and not red_pair_evidence.is_empty()
			if devil_contrast_supported:
				return _decision(
					ScreenshotRoomTypeResult.State.SECRET,
					RoomSpecialType.Kind.NONE, RoomSecretType.Kind.DEVIL_ROOM,
					devil_score,
					"Distinctive bright foreground detail supports Devil over a close Red reference.",
					"DEVIL_RED_PAIR_CONTRAST_MATCH"
				)
		return _uncertain("Secret candidates do not separate sufficiently to identify a type.", "SECRET_CANDIDATES_AMBIGUOUS")
	
	# A distinct special icon can outweigh ambiguous glyph evidence only when the
	# characteristic layered secret-room background is not observed.
	var allow_ambiguous_glyph_special: bool = false
	if restriction == ScreenshotRoomTypeGrid.SecretRestriction.NONE \
			and glyph == "AMBIGUOUS" and pattern == "NOT_OBSERVED" \
			and str(evidence.get("special_candidate_state", "")) == "RANKED":
		var override_candidates: Array = evidence.get("special_candidate_all", [])
		if not override_candidates.is_empty():
			var override_best: Dictionary = override_candidates[0]
			var override_kind: int = int(override_best.get("kind", -1))
			var override_score: float = float(override_best.get("score", 0.0))
			var override_margin: float = float(evidence.get("special_candidate_margin", 0.0))
			allow_ambiguous_glyph_special = override_score >= SPECIAL_GLYPH_OVERRIDE_MIN_SCORE \
					and override_margin >= SPECIAL_GLYPH_OVERRIDE_MIN_MARGIN \
					and RoomSpecialType.Kind.values().has(override_kind) \
					and override_kind != RoomSpecialType.Kind.NONE
	
	# Preserve uncertainty when secret evidence remains unresolved or special art is weak.
	if restriction == ScreenshotRoomTypeGrid.SecretRestriction.NONE \
			and (glyph == "AMBIGUOUS" or pattern == "LIKELY" or pattern == "AMBIGUOUS") \
			and not allow_ambiguous_glyph_special:
		return _uncertain("Possible secret artwork is not resolved to a specific type.", "POSSIBLE_SECRET")
	if glyph == "UNAVAILABLE" or pattern == "UNAVAILABLE":
		return _uncertain("Visual observations are incomplete.", "VISUAL_EVIDENCE_UNAVAILABLE")
	
	# Select a special only when its strongest icon match is sufficiently distinct.
	if str(evidence.get("special_candidate_state", "")) != "RANKED":
		return _uncertain("No complete special-room reference ranking exists.", "SPECIAL_CANDIDATES_UNAVAILABLE")
	var special_candidates: Array = evidence.get("special_candidate_all", [])
	if special_candidates.is_empty():
		return _uncertain("No special-room reference was ranked.", "SPECIAL_CANDIDATES_MISSING")
	var special_best: Dictionary = special_candidates[0]
	var special_score: float = float(special_best.get("score", 0.0))
	var special_margin: float = float(evidence.get("special_candidate_margin", 0.0))
	var special_kind: int = int(special_best.get("kind", -1))
	var special_luminance: float = float(special_best.get("luminance_pattern_score", -1.0))
	var special_silhouette: float = float(special_best.get("silhouette_score", -1.0))
	
	# The standard acceptance route preserves the existing generic thresholds.
	var standard_special_match: bool = special_score >= SPECIAL_MIN_SCORE \
			and special_margin >= SPECIAL_MIN_MARGIN
	
	# Distinct reference brightness can compensate for some floor/barricade interference.
	var luminance_supported_special: bool = special_kind != RoomSpecialType.Kind.ENTRANCE \
			and special_score >= SPECIAL_PATTERN_MIN_SCORE \
			and special_margin >= SPECIAL_PATTERN_MIN_MARGIN \
			and special_luminance >= SPECIAL_PATTERN_MIN_LUMINANCE
	
	# A strong silhouette can distinguish a very close special-room runner-up.
	var strong_silhouette_special: bool = special_kind != RoomSpecialType.Kind.ENTRANCE \
			and special_score >= SPECIAL_STRONG_MIN_SCORE \
			and special_margin >= SPECIAL_STRONG_MIN_MARGIN \
			and special_silhouette >= SPECIAL_STRONG_MIN_SILHOUETTE

	# Accept additional special-room matches when independent icon measurements
	# agree but the existing acceptance routes are not sufficiently supported.
	var corroborated_special: bool = special_kind != RoomSpecialType.Kind.ENTRANCE \
			and not standard_special_match \
			and not luminance_supported_special \
			and not strong_silhouette_special \
			and special_score >= SPECIAL_CORROBORATED_MIN_SCORE \
			and special_margin >= SPECIAL_CORROBORATED_MIN_MARGIN \
			and special_luminance >= SPECIAL_CORROBORATED_MIN_LUMINANCE \
			and special_silhouette >= SPECIAL_CORROBORATED_MIN_SILHOUETTE
	
	# A candidate must satisfy a visual acceptance route and identify a valid
	# special-room catalog kind before its classification can be confirmed.
	if (standard_special_match or luminance_supported_special \
			or strong_silhouette_special or corroborated_special) \
			and RoomSpecialType.Kind.values().has(special_kind) \
			and special_kind != RoomSpecialType.Kind.NONE:
		# Require an independently strong icon shape and luminance pattern before
		# accepting an Entrance inside a barricaded room.
		var has_barricade: bool = (restriction & ScreenshotRoomTypeGrid.SecretRestriction.BARRICADE) != 0
		# Keep the existing high-confidence route unchanged for barricaded Entrance icons.
		var supported_barricaded_entrance: bool = special_score >= ENTRANCE_BARRICADE_MIN_SCORE \
				and special_margin >= ENTRANCE_BARRICADE_MIN_MARGIN \
				and special_silhouette >= ENTRANCE_BARRICADE_MIN_SILHOUETTE \
				and special_luminance >= ENTRANCE_BARRICADE_MIN_LUMINANCE

		# Recover a distinct Entrance candidate only when both the icon shape and
		# luminance pattern remain supported despite slightly weaker pixel matching.
		var corroborated_barricaded_entrance: bool = special_score >= ENTRANCE_BARRICADE_CORROBORATED_MIN_SCORE \
				and special_margin >= ENTRANCE_BARRICADE_CORROBORATED_MIN_MARGIN \
				and special_silhouette >= ENTRANCE_BARRICADE_CORROBORATED_MIN_SILHOUETTE \
				and special_luminance >= ENTRANCE_BARRICADE_CORROBORATED_MIN_LUMINANCE
		if special_kind == RoomSpecialType.Kind.ENTRANCE and has_barricade \
				and not supported_barricaded_entrance \
				and not corroborated_barricaded_entrance:
			return _uncertain("A barricaded cell can imitate the Entrance icon pattern.", "BARRICADED_ENTRANCE_AMBIGUITY")
		
		# Explain when the icon match resolves an ambiguous shared-glyph observation.
		var special_reason: String = "One special-room icon is supported by a distinct static reference match."
		var special_rule: String = "STATIC_SPECIAL_MATCH"
		if allow_ambiguous_glyph_special:
			special_reason = "A clear special icon outweighs an ambiguous glyph without a secret background."
			special_rule = "STRONG_SPECIAL_AMBIGUOUS_GLYPH"
		elif special_kind == RoomSpecialType.Kind.ENTRANCE and has_barricade:
			if supported_barricaded_entrance:
				special_reason = "The Entrance reference has a clear silhouette and luminance pattern despite barricades."
				special_rule = "BARRICADED_ENTRANCE_STRONG_ICON"
			else:
				special_reason = "A distinct Entrance candidate has corroborating silhouette and luminance evidence despite barricades."
				special_rule = "BARRICADED_ENTRANCE_CORROBORATED_ICON"
		elif not standard_special_match and luminance_supported_special:
			special_reason = "A distinct icon luminance pattern supports the special-room identity."
			special_rule = "LUMINANCE_SUPPORTED_SPECIAL"
		elif not standard_special_match and strong_silhouette_special:
			special_reason = "Strong icon shape and overall similarity resolve a small candidate margin."
			special_rule = "STRONG_SILHOUETTE_SPECIAL"
		elif corroborated_special:
			special_reason = "Combined icon luminance, silhouette, and candidate separation support the special-room identity."
			special_rule = "CORROBORATED_SPECIAL_MATCH"
		
		# Store the accepted catalog kind with its diagnostic decision rule.
		return _decision(
			ScreenshotRoomTypeResult.State.SPECIAL,
			special_kind, RoomSecretType.Kind.NONE, special_score,
			special_reason, special_rule
		)
	
	# Recover an Arena only when it is already the best candidate by a clear gap.
	# Preserve the existing generic, luminance, silhouette and newer special-icon
	# acceptance paths above; this fallback runs only if none of them accepted.
	# Reject obscured, barricaded and secret-pattern cells from this relaxed route.
	var corroborated_arena_match: bool = special_kind == RoomSpecialType.Kind.ARENA \
			and restriction == ScreenshotRoomTypeGrid.SecretRestriction.NONE \
			and glyph == "NOT_OBSERVED" and pattern == "NOT_OBSERVED" \
			and special_score >= ARENA_CORROBORATED_MIN_SCORE \
			and special_margin >= ARENA_CORROBORATED_MIN_MARGIN \
			and special_silhouette >= ARENA_CORROBORATED_MIN_SILHOUETTE \
			and special_luminance >= ARENA_CORROBORATED_MIN_LUMINANCE
	if corroborated_arena_match:
		return _decision(
			ScreenshotRoomTypeResult.State.SPECIAL,
			RoomSpecialType.Kind.ARENA, RoomSecretType.Kind.NONE, special_score,
			"A distinct Arena silhouette and clear runner-up separation corroborate the special-room identity.",
			"CORROBORATED_ARENA_MATCH"
		)
	
	# Recover a barricaded Boss only when its strongest competing candidate is
	# Treasure and the Boss artwork has distinctly stronger relative luminance.
	# The overall ranking margin alone is not reliable for these similar icons.
	var corroborated_boss_treasure_match: bool = false
	if special_candidates.size() >= 2 \
			and special_kind == RoomSpecialType.Kind.BOSS \
			and restriction == ScreenshotRoomTypeGrid.SecretRestriction.BARRICADE \
			and glyph == "EXCLUDED" and pattern == "EXCLUDED" \
			and special_score >= BOSS_TREASURE_MIN_SCORE \
			and special_silhouette >= BOSS_TREASURE_MIN_SILHOUETTE \
			and special_luminance >= BOSS_TREASURE_MIN_LUMINANCE:
		var runner_up_special: Dictionary = special_candidates[1]
		var runner_up_luminance: float = float(
			runner_up_special.get("luminance_pattern_score", -1.0)
		)
		corroborated_boss_treasure_match = \
				int(runner_up_special.get("kind", -1)) == RoomSpecialType.Kind.TREASURE \
				and runner_up_luminance >= 0.0 \
				and special_luminance - runner_up_luminance \
				>= BOSS_TREASURE_MIN_LUMINANCE_ADVANTAGE
	if corroborated_boss_treasure_match:
		return _decision(
			ScreenshotRoomTypeResult.State.SPECIAL,
			RoomSpecialType.Kind.BOSS, RoomSecretType.Kind.NONE, special_score,
			"Boss silhouette and relative luminance distinguish it from the closest Treasure candidate.",
			"BOSS_TREASURE_LUMINANCE_DISAMBIGUATION"
		)
	
	# Recover Treasure when its broad gold emblem matches the actual catalog
	# shape better than Shop, even if the generic luminance ranking favors Shop.
	# Do not use this fallback on secret-like, barricaded, or cropped rooms.
	var treasure_candidate_score: float = -1.0
	for index in range(mini(TREASURE_GOLD_MAX_CANDIDATE_RANK, special_candidates.size())):
		var candidate: Dictionary = special_candidates[index]
		if int(candidate.get("kind", -1)) == RoomSpecialType.Kind.TREASURE:
			treasure_candidate_score = float(candidate.get("score", 0.0))
			break
	
	var treasure_gold_score: float = float(evidence.get("special_treasure_gold_score", 0.0))
	var shop_gold_score: float = float(evidence.get("special_shop_gold_score", 0.0))
	var observed_gold_pixels: int = int(evidence.get("special_gold_observed_pixels", 0))
	var corroborated_treasure_match: bool = \
			restriction == ScreenshotRoomTypeGrid.SecretRestriction.NONE \
			and glyph == "NOT_OBSERVED" and pattern == "NOT_OBSERVED" \
			and str(evidence.get("special_gold_shape_state", "")) == "MEASURED" \
			and treasure_candidate_score >= TREASURE_GOLD_MIN_CANDIDATE_SCORE \
			and treasure_gold_score >= TREASURE_GOLD_MIN_SHAPE_SCORE \
			and treasure_gold_score - shop_gold_score \
			>= TREASURE_GOLD_MIN_ADVANTAGE_OVER_SHOP \
			and observed_gold_pixels >= TREASURE_GOLD_MIN_OBSERVED_PIXELS
	if corroborated_treasure_match:
		return _decision(
			ScreenshotRoomTypeResult.State.SPECIAL,
			RoomSpecialType.Kind.TREASURE, RoomSecretType.Kind.NONE,
			treasure_candidate_score,
			"The broad gold-emblem shape matches Treasure more strongly than Shop's smaller coin.",
			"TREASURE_GOLD_SHAPE_CORROBORATION"
		)
	
	# Recover a clearly colored Shop coin only when Shop is already the leading
	# special candidate and its native reference colors match independently.
	# Do not convert secret-like, barricaded, or partially visible rooms.
	var shop_color_score: float = float(evidence.get("special_shop_color_score", 0.0))
	var corroborated_shop_match: bool = \
			restriction == ScreenshotRoomTypeGrid.SecretRestriction.NONE \
			and glyph == "NOT_OBSERVED" and pattern == "NOT_OBSERVED" \
			and special_kind == RoomSpecialType.Kind.SHOP \
			and special_score >= SHOP_COLOR_MIN_CANDIDATE_SCORE \
			and special_silhouette >= SHOP_COLOR_MIN_SILHOUETTE_SCORE \
			and str(evidence.get("special_gold_shape_state", "")) == "MEASURED" \
			and shop_gold_score >= SHOP_COLOR_MIN_SHAPE_SCORE \
			and shop_gold_score - treasure_gold_score >= SHOP_COLOR_MIN_SHAPE_ADVANTAGE \
			and str(evidence.get("special_shop_color_state", "")) == "MEASURED" \
			and int(evidence.get("special_shop_color_reference_count", 0)) >= 20 \
			and shop_color_score >= SHOP_COLOR_MIN_REFERENCE_SCORE
	if corroborated_shop_match:
		return _decision(
			ScreenshotRoomTypeResult.State.SPECIAL,
			RoomSpecialType.Kind.SHOP, RoomSecretType.Kind.NONE,
			special_score,
			"A coherent native Shop highlight/gold/shadow palette independently supports the icon.",
			"SHOP_COLOR_PALETTE_CORROBORATION"
		)
	
	# Recover a narrowly ranked Library only when the catalog book's paper and
	# blue-binding colors match at one alignment. A confirmed barricade excludes
	# secret-room eligibility but does not disqualify a special Library Room.
	var library_color_score: float = float(evidence.get("special_library_color_score", 0.0))
	var corroborated_library_match: bool = \
			restriction == ScreenshotRoomTypeGrid.SecretRestriction.BARRICADE \
			and glyph == "EXCLUDED" and pattern == "EXCLUDED" \
			and special_kind == RoomSpecialType.Kind.LIBRARY \
			and special_score >= LIBRARY_BOOK_MIN_CANDIDATE_SCORE \
			and special_margin >= LIBRARY_BOOK_MIN_CANDIDATE_MARGIN \
			and special_silhouette >= LIBRARY_BOOK_MIN_SILHOUETTE_SCORE \
			and str(evidence.get("special_library_color_state", "")) == "MEASURED" \
			and int(evidence.get("special_library_color_reference_count", 0)) >= LIBRARY_BOOK_MIN_REFERENCE_PIXELS \
			and library_color_score >= LIBRARY_BOOK_MIN_COLOR_SCORE \
			and int(evidence.get("special_library_blue_matches", 0)) >= LIBRARY_BOOK_MIN_BLUE_MATCHES \
			and int(evidence.get("special_library_page_matches", 0)) >= LIBRARY_BOOK_MIN_PAGE_MATCHES
	if corroborated_library_match:
		return _decision(
			ScreenshotRoomTypeResult.State.SPECIAL,
			RoomSpecialType.Kind.LIBRARY, RoomSecretType.Kind.NONE,
			special_score,
			"The catalog Library book's pale pages and blue binding independently support its identity.",
			"LIBRARY_BOOK_COLOR_CORROBORATION"
		)
	
	# Ordinary means the room exists AND several independent type checks are negative.
	# Keep weakly matched icons unresolved instead of interpreting any mismatch as NONE.
	var secret_negative: bool = restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE \
			or (glyph == "NOT_OBSERVED" and pattern == "NOT_OBSERVED")
	if secret_negative and special_score <= ORDINARY_MAX_SPECIAL_SCORE \
			and special_margin <= ORDINARY_MAX_SPECIAL_MARGIN:
		return _decision(
			ScreenshotRoomTypeResult.State.NONE,
			RoomSpecialType.Kind.NONE, RoomSecretType.Kind.NONE,
			clampf(1.0 - special_score, 0.0, 1.0),
			"Confirmed room with strong negative secret and special-icon evidence.",
			"SUPPORTED_ORDINARY_ROOM"
		)
	return _uncertain("No individual type is sufficiently supported; ordinary status is not proven.", "TYPE_EVIDENCE_INCONCLUSIVE")

## Accepts an Error Room only when independent background and icon observations agree.
## [param restriction] contains confirmed structural exclusions for secret rooms.
## [param pattern] is the normal static secret background-pattern state.
## [param glyph] is the independent shared question-mark glyph state.
## [param evidence] contains background and animated foreground observations.
## Returns an accepted decision or an empty dictionary when evidence is insufficient.
static func _classify_error_candidate(
	restriction: int, pattern: String, glyph: String, evidence: Dictionary
) -> Dictionary:
	# Never override structural exclusions or convincingly matched static artwork.
	if restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE or pattern != "NOT_OBSERVED":
		return {}
	var background_state: String = str(evidence.get("error_background_state", ""))
	var background_coverage: float = float(evidence.get("error_background_color_coverage", 0.0))
	var background_frame_score: float = float(evidence.get("error_background_template_score", 0.0))
	var strong_palette: bool = background_state == "LIKELY_COLOR" \
			and background_coverage >= ERROR_MIN_BACKGROUND_COVERAGE
	var supported_fragment: bool = (background_state == "LIKELY_COLOR" or background_state == "POSSIBLE_COLOR") \
			and background_coverage >= ERROR_MIN_FRAGMENT_COVERAGE \
			and background_frame_score >= ERROR_MIN_FRAGMENT_FRAME_SCORE
	if not strong_palette and not supported_fragment:
		return {}
	
	# A missing or unexecuted animated-icon analyzer must not silently pass the test.
	var icon_state: String = str(evidence.get("error_icon_state", "UNAVAILABLE"))
	if icon_state == "UNAVAILABLE" or icon_state == "NOT_EVALUATED" or icon_state == "EXCLUDED":
		return {}
	var icon_score: float = float(evidence.get("error_icon_score", 0.0))
	var animated_icon_supported: bool = icon_state == "LIKELY" and icon_score >= ERROR_MIN_ICON_SCORE
	
	# Unknown icon frames can use the established glyph plus known-background shape.
	var shared_glyph_supported: bool = glyph == "LIKELY" \
			and float(evidence.get("secret_glyph_score", 0.0)) >= 0.70 \
			and background_frame_score >= ERROR_MIN_BACKGROUND_FRAME_SCORE
	
	# Recover plausible but unreferenced animated-icon appearances only when
	# the Error-specific background independently supports the same identity.
	# Require both bright and dark icon components to prevent a color-only match.
	var corroborated_partial_icon_supported: bool = icon_state == "POSSIBLE" \
			and background_state == "LIKELY_COLOR" \
			and background_coverage >= ERROR_CORROBORATED_MIN_BACKGROUND_COVERAGE \
			and background_frame_score >= ERROR_CORROBORATED_MIN_BACKGROUND_FRAME_SCORE \
			and icon_score >= ERROR_CORROBORATED_MIN_ICON_SCORE \
			and float(evidence.get("error_icon_white_score", 0.0)) >= ERROR_CORROBORATED_MIN_ICON_WHITE_SCORE \
			and float(evidence.get("error_icon_dark_score", 0.0)) >= ERROR_CORROBORATED_MIN_ICON_DARK_SCORE
	if not animated_icon_supported and not shared_glyph_supported \
			and not corroborated_partial_icon_supported:
		return {}
	
	# Distinguish exact icon, corroborated glyph, and partial-icon acceptance
	# without claiming that the current screenshot matches a known animation frame.
	var score: float = minf(background_coverage, icon_score)
	var reason: String = "The Error background palette and an independently matching animated icon support Error Room."
	var rule: String = "ANIMATED_ERROR_ICON_MATCH"
	if not animated_icon_supported and shared_glyph_supported:
		score = minf(background_coverage, background_frame_score)
		reason = "The Error background palette, known-frame shape and shared secret glyph support Error Room."
		rule = "ERROR_BACKGROUND_GLYPH_MATCH"
	elif not animated_icon_supported and corroborated_partial_icon_supported:
		score = minf(icon_score, minf(background_coverage, background_frame_score))
		reason = "Strong Error background color and frame shape corroborate a partial animated-icon foreground match."
		rule = "CORROBORATED_ERROR_PARTIAL_ICON"
	return _decision(
		ScreenshotRoomTypeResult.State.SECRET,
		RoomSpecialType.Kind.NONE, RoomSecretType.Kind.ERROR_ROOM, score,
		reason, rule
	)

#endregion


#region Results

## Constructs an accepted classification and a separate explanation for inspection.
## [param state] is the accepted room-type classification.
## [param special_kind] identifies the special type or NONE.
## [param secret_kind] identifies the secret type or NONE.
## [param score] is a bounded heuristic score, not a probability.
## [param reason] describes why the evidence supports this decision.
## [param rule] identifies the decision rule for diagnostics.
static func _decision(
	state: ScreenshotRoomTypeResult.State,
	special_kind: int, secret_kind: int,
	score: float, reason: String, rule: String
) -> Dictionary:
	return {
		"state": state,
		"special_kind": special_kind,
		"secret_kind": secret_kind,
		"score": clampf(score, 0.0, 1.0),
		"details": {
			"type_decision_reason": reason,
			"type_decision_rule": rule,
			"type_decision_score": clampf(score, 0.0, 1.0),
		},
	}


## Creates a non-committal classification when visual evidence is insufficient.
## [param reason] explains which uncertainty remains unresolved.
## [param rule] identifies the unresolved condition for diagnostics.
static func _uncertain(reason: String, rule: String) -> Dictionary:
	return _decision(
		ScreenshotRoomTypeResult.State.UNCERTAIN,
		RoomSpecialType.Kind.NONE, RoomSecretType.Kind.NONE,
		0.0, reason, rule
	)

#endregion
