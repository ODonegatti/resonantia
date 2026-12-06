class_name TestArtRaytracedLighting
extends RefCounted

## Suite headless da Pipeline de Iluminacao 2.5D PBR + Sombras Raytraced (WebGL2 Compatibility):
## - HDR 2D habilitado no project.godot (rendering/viewport/hdr_2d = true)
## - CathedralLightingRig: WorldEnvironment HDR isolado da UI (canvas_max_layer = 0),
##   CanvasModulate noturno, 8 PointLight2D (Rosacea com sombras PCF13 + 4 Braseiros + Orfeu + Cristal + Boss),
##   sincronizacao de uniforms no piso PBR e em todos os entity_lit_vitral.gdshader, e toggle ON/OFF limpo.
## - CathedralArena e ArtShowcase instanciam com zero erros e zero vazamentos.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("art_lighting_hdr2d_and_cathedral_arena_rig", func() -> void:
		_test_arena_lighting(tree, h)
	)
	h.run_test("art_lighting_showcase_five_entities_and_toggle", func() -> void:
		_test_showcase_lighting(tree, h)
	)


static func _test_arena_lighting(tree: SceneTree, h: TestHarness) -> void:
	var hdr_2d: bool = bool(ProjectSettings.get_setting("rendering/viewport/hdr_2d", false))
	h.expect(hdr_2d, "rendering/viewport/hdr_2d deve estar habilitado para HDR Bloom 2D")

	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.lighting_rig != null, "CathedralArena deve possuir CathedralLightingRig")
	h.expect(arena.post_fx_rect != null and arena.post_fx_rect.material is ShaderMaterial, "CathedralArena deve possuir CathedralPostFx com ShaderMaterial")

	var rig: CathedralLightingRig = arena.lighting_rig
	h.expect(rig.lighting_enabled, "Pipeline de iluminacao PBR deve iniciar ativa")
	h.expect(rig.world_env != null and rig.world_env.environment != null, "WorldEnvironment deve existir no CathedralLightingRig")
	if rig.world_env != null and rig.world_env.environment != null:
		h.expect(rig.world_env.environment.background_mode == Environment.BG_CANVAS, "WorldEnvironment deve usar BG_CANVAS")
		h.expect(rig.world_env.environment.background_canvas_max_layer == 0, "WorldEnvironment deve isolar UI (canvas_max_layer == 0)")
		h.expect(rig.world_env.environment.glow_enabled, "HDR Glow deve estar ativo")
	h.expect(rig.canvas_modulate != null, "CanvasModulate deve estar presente")
	h.expect(rig.get_point_light_count() == 8, "Esperados 8 PointLight2D (Rosacea + 4 Braseiros + Orfeu + Cristal + Boss), obtidos %d" % rig.get_point_light_count())
	h.expect(rig.get_brazier_positions().size() == 4, "Devem existir 4 Braseiros Goticos fisicos na borda da arena")
	h.expect(rig.rosacea_light != null and rig.rosacea_light.shadow_enabled, "RosaceaKeyLight deve projetar sombras PCF13 reais")

	# Materiais PBR 3D-normal aplicados ao Orfeu e ao Eco de Cristal + LightOccluder2D nos pes
	h.expect(arena.knight.visual_rig.material is ShaderMaterial, "OrfeuVisualRig deve possuir ShaderMaterial PBR (entity_lit_vitral)")
	h.expect(arena.training_crystal.material is ShaderMaterial, "TrainingCrystal deve possuir ShaderMaterial PBR (entity_lit_vitral)")
	h.expect(arena.knight.get_node_or_null("FootLightOccluder") is LightOccluder2D, "PrismaticKnight deve possuir FootLightOccluder")
	h.expect(arena.training_crystal.get_node_or_null("FootLightOccluder") is LightOccluder2D, "TrainingCrystal deve possuir FootLightOccluder")

	# Passo de clock sincroniza uniforms de luz 3D e oclusores no piso
	arena.step_manual_clock(8.0, 0.016)
	var floor_mat: ShaderMaterial = arena.arena_floor.get_shader_material()
	h.expect_approx(float(floor_mat.get_shader_parameter("u_lighting_enabled")), 1.0, 0.01, "Piso PBR deve receber u_lighting_enabled=1.0")

	# Toggle OFF e ON restaura corretamente CanvasModulate, Glow e PostFx
	rig.toggle_lighting()
	h.expect(not rig.lighting_enabled, "toggle_lighting deve desativar pipeline PBR")
	h.expect(rig.canvas_modulate.color == Color.WHITE, "Com luz OFF, CanvasModulate deve voltar para Color.WHITE")
	h.expect(not arena.post_fx_rect.visible, "Com luz OFF, CathedralPostFx deve ocultar")
	rig.toggle_lighting()
	h.expect(rig.lighting_enabled and arena.post_fx_rect.visible, "toggle_lighting deve reativar pipeline PBR")

	tree.root.remove_child(arena)
	arena.free()


static func _test_showcase_lighting(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/ui/ArtShowcase.tscn")
	var showcase: ArtShowcase = (packed as PackedScene).instantiate() as ArtShowcase
	tree.root.add_child(showcase)

	h.expect(showcase.lighting_rig != null and showcase.lighting_rig.lighting_enabled, "ArtShowcase deve iniciar com CathedralLightingRig ativo")
	h.expect(showcase.orfeu_rig.material is ShaderMaterial, "Orfeu no ArtShowcase deve ter material PBR")
	h.expect(showcase.training_crystal.material is ShaderMaterial, "Cristal no ArtShowcase deve ter material PBR")
	h.expect(showcase.shard_rig.material is ShaderMaterial, "Shard no ArtShowcase deve ter material PBR")
	h.expect(showcase.prisma_rig.material is ShaderMaterial, "Prisma no ArtShowcase deve ter material PBR")
	h.expect(showcase.seraph_rig.material is ShaderMaterial, "Serafim no ArtShowcase deve ter material PBR")

	showcase.set_showcase_mode(ArtShowcase.MODE_DROP)
	showcase.step_showcase(0.05)
	h.expect(showcase.lighting_rig.feature_light.energy > 0.5, "No modo DROP do ArtShowcase, luz solar do Serafim deve brilhar forte")

	var toggled_off: bool = showcase.toggle_lighting()
	h.expect(not toggled_off, "ArtShowcase.toggle_lighting deve desligar iluminacao para comparacao A/B")
	var toggled_on: bool = showcase.toggle_lighting()
	h.expect(toggled_on, "ArtShowcase.toggle_lighting deve religar iluminacao")

	tree.root.remove_child(showcase)
	showcase.free()
