extends Node
## Sound effects and ambience (staging M6). The WAVs are synthesized by
## tools/gen_sfx.py. play(name) is safe for an unknown name (does nothing).
## Every Button press clicks; gameplay calls play() for coin/reward/unlock/
## level_up/defect/ship. Nothing plays during offline catch-up or a bot run
## (GameData.is_catching_up). Volumes live in settings.cfg's "audio" section,
## beside ThemeManager's keys (both load-then-save, so neither clobbers).

const SOUNDS: Array[String] = ["click", "coin", "reward", "unlock", "level_up", "defect", "ship", "error"]
const SETTINGS_PATH := "user://settings.cfg"
const MAX_VOICES: int = 8
## The same sound no more often than this (a burst of sales is one coin).
const MIN_REPEAT_SECONDS: float = 0.08
const LEVELS: Array[float] = [0.0, 0.35, 0.7, 1.0]
const LEVEL_NAMES: Array[String] = ["Off", "Low", "Medium", "High"]

signal volume_changed()

## Indexes into LEVELS.
var sfx_level: int = 2
var ambience_level: int = 1

var _streams: Dictionary = {}
var _voices: Array[AudioStreamPlayer] = []
var _last_played: Dictionary = {}
var _ambience: AudioStreamPlayer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for sound in SOUNDS:
		var path := "res://assets/audio/%s.wav" % sound
		if ResourceLoader.exists(path):
			_streams[sound] = load(path)
	for i in MAX_VOICES:
		var voice := AudioStreamPlayer.new()
		add_child(voice)
		_voices.append(voice)
	_ambience = AudioStreamPlayer.new()
	add_child(_ambience)
	var loop_path := "res://assets/audio/ambience.wav"
	if ResourceLoader.exists(loop_path):
		# Looped by its import settings (edit/loop_mode=2, Forward).
		_ambience.stream = load(loop_path)
	_load_settings()
	get_tree().node_added.connect(_on_node_added)
	_apply_ambience.call_deferred()


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		(node as BaseButton).pressed.connect(play.bind("click"))


func play(sound_name: String) -> void:
	if sfx_level == 0 or _muted():
		return
	var stream: AudioStream = _streams.get(sound_name)
	if stream == null:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_last_played.get(sound_name, -10.0)) < MIN_REPEAT_SECONDS:
		return
	_last_played[sound_name] = now
	var voice := _free_voice()
	voice.stream = stream
	voice.volume_db = linear_to_db(LEVELS[sfx_level])
	voice.play()


func _free_voice() -> AudioStreamPlayer:
	for voice in _voices:
		if not voice.playing:
			return voice
	return _voices[0]


func _muted() -> bool:
	return GameData.is_catching_up or DisplayServer.get_name() == "headless"


func set_sfx_level(level: int) -> void:
	sfx_level = clampi(level, 0, LEVELS.size() - 1)
	_save_settings()
	volume_changed.emit()


func set_ambience_level(level: int) -> void:
	ambience_level = clampi(level, 0, LEVELS.size() - 1)
	_apply_ambience()
	_save_settings()
	volume_changed.emit()


func _apply_ambience() -> void:
	if _ambience.stream == null:
		return
	if ambience_level == 0 or DisplayServer.get_name() == "headless":
		_ambience.stop()
		return
	_ambience.volume_db = linear_to_db(LEVELS[ambience_level])
	if not _ambience.playing:
		_ambience.play()


## The OS pausing the app (phone backgrounded) shouldn't leave a hum going.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_ambience.stream_paused = true
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_ambience.stream_paused = false


func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		return
	sfx_level = clampi(int(config.get_value("audio", "sfx_level", sfx_level)), 0, LEVELS.size() - 1)
	ambience_level = clampi(int(config.get_value("audio", "ambience_level", ambience_level)), 0, LEVELS.size() - 1)


func _save_settings() -> void:
	var config := ConfigFile.new()
	config.load(SETTINGS_PATH)
	config.set_value("audio", "sfx_level", sfx_level)
	config.set_value("audio", "ambience_level", ambience_level)
	config.save(SETTINGS_PATH)
