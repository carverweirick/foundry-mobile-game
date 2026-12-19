extends SceneTree
## Screenshot helper: boots main.tscn, optionally runs a setup script's
## setup(main) and step(frame) hooks, saves PNGs. Args after --:
##   out=/path/prefix  setup=res://path/to/setup.gd  frames=60
var main: Node
var frames := 0
var total := 60
var out := "/tmp/shot"
var setup: Object = null

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	total = int(args.get("frames", "60"))
	out = args.get("out", out)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	if args.has("setup"):
		setup = load(args.setup).new()

func _process(_d: float) -> bool:
	frames += 1
	if setup != null and setup.has_method("step"):
		var r = setup.step(self, main, frames)
		if r is String and r != "":
			root.get_texture().get_image().save_png(out + "_" + r + ".png")
		if r is bool and r:
			return true
		return false
	if frames == total:
		root.get_texture().get_image().save_png(out + ".png")
		return true
	return false
