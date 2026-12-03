extends SceneTree

## Utilitario headless para regenerar o WAV deterministico de metronomo 120 BPM.
## Uso: godot_console --headless --audio-driver Dummy --path game --script res://scripts/audio/generate_metronome_cli.gd


const MetronomeAudioScript: GDScript = preload("res://scripts/audio/metronome_audio.gd")


func _init() -> void:
	var err: Error = MetronomeAudioScript.save_default_wav()
	if err != OK:
		push_error("Falha ao salvar metronome_120bpm.wav (codigo %d)." % err)
		quit(1)
		return
	print("[OK] Gerado %s com sucesso." % MetronomeAudioScript.DEFAULT_WAV_PATH)
	quit(0)
