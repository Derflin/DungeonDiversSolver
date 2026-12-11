class_name SecretPlacementTypeDistance
extends SecretPlacementType


## Existing room types used to calculate distances for candidate placements.
@export var related_room_types: Array[RoomType] = []

## Includes existing rooms of the type currently being evaluated by the solver.
@export var include_current_room_type: bool = false


## Sets the default aggregation used for distance-based placement weights.
func _init() -> void:
	count_type = CountType.MAX
