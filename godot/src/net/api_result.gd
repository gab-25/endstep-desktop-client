class_name ApiResult
extends RefCounted
## Esito di una richiesta di ApiClient. `error`: "" | "network" | "http" | "bad_json".

var ok: bool = false
var status: int = 0
var data: Variant = null
var error: String = ""
## Corpo grezzo, per le risposte binarie (file replay); `data` lo legge come testo.
var raw: PackedByteArray = PackedByteArray()
