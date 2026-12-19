extends RefCounted
## Fresh game through the tutorial's first screens: intro, coach on
## Contracts, the printer step, the founder dialogue, the Traveler Card.
func _press(main: Node) -> void:
	var modal = main.tutorial._modal
	for node in modal.find_children("*", "Button", true, false):
		if node.text != "Skip tutorial":
			node.pressed.emit()
			return

func step(tree: SceneTree, main: Node, frame: int):
	var gd = tree.root.get_node("GameData")
	match frame:
		20: return "t1_intro"
		21: _press(main)
		30: return "t2_contracts"
		31:
			main.contracts_overlay.toggle()
		40: return "t3_offers"
		41:
			gd.accept_contract_offer(gd.contract_offers.filter(func(o): return gd.offer_blocker(o) == "")[0])
		50: return "t4_trial"
		51:
			gd.queue_print_order(gd.get_active_contracts()[0], 0, true)
			main.contracts_overlay.close()
		70: return "t5_printer"
		71: main._focus_station(gd.station_by_id["printing_1"], true)
		80: return "t6_start"
		81:
			gd.station_by_id["printing_1"].queue_new_part()
			main.station_detail_menu.close()
			gd.debug_skip_ahead(120.0)
		90:
			gd.station_by_id["printing_1"].collect_ready_part()
			var part = gd.held_parts[0]
			gd.release_held_part(part)
			gd.station_by_id["clean"].receive_part(part)
		100: return "t7_founder"
		101: _press(main)
		110: return "t8_card"
		111:
			for c in main.get_children():
				if c is TravelerCard:
					c.close()
		120: return "t9_watch"
		121: return true
