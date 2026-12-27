class_name ClientConfig
extends RefCounted
## Configurazione del client: `res://config/endstep.cfg`, sovrascritta da `user://endstep.cfg`.

const RES_PATH := "res://config/endstep.cfg"
const USER_PATH := "user://endstep.cfg"

var base_url: String = "https://endstep.cc"
var ws_params: Dictionary = {}
var user_agent: String = ""


static func load_config() -> ClientConfig:
	var cfg := ConfigFile.new()
	var c := ClientConfig.new()
	cfg.load(RES_PATH)
	if FileAccess.file_exists(USER_PATH):
		var over := ConfigFile.new()
		if over.load(USER_PATH) == OK:
			for key in over.get_section_keys("endstep") if over.has_section("endstep") else PackedStringArray():
				cfg.set_value("endstep", key, over.get_value("endstep", key))
	c.base_url = str(cfg.get_value("endstep", "base_url", c.base_url))
	c.ws_params = {
		"mv": cfg.get_value("endstep", "mv", 1),
		"pv": cfg.get_value("endstep", "pv", 1),
		"build": str(cfg.get_value("endstep", "build", "")),
		"cap": str(cfg.get_value("endstep", "cap", "")),
		"gw": str(cfg.get_value("endstep", "gw", "")),
	}
	c.user_agent = "EndstepDesktop/%s" % str(ProjectSettings.get_setting("application/config/version", "0"))
	return c
