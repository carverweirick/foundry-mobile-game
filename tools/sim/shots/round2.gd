extends RefCounted
## Round-2 checks: fresh offers (New pill, hours), a merged unlock banner and
## its sheet, the Goals badge, Team hire gain text, then the overview's
## two-hour floor and recap come from overview.gd.
func step(tree: SceneTree, main: Node, frame: int):
	var prog = tree.root.get_node("Progression")
	var gd = tree.root.get_node("GameData")
	match frame:
		5:
			prog.tutorial_done = true
			if main.tutorial != null and is_instance_valid(main.tutorial):
				main.tutorial.finish()
		10:
			main.contracts_overlay.toggle()
		20:
			var offer = gd.contract_offers[0]
			main.contracts_overlay._selected_offer_id = offer.contract_id
			main.contracts_overlay._refresh_offer_detail()
		30: return "offers_new"
		31:
			main.contracts_overlay.close()
			for id in ["night_shift", "nc", "sales_rep"]:
				if prog.unlock_info(id).is_empty():
					continue
				prog.unlock(id)
		120: return "banner_merged"
		121:
			main.hud._show_unlocks_sheet(["night_shift", "nc", "sales_rep"])
		135: return "unlock_sheet"
		136:
			for c in main.get_children():
				if c is ModalPanel:
					c.close()
			# two claimable goals for the badge
			gd.accept_contract_offer(gd.contract_offers.filter(func(o): return gd.offer_blocker(o) == "")[0])
			prog.simulate(3.0)
		300: return "goals_badge"
		301:
			main.staff_overlay.toggle()
		320: return "team_gain"
		321: return true
	return false
