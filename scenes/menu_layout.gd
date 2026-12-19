class_name MenuLayout

## Keeps menu scroll lists from jumping while the player is trying to tap
## (user report, 2026-10-03: "when text is updating and it wraps around to
## create a new line the menu's scroll will jump up and down causing the
## user to miss tap inputs"). Two separate causes, two tools - see CLAUDE.md
## UI rule 5:
##
## 1. watch(): a polled text change (a countdown, a status line) re-wraps a
##    Label onto one more or one fewer line, or a button's longer text makes
##    an HFlowContainer wrap differently, and every row below moves. Watched
##    controls may GROW but never SHRINK while they exist, so nothing can
##    oscillate under the player's finger. Applied to every autowrapping
##    Label and every FlowContainer inside a ScrollContainer, now and when
##    added later - menus get it without remembering to.
##
## 2. remove_and_free() / clear(): queue_free() doesn't take a node out of
##    its parent until the end of the frame, so a list rebuilt by
##    "queue_free the old rows, add new rows" holds BOTH for one frame - the
##    list's height spikes, then drops. Always detach first.


const MIN_WIDTH_TO_RATCHET: float = 40.0


static func watch(root: Control) -> void:
	_apply_recursive(root)
	var tree := root.get_tree()
	var on_added := func(node: Node):
		if is_instance_valid(root) and root.is_ancestor_of(node):
			_apply(node)
	tree.node_added.connect(on_added)
	# A freed root (a closed popup) must not leave its watcher behind - the
	# lambda's capture would be dead and error on every node added.
	root.tree_exiting.connect(func():
		if tree.node_added.is_connected(on_added):
			tree.node_added.disconnect(on_added), CONNECT_ONE_SHOT)


static func remove_and_free(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)
	node.queue_free()


static func clear(list: Node) -> void:
	for child in list.get_children():
		remove_and_free(child)


static func _apply_recursive(node: Node) -> void:
	_apply(node)
	for child in node.get_children():
		_apply_recursive(child)


static func _apply(node: Node) -> void:
	var grows_with_text: bool = (node is Label and node.autowrap_mode != TextServer.AUTOWRAP_OFF) or node is FlowContainer
	if not grows_with_text or node.has_meta("_menu_layout_floor") or not _inside_scroll(node):
		return
	var control: Control = node
	# The floor this control was built with (UI rule 3), restored by reset().
	control.set_meta("_menu_layout_floor", control.custom_minimum_size.y)
	control.set_meta("_menu_layout_width", -1.0)
	# A WIDTH change is a legitimate re-layout (first layout pass, a panel
	# resize) - drop back to the built-in floor and let it settle. Only a
	# height change at an unchanged width is the jump this guards against.
	# (Ratcheting during the first layout pass, when a FlowContainer is
	# briefly ~40px wide and every button wraps onto its own line, once
	# locked a 116px gap into the Contracts menu.)
	control.resized.connect(func():
		if absf(control.size.x - float(control.get_meta("_menu_layout_width"))) > 0.5:
			control.set_meta("_menu_layout_width", control.size.x)
			control.custom_minimum_size.y = control.get_meta("_menu_layout_floor"))
	control.minimum_size_changed.connect(func():
		if not control.is_visible_in_tree() or control.size.x < MIN_WIDTH_TO_RATCHET:
			return
		if absf(control.size.x - float(control.get_meta("_menu_layout_width"))) > 0.5:
			return
		var needed := _natural_height(control)
		if needed > control.custom_minimum_size.y:
			control.custom_minimum_size.y = needed)


## The height this control needs at its CURRENT width. A FlowContainer's own
## minimum height is a cache from its last sort, which can still describe an
## older, narrower layout (every button on its own line) when this runs -
## ratcheting to that locked a ~100px gap under each Admin button row (user
## report, 2026-10-18). So a flow's lines are counted fresh here, the same
## way FlowContainer wraps them. Labels reshape at their current width on
## demand, so their own minimum is already fresh.
static func _natural_height(control: Control) -> float:
	if control is FlowContainer and not (control as FlowContainer).vertical:
		return _flow_height(control)
	return control.get_minimum_size().y


## Integer math on purpose: FlowContainer lays lines out in whole pixels
## (truncated child sizes), so this matches its own cached height exactly.
static func _flow_height(flow: FlowContainer) -> float:
	var h_sep := flow.get_theme_constant("h_separation")
	var v_sep := flow.get_theme_constant("v_separation")
	var width := int(flow.size.x)
	var x := 0
	var y := 0
	var line_height := 0
	var in_line := 0
	for child in flow.get_children():
		var c := child as Control
		if c == null or not c.visible or c.top_level:
			continue
		var child_size := Vector2i(c.get_combined_minimum_size())
		if in_line > 0:
			x += h_sep
			if x + child_size.x > width:
				y += line_height + v_sep
				x = 0
				line_height = 0
				in_line = 0
		line_height = maxi(line_height, child_size.y)
		x += child_size.x
		in_line += 1
	return float(y + line_height)


## Drops every ratcheted floor under root back to its built-in value -
## OverlayBase calls this when a menu opens, so heights only ever stay
## locked for the time the player is looking at the menu.
static func reset(root: Node) -> void:
	for child in root.get_children():
		if child.has_meta("_menu_layout_floor"):
			child.custom_minimum_size.y = child.get_meta("_menu_layout_floor")
		reset(child)


static func _inside_scroll(node: Node) -> bool:
	var parent := node.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			return true
		parent = parent.get_parent()
	return false
