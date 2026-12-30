class_name CellApi
extends CellApiCore
## Instradamento delle rotte `/lobbies…` (e `/matches/`, `/queue`, …) verso la cell, come il sito.
## Facciata del nucleo Rust `CellApiCore`, dove sta tutta la logica (rotte, bearer delle cell,
## 421 `CELL_MISDIRECTED`, generazioni): resta GDScript per il costruttore `CellApi.new(api, sock)`
## e i default `null`. L'istanza condivisa è `Session.cell_api`. Bearer e codici d'invito non
## finiscono mai nei log.

const CELL_RE := "^c[0-9]{1,3}$"
const BEARER_RE := "^[A-Za-z0-9_.-]+$"
## Costante vera (non `static var`): altri script la usano in espressioni costanti. Uguale a
## `QUEUE_ROUTE` del core.
const QUEUE_ROUTE := "queue:self"
static var ROUTE_PREFIXES: Dictionary = CellApiCore.route_prefixes()


func _init(api: ApiClient = null, sock: Object = null) -> void:
	setup(api, sock)


## Nuovo socket principale (nuovo accesso o uscita): rotte e bearer si dimenticano.
func reset(sock: Object, api: ApiClient = null) -> void:
	reset_with(sock, api)


## `path` senza `/api`, per esempio `"/lobbies/abc"`. `route_key` vuota: ricavata dal path.
func request(method: int, path: String, body: Variant = null, route_key: String = "") -> ApiResult:
	return await start_request(method, path, body, route_key)


## La coda (`/api/queue`): sul gateway con il cookie, o sulla cell legata a `queue:self`.
static func queue_request(api: ApiClient, cells: CellApi, method: int, body: Variant = null) -> ApiResult:
	return await CellApiCore.start_queue_request(api, cells, method, body)
