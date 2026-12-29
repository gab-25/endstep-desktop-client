class_name DeckToasts
extends Node
## Toast dell'elenco dei deck che devono vivere più della schermata: "Deleted <name>." con "Undo"
## per deck e cartelle, i loro errori e gli "Undo" delle altre azioni. È un figlio della Shell
## (`DeckToasts.of(shell, decks)`), non di `DeckListScreen`: lasciata Decks, un toast aperto
## funziona ancora, si chiude se il deck o la cartella tornano da soli (chiusura annullata,
## `DELETE` fallito) e un fallimento si mostra comunque.

const NODE_NAME := "DeckToasts"
const UNDO_TOAST_SECS := 8.0

var shell: Node = null
var decks: Node = null

var _deck_toasts: Dictionary = {} # id -> ShellToast
var _deck_names: Dictionary = {} # id -> nome, fino all'esito del DELETE
var _folder_toasts: Dictionary = {}
var _folder_names: Dictionary = {}


## Il gestore della Shell `sh` (creato la prima volta).
static func of(sh: Node, dk: Node) -> DeckToasts:
	if sh == null:
		return null
	var n := sh.get_node_or_null(NODE_NAME) as DeckToasts
	if n == null:
		n = DeckToasts.new()
		n.name = NODE_NAME
		n.shell = sh
		n.decks = dk
		sh.add_child(n)
	return n


func _ready() -> void:
	if decks == null:
		return
	decks.list_changed.connect(_on_list_changed)
	for pair in [["deck_deleted", _on_deck_deleted], ["delete_failed", _on_delete_failed],
			["folder_deleted", _on_folder_deleted], ["folder_delete_failed", _on_folder_delete_failed]]:
		if decks.has_signal(pair[0]):
			decks.connect(pair[0], pair[1])


func _secs() -> float:
	var v: Variant = decks.get("UNDO_TOAST_SECS") if decks != null else null
	return float(v) if v != null else UNDO_TOAST_SECS


func toast(text: String, undo: Callable = Callable(), secs: float = 5.0) -> ShellToast:
	if shell == null or not shell.has_method("show_toast"):
		return null
	if undo.is_valid():
		return shell.show_toast(text, tr("Undo"), undo, secs)
	return shell.show_toast(text, "", Callable(), secs)


## Errore di un'azione con il "Try again in a moment." del sito.
func error(text: String) -> void:
	toast(text + " " + tr("Try again in a moment."))


## "Undo" che aspetta l'esito di `action` (un metodo di `Decks` che restituisce bool) e, se
## fallisce, mostra `fail` (testo del sito, per esempio "The format could not be put back.").
func undo(action: Callable, fail: String) -> Callable:
	return _run_undo.bind(action, fail)


func _run_undo(action: Callable, fail: String) -> void:
	var ok: Variant = await action.call()
	if ok != true:
		error(fail)


func deck_deleted(id: String, deck_name: String) -> ShellToast:
	_deck_names[id] = deck_name
	var t := toast(tr("Deleted %s.") % deck_name, decks.undo_delete.bind(id), _secs())
	if t != null:
		_deck_toasts[id] = t
	return t


## `subfolders`: quante cartelle se ne vanno con lei. Testi interi per variante (tr()).
func folder_deleted(id: String, folder_name: String, subfolders: int) -> ShellToast:
	_folder_names[id] = folder_name
	var text := tr("Deleted %s. Its decks are in no folder now.") % folder_name
	if subfolders == 1:
		text = tr("Deleted %s. Its decks are in no folder now; its subfolder goes with it.") % folder_name
	elif subfolders > 1:
		text = tr("Deleted %s. Its decks are in no folder now; its %d subfolders go with it.") % [folder_name, subfolders]
	var t := toast(text, decks.undo_delete_folder.bind(id), _secs())
	if t != null:
		_folder_toasts[id] = t
	return t


func _on_list_changed() -> void:
	var present := {}
	for d in decks.decks:
		present[d.id] = true
	_close_back(_deck_toasts, present)
	var fpresent := {}
	var fl: Variant = decks.get("folders")
	if fl is Array:
		for f in fl:
			fpresent[f["id"]] = true
	_close_back(_folder_toasts, fpresent)


## Chiude il toast di chi è tornato nell'elenco: il suo "Undo" non serve più.
static func _close_back(toasts: Dictionary, present: Dictionary) -> void:
	for id in toasts.keys():
		if present.has(id):
			var t: Variant = toasts[id]
			if is_instance_valid(t) and t is ShellToast:
				(t as ShellToast).dismiss()
			toasts.erase(id)


func _on_deck_deleted(id: String) -> void:
	_deck_toasts.erase(id)
	_deck_names.erase(id)


func _on_delete_failed(id: String, _message: String) -> void:
	var n: String = _deck_names.get(id, "")
	_deck_names.erase(id)
	error(tr("%s could not be deleted.") % n if n != "" else tr("The deck could not be deleted."))


func _on_folder_deleted(id: String) -> void:
	_folder_toasts.erase(id)
	_folder_names.erase(id)


func _on_folder_delete_failed(id: String, _message: String) -> void:
	var n: String = _folder_names.get(id, "")
	_folder_names.erase(id)
	error(tr("%s could not be deleted.") % n if n != "" else tr("The folder could not be deleted."))
