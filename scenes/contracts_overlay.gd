extends OverlayBase
class_name ContractsOverlay

## Contracts (rail tile "Contracts"): both halves of a contract's life, in
## the "Operator Console" style of the user's mockup (assets/inspo/UI/
## contract_UI.png) built from UiKit widgets.
##
## Offers tab - a compact card per rolled-but-unaccepted offer (part-family
## icon, customer, tier pill, payout, time, familiarity meter, risk pill).
## Tapping a card expands a detail card directly beneath it (accordion; one
## open at a time): each line item's part type, quantity, familiarity, alloy
## and per-part payment, the payment split, and Accept. A tap is a press and
## release that moves less than ROW_TAP_MOVE_THRESHOLD - a drag scrolls.
##
## Offers above the shop's Reputation are listed last, dimmed, with the
## Reputation they need instead of a risk pill; Accept says why it can't
## when they're locked or every contract slot is taken
## (GameData.offer_blocker()). Each card says roughly how many trials stand
## between it and production (GameData.trials_to_production()).
##
## Active tab - pinned above the list so they never scroll away: the Queue
## amount (x1/x5/x10/MAX, AdVenture Capitalist style) and Extra parts
## (Off/On - production may be queued past what the order needs, as spares
## for defects) toggles, then Trial metal (Revert/Virgin) beside the revert
## in stock. Scrolling: reputation, then a card per active contract: an On
## track / Behind / Overdue pill, progress bar, its Engineer (tap to cycle),
## and per line item a familiarity meter, where its parts are (on the floor,
## in NC, queued, extras), trials still needed, and Trial / Production queue
## buttons (Production locked below the 60% gate; free while the customer's
## material advance covers it).
##
## Sales tab - the transaction log (GameData.sales_log): one line per good
## part sold and per on-time bonus, newest first, with last-hour and
## all-time totals. A new sale is added at the top; if the player has
## scrolled down, the scroll moves with it so the rows under their finger
## stay put.
##
## Every tab keeps persistent cards updated in place on the 0.25s poll -
## rebuilding would make the list jump (CLAUDE.md UI rule 5).

const REFRESH_INTERVAL: float = 0.25
const QUEUE_AMOUNTS: Array[int] = [1, 5, 10, 0]   # 0 = MAX
const QUEUE_MAX_WANTED: int = 9999
## Press-to-release movement under this is a tap; more is a scroll drag.
const ROW_TAP_MOVE_THRESHOLD: float = 24.0
const TAB_OFFERS := 0
const TAB_ACTIVE := 1
const TAB_SALES := 2
## Sales log columns (px).
const SALE_COL_PAID: float = 40.0
const SALE_COL_WHEN: float = 34.0

@onready var tabs: TabContainer = $Panel/TabContainer
@onready var contracts_list: VBoxContainer = %ContractsList
## Above the Active tab's scroll list, so it never scrolls away.
@onready var active_header: VBoxContainer = %ActiveHeader
@onready var offers_root: VBoxContainer = %OffersRoot

var _refresh_elapsed: float = 0.0


func _on_ready() -> void:
	GameData.contract_updated.connect(func(_c): _on_data_changed())
	GameData.contract_offers_changed.connect(func(): _on_data_changed())
	GameData.sale_recorded.connect(_on_sale_recorded)
	_build_offers_header()
	_build_offer_detail()
	_build_active_header()
	_build_sales_tab()


func _process(delta: float) -> void:
	if not panel.visible:
		return
	_refresh_elapsed += delta
	if _refresh_elapsed < REFRESH_INTERVAL or _click_in_progress():
		return
	_refresh_elapsed = 0.0
	_refresh()


func _on_open() -> void:
	_refresh_elapsed = 0.0
	_rebuild_sales()
	_refresh()


func _on_data_changed() -> void:
	if panel.visible and not _click_in_progress():
		_refresh()


func _refresh() -> void:
	_refresh_offers_tab()
	_refresh_contracts_tab()
	_refresh_sales()
	tabs.set_tab_title(TAB_OFFERS, "Offers (%d)" % GameData.contract_offers.size())
	tabs.set_tab_title(TAB_ACTIVE, "Active (%d/%d)" % [GameData.get_active_contracts().size(), GameData.max_active_contracts()])


# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------

## "2h 00m" from an hour up ("120:00" read as a clock time), "45:30" below.
func _format_time(seconds: float) -> String:
	var total := int(seconds)
	if total >= 3600:
		return "%dh %02dm" % [total / 3600, (total % 3600) / 60]
	return "%d:%02d" % [total / 60, total % 60]


func _tier_pill_text(contract: Contract) -> String:
	return "T%d" % int(contract.tier) # ContractTier is 1-based


## Familiarity colors: green once production unlocks, gold from halfway
## there, red below.
func _familiarity_color(percent: float) -> String:
	if percent >= GameData.PRODUCTION_FAMILIARITY_PERCENT:
		return "good"
	if percent >= GameData.PRODUCTION_FAMILIARITY_PERCENT * 0.5:
		return "gold"
	return "bad"


func _offer_familiarity_percent(offer: Contract) -> float:
	if offer.line_items.is_empty():
		return 0.0
	var total := 0.0
	for li in offer.line_items:
		total += GameData.geometry_familiarity_percent(li.geometry_name)
	return total / offer.line_items.size()


## Risk comes from the WEAKEST line item, so one hard part can't hide behind
## easy ones on the same order. A weakest part the shop has never made reads
## "New" (neutral grey), not red "High": every first offer is new, and the
## coach calls new work the right start (review-1 #2). A never-made part
## that an experienced crew already lifts to Med keeps Med. Derived from
## current familiarity only - no timers or cached state - so it can't flip
## back on a later refresh.
func _offer_risk(offer: Contract) -> Array:
	var weakest := 100.0
	var weakest_is_new := false
	for li in offer.line_items:
		var pct := GameData.geometry_familiarity_percent(li.geometry_name)
		if pct < weakest:
			weakest = pct
			weakest_is_new = GameData.shop_familiarity_stars(li.geometry_name) <= 0.0
	if weakest_is_new and weakest < GameData.PRODUCTION_FAMILIARITY_PERCENT * 0.5:
		return ["New", "text_dim"]
	if weakest >= GameData.PRODUCTION_FAMILIARITY_PERCENT:
		return ["Low", "good"]
	if weakest >= GameData.PRODUCTION_FAMILIARITY_PERCENT * 0.5:
		return ["Med", "warn"]
	return ["High", "bad"]


## Trials still needed across the contract's distinct geometries.
func _trials_needed(contract: Contract) -> int:
	var seen: Dictionary = {}
	var total := 0
	for li in contract.line_items:
		if seen.has(li.geometry_name):
			continue
		seen[li.geometry_name] = true
		total += GameData.trials_to_production(li.geometry_name, contract)
	return total


func _trials_text(trials: int) -> String:
	if trials <= 0:
		return "Ready for production"
	return "About %d trial%s to production" % [trials, "" if trials == 1 else "s"]


func _offer_icon(offer: Contract) -> String:
	return UiKit.part_icon(offer.line_items[0].geometry_name) if not offer.line_items.is_empty() else "contracts"


# ---------------------------------------------------------------------------
# Offers tab
# ---------------------------------------------------------------------------

class OfferRow:
	var box: PanelContainer
	var icon: TextureRect
	var customer: Label
	var tier_label: Label
	var tier_pill: PanelContainer
	var payout: Label
	var time: Label
	var familiarity: SegMeter
	var risk: PanelContainer
	var chevron: Label
	var offer: Contract = null
	var press_position: Vector2 = Vector2.ZERO

var _offer_rows: Dictionary = {} # contract_id -> OfferRow
var _offers_empty_label: Label = null
var _selected_offer_id: int = -1

var _detail: PanelContainer = null
var _detail_title: Label
var _detail_meta: Label
var _detail_risk: PanelContainer
var _detail_items: VBoxContainer
var _detail_payment: Label
var _detail_blocker: Label
var _detail_accept: Button


var _sales_rep_row: HBoxContainer
var _sales_rep_buttons: Array[Button] = []


func _build_offers_header() -> void:
	_sales_rep_row = HBoxContainer.new()
	_sales_rep_row.add_theme_constant_override("separation", 2)
	offers_root.add_child(_sales_rep_row)
	_sales_rep_row.add_child(UiKit.icon("role_technician"))
	_sales_rep_row.add_child(_toggle_caption("Sales Rep:"))
	for on in [false, true]:
		var b := UiKit.button("On" if on else "Off")
		b.custom_minimum_size = Vector2(26, 0)
		b.tooltip_text = UiText.tip("On: your Sales Rep accepts the best-fitting offer whenever a contract slot is free (payout per hour, weighted toward parts you already know). Off: you pick every contract." if on else "Off: you pick every contract yourself.")
		b.pressed.connect(func():
			Progression.set_sales_rep_enabled(on)
			_refresh_offers_tab.call_deferred())
		_sales_rep_row.add_child(b)
		_sales_rep_buttons.append(b)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	for spec in [["Customer", 0, true], ["Tier", 18, false], ["Payout", 38, false], ["Time", 40, false], ["Familiar", 46, false], ["Risk", 30, false]]:
		var l := UiKit.label(spec[0], UiKit.FONT_SMALL, "text_dim")
		if spec[2]:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			l.custom_minimum_size = Vector2(spec[1], 0)
		header.add_child(l)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(8, 0)
	header.add_child(spacer)
	offers_root.add_child(header)


func _refresh_offers_tab() -> void:
	_sales_rep_row.visible = Progression.is_unlocked("sales_rep")
	for i in _sales_rep_buttons.size():
		var selected := (i == 1) == Progression.sales_rep_enabled
		UiKit.set_button_kind(_sales_rep_buttons[i], "primary" if selected else "neutral")
	var offer_ids: Dictionary = {}
	for o in GameData.contract_offers:
		offer_ids[o.contract_id] = true
	for cid in _offer_rows.keys().duplicate():
		if not offer_ids.has(cid):
			MenuLayout.remove_and_free(_offer_rows[cid].box)
			_offer_rows.erase(cid)
			if _selected_offer_id == cid:
				_selected_offer_id = -1

	if GameData.contract_offers.is_empty():
		if _offers_empty_label == null:
			_offers_empty_label = UiKit.label("No contract offers right now - new ones arrive shortly.", UiKit.FONT_BODY, "text_dim")
			_offers_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			offers_root.add_child(_offers_empty_label)
	elif _offers_empty_label != null:
		MenuLayout.remove_and_free(_offers_empty_label)
		_offers_empty_label = null

	# Acceptable offers first, locked ones after, each group in pool order.
	var ordered: Array[Contract] = []
	for locked in [false, true]:
		for o in GameData.contract_offers:
			if GameData.offer_is_locked(o) == locked:
				ordered.append(o)
	for i in ordered.size():
		var o := ordered[i]
		var row: OfferRow = _offer_rows.get(o.contract_id)
		if row == null:
			row = _create_offer_row()
			_offer_rows[o.contract_id] = row
			offers_root.add_child(row.box)
		offers_root.move_child(row.box, 2 + i)   # after the Sales Rep row and column header
		_update_offer_row(row, o)

	_refresh_offer_detail()
	_place_detail()


func _create_offer_row() -> OfferRow:
	var row := OfferRow.new()
	row.box = UiKit.card()
	row.box.gui_input.connect(_on_offer_row_gui_input.bind(row))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 4)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.box.add_child(line)

	row.icon = UiKit.icon("contracts")
	line.add_child(row.icon)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(names)
	row.customer = UiKit.label("")
	row.customer.clip_text = true
	names.add_child(row.customer)
	row.tier_label = UiKit.label("", UiKit.FONT_SMALL, "text_dim")
	row.tier_label.clip_text = true
	names.add_child(row.tier_label)

	row.tier_pill = UiKit.pill("T1", "info")
	row.tier_pill.custom_minimum_size = Vector2(18, 0)
	row.tier_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(row.tier_pill)
	row.payout = UiKit.label("")
	row.payout.custom_minimum_size = Vector2(38, 0)
	row.payout.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(row.payout)
	row.time = UiKit.label("")
	row.time.custom_minimum_size = Vector2(40, 0)
	row.time.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(row.time)
	row.familiarity = UiKit.meter(0.0, "gold", 8)
	row.familiarity.custom_minimum_size.x = 46
	line.add_child(row.familiarity)
	row.risk = UiKit.pill("Low", "good")
	row.risk.custom_minimum_size = Vector2(30, 0)
	row.risk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(row.risk)
	row.chevron = UiKit.label(">", UiKit.FONT_BODY, "header_text")
	row.chevron.custom_minimum_size = Vector2(8, 0)
	row.chevron.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(row.chevron)
	return row


func _update_offer_row(row: OfferRow, offer: Contract) -> void:
	row.offer = offer
	row.icon.texture = UiIcons.get_icon(_offer_icon(offer))
	row.customer.text = offer.customer_name
	row.tier_label.text = _trials_text(_trials_needed(offer))
	UiKit.set_pill(row.tier_pill, _tier_pill_text(offer), "info")
	row.payout.text = "%dg" % offer.payout
	row.time.text = _format_time(offer.deadline_seconds)
	var familiarity := _offer_familiarity_percent(offer)
	row.familiarity.value = familiarity / 100.0
	row.familiarity.color_key = _familiarity_color(familiarity)
	var locked := GameData.offer_is_locked(offer)
	if locked:
		UiKit.set_pill(row.risk, "Rep %d" % offer.required_reputation, "bad")
	else:
		var risk := _offer_risk(offer)
		UiKit.set_pill(row.risk, risk[0], risk[1])
	row.box.modulate = Color(1, 1, 1, 0.55) if locked else Color.WHITE
	var selected := offer.contract_id == _selected_offer_id
	row.chevron.text = "v" if selected else ">"
	UiKit.set_card_border(row.box, "gold" if selected else "card_border")


func _on_offer_row_gui_input(event: InputEvent, row: OfferRow) -> void:
	if not (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if event.pressed:
		row.press_position = event.global_position
	elif event.global_position.distance_to(row.press_position) < ROW_TAP_MOVE_THRESHOLD:
		_selected_offer_id = -1 if _selected_offer_id == row.offer.contract_id else row.offer.contract_id
		_refresh_offers_tab.call_deferred()


func _build_offer_detail() -> void:
	_detail = UiKit.card("gold")
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 3)
	_detail.add_child(body)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	body.add_child(top)
	_detail_title = UiKit.label("", UiKit.FONT_TITLE, "header_text")
	_detail_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_title.clip_text = true
	top.add_child(_detail_title)
	_detail_risk = UiKit.pill("Low", "good")
	_detail_risk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(_detail_risk)
	_detail_meta = UiKit.label("", UiKit.FONT_SMALL, "text_dim")
	_detail_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_detail_meta)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	body.add_child(header)
	for spec in [["Part type", 0, true], ["Qty", 22, false], ["Familiarity", 64, false], ["Alloy", 64, false], ["Each", 26, false]]:
		var l := UiKit.label(spec[0], UiKit.FONT_SMALL, "text_dim")
		if spec[2]:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			l.custom_minimum_size = Vector2(spec[1], 0)
		header.add_child(l)
	_detail_items = VBoxContainer.new()
	_detail_items.add_theme_constant_override("separation", 2)
	body.add_child(_detail_items)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 6)
	body.add_child(bottom)
	_detail_payment = UiKit.label("", UiKit.FONT_SMALL, "text")
	_detail_payment.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_payment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(_detail_payment)
	_detail_accept = UiKit.button("Accept", "st_check", "primary")
	_detail_accept.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_detail_accept.pressed.connect(_on_accept_offer_pressed)
	bottom.add_child(_detail_accept)
	_detail_blocker = UiKit.label("", UiKit.FONT_SMALL, "bad")
	_detail_blocker.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_detail_blocker)
	offers_root.add_child(_detail)


func _refresh_offer_detail() -> void:
	var offer := _find_offer(_selected_offer_id)
	_detail.visible = offer != null
	if offer == null:
		_selected_offer_id = -1
		return
	_detail_title.text = "%s" % offer.customer_name
	var risk := _offer_risk(offer)
	UiKit.set_pill(_detail_risk, "New part" if risk[0] == "New" else "%s risk" % risk[0], risk[1])
	_detail_meta.text = ("Repeat order  |  " if offer.is_repeat else "") + "%s  |  Payout %dg  |  %s to complete  |  +%d Factory EXP  |  %s" % [
		offer.tier_label, offer.payout, _format_time(offer.deadline_seconds),
		GameData.contract_total_exp(offer), _trials_text(_trials_needed(offer))]
	if offer.advance_per_part > 0:
		_detail_payment.text = "Customer advances the metal (%dg a part). Pays %dg per good part shipped, +%dg if finished on time" % [
			offer.advance_per_part, GameData.contract_per_part_amount(offer), GameData.contract_early_bonus(offer)]
	else:
		_detail_payment.text = "Pays %dg per good part shipped, +%dg if finished on time" % [
			GameData.contract_per_part_amount(offer), GameData.contract_early_bonus(offer)]
	_detail_payment.text += " and +%d Reputation." % GameData.reputation_gain_for(offer)
	var blocker := GameData.offer_blocker(offer)
	_detail_blocker.text = blocker
	_detail_blocker.visible = blocker != ""
	_detail_accept.disabled = blocker != ""
	# The selected offer's items only change when the selection does.
	if _detail.get_meta("shown_offer", -1) != offer.contract_id:
		_detail.set_meta("shown_offer", offer.contract_id)
		MenuLayout.clear(_detail_items)
		for li in offer.line_items:
			_detail_items.add_child(_build_detail_item(li, offer))


func _build_detail_item(li: Contract.LineItem, offer: Contract) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.tooltip_text = _trials_text(GameData.trials_to_production(li.geometry_name, offer))
	row.add_child(UiKit.icon(UiKit.part_icon(li.geometry_name)))
	var name := UiKit.label(li.geometry_name)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.clip_text = true
	row.add_child(name)
	var qty := UiKit.label("%d" % li.quantity_required)
	qty.custom_minimum_size = Vector2(22, 0)
	row.add_child(qty)
	var percent := GameData.geometry_familiarity_percent(li.geometry_name)
	var meter := UiKit.meter(percent / 100.0, _familiarity_color(percent), 8)
	meter.custom_minimum_size.x = 64
	row.add_child(meter)
	var alloy := UiKit.label(li.alloy_name, UiKit.FONT_SMALL, "text_dim")
	alloy.custom_minimum_size = Vector2(64, 0)
	alloy.clip_text = true
	row.add_child(alloy)
	var each := UiKit.label("%dg" % GameData.contract_per_part_amount(offer))
	each.custom_minimum_size = Vector2(26, 0)
	row.add_child(each)
	return row


## The detail card sits right under the selected offer's card. move_child's
## index is counted with the moved node already removed, hence skipping it.
func _place_detail() -> void:
	var selected: OfferRow = _offer_rows.get(_selected_offer_id)
	if selected == null:
		offers_root.move_child(_detail, offers_root.get_child_count() - 1)
		return
	var index := 0
	for child in offers_root.get_children():
		if child == _detail:
			continue
		if child == selected.box:
			break
		index += 1
	offers_root.move_child(_detail, index + 1)


func _on_accept_offer_pressed() -> void:
	var offer := _find_offer(_selected_offer_id)
	if offer == null:
		return
	if GameData.accept_contract_offer(offer):
		_selected_offer_id = -1
	_refresh.call_deferred()


func _find_offer(contract_id: int) -> Contract:
	for o in GameData.contract_offers:
		if o.contract_id == contract_id:
			return o
	return null


# ---------------------------------------------------------------------------
# Active tab
# ---------------------------------------------------------------------------

class ContractRow:
	var box: PanelContainer
	var icon: TextureRect
	var customer: Label
	var tier_label: Label
	var tier_pill: PanelContainer
	var status_pill: PanelContainer
	var time: Label
	var progress_label: Label
	var relationship: Label
	var progress_bar: ProgressBar
	var engineer_button: Button
	var auto_button: Button
	var contract_id: int = -1
	## Per line item: {shipped, percent, meter, parts, trials_left, trial, production}.
	var items: Array[Dictionary] = []

var _contract_rows: Dictionary = {} # contract_id -> ContractRow


## The first Trial button on the Active tab, scrolled into view - the
## tutorial points at it. Null before any contract row exists.
func reveal_first_trial_button(scroll_to: bool = true) -> Button:
	for row: ContractRow in _contract_rows.values():
		if not row.items.is_empty() and row.items[0].has("trial"):
			var button: Button = row.items[0].trial
			var scroll := contracts_list.get_parent()
			while scroll != null and not scroll is ScrollContainer:
				scroll = scroll.get_parent()
			if scroll != null and scroll_to:
				(scroll as ScrollContainer).ensure_control_visible(button)
			return button
	return null
var _contracts_empty_label: Label = null
var _reputation_label: Label
var _revert_label: Label
var _amount_buttons: Array[Button] = []
var _extra_buttons: Array[Button] = []
var _metal_buttons: Array[Button] = []
var _queue_amount_index: int = 0
## Production may be queued past what the order needs - spares for parts
## lost to defects (GameData.production_queue_room()). Off by default and
## not saved, like the other toggles.
var _allow_extra: bool = false
## Pour trials in revert (cheap, uses revert stock) or virgin metal
## (production price, uses none - and each becomes revert when remelted).
var _trial_in_virgin: bool = false


func _queue_wanted() -> int:
	var amount := QUEUE_AMOUNTS[_queue_amount_index]
	return QUEUE_MAX_WANTED if amount == 0 else amount


func _build_active_header() -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 4)
	contracts_list.add_child(top)
	top.add_child(UiKit.icon("reputation"))
	_reputation_label = UiKit.label("", UiKit.FONT_BODY)
	_reputation_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reputation_label.clip_text = true
	_reputation_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(_reputation_label)

	# Segmented toggles, two fixed rows (~250px each at 12px text, inside
	# the ~356px list on every supported screen), so they never re-wrap.
	# Pinned above the scroll list (user requests 2026-10-18: "the quantity
	# I want to buy should always remain visible when im scrolling", and
	# "see how much revert you have when queuing").
	active_header.add_theme_constant_override("separation", 3)
	var amounts := _toggle_row("Queue:")
	for i in QUEUE_AMOUNTS.size():
		var amount := QUEUE_AMOUNTS[i]
		var b := _toggle_button(amounts, "MAX" if amount == 0 else "x%d" % amount,
			"How many parts each Trial/Production button queues per tap")
		b.custom_minimum_size = Vector2(26, 0)
		b.pressed.connect(func():
			_queue_amount_index = i
			_refresh_contracts_tab.call_deferred())
		_amount_buttons.append(b)
	_toggle_gap(amounts)
	amounts.add_child(_toggle_caption("Extra parts:"))
	for allow in [false, true]:
		var b := _toggle_button(amounts, "On" if allow else "Off",
			("On: Production can be queued past what the order needs - up to as many again as it still has to ship - as spares for parts lost to defects. Spares still queued when the order fills are refunded; one already made is remelted to revert at Ship." if allow
			else "Off: Production queues only what the order still needs."))
		b.custom_minimum_size = Vector2(26, 0)
		b.pressed.connect(func():
			_allow_extra = allow
			_refresh_contracts_tab.call_deferred())
		_extra_buttons.append(b)

	var metal := _toggle_row("Trial metal:")
	for virgin in [false, true]:
		var b := _toggle_button(metal, "Virgin" if virgin else "Revert",
			"Virgin: production price, uses no revert, and each trial becomes revert when remelted - a way to build revert up." if virgin else "Revert: cheap, uses one revert per trial part.")
		b.pressed.connect(func():
			_trial_in_virgin = virgin
			_refresh_contracts_tab.call_deferred())
		_metal_buttons.append(b)
	_toggle_gap(metal)
	metal.add_child(UiKit.icon("room_vim"))
	_revert_label = UiKit.label("", UiKit.FONT_BODY)
	_revert_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_revert_label.tooltip_text = UiText.tip("Revert is remelted metal. Trial parts are poured in it; every trial, every casting under 90% quality and every spare part nobody needed is remelted back into it.")
	_revert_label.mouse_filter = Control.MOUSE_FILTER_PASS
	metal.add_child(_revert_label)


func _toggle_row(caption: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	active_header.add_child(row)
	row.add_child(_toggle_caption(caption))
	return row


func _toggle_caption(text: String) -> Label:
	var caption := UiKit.label(text, UiKit.FONT_SMALL, "text_dim")
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return caption


func _toggle_button(row: HBoxContainer, text: String, tip: String) -> Button:
	var b := UiKit.button(text)
	b.tooltip_text = UiText.tip(tip)
	row.add_child(b)
	return b


func _toggle_gap(row: HBoxContainer) -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(6, 0)
	row.add_child(gap)


func _refresh_contracts_tab() -> void:
	_reputation_label.text = _reputation_summary_text()
	_revert_label.text = "Revert: %d" % GameData.revert_stock
	UiKit.set_label_color(_revert_label, "bad" if GameData.revert_stock <= 0 else "text")
	for i in _amount_buttons.size():
		UiKit.set_button_kind(_amount_buttons[i], "primary" if i == _queue_amount_index else "neutral")
	for i in _extra_buttons.size():
		UiKit.set_button_kind(_extra_buttons[i], "primary" if (i == 1) == _allow_extra else "neutral")
	for i in _metal_buttons.size():
		UiKit.set_button_kind(_metal_buttons[i], "primary" if (i == 1) == _trial_in_virgin else "neutral")

	var active := GameData.get_active_contracts()
	var active_ids: Dictionary = {}
	for c in active:
		active_ids[c.contract_id] = true
	for contract_id in _contract_rows.keys().duplicate():
		if not active_ids.has(contract_id):
			MenuLayout.remove_and_free(_contract_rows[contract_id].box)
			_contract_rows.erase(contract_id)

	if active.is_empty():
		if _contracts_empty_label == null:
			_contracts_empty_label = UiKit.label("No active contracts - accept one from Offers.", UiKit.FONT_BODY, "text_dim")
			_contracts_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			contracts_list.add_child(_contracts_empty_label)
		return
	if _contracts_empty_label != null:
		MenuLayout.remove_and_free(_contracts_empty_label)
		_contracts_empty_label = null

	for c in active:
		var row: ContractRow = _contract_rows.get(c.contract_id)
		if row == null:
			row = _create_contract_row(c)
			_contract_rows[c.contract_id] = row
			contracts_list.add_child(row.box)
		_update_contract_row(row, c)


func _create_contract_row(contract: Contract) -> ContractRow:
	var row := ContractRow.new()
	row.contract_id = contract.contract_id
	row.box = UiKit.card()
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 3)
	row.box.add_child(body)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	body.add_child(head)
	row.icon = UiKit.icon(_offer_icon(contract))
	head.add_child(row.icon)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	row.customer = UiKit.label(contract.customer_name)
	row.customer.clip_text = true
	names.add_child(row.customer)
	row.tier_label = UiKit.label(contract.tier_label, UiKit.FONT_SMALL, "text_dim")
	row.tier_label.clip_text = true
	names.add_child(row.tier_label)
	row.tier_pill = UiKit.pill(_tier_pill_text(contract), "info")
	row.tier_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(row.tier_pill)
	row.status_pill = UiKit.pill("On track", "good")
	row.status_pill.custom_minimum_size = Vector2(46, 0)
	row.status_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(row.status_pill)
	var clock := UiKit.icon("st_clock")
	head.add_child(clock)
	row.time = UiKit.label("")
	row.time.custom_minimum_size = Vector2(42, 0)
	row.time.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(row.time)

	var progress := HBoxContainer.new()
	progress.add_theme_constant_override("separation", 4)
	body.add_child(progress)
	row.progress_label = UiKit.label("", UiKit.FONT_SMALL)
	row.progress_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.progress_label.clip_text = true
	progress.add_child(row.progress_label)
	row.relationship = UiKit.label("", UiKit.FONT_SMALL, "text_dim")
	progress.add_child(row.relationship)
	row.progress_bar = UiKit.bar("good", 6)
	body.add_child(row.progress_bar)

	var engineer_line := HBoxContainer.new()
	engineer_line.add_theme_constant_override("separation", 4)
	body.add_child(engineer_line)
	engineer_line.add_child(UiKit.icon("role_engineer"))
	var engineer_caption := UiKit.label("Engineer:", UiKit.FONT_SMALL, "text_dim")
	engineer_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	engineer_line.add_child(engineer_caption)
	row.engineer_button = UiKit.button("")
	row.engineer_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.engineer_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.engineer_button.tooltip_text = UiText.tip("The Engineer who diagnoses this contract's defects and runs its trials. Tap to change.")
	row.engineer_button.pressed.connect(_on_engineer_pressed.bind(row))
	engineer_line.add_child(row.engineer_button)
	# Keep running (idle layer): the contract queues its own trials, then
	# production. Hidden until Progression unlocks it.
	row.auto_button = UiKit.button("Auto")
	row.auto_button.custom_minimum_size = Vector2(58, 0)
	row.auto_button.tooltip_text = UiText.tip("Auto: this contract queues its own parts - trials until it reaches the production gate, then production up to what the order still needs. Spends gold only, never gems.")
	row.auto_button.pressed.connect(_on_auto_pressed.bind(row))
	engineer_line.add_child(row.auto_button)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	body.add_child(header)
	for spec in [["Part type", 0, true], ["Shipped", 44, false], ["Familiarity", 70, false], ["Alloy", 60, false]]:
		var l := UiKit.label(spec[0], UiKit.FONT_SMALL, "text_dim")
		if spec[2]:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			l.custom_minimum_size = Vector2(spec[1], 0)
		header.add_child(l)

	for i in contract.line_items.size():
		var li: Contract.LineItem = contract.line_items[i]
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		body.add_child(line)
		line.add_child(UiKit.icon(UiKit.part_icon(li.geometry_name)))
		var name := UiKit.label(li.geometry_name)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name.clip_text = true
		line.add_child(name)
		var shipped := UiKit.label("")
		shipped.custom_minimum_size = Vector2(44, 0)
		line.add_child(shipped)
		var percent := UiKit.label("", UiKit.FONT_SMALL)
		percent.custom_minimum_size = Vector2(26, 0)
		line.add_child(percent)
		var meter := UiKit.meter(0.0, "gold", 8)
		line.add_child(meter)
		var alloy := UiKit.label(li.alloy_name, UiKit.FONT_SMALL, "text_dim")
		alloy.custom_minimum_size = Vector2(60, 0)
		alloy.clip_text = true
		line.add_child(alloy)
		# Where this part type's parts are - one clipped line, never wraps.
		var parts := UiKit.label("", UiKit.FONT_SMALL, "text_dim")
		parts.clip_text = true
		parts.mouse_filter = Control.MOUSE_FILTER_PASS
		parts.tooltip_text = UiText.tip("On floor: production parts somewhere in the shop. NC: parts on the nonconformance shelf or back on the line as learning parts. Queued: orders not printed yet. Extra: production parts beyond what the order still has to ship.")
		body.add_child(parts)
		# Button widths change with price/count - HFlowContainer (UI rule 2).
		var actions := HFlowContainer.new()
		actions.add_theme_constant_override("h_separation", 3)
		actions.alignment = FlowContainer.ALIGNMENT_END
		body.add_child(actions)
		var trials_left := UiKit.label("", UiKit.FONT_SMALL, "text_dim")
		trials_left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		actions.add_child(trials_left)
		var trial := UiKit.button("", "act_queue")
		trial.pressed.connect(_on_queue_pressed.bind(row, i, true))
		actions.add_child(trial)
		var production := UiKit.button("", "act_lock", "primary")
		production.pressed.connect(_on_queue_pressed.bind(row, i, false))
		actions.add_child(production)
		row.items.append({"shipped": shipped, "percent": percent, "meter": meter, "parts": parts, "trials_left": trials_left, "trial": trial, "production": production})
	return row


func _update_contract_row(row: ContractRow, contract: Contract) -> void:
	row.time.text = _format_time(contract.time_remaining)
	var status := _contract_status(contract)
	UiKit.set_pill(row.status_pill, status[0], status[1])
	var in_pipeline := GameData.count_parts_in_pipeline(contract.contract_id)
	var fraction := float(contract.quantity_shipped) / maxf(contract.quantity_required, 1.0)
	row.progress_label.text = "%d/%d shipped (%d%%)  -  %d in production" % [
		contract.quantity_shipped, contract.quantity_required, roundi(fraction * 100.0), in_pipeline]
	row.relationship.text = "%d/5 rel." % roundi(GameData.relationship_stars_for(contract.customer_name))
	row.progress_bar.value = fraction
	UiKit.set_bar_color(row.progress_bar, status[1])

	var engineer := GameData.engineer_for_contract(contract.contract_id)
	if engineer != null:
		row.engineer_button.text = engineer.technician_name
		UiKit.set_button_kind(row.engineer_button, "neutral")
	elif GameData.engineers().is_empty():
		row.engineer_button.text = "None - hire one in Team"
		UiKit.set_button_kind(row.engineer_button, "neutral")
	else:
		row.engineer_button.text = "Assign an Engineer"
		UiKit.set_button_kind(row.engineer_button, "warn")
	row.engineer_button.disabled = GameData.engineers().is_empty()
	row.auto_button.visible = Progression.is_unlocked("keep_running")
	var auto_on := contract.keep_running
	row.auto_button.text = "Auto On" if auto_on else "Auto Off"
	UiKit.set_button_kind(row.auto_button, "go" if auto_on else "neutral")

	for i in row.items.size():
		var w: Dictionary = row.items[i]
		var li: Contract.LineItem = contract.line_items[i]
		var percent := GameData.geometry_familiarity_percent(li.geometry_name)
		w.shipped.text = "%d/%d" % [li.quantity_shipped, li.quantity_required]
		w.percent.text = "%d%%" % roundi(percent)
		w.meter.value = percent / 100.0
		w.meter.color_key = _familiarity_color(percent)
		w.parts.text = _parts_text(GameData.line_item_part_counts(contract, i))
		var trials := GameData.trials_to_production(li.geometry_name, contract)
		w.trials_left.text = _trials_text(trials)
		UiKit.set_label_color(w.trials_left, "good" if trials == 0 else "text_dim")
		w.trials_left.visible = not li.is_complete
		_update_queue_button(w.trial, contract, i, true, "Trial",
			"Poured in revert - never shipped. Each one that reaches Ship teaches the shop this part (+%d%% familiarity or so) and carries your Engineer's latest fix." % roundi(
				GameData.trial_familiarity_gain(contract) * GameData.FAMILIARITY_PERCENT_PER_SHOP_STAR))
		var advance := GameData.advance_left(contract, i)
		var advance_note := ""
		if contract.advance_per_part > 0:
			advance_note = " The customer advances the metal for %d more; after that each costs %dg." % [advance, GameData.part_cost(contract, false)]
		_update_queue_button(w.production, contract, i, false, "Production",
			"Poured in virgin metal for the customer. Unlocks at %d%% familiarity; ships only at %d%%+ quality.%s" % [
				int(GameData.PRODUCTION_FAMILIARITY_PERCENT), int(GameData.SHIP_QUALITY_THRESHOLD), advance_note])


## "On floor 3, queued 2" always, then trials, NC and extras only when there
## are any - a line item's parts at a glance.
static func _parts_text(counts: Dictionary) -> String:
	var text := "On floor %d, queued %d" % [counts.floor, counts.queued]
	if counts.trials > 0 or counts.queued_trials > 0:
		text += "  -  trials %d on floor, %d queued" % [counts.trials, counts.queued_trials]
	if counts.nc > 0:
		text += "  -  %d in NC" % counts.nc
	if counts.extra > 0:
		text += "  -  %d extra" % counts.extra
	return text


## "On track" compares shipped-plus-half-of-in-production against the share
## of the deadline used; overdue is its own state.
func _contract_status(contract: Contract) -> Array:
	if contract.is_overdue:
		return ["Overdue", "bad"]
	var done := (contract.quantity_shipped + 0.5 * GameData.count_parts_in_pipeline(contract.contract_id)) / maxf(contract.quantity_required, 1.0)
	var time_used := 1.0 - contract.time_remaining / maxf(contract.deadline_seconds, 1.0)
	if done + 0.1 >= time_used:
		return ["On track", "good"]
	return ["Behind", "warn"]


## Shows how many this tap will really queue at the current multiplier and
## the total price; a locked Production button keeps its lock icon.
func _update_queue_button(button: Button, contract: Contract, index: int, is_trial: bool, kind: String, about: String) -> void:
	var virgin := is_trial and _trial_in_virgin
	var extra := not is_trial and _allow_extra
	var blocker := GameData.print_order_blocker(contract, index, is_trial, virgin, extra)
	var count := GameData.queueable_count(contract, index, is_trial, _queue_wanted(), virgin, extra)
	var unit := GameData.part_cost_for(contract, is_trial, virgin)
	var locked := not is_trial and not GameData.can_run_production(contract.line_items[index].geometry_name)
	var covered := not is_trial and GameData.advance_left(contract, index) > 0
	if count > 0:
		var total := GameData.print_orders_cost(contract, index, is_trial, virgin, count)
		button.text = "%s x%d  %s" % [kind, count, "advanced" if total == 0 else "%dg" % total]
	elif blocker != "":
		# Why it can't queue, on the face - a phone never shows tooltips.
		button.text = "%s - %s" % [kind, _blocker_short(blocker)]
	elif covered:
		button.text = "%s  advanced" % kind
	else:
		button.text = "%s  %dg each" % [kind, unit]
	button.disabled = count == 0
	if not is_trial:
		button.icon = UiIcons.get_icon("act_lock" if locked else "act_start")
	button.tooltip_text = UiText.tip(about if blocker == "" else "%s\n%s" % [blocker, about])


## A few words for a disabled queue button's face; the full sentence stays
## in the tooltip. Keyed off GameData.print_order_blocker()'s wording.
static func _blocker_short(blocker: String) -> String:
	if blocker.begins_with("Not enough gold"):
		return "need gold"
	if blocker.begins_with("No revert"):
		return "no revert"
	if blocker.begins_with("Needs"):
		return "%d%% to unlock" % int(GameData.PRODUCTION_FAMILIARITY_PERCENT)
	if blocker.begins_with("All the parts"):
		return "all queued"
	if blocker.begins_with("Extra parts top out"):
		return "max extra"
	if blocker.begins_with("Shipped in full"):
		return "done"
	return blocker


func _on_queue_pressed(row: ContractRow, index: int, is_trial: bool) -> void:
	var contract := GameData.get_contract(row.contract_id)
	if contract != null:
		GameData.queue_print_orders(contract, index, is_trial, _queue_wanted(), is_trial and _trial_in_virgin, not is_trial and _allow_extra)
	_refresh_contracts_tab.call_deferred()


func _on_auto_pressed(row: ContractRow) -> void:
	var contract := GameData.get_contract(row.contract_id)
	if contract != null:
		Progression.set_contract_keep_running(contract, not contract.keep_running)
	_refresh_contracts_tab.call_deferred()


func _on_engineer_pressed(row: ContractRow) -> void:
	var options: Array = [null]
	options.append_array(GameData.engineers())
	var current := GameData.engineer_for_contract(row.contract_id)
	var next: Technician = options[(options.find(current) + 1) % options.size()]
	GameData.assign_engineer_to_contract(row.contract_id, next)
	_refresh_contracts_tab.call_deferred()


## Next-tier-threshold text mirrors GameData.REPUTATION_TIER_THRESHOLD.
func _reputation_summary_text() -> String:
	var reputation := GameData.reputation
	var next_label := ""
	var next_gap := -1
	for tier in GameData.REPUTATION_TIER_THRESHOLD.keys():
		var threshold: int = GameData.REPUTATION_TIER_THRESHOLD[tier]
		if threshold > reputation and (next_gap < 0 or threshold < next_gap):
			next_gap = threshold
			next_label = Contract.TIER_LABEL[tier]
	if next_label == "":
		return "Reputation %d - every tier unlocked" % reputation
	return "Reputation %d - %d more unlocks %s" % [reputation, next_gap - reputation, next_label]


# ---------------------------------------------------------------------------
# Sales tab - the transaction log
# ---------------------------------------------------------------------------

var _sales_scroll: ScrollContainer
var _sales_list: VBoxContainer
var _sales_summary: Label
var _sales_empty: Label
## Row -> its log entry, for the "when" column that ages on every poll.
var _sale_rows: Array[Dictionary] = []


func _build_sales_tab() -> void:
	var page := Control.new()
	page.name = "Sales"
	tabs.add_child(page)
	_sales_scroll = ScrollContainer.new()
	_sales_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_sales_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.add_child(_sales_scroll)
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sales_scroll.add_child(root)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 4)
	root.add_child(top)
	top.add_child(UiKit.icon("gold"))
	_sales_summary = UiKit.label("", UiKit.FONT_BODY)
	_sales_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sales_summary.clip_text = true
	_sales_summary.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(_sales_summary)

	var inset := MarginContainer.new()
	inset.add_theme_constant_override("margin_left", 6)
	inset.add_theme_constant_override("margin_right", 6)
	root.add_child(inset)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	inset.add_child(header)
	for spec in [["Sold", 0, true], ["Paid", SALE_COL_PAID, false], ["When", SALE_COL_WHEN, false]]:
		var l := UiKit.label(spec[0], UiKit.FONT_SMALL, "text_dim")
		if spec[2]:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			l.custom_minimum_size = Vector2(spec[1], 0)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		header.add_child(l)

	_sales_empty = UiKit.label("Nothing sold yet. Every good part a customer pays for shows up here.", UiKit.FONT_BODY, "text_dim")
	_sales_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_sales_empty)
	_sales_list = VBoxContainer.new()
	_sales_list.add_theme_constant_override("separation", 2)
	root.add_child(_sales_list)
	tabs.set_tab_title(TAB_SALES, "Sales")


## Full rebuild, newest first - only on open (and after a load), never while
## the player is looking.
func _rebuild_sales() -> void:
	MenuLayout.clear(_sales_list)
	_sale_rows.clear()
	for i in range(GameData.sales_log.size() - 1, -1, -1):
		var entry: Dictionary = GameData.sales_log[i]
		var row := _build_sale_row(entry)
		_sales_list.add_child(row.box)
		_sale_rows.append(row)
	_refresh_sales()


func _on_sale_recorded(entry: Dictionary) -> void:
	if not panel.visible:
		return
	var row := _build_sale_row(entry)
	_sales_list.add_child(row.box)
	_sales_list.move_child(row.box, 0)
	_sale_rows.push_front(row)
	while _sale_rows.size() > GameData.SALES_LOG_MAX:
		MenuLayout.remove_and_free(_sale_rows.pop_back().box)
	# Keep what the player is looking at in place if they've scrolled down.
	if _sales_scroll.scroll_vertical > 0 and tabs.current_tab == TAB_SALES:
		_keep_scroll_after_insert.call_deferred(row.box)
	_refresh_sales()


func _keep_scroll_after_insert(box: Control) -> void:
	await get_tree().process_frame
	if is_instance_valid(box):
		_sales_scroll.scroll_vertical += int(box.size.y) + _sales_list.get_theme_constant("separation")


func _build_sale_row(entry: Dictionary) -> Dictionary:
	var box := UiKit.card("card_border")
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 4)
	box.add_child(line)
	var is_part: bool = entry.get("kind", "part") == "part"
	var geometry: String = entry.get("geometry", "")
	line.add_child(UiKit.icon(UiKit.part_icon(geometry) if is_part else "st_check"))
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(names)
	var title := UiKit.label("Part #%d - %s" % [int(entry.get("part_id", 0)), geometry] if is_part else "On-time bonus")
	title.clip_text = true
	names.add_child(title)
	var detail: String = str(entry.get("customer", ""))
	if is_part:
		var quality := float(entry.get("quality", -1.0))
		if quality >= 0.0:
			detail += " - %d%% quality" % roundi(quality)
		detail += " - %s shipped" % str(entry.get("shipped", ""))
	elif int(entry.get("gems", 0)) > 0:
		detail += " - contract done, +%d gem%s" % [int(entry.gems), "" if int(entry.gems) == 1 else "s"]
	else:
		detail += " - contract done early"
	var sub := UiKit.label(detail, UiKit.FONT_SMALL, "text_dim")
	sub.clip_text = true
	names.add_child(sub)
	var paid := UiKit.label("+%dg" % int(entry.get("amount", 0)), UiKit.FONT_BODY, "good")
	paid.custom_minimum_size = Vector2(SALE_COL_PAID, 0)
	paid.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	paid.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(paid)
	var when := UiKit.label("", UiKit.FONT_SMALL, "text_dim")
	when.custom_minimum_size = Vector2(SALE_COL_WHEN, 0)
	when.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	when.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(when)
	return {"box": box, "when": when, "entry": entry}


func _refresh_sales() -> void:
	_sales_summary.text = "Last hour: %dg   All time: %dg from %d part%s" % [
		GameData.sales_gold_since(3600.0), GameData.sales_total_gold,
		GameData.sales_total_parts, "" if GameData.sales_total_parts == 1 else "s"]
	_sales_empty.visible = _sale_rows.is_empty()
	if tabs.current_tab != TAB_SALES:
		return
	for row in _sale_rows:
		(row.when as Label).text = _ago(GameData.stats_elapsed - float(row.entry.get("t", 0.0)))


## "now", "45s", "12m", "3h" - simulated time since the sale.
static func _ago(seconds: float) -> String:
	if seconds < 5.0:
		return "now"
	if seconds < 60.0:
		return "%ds" % int(seconds)
	if seconds < 3600.0:
		return "%dm" % int(seconds / 60.0)
	return "%dh" % int(seconds / 3600.0)

