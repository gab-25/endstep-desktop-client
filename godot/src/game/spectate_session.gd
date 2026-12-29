class_name SpectateSession
extends RefCounted
## Ingresso e uscita di uno spettatore: POST /api/matches/{id}/spectate e /spectate/leave.
## È un RefCounted per sopravvivere alla liberazione del MatchService: un `leave()` chiesto mentre
## il POST di ingresso è in volo manda l'uscita solo dopo la risposta, e solo se l'ingresso è
## riuscito. Stati: "joining", "joined", "left". Un'uscita si manda al massimo una volta.

## Esito dell'ingresso (non emesso se nel frattempo è stata chiesta l'uscita).
signal join_finished(r: ApiResult)

var api: ApiClient
var match_id: String
var state: String = "joining"

var _leave_wanted := false
var _self_ref: SpectateSession = null # tiene vivo l'oggetto mentre il POST è in volo


func _init(client: ApiClient, id: String) -> void:
	api = client
	match_id = id


## POST di ingresso. Si può ripetere (riconnessione del socket principale) finché non si è usciti.
func join() -> void:
	if state == "left":
		return
	state = "joining"
	_self_ref = self
	var r: ApiResult = null
	if _api_ok():
		r = await api.request(HTTPClient.METHOD_POST, "/api/matches/%s/spectate" % match_id.uri_encode())
	_self_ref = null
	var ok := r != null and r.ok
	if _leave_wanted:
		state = "left"
		if ok:
			_send_leave() # il server ci ha iscritti: si esce adesso
		return
	if state == "left":
		return
	state = "joined" if ok else "left"
	join_finished.emit(r)


func leave() -> void:
	match state:
		"joined":
			state = "left"
			_send_leave()
		"joining":
			_leave_wanted = true # si decide alla risposta del POST


func _send_leave() -> void:
	if _api_ok():
		api.request(HTTPClient.METHOD_POST, "/api/matches/%s/spectate/leave" % match_id.uri_encode())


func _api_ok() -> bool:
	return api != null and is_instance_valid(api) and api.is_inside_tree()
