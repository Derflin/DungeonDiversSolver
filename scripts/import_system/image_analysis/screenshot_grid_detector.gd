class_name ScreenshotGridDetector
extends Node


#region Grid Analysis

## Creates an image-space analysis result without modifying the source screenshot.
func analyze(image: Image) -> ScreenshotGridResult:
	var result := ScreenshotGridResult.new()
	
	# Record the image dimensions used by all subsequent grid measurements.
	if image == null or image.is_empty():
		result.status_message = "No screenshot image is available for grid analysis."
		return result
	
	result.source_size = image.get_size()
	
	# Yield once so the existing progress display can update before analysis completes.
	await get_tree().process_frame
	
	# Grid geometry and playable boundaries will be populated in later stages.
	result.status_message = "Grid diagnostics initialized; no grid has been detected yet."
	return result

#endregion
