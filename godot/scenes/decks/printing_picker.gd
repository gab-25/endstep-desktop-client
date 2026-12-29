class_name PrintingPicker
extends DeckDialog
## Griglia d'arte del deck builder (Task 18), come `CoverGrid` del sito: una tessera per opzione
## con l'immagine, il nome e una riga sotto ("Current"). Due usi:
## - "Change printing" (`open_printings`, `cn` di `DeckEditorPage`): le stampe della carta da
##   `CardSearch.printings` (U3), filtro "Filter by set name or code", "Load more" se il server ne
##   ha altre, "Use default art" e "Done";
## - "Change cover" (`open_cover`, `fe` di `deckFormats`, U4): "Automatic" e le carte del deck
##   (una volta per nome), con "Find a card" oltre le 12 carte.
## Un clic sceglie e chiude.

## Stampa scelta per `card_name`: "set:numero", "" = arte predefinita.
signal printing_picked(card_name: String, printing: String)
## Copertina scelta: null = "Automatic", altrimenti `{cardName, setCode, collectorNumber}`.
signal cover_picked(cover: Variant)

## Oltre queste carte compare "Find a card" (`de` del sito).
const COVER_FILTER_MIN := 12
const TILE_W := 150.0

## Iniettabili: `catalog` (`texture`, `printing_texture`, segnale `texture_ready`) e `search`
## (`printings`, `has_more_printings`, `more_printings`, `last_error`).
var catalog: Node = null
var search: Node = null

var kind := ""
var card_name := ""
var _current := ""
var _items: Array = [] # printing: {id, set, set_name, collector_number, printing, image}; cover: {key, name, sub, art, cover}
var _grid: GridContainer
var _scroll: ScrollContainer
var _note: Label
var _count: Label
var _more: Button
var _default: Button
var _tiles: Dictionary = {} # chiave -> TextureRect
var _gen := 0
var _loading := false
var _error := ""


func _init() -> void:
	super._init()
	set_width(760)
	_filter.text_changed.connect(func(_t: String) -> void: _render())
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(0, 300)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body().add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.add_theme_constant_override("h_separation", 12)
	_grid.add_theme_constant_override("v_separation", 12)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_grid)
	_note = label("", 14, DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.visible = false
	body().add_child(_note)
	_count = label("", 13, DIM)
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions().add_child(_count)
	_more = add_action(tr("Load more printings"), "text")
	_more.pressed.connect(_load_more)
	_default = add_action(tr("Use default art"), "text")
	_default.pressed.connect(func() -> void: _pick_printing(""))
	add_action(tr("Done"), "outline").pressed.connect(hide)


func _ready() -> void:
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)


# --- stampe -------------------------------------------------------------------------------------

## Stampe di `name_`; `current` la stampa della carta nel deck ("set:numero", "" = predefinita).
func open_printings(name_: String, current: String) -> void:
	kind = "printing"
	card_name = name_
	_current = current
	_items = []
	_gen += 1
	var gen := _gen
	set_heading(tr("Change printing"), tr("%s. Your opponent sees it too.") % name_)
	set_filter("")
	_filter.text = ""
	_default.visible = current != ""
	_more.visible = false
	_error = ""
	_loading = search != null
	_render()
	open_centered(680)
	if search == null:
		return
	search.set("last_error", "")
	var list: Array = await search.printings(name_)
	if gen != _gen or not is_instance_valid(self):
		return
	_loading = false
	_items = list
	if list.is_empty():
		_error = str(search.get("last_error"))
	set_filter(tr("Filter by set name or code") if not list.is_empty() else "")
	_render()


func _load_more() -> void:
	if search == null or kind != "printing":
		return
	var gen := _gen
	_more.disabled = true
	var list: Array = await search.more_printings(card_name)
	if gen != _gen or not is_instance_valid(self):
		return
	_more.disabled = false
	_items = list
	_render()


func _pick_printing(p: String) -> void:
	hide()
	printing_picked.emit(card_name, p)


## Stampe mostrate ("set:numero"), nell'ordine.
func shown_printings() -> Array:
	return _shown().map(func(it: Dictionary) -> String: return it.get("printing", it.get("key", "")))


## Sceglie l'opzione `key` ("set:numero" per le stampe, il nome della carta o "" = "Automatic"
## per la copertina), come un clic.
func choose(key: String) -> void:
	if kind == "printing":
		_pick_printing(key)
		return
	for it in _items:
		if it["key"] == key:
			hide()
			cover_picked.emit(it["cover"])
			return


# --- copertina ----------------------------------------------------------------------------------

## Copertina del deck `deck_name`: `cards` [{name, set_code, collector_number}] (una per nome),
## `chosen` il nome della copertina scelta ("" = automatica).
func open_cover(deck_name: String, cards: Array, chosen: String) -> void:
	kind = "cover"
	card_name = ""
	_current = chosen
	_gen += 1
	set_heading(tr("Change cover"), deck_name)
	_default.visible = false
	_more.visible = false
	_items = [{"key": "", "name": tr("Automatic"),
		"sub": tr("Current") if chosen == "" else tr("Its first card that is not a land"), "art": "",
		"cover": null}]
	var seen := {}
	for c in cards:
		var n := str(c.get("name", ""))
		if n == "" or seen.has(n):
			continue
		seen[n] = true
		var sc := str(c.get("set_code", ""))
		var cn := str(c.get("collector_number", ""))
		_items.append({"key": n, "name": n, "sub": tr("Current") if chosen == n else "", "art": n,
			"cover": {"cardName": n, "setCode": sc if sc != "" else null, "collectorNumber": cn if cn != "" else null}})
	_filter.text = ""
	set_filter(tr("Find a card") if seen.size() > COVER_FILTER_MIN else "")
	_note.visible = false
	_render()
	open_centered(680)


# --- griglia ------------------------------------------------------------------------------------

func _shown() -> Array:
	var q := _filter.text.strip_edges().to_lower()
	if kind == "printing":
		if q == "":
			return _items
		return _items.filter(func(p: Dictionary) -> bool:
			return str(p["set_name"]).to_lower().contains(q) or str(p["set"]).to_lower().contains(q))
	if q == "":
		return _items
	# Con un filtro "Automatic" sparisce, come il sito.
	return _items.filter(func(it: Dictionary) -> bool: return it["key"] != "" and str(it["name"]).to_lower().contains(q))


func _render() -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_tiles.clear()
	var list := _shown()
	var q := _filter.text.strip_edges()
	for it in list:
		_grid.add_child(_tile(it))
	if kind == "printing":
		_note.visible = list.is_empty()
		if _loading:
			_note.text = tr("Loading…")
		elif _error != "":
			_note.text = _error
		elif q != "":
			_note.text = tr("No printings match “%s”.") % q
		else:
			_note.text = tr("No other printings of this card.")
		var more: bool = search != null and search.has_more_printings(card_name)
		_more.visible = more and not _items.is_empty()
		var n := list.size()
		if n == 0:
			_count.text = ""
		elif q != "":
			_count.text = tr("%d matching “%s”") % [n, q]
		else:
			_count.text = tr("1 printing") if n == 1 else tr("%d printings") % n
	else:
		_count.text = ""
		var cards := _items.size() - 1
		if cards == 0:
			_note.text = tr("No cards yet. Add some, and any of them can be the cover.")
			_note.visible = true
		elif q != "" and list.is_empty():
			_note.text = tr("No card matches “%s”.") % q
			_note.visible = true
		else:
			_note.visible = false
	_scroll.visible = not list.is_empty()
	# Più spazio alla griglia nelle finestre alte.
	_scroll.custom_minimum_size.y = clampf(view_size().y - 330.0, 220.0, 560.0)
	if visible:
		fit_window.call_deferred()


func _tile(it: Dictionary) -> Button:
	var printing := kind == "printing"
	var key: String = it["printing"] if printing else it["key"]
	var current := key == _current
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var art_h := (TILE_W - 12) * (88.0 / 63.0) if printing else (TILE_W - 12) * 0.73
	# Un Button non prende l'altezza dai figli: la si dà qui (immagine, nome, riga sotto).
	b.custom_minimum_size = Vector2(TILE_W, art_h + 54)
	b.tooltip_text = (it["set_name"] if printing else it["name"])
	for st in ["normal", "hover", "pressed", "focus"]:
		var s := StyleBoxFlat.new()
		s.bg_color = Color(GOLD, 0.12) if st == "hover" else Color(0, 0, 0, 0.25)
		s.border_color = GOLD if current or st == "hover" else LINE
		s.set_border_width_all(2 if current else 1)
		s.set_corner_radius_all(8)
		s.content_margin_left = 6
		s.content_margin_right = 6
		s.content_margin_top = 6
		s.content_margin_bottom = 6
		b.add_theme_stylebox_override(st, s)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.set_anchors_preset(Control.PRESET_FULL_RECT)
	col.offset_left = 6
	col.offset_top = 6
	col.offset_right = -6
	col.offset_bottom = -6
	b.add_child(col)
	var art := TextureRect.new()
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	art.custom_minimum_size = Vector2(TILE_W - 12, art_h)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if printing:
		art.material = CardView.rounded_material()
	art.texture = _texture_of(it)
	col.add_child(art)
	var tex_key: String = it["id"] if printing else str(it["art"])
	if tex_key != "":
		_tiles[tex_key] = art
	var n := label(it["set_name"] if printing else it["name"], 13, GOLD2 if current else INK, 600)
	n.clip_text = true
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	n.custom_minimum_size = Vector2(TILE_W - 12, 0)
	col.add_child(n)
	var sub := ""
	if printing:
		sub = "%s · #%s" % [str(it["set"]).to_upper(), it["collector_number"]]
		if current:
			sub += " · " + tr("Current")
	else:
		sub = it["sub"]
	if sub != "":
		var s := label(sub, 12, DIM)
		s.clip_text = true
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		s.custom_minimum_size = Vector2(TILE_W - 12, 0)
		col.add_child(s)
	for c in col.get_children():
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.pressed.connect(choose.bind(key))
	return b


func _texture_of(it: Dictionary) -> Texture2D:
	if catalog == null:
		return null
	var t: Texture2D = null
	if kind == "printing":
		if catalog.has_method("printing_texture"):
			t = catalog.printing_texture(it["id"], it["image"], "normal")
	elif str(it["art"]) != "":
		t = catalog.texture(it["art"], "artCrop")
	if t != null and catalog.has_method("placeholder") and t == catalog.placeholder():
		return null
	return t


func _on_texture_ready(key: String, _size: String) -> void:
	if not visible or not _tiles.has(key):
		return
	var art: TextureRect = _tiles[key]
	if not is_instance_valid(art):
		return
	for it in _items:
		if (kind == "printing" and it["id"] == key) or (kind == "cover" and it["art"] == key):
			art.texture = _texture_of(it)
			return
