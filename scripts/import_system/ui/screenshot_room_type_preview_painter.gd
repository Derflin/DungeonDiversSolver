class_name ScreenshotRoomTypePreviewPainter
extends RefCounted


# A small, static preview marker does not modify the source image or create map nodes.
const MARKER_BACKDROP: Color = Color(0.08, 0.11, 0.14, 0.84)
const UNRESOLVED_GLYPH_COLOR: Color = Color(1.0, 0.78, 0.30, 0.90)


#region Drawing

## Draws accepted resource icons or an unobtrusive unresolved-secret indicator.
## [param canvas] is the existing screenshot or reconstructed-map overlay.
## [param types] is the attempt-scoped room-type result grid.
## [param cell_rect_for_type] projects a map coordinate into a visible drawing rectangle.
static func draw_types(
	canvas: CanvasItem, types: ScreenshotRoomTypeGrid,
	cell_rect_for_type: Callable
) -> void:
	if canvas == null or types == null or not cell_rect_for_type.is_valid():
		return
	
	# Draw only inspected visual decisions; ordinary rooms retain their floor color.
	for result: ScreenshotRoomTypeResult in types.get_results():
		var rect: Rect2 = cell_rect_for_type.call(result.map_cell)
		if not rect.has_area() or rect.size.x < 12.0 or rect.size.y < 12.0:
			continue
		var texture: Texture2D = _get_type_icon(result)
		if texture != null:
			var icon_side: float = minf(rect.size.x, rect.size.y) * 0.48
			var icon_rect: Rect2 = Rect2(
				rect.position + Vector2(rect.size.x - icon_side - 1.0, 1.0),
				Vector2.ONE * icon_side
			)
			canvas.draw_rect(icon_rect.grow(0.5), MARKER_BACKDROP, true)
			canvas.draw_texture_rect(texture, icon_rect, false)
		elif result.state == ScreenshotRoomTypeResult.State.UNCERTAIN \
				and str(result.evidence.get("secret_glyph_state", "")) == "LIKELY":
			# An unresolved secret glyph is not shown as a specific resource icon.
			var center: Vector2 = rect.position + Vector2(rect.size.x * 0.79, rect.size.y * 0.21)
			var radius: float = minf(rect.size.x, rect.size.y) * 0.085
			canvas.draw_circle(center, maxf(1.5, radius), UNRESOLVED_GLYPH_COLOR)

#endregion


#region Resource Lookup

## Resolves the selected type through the shared catalog without storing a second map.
## [param result] contains the accepted special or secret kind.
static func _get_type_icon(result: ScreenshotRoomTypeResult) -> Texture2D:
	if result.state == ScreenshotRoomTypeResult.State.SPECIAL:
		var special_catalog: RoomSpecialCatalog = GameData.room_special_types
		if special_catalog == null:
			return null
		var special: RoomSpecialType = special_catalog.get_type(result.special_kind)
		return special.get_static_texture(true) if special != null else null
	if result.state == ScreenshotRoomTypeResult.State.SECRET:
		var secret_catalog: RoomSecretCatalog = GameData.room_secret_types
		if secret_catalog == null:
			return null
		var secret: RoomSecretType = secret_catalog.get_type(result.secret_kind)
		return secret.get_static_texture(true) if secret != null else null
	return null

#endregion
