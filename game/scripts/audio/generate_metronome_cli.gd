extends SceneTree

## Utilitario headless para regenerar o WAV deterministico normalizado de metronomo 120 BPM
## tanto em game/assets/audio/metronome_120bpm.wav quanto no espelho web/assets/demos/spike-120bpm.wav.
## Uso: godot_console --headless --audio-driver Dummy --path game --script res://scripts/audio/generate_metronome_cli.gd

const MetronomeAudioScript: GDScript = preload("res://scripts/audio/metronome_audio.gd")


func _init() -> void:
	var err_game: Error = MetronomeAudioScript.save_default_wav()
	if err_game != OK:
		push_error("Falha ao salvar metronome_120bpm.wav (codigo %d)." % err_game)
		quit(1)
		return
	print("[OK] Gerado %s com sucesso." % MetronomeAudioScript.DEFAULT_WAV_PATH)

	var err_web: Error = MetronomeAudioScript.save_web_demo_wav()
	if err_web != OK:
		push_error("Falha ao salvar espelho web/assets/demos/spike-120bpm.wav (codigo %d)." % err_web)
		quit(1)
		return
	print("[OK] Gerado espelho web %s com sucesso." % MetronomeAudioScript.WEB_DEMO_WAV_PATH)
	quit(0)
