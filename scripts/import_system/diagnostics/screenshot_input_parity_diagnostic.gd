class_name ScreenshotInputParityDiagnostic
extends RefCounted


# Temporary, opt-in diagnostics for comparing clipboard and file-based screenshot input.
# The encoded input and prepared source image are stored without modifying either.
const EXPORT_DIRECTORY: String = "user://import_diagnostics/input_parity/"


## Exports the encoded [param buffer] received from ScreenshotImageInput, along
## with the input [param file_name] and owning [param session_id] / [param attempt_id].
## The buffer is copied verbatim; this method does not decode or alter the image.
static func export_encoded_input(
	buffer: PackedByteArray, file_name: String, session_id: int, attempt_id: int
) -> void:
	if not _ensure_directory():
		return
	
	var prefix: String = _prefix(session_id, attempt_id)
	var bytes_path: String = EXPORT_DIRECTORY + prefix + "_input_buffer.bin"
	var buffer_file: FileAccess = FileAccess.open(bytes_path, FileAccess.WRITE)
	if buffer_file == null:
		push_warning("Could not open screenshot input parity buffer export: " + bytes_path)
		return
	buffer_file.store_buffer(buffer)
	buffer_file.close()
	
	var header: String = ""
	for index in range(mini(16, buffer.size())):
		header += "%02X" % int(buffer[index])
	
	var metadata: String = "stage=input_buffer\n"
	metadata += "file_name=" + file_name + "\n"
	metadata += "session_id=" + str(session_id) + "\n"
	metadata += "attempt_id=" + str(attempt_id) + "\n"
	metadata += "buffer_length=" + str(buffer.size()) + "\n"
	metadata += "first_16_bytes_hex=" + header + "\n"
	_write_metadata(EXPORT_DIRECTORY + prefix + "_input_metadata.txt", metadata)


## Exports the decoded [param image] emitted by ScreenshotImporter before grid
## analysis. [param file_name], [param session_id], and [param attempt_id]
## associate it with the original input buffer from the same import attempt.
## Source pixels and image metadata are recorded without resizing the image.
static func export_prepared_image(
	image: Image, file_name: String, session_id: int, attempt_id: int
) -> void:
	if image == null or image.is_empty() or not _ensure_directory():
		return
	
	var prefix: String = _prefix(session_id, attempt_id)
	var png_path: String = EXPORT_DIRECTORY + prefix + "_prepared_source.png"
	var export_error: Error = image.save_png(png_path)
	if export_error != OK:
		push_warning("Could not export prepared screenshot image: " + png_path)
		return
	
	var metadata: String = "stage=prepared_source_image\n"
	metadata += "file_name=" + file_name + "\n"
	metadata += "session_id=" + str(session_id) + "\n"
	metadata += "attempt_id=" + str(attempt_id) + "\n"
	metadata += "width=" + str(image.get_width()) + "\n"
	metadata += "height=" + str(image.get_height()) + "\n"
	metadata += "format_enum=" + str(image.get_format()) + "\n"
	metadata += "has_mipmaps=" + str(image.has_mipmaps()) + "\n"
	metadata += "raw_pixel_buffer_length=" + str(image.get_data().size()) + "\n"
	_write_metadata(EXPORT_DIRECTORY + prefix + "_prepared_metadata.txt", metadata)


## Creates a stable prefix shared by both exports from the same import attempt.
static func _prefix(session_id: int, attempt_id: int) -> String:
	return "session_%d_attempt_%d" % [session_id, attempt_id]


## Ensures that the private user-data diagnostic directory is writable.
static func _ensure_directory() -> bool:
	var absolute_path: String = ProjectSettings.globalize_path(EXPORT_DIRECTORY)
	var error: Error = DirAccess.make_dir_recursive_absolute(absolute_path)
	if error != OK:
		push_warning("Cannot create screenshot input parity directory: " + absolute_path)
		return false
	return true


## Writes a short text report without affecting the owning screenshot attempt.
static func _write_metadata(path: String, contents: String) -> void:
	var output_file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if output_file == null:
		push_warning("Cannot write screenshot input parity metadata: " + path)
		return
	output_file.store_string(contents)
	output_file.close()
