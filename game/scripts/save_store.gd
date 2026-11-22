extends RefCounted

const PATH := "user://district-slice-v1.json"
const STARTING_BALANCE := 38

var memory_only := false
var data := {"balance": STARTING_BALANCE, "lights": [], "opened": false, "stage": 0}

func ensure_run_id() -> String:
	var existing: Variant = data.get("run_id")
	if existing is String and RegEx.create_from_string("^[a-f0-9]{32}$").search(existing) != null:
		return existing
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var state := data.duplicate(true)
	state.run_id = id
	if not update(state):
		data.run_id = id
	return id

func load_game() -> void:
	if memory_only or not FileAccess.file_exists(PATH):
		return
	var stored: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if stored is Dictionary and stored.get("lights") is Array and stored.get("balance") is float and stored.get("stage") is float:
		data = stored

func update(state: Dictionary) -> bool:
	if memory_only:
		data = state
		return true
	var temporary := PATH + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(state))
	file.flush()
	if file.get_error() != OK:
		file.close()
		DirAccess.remove_absolute(temporary)
		return false
	file.close()
	if DirAccess.rename_absolute(temporary, PATH) != OK:
		DirAccess.remove_absolute(temporary)
		return false
	data = state
	return true
