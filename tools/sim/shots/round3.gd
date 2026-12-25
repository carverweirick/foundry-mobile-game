extends RefCounted
## Round-3 checks: the To do and Goals tiles with badges, Team > Hire's
## two-line gain and payback text, and the applicant timer.
func step(tree: SceneTree, main: Node, frame: int):
	var prog = tree.root.get_node("Progression")
	var gd = tree.root.get_node("GameData")
	match frame:
		5:
			prog.tutorial_done = true
			if main.tutorial != null and is_instance_valid(main.tutorial):
				main.tutorial.finish()
		8: return "tiles_empty"
		10:
			gd.accept_contract_offer(gd.contract_offers.filter(func(o): return gd.offer_blocker(o) == "")[0])
			prog.simulate(3.0)
		300: return "tiles_badges"
		301: main.staff_overlay.toggle()
		320: return "team_hire"
		321:
			var scroll: ScrollContainer = main.staff_overlay._hire_scroll()
			scroll.scroll_vertical = 100000
		335: return "team_hire_bottom"
		336: return true
	return false
