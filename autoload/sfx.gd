extends Node
## Sound effects and ambience (staging M6). play(name) is safe to call for a
## sound that doesn't exist yet - it does nothing.

var _streams: Dictionary = {}


func play(sound_name: String) -> void:
	var stream: AudioStream = _streams.get(sound_name)
	if stream == null:
		return
	var player := AudioStreamPlayer.new()
	player.stream = stream
	add_child(player)
	player.finished.connect(player.queue_free)
	player.play()
