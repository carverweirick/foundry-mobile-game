extends RefCounted
## A tour of the main screens after two hours of bot play (style "grow"):
## the floor at default and zoomed-out, Contracts, Staff, Factory > Growth,
## Goals, Settings, then the away-time recap after a back-dated save.
var bot: RefCounted
var _t := 0 # frame the tour started

func step(tree: SceneTree, main: Node, frame: int):
	var gd = tree.root.get_node("GameData")
	if frame == 5:
		bot = load("res://tools/sim/bot.gd").new()
		bot.setup(tree, main, {"style": "grow", "minutes": "9999", "seed": "3"})
	if frame >= 6 and _t == 0:
		bot.step_frame()
		if bot.elapsed >= 120.0 * 60.0:
			gd.debug_sim_speed = 1.0 # the bot pauses the clock; show it running
			_t = frame + 600 # let unlock banners clear and sprites settle
		return false
	if _t == 0 or frame < _t:
		return false
	var f := frame - _t
	match f:
		0: return "1_floor"
		1:
			main.camera.zoom = Vector2(0.5, 0.5)
			main._apply_sprite_zoom_scale()
		12: return "2_floor_zoomed_out"
		13:
			main.camera.zoom = Vector2(1, 1)
			main._apply_sprite_zoom_scale()
			main.contracts_overlay.toggle()
		30: return "3_contracts"
		31:
			main.contracts_overlay.close()
			main.staff_overlay.toggle()
		48: return "4_staff"
		49:
			main.staff_overlay.close()
			main.factory_overlay.toggle()
			(main.factory_overlay.panel.get_node("TabContainer") as TabContainer).current_tab = 1
		60:
			var scroll: ScrollContainer = main.factory_overlay.growth_content.get_parent()
			scroll.scroll_vertical = 100000
		70: return "5_shop_upgrades"
		71:
			main.factory_overlay.close()
			main.goals_overlay.toggle()
		88: return "6_goals"
		89:
			main.goals_overlay.close()
			main.settings_overlay.toggle()
		106: return "7_settings"
		107:
			main.settings_overlay.close()
			var sm = tree.root.get_node("SaveManager")
			sm.save_game()
			sm.read_save_file()
			sm._pending_save["saved_at_unix"] = Time.get_unix_time_from_system() - 3.0 * 3600.0
			if not sm.catchup_started.is_connected(main._on_catchup_started):
				sm.catchup_started.connect(main._on_catchup_started, CONNECT_ONE_SHOT)
			sm.run_offline_catchup()
		108: return "8a_recap_catching_up"
		240: return "8b_recap"
		241: return true
	return false
