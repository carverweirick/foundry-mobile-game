extends RefCounted
## Fresh game: accept an offer and queue a trial, open Goals, screenshot.
func step(tree: SceneTree, main: Node, frame: int):
	var gd = tree.root.get_node("GameData")
	if frame == 8:
		gd.accept_contract_offer(gd.contract_offers.filter(func(o): return gd.offer_blocker(o) == "")[0])
		var c = gd.get_active_contracts()[0]
		gd.queue_print_order(c, 0, true)
		tree.root.get_node("Progression").simulate(3.0)
	if frame == 12:
		return "fresh"
	if frame == 14:
		main.goals_overlay.toggle()
	if frame == 30:
		return "goals"
	if frame == 31:
		return true
