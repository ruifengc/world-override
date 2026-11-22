extends AudioStreamPlayer

const SCORE_PATH := "res://assets/audio/neon-after-rain.ogg"

func _ready() -> void:
	var score := load(SCORE_PATH) as AudioStreamOggVorbis
	score.loop = true
	stream = score
	volume_db = -15.0
	play()

func _exit_tree() -> void:
	stop()
	stream = null
