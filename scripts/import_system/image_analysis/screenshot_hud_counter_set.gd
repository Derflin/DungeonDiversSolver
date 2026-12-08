class_name ScreenshotHudCounterSet
extends RefCounted


# This collection belongs to exactly one screenshot session and attempt.
# It contains observational candidates, not an authoritative settings dictionary.
var session_id: int = -1
var attempt_id: int = -1
var source_image_size: Vector2i = Vector2i.ZERO
var _results: Array[ScreenshotHudCounterResult] = []
# Localized slash/icon regions are hypotheses, not decoded counter readings.
var _locations: Array[ScreenshotHudCounterLocation] = []
var _location_search_region: Rect2i = Rect2i()
var _location_pass_complete: bool = false
# A numeric-only pass never produces a secret-room kind or settings proposal.
var _numeric_readings: Array[ScreenshotHudNumericReading] = []
var _numeric_pass_complete: bool = false
var _analysis_complete: bool = false


#region Construction

## Allocates an empty HUD candidate collection for the active screenshot attempt.
## [param id] is the owning import session identity.
## [param attempt] is the owning screenshot attempt identity.
## [param image] is the source screenshot, not its scaled preview.
static func create_for_attempt(id: int, attempt: int, image: Image) -> ScreenshotHudCounterSet:
	if id < 0 or attempt < 1 or image == null or image.is_empty():
		return null
	
	# Preserve source-image dimensions for validating all future rectangles.
	var created := ScreenshotHudCounterSet.new()
	created.session_id = id
	created.attempt_id = attempt
	created.source_image_size = image.get_size()
	return created


## Confirms that the collection still belongs to the expected source image/attempt.
## [param id] is the currently active session identity.
## [param attempt] is the currently active attempt identity.
## [param image] is the currently retained original screenshot.
func matches_attempt(id: int, attempt: int, image: Image) -> bool:
	return image != null and not image.is_empty() \
		and session_id == id and attempt_id == attempt \
		and source_image_size == image.get_size()

#endregion


#region Location Storage

## Adds one original-image location candidate, merging band-overlap duplicates.
## [param location] is geometry only; no digits or room type have been read.
func add_location(location: ScreenshotHudCounterLocation) -> bool:
	if _location_pass_complete or _analysis_complete or location == null:
		return false
	var image_rect: Rect2i = Rect2i(Vector2i.ZERO, source_image_size)
	for rect in location.get_source_rectangles().values():
		if not image_rect.encloses(rect):
			return false
	
	# Overlapping extraction bands may find the same slash twice.
	for previous in _locations:
		if previous.slash_rect.position.distance_to(location.slash_rect.position) <= 8.0:
			return true
	_locations.append(location)
	return true


## Completes geometry extraction without completing HUD numeric recognition.
## [param searched] is the actual original-image search rectangle.
func finish_location_pass(searched: Rect2i) -> bool:
	if _location_pass_complete or _analysis_complete or not searched.has_area() 			or not Rect2i(Vector2i.ZERO, source_image_size).encloses(searched):
		return false
	_location_search_region = searched
	_location_pass_complete = true
	return true


## Returns whether the locator genuinely scanned the selected HUD region.
func is_location_pass_complete() -> bool:
	return _location_pass_complete


## Returns the location-only hypotheses in scan order, without the backing array.
func get_locations() -> Array[ScreenshotHudCounterLocation]:
	return _locations.duplicate()


## Returns the scan rectangle in original screenshot pixels.
func get_location_search_region() -> Rect2i:
	return _location_search_region


## Reports the localization status without asserting HUD visibility or OCR success.
func get_location_status() -> String:
	if not _location_pass_complete:
		return "NOT_ANALYZED"
	return "CANDIDATES_FOUND" if not _locations.is_empty() else "NO_CANDIDATES_FOUND"

#endregion


#region Numeric Storage

## Stores one decoded X/Y observation for the matching located counter, in scan order.
## [param reading] contains source-pixel evidence only; the secret kind stays unknown.
func add_numeric_reading(reading: ScreenshotHudNumericReading) -> bool:
	if not _location_pass_complete or _numeric_pass_complete or _analysis_complete \
			or reading == null or _numeric_readings.size() >= _locations.size():
		return false
	
	# Require the reading to refer to the exact source location at this ordinal.
	if reading.location != _locations[_numeric_readings.size()]:
		return false
	_numeric_readings.append(reading)
	return true


## Ends a genuinely completed numeric pass without asserting room-type identity.
func finish_numeric_pass() -> bool:
	if not _location_pass_complete or _numeric_pass_complete or _analysis_complete \
			or _numeric_readings.size() != _locations.size():
		return false
	_numeric_pass_complete = true
	return true


## Reports whether Y recognition has visited every retained counter location.
func is_numeric_pass_complete() -> bool:
	return _numeric_pass_complete


## Returns the detached list of numeric-only readings in location scan order.
func get_numeric_readings() -> Array[ScreenshotHudNumericReading]:
	return _numeric_readings.duplicate()

#endregion


#region Observation Storage

## Stores one validated observation; never assigns a GameSettings maximum.
## [param result] is one fully classified candidate, including uncertain candidates.
func add_result(result: ScreenshotHudCounterResult) -> bool:
	if not _numeric_pass_complete or _analysis_complete or result == null \
			or result.state == ScreenshotHudCounterResult.State.NOT_ANALYZED:
		return false
	if _results.has(result) or _results.size() >= _numeric_readings.size():
		return false
	
	# Preserve the ordinal's exact slash and X/Y reading across the kind pass.
	var reading: ScreenshotHudNumericReading = _numeric_readings[_results.size()]
	var areas: Dictionary = result.get_source_rectangles()
	if not areas.has("separator") or areas["separator"] != reading.location.slash_rect \
			or result.current_count != reading.current_count \
			or result.maximum_count != reading.maximum_count:
		return false
	
	# Reject pixel regions outside the screenshot rather than silently clipping them.
	for area in result.get_source_rectangles().values():
		var rect: Rect2i = area
		if rect.position.x < 0 or rect.position.y < 0 \
				or rect.end.x > source_image_size.x or rect.end.y > source_image_size.y:
			return false
	
	# Publish only frozen observations; later analysis must add a new candidate.
	if not result.seal():
		return false
	_results.append(result)
	return true


## Marks a genuinely executed HUD analysis as complete, even if some values are unknown.
func finish_analysis() -> bool:
	if _analysis_complete or not _location_pass_complete or not _numeric_pass_complete \
			or _results.size() != _numeric_readings.size():
		return false
	_analysis_complete = true
	return true

#endregion


#region Queries

## Reports whether recognition actually finished rather than being merely prepared.
func is_complete() -> bool:
	return _analysis_complete


## Returns the collected candidates in insertion order without exposing the list.
func get_results() -> Array[ScreenshotHudCounterResult]:
	return _results.duplicate()


## Returns only unambiguous identified maxima; a duplicated kind is withheld.
## Missing kinds are not interpreted as zero, and X is never returned as Y.
func get_proposed_maxima() -> Dictionary:
	# Until recognition finishes, there are no safe proposals to report.
	if not _analysis_complete:
		return {}
	
	var kind_occurrences: Dictionary = {}
	var proposed: Dictionary = {}
	
	# Count every identified candidate, including ambiguous competitors for one kind.
	for result in _results:
		if result.secret_kind == RoomSecretType.Kind.NONE:
			continue
		var kind: RoomSecretType.Kind = result.secret_kind
		kind_occurrences[kind] = int(kind_occurrences.get(kind, 0)) + 1
	
	# Promote only a unique READABLE candidate with its independently parsed Y.
	for result in _results:
		if not result.has_proposed_maximum():
			continue
		if int(kind_occurrences.get(result.secret_kind, 0)) != 1:
			continue
		proposed[result.secret_kind] = result.get_proposed_maximum()
	return proposed

#endregion
