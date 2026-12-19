class_name ModalPanel
extends CanvasLayer
## A centered card over a dimmed backdrop, built in code - the shared chrome
## for the returning-player recap, unlock notices, goal rewards and the
## founder's dialogue. Add content to `body`; call close() to dismiss (frees
## itself). Sits above the HUD (layer 2) and the menus (layer 3).

signal closed()

const MAX_WIDTH: float = 340.0
const MARGIN: float = 12.0

var backdrop: ColorRect
var card: PanelContainer
var body: VBoxContainer
var scroll: ScrollContainer
## Tapping the dimmed area closes it when true.
var close_on_backdrop: bool = false


func _init(border_key: String = "gold") -> void:
	layer = 6
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	backdrop = ColorRect.new()
	backdrop.color = Color(0, 0, 0, 0.6)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.gui_input.connect(_on_backdrop_input)
	root.add_child(backdrop)
	card = UiKit.card(border_key)
	root.add_child(card)
	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	card.add_child(scroll)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 2)
	scroll.add_child(body)
	ThemeManager.apply_theme_to(card)


func _ready() -> void:
	get_viewport().size_changed.connect(_layout)
	# Wrapped text only knows its height once laid out at the final width,
	# so re-fit whenever the body's minimum changes (no loop: the card's own
	# size never changes the body's width after the first pass).
	body.minimum_size_changed.connect(relayout)
	_layout.call_deferred()
	TouchScroll.watch(card)


## Centers the card, as wide as MAX_WIDTH allows and as tall as its content
## (scrolling past the screen height).
func _layout() -> void:
	if not is_inside_tree():
		return
	var view := get_viewport().get_visible_rect().size
	var width := minf(MAX_WIDTH, view.x - MARGIN * 2.0)
	body.custom_minimum_size.x = width - 16.0
	var content_h := body.get_combined_minimum_size().y + 16.0
	var height := minf(content_h, view.y - MARGIN * 2.0)
	if content_h > height:
		# Scrolling: keep the text clear of the scroll bar.
		body.custom_minimum_size.x = width - 30.0
	scroll.custom_minimum_size = Vector2(width - 16.0, height - 16.0)
	card.reset_size()
	card.size = Vector2(width, height)
	card.position = ((view - card.size) * 0.5).round()


## Call after changing `body`'s content so the card resizes.
func relayout() -> void:
	_layout.call_deferred()


func title(text: String, icon_name: String = "") -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	body.add_child(row)
	if icon_name != "":
		var i := UiKit.icon(icon_name, 24)
		i.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(i)
	var l := UiKit.label(text, UiKit.FONT_TITLE, "gold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	return l


func text(value: String, size: int = UiKit.FONT_BODY, color_key: String = "text") -> Label:
	var l := UiKit.label(value, size, color_key)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(l)
	return l


## A "label .......... value" line.
func stat(caption: String, value: String, color_key: String = "text", icon_name: String = "") -> Label:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 18.0
	row.add_theme_constant_override("separation", 4)
	body.add_child(row)
	if icon_name != "":
		row.add_child(UiKit.icon(icon_name))
	var c := UiKit.label(caption, UiKit.FONT_BODY, "text_dim")
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.clip_text = true
	row.add_child(c)
	var v := UiKit.label(value, UiKit.FONT_BODY, color_key)
	row.add_child(v)
	return v


## Two columns of short "icon caption value" cells - fits twice the stats
## of stat() in the same height.
func stat_grid() -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 0)
	body.add_child(grid)
	return grid


func grid_stat(grid: GridContainer, caption: String, value: String, color_key: String = "text", icon_name: String = "") -> Label:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2((body.custom_minimum_size.x - 10.0) / 2.0 if body.custom_minimum_size.x > 0 else 150.0, 18.0)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 3)
	grid.add_child(row)
	if icon_name != "":
		row.add_child(UiKit.icon(icon_name))
	var c := UiKit.label(caption, UiKit.FONT_SMALL, "text_dim")
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.clip_text = true
	row.add_child(c)
	var v := UiKit.label(value, UiKit.FONT_BODY, color_key)
	row.add_child(v)
	return v


func buttons() -> HFlowContainer:
	var row := HFlowContainer.new()
	row.alignment = FlowContainer.ALIGNMENT_END
	row.add_theme_constant_override("h_separation", 4)
	body.add_child(row)
	return row


func close() -> void:
	closed.emit()
	queue_free()


func _on_backdrop_input(event: InputEvent) -> void:
	if close_on_backdrop and event is InputEventMouseButton and event.pressed:
		close()
