extends Node

signal vfx_ready
const VFX_CACHE := "user://generated-vfx"
const VFX_MAX_BYTES := 524288
const RecipeRules := preload("res://scripts/recipe_rules.gd")

var _vfx_textures := {}
var _vfx_loading := {}
var _recipe_rules := RecipeRules.new()

const SPRITE_CACHE := "user://atlas-icons"
const CREDENTIAL_STORE := "user://creator-access.cfg"
const WEB_CREDENTIAL := "world-override.playtest-key"

var endpoint := "http://127.0.0.1:8765"
var key := ""

func _ready() -> void:
	if OS.has_environment("WORLD_OVERRIDE_CREATOR_URL"):
		endpoint = OS.get_environment("WORLD_OVERRIDE_CREATOR_URL").trim_suffix("/")
	if OS.has_environment("WORLD_OVERRIDE_KEY"):
		key = OS.get_environment("WORLD_OVERRIDE_KEY")
	if OS.has_feature("web") and not OS.has_environment("WORLD_OVERRIDE_CREATOR_URL"):
		var origin: Variant = JavaScriptBridge.eval("window.location.origin", true)
		if origin is String:
			endpoint = origin
	if key.is_empty():
		if OS.has_feature("web"):
			var storage := JavaScriptBridge.get_interface("localStorage")
			if storage != null:
				var saved: Variant = storage.getItem(WEB_CREDENTIAL)
				if saved is String:
					key = saved
		else:
			var store := ConfigFile.new()
			if store.load(CREDENTIAL_STORE) == OK and store.get_value("creator", "endpoint", "") == endpoint:
				key = str(store.get_value("creator", "key", ""))

func check_key(value: String) -> Dictionary:
	var pattern := RegEx.create_from_string("^[A-Za-z0-9_-]{43}$")
	if pattern.search(value) == null:
		return {"error": "invalid_key"}
	key = value
	var response: Array = await _request("/v1/quota", HTTPClient.METHOD_GET, "")
	if response.is_empty() or response[0] != HTTPRequest.RESULT_SUCCESS:
		return {"error": "creator_unavailable"}
	if response[1] == 401:
		return {"error": "invalid_key"}
	var data: Variant = JSON.parse_string(response[3].get_string_from_utf8())
	if response[1] != 200 or not data is Dictionary or not data.has("remaining"):
		return {"error": "creator_unavailable"}
	return data

func remember_key() -> bool:
	if OS.has_feature("web"):
		var storage := JavaScriptBridge.get_interface("localStorage")
		if storage == null:
			return false
		storage.setItem(WEB_CREDENTIAL, key)
		return true
	var store := ConfigFile.new()
	store.set_value("creator", "endpoint", endpoint)
	store.set_value("creator", "key", key)
	return store.save(CREDENTIAL_STORE) == OK

func forget_key() -> void:
	key = ""
	if OS.has_feature("web"):
		var storage := JavaScriptBridge.get_interface("localStorage")
		if storage != null:
			storage.removeItem(WEB_CREDENTIAL)
		return
	if FileAccess.file_exists(CREDENTIAL_STORE):
		DirAccess.remove_absolute(CREDENTIAL_STORE)

func preview(prompt: String, balance: int, request_id: String, previous: Variant, context: Dictionary = {}, run_id := "", player: Dictionary = {}) -> Dictionary:
	var query := {"version": 1, "request_id": request_id, "prompt": prompt, "balance": balance}
	if not context.is_empty():
		query["context"] = context
	if previous != null:
		query["previous"] = previous
	if not run_id.is_empty():
		query["run_id"] = run_id
	if not player.is_empty():
		query["player"] = player
	return await _creator_call(query)

func run_history(run_id: String) -> Dictionary:
	return await _creator_call({"version": 1, "op": "history", "run_id": run_id})

func report_state(run_id: String, state: Dictionary) -> void:
	await _creator_call({"version": 1, "op": "client_state", "run_id": run_id, "state": state})

func deliveries(run_id: String, context: Dictionary) -> Dictionary:
	return await _creator_call({"version": 1, "op": "deliveries", "run_id": run_id, "context": context})

func confirm_run(run_id: String, request_id: String) -> Dictionary:
	return await _creator_call({"version": 1, "op": "confirm", "run_id": run_id, "request_id": request_id})

func record_trial(run_id: String, result: Dictionary) -> Dictionary:
	var body := {"version": 1, "op": "trial_result", "run_id": run_id,
		"request_id": result.request_id, "attempt_id": result.attempt_id, "cleared": result.cleared,
		"collected": int(result.collected), "elapsed_ms": int(result.elapsed_ms)}
	return await _creator_call(body)

func _creator_call(query: Dictionary) -> Dictionary:
	var result: Array = await _request("/v1/preview", HTTPClient.METHOD_POST, JSON.stringify(query))
	if result.is_empty() or result[0] != HTTPRequest.RESULT_SUCCESS:
		return {"error": "creator_unavailable"}
	var parsed: Variant = JSON.parse_string(result[3].get_string_from_utf8())
	return parsed if parsed is Dictionary else {"error": "invalid_response"}

func icon(sprite_id: int) -> Texture2D:
	var cached := "%s/%d.png" % [SPRITE_CACHE, sprite_id]
	if FileAccess.file_exists(cached):
		var local := _decode_icon(FileAccess.get_file_as_bytes(cached))
		if local != null:
			return local
	var result: Array = await _request("/v1/sprites/%d.png" % sprite_id, HTTPClient.METHOD_GET, "")
	if result.is_empty() or result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
		return null
	var texture := _decode_icon(result[3])
	if texture != null and DirAccess.make_dir_recursive_absolute(SPRITE_CACHE) == OK:
		var file := FileAccess.open(cached, FileAccess.WRITE)
		if file != null:
			file.store_buffer(result[3])
	return texture

func _decode_icon(bytes: PackedByteArray) -> Texture2D:
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK or image.get_size() != Vector2i(16, 16):
		return null
	return ImageTexture.create_from_image(image)

func effect_sheet(asset: Dictionary) -> Texture2D:
	if not _recipe_rules.valid_vfx_asset(asset):
		return null
	var id: String = asset.id
	if _vfx_loading.has(id):
		while _vfx_loading.has(id):
			await vfx_ready
		return _vfx_textures.get(id)
	if _vfx_textures.has(id):
		return _vfx_textures[id]
	var path := "%s/%s.png" % [VFX_CACHE, id]
	_vfx_loading[id] = true
	var texture: Texture2D
	if FileAccess.file_exists(path):
		texture = _decode_effect(FileAccess.get_file_as_bytes(path), asset)
	if texture == null:
		var result := await _request("/v1/vfx/%s.png" % id, HTTPClient.METHOD_GET, "", VFX_MAX_BYTES)
		if not result.is_empty() and result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200:
			texture = _decode_effect(result[3], asset)
			if texture != null and DirAccess.make_dir_recursive_absolute(VFX_CACHE) == OK:
				var file := FileAccess.open(path, FileAccess.WRITE)
				if file != null:
					file.store_buffer(result[3])
	if texture != null:
		if _vfx_textures.size() >= 24:
			_vfx_textures.erase(_vfx_textures.keys().front())
		_vfx_textures[id] = texture
	_vfx_loading.erase(id)
	vfx_ready.emit()
	return texture

func _decode_effect(bytes: PackedByteArray, asset: Dictionary) -> Texture2D:
	if bytes.size() < 24 or bytes.size() > VFX_MAX_BYTES:
		return null
	var expected := Vector2i(int(asset.width) * int(asset.columns),
		int(asset.height) * ceili(float(asset.frames) / float(asset.columns)))
	var width := (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19]
	var height := (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23]
	if Vector2i(width, height) != expected:
		return null
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK or image.get_size() != expected:
		return null
	return ImageTexture.create_from_image(image)

func _request(path: String, method: HTTPClient.Method, payload: String, max_bytes: int = 131072) -> Array:
	if key.is_empty() or not _valid_endpoint():
		return []
	var request := HTTPRequest.new()
	request.timeout = 55.0
	request.max_redirects = 0
	request.body_size_limit = max_bytes
	add_child(request)
	var headers := PackedStringArray(["Authorization: Bearer " + key])
	if method == HTTPClient.METHOD_POST:
		headers.append("Content-Type: application/json")
	var error := request.request(endpoint + path, headers, method, payload)
	if error != OK:
		request.queue_free()
		return []
	var result: Array = await request.request_completed
	request.queue_free()
	return result

func _valid_endpoint() -> bool:
	if endpoint.begins_with("https://"):
		return true
	var loopback := RegEx.create_from_string("^http://127\\.0\\.0\\.1(:[0-9]{1,5})?$")
	return loopback.search(endpoint) != null
