extends RefCounted
## The tutorial's hire step with Team open: the outlined Hire button should be
## a floor Technician's, at the top of the list.
func step(tree: SceneTree, main: Node, frame: int):
	var prog = tree.root.get_node("Progression")
	match frame:
		5:
			for i in Tutorial.STEPS.size():
				if Tutorial.STEPS[i].id == "hire":
					prog.tutorial_step = i
			if main.tutorial._modal != null:
				main.tutorial._modal.close()
				main.tutorial._modal = null
		10: return "hire_coach"
		11: main.staff_overlay.toggle()
		40: return "hire_team_open"
		41: return true
