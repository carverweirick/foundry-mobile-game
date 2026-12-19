class_name TravelerCard
extends ModalPanel
## A part's traveler card (design doc Sections 1 and 15): what it is, who it's
## for, where it is right now, and a vertical stepper of every station on its
## route - done, here, still to come. Opened from a part in the Station Detail
## Menu and by the tutorial. Refreshes itself while open.

const REFRESH_SECONDS: float = 0.5

var part: Part
var _where_label: Label
var _quality_label: Label
var _step_rows: Array = [] # [{icon: TextureRect, label: Label}] in PIPELINE_ORDER
var _elapsed: float = 0.0


static func open(target: Part, host: Node) -> TravelerCard:
	var card_panel := TravelerCard.new()
	card_panel.part = target
	host.add_child(card_panel)
	return card_panel


func _init() -> void:
	super("gold")
	close_on_backdrop = true


func _ready() -> void:
	super()
	_build()
	_refresh()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed >= REFRESH_SECONDS:
		_elapsed = 0.0
		_refresh()


func _build() -> void:
	var geometry := GameData.geometry_name_for_part(part)
	title("Part #%d - %s" % [part.part_id, geometry], UiKit.part_icon(geometry))
	var contract := GameData.get_contract(part.contract_id)
	var customer := contract.customer_name if contract != null else "No contract"
	var kind := "Trial (revert metal)" if part.is_trial else "Production"
	if part.learning_only:
		kind = "Learning part"
	text("%s - %s - %s" % [customer, GameData.alloy_name_for_part(part), kind], UiKit.FONT_SMALL, "text_dim")
	_where_label = text("", UiKit.FONT_BODY, "gold")
	_where_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_quality_label = text("", UiKit.FONT_SMALL, "text_dim")
	# Two columns of stations (first half, second half) so the whole route
	# fits on a phone screen without scrolling.
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 8)
	body.add_child(columns)
	var half := ceili(GameData.PIPELINE_ORDER.size() / 2.0)
	var column: VBoxContainer = null
	for i in GameData.PIPELINE_ORDER.size():
		if i % half == 0:
			column = VBoxContainer.new()
			column.add_theme_constant_override("separation", 0)
			column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			columns.add_child(column)
		var station_id: String = GameData.PIPELINE_ORDER[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var icon := TextureRect.new()
		icon.custom_minimum_size = Vector2(12, 12)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(icon)
		var name_label := UiKit.label("%d. %s" % [i + 1, station_display_name(station_id)], UiKit.FONT_SMALL, "text_dim")
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		name_label.clip_text = true
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		column.add_child(row)
		_step_rows.append({"icon": icon, "label": name_label})
	var row_buttons := buttons()
	var close_button := UiKit.button("Close")
	close_button.pressed.connect(close)
	row_buttons.add_child(close_button)


func _refresh() -> void:
	_where_label.text = where_text(part)
	if part.quality >= 0.0:
		_quality_label.text = "Quality %d%%" % roundi(part.quality)
	elif part.is_defective:
		_quality_label.text = "Defect: %s" % GameData.DEFECT_CATEGORY_LABEL[part.defect_category]
	else:
		_quality_label.text = "Quality is set when the metal is poured."
	var here := part.current_station_index
	var shipped := part.status == Part.Status.SHIPPED or not GameData.active_parts.has(part)
	for i in _step_rows.size():
		var row: Dictionary = _step_rows[i]
		var icon: TextureRect = row.icon
		var label: Label = row.label
		if shipped or i < here or (i == here and part.status == Part.Status.READY_TO_ROUTE):
			icon.texture = UiIcons.get_icon("st_check")
			UiKit.set_label_color(label, "good")
		elif i == here:
			icon.texture = UiIcons.get_icon("badge_running")
			UiKit.set_label_color(label, "gold")
		else:
			icon.texture = null
			UiKit.set_label_color(label, "text_dim")


static func station_display_name(station_id: String) -> String:
	if station_id.begins_with("printing"):
		return "Printing"
	var station: Station = GameData.station_by_id.get(station_id)
	return station.station_name if station != null else station_id.capitalize()


## One line on where a part physically is right now.
static func where_text(target: Part) -> String:
	if target.status == Part.Status.SHIPPED or not GameData.active_parts.has(target):
		return "Finished - it has left the shop."
	if GameData.nc_shelf.has(target) or GameData.nc_pickup.has(target):
		return "On the NC shelf, waiting on a decision."
	var next_id := GameData.next_station_id_for(target)
	var next_name := station_display_name(next_id) if next_id != "" else "Ship"
	for tech: Technician in GameData.technicians:
		if tech.carried_parts.has(target):
			return "%s is carrying it to %s." % [tech.technician_name, next_name]
	if GameData.held_parts.has(target):
		return "Waiting in Transfer to go to %s." % next_name
	var here_name := station_display_name(GameData.PIPELINE_ORDER[target.current_station_index])
	if target.status == Part.Status.READY_TO_ROUTE:
		return "Done at %s - next is %s." % [here_name, next_name]
	return "At %s." % here_name
