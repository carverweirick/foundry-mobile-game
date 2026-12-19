extends RefCounted
## Factory > Growth with every upgrade visible, scrolled to Shop Upgrades.
func step(tree: SceneTree, main: Node, frame: int):
	var prog = tree.root.get_node("Progression")
	var gd = tree.root.get_node("GameData")
	match frame:
		5:
			prog.tutorial_done = true
			prog.unlock_all()
			gd.debug_add_currency(6000)
		10:
			prog.buy_upgrade("carts")
			main.factory_overlay.toggle()
			(main.factory_overlay.panel.get_node("TabContainer") as TabContainer).current_tab = 1
		20:
			var scroll: ScrollContainer = main.factory_overlay.growth_content.get_parent()
			scroll.scroll_vertical = 100000
		30: return "growth"
		31: return true
