class_name ScreenshotRoomPropertyPreviewPainter
extends RefCounted


# Renders direction indicators from observations without altering image data.
const CONNECTION_COLOR: Color = Color(0.35, 1.0, 0.82, 0.97)
const BARRICADE_COLOR: Color = Color(0.96, 0.35, 0.92, 0.97)
const UNCERTAIN_COLOR: Color = Color(1.0, 0.80, 0.33, 1.0)


#region Drawing

## Draws evaluated observations only. Unmeasured and absent properties stay hidden.
## rect_for_cell must return a preview-local Rect2 or an empty rect if unavailable.
static func draw_properties(
	canvas: CanvasItem, properties: ScreenshotRoomPropertyGrid,
	rect_for_cell: Callable
) -> void:
	if properties == null or not rect_for_cell.is_valid():
		return

	for connection in properties.get_connections():
		if connection.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED \
				or connection.state == ScreenshotRoomPropertyResult.State.ABSENT:
			continue
		var first: Rect2 = rect_for_cell.call(connection.cell_a)
		var second: Rect2 = rect_for_cell.call(connection.cell_b)
		if not first.has_area() or not second.has_area():
			continue
		var center: Vector2 = (first.get_center() + second.get_center()) * 0.5
		if connection.state == ScreenshotRoomPropertyResult.State.UNCERTAIN:
			canvas.draw_circle(center, maxf(2.0, first.size.x * 0.07), UNCERTAIN_COLOR)
			continue
		var axis: Vector2 = (second.get_center() - first.get_center()).normalized()
		var half_length: float = minf(first.size.x, first.size.y) * 0.17
		canvas.draw_line(
			center - axis * half_length, center + axis * half_length,
			CONNECTION_COLOR, 3.0, true
		)

	for cell in properties.get_cell_grid().get_cells():
		if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
			continue
		var rect: Rect2 = rect_for_cell.call(cell.map_cell)
		if not rect.has_area():
			continue
		for direction in ScreenshotRoomPropertyGrid.CARDINAL_DIRECTIONS:
			var barricade: ScreenshotRoomPropertyResult = properties.get_barricade(cell.map_cell, direction)
			if barricade == null or barricade.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED \
					or barricade.state == ScreenshotRoomPropertyResult.State.ABSENT:
				continue
			var inset: float = minf(rect.size.x, rect.size.y) * 0.15
			var start: Vector2
			var stop: Vector2
			match direction:
				ScreenshotRoomPropertyGrid.Direction.UP:
					start = rect.position + Vector2(inset, inset)
					stop = Vector2(rect.end.x - inset, rect.position.y + inset)
				ScreenshotRoomPropertyGrid.Direction.DOWN:
					start = Vector2(rect.position.x + inset, rect.end.y - inset)
					stop = rect.end - Vector2(inset, inset)
				ScreenshotRoomPropertyGrid.Direction.LEFT:
					start = rect.position + Vector2(inset, inset)
					stop = Vector2(rect.position.x + inset, rect.end.y - inset)
				ScreenshotRoomPropertyGrid.Direction.RIGHT:
					start = Vector2(rect.end.x - inset, rect.position.y + inset)
					stop = rect.end - Vector2(inset, inset)
			var color: Color = BARRICADE_COLOR
			if barricade.state == ScreenshotRoomPropertyResult.State.UNCERTAIN:
				color = UNCERTAIN_COLOR
				# A shorter mark indicates uncertainty rather than a full barricade.
				var midpoint: Vector2 = (start + stop) * 0.5
				start = start.lerp(midpoint, 0.65)
				stop = stop.lerp(midpoint, 0.65)
			canvas.draw_line(start, stop, color, 3.0, true)

#endregion
