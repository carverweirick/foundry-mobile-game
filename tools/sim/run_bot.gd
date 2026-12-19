extends SceneTree
## Headless playthrough bot launcher. Usage (from the project root):
##   godot --headless --script res://tools/sim/run_bot.gd -- style=tech1 minutes=90 seed=1
## Styles: solo, tech1, team, grow, idle, tutorial (plays the founder tutorial, then tech1). Prints one JSON line prefixed "BOT_RESULT ".
## Run it with a fresh HOME (tools/sim/bot.sh does) so it never loads a real
## save. bot.gd is loaded at runtime so its bare autoload names compile.

var bot: RefCounted = null
var _frames := 0


func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	bot = load("res://tools/sim/bot.gd").new()
	bot.setup(self, main, args)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 5:
		return false # main.gd's deferred save boot
	return bot.step_frame()
