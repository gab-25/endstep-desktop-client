class_name ApiClient
extends ApiClientCore
## Client HTTP di Endstep. Facciata del nucleo Rust `ApiClientCore`, che fa la richiesta su un
## thread di rete: resta GDScript per il default `body = null` di `request` (e i test la estendono
## con dei fake). Con `bearer` manda `Authorization: Bearer` e nessun cookie, come il sito. La
## risposta è JSON solo se `content-type` contiene `json`.


static func from_config(cfg: ClientConfig) -> ApiClient:
	var c := ApiClient.new()
	c.base_url = cfg.base_url
	c.user_agent = cfg.user_agent
	return c


func request(method: int, path: String, body: Variant = null, bearer: String = "") -> ApiResult:
	return await start_request(method, path, body, bearer)
