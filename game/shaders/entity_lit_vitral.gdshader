shader_type canvas_item;
render_mode unshaded;

// Shader de Iluminacao 2.5D PBR + Textura Pictorica para Entidades (Orfeu, Cristal, Shard, Prisma, Serafim).
// Resolve o aspecto "linha feita por script" aplicando:
// - Normal 3D esculpida a partir das coordenadas locais (v_local_pos) + micro-relevo organico de metal/tinta
// - Iluminacao real das 8 luzes da arena (Rosacea fria + 4 Braseiros quentes + luzes dinamicas)
// - Rim-light Fresnel quente/frio (Hades II / Replaced / Curse of the Dead Gods)
// - Luz rebatida do piso (GI) nos pes/manto + emissao HDR para o Bloom fisico do WorldEnvironment.
// 100% WebGL2 Compatibility (sem CanvasGroup, sem bugs de light() no GL Compatibility).

uniform float u_lighting_enabled : hint_range(0.0, 1.0) = 1.0;
uniform float u_entity_width = 56.0;
uniform float u_entity_height = 84.0;
uniform float u_center_y_offset = -38.0;
// 0.0 = Orfeu (armadura obsidiana + manto + latao + lamina HDR)
// 1.0 = Cristal / Inimigo Vitral (Eco de Cristal, Shard, Prisma — translucidez + reflexo cristalino)
// 2.0 = Boss Monumental (Serafim da Rosacea — asas retroiluminadas + aneis metalicos + olho solar HDR)
uniform float u_material_mode : hint_range(0.0, 2.0) = 0.0;
uniform float u_time = 0.0;
uniform vec4 u_floor_bounce_color : source_color = vec4(0.32, 0.22, 0.65, 1.0);
uniform float u_y_scale = 0.82;

uniform vec4 u_light_pos[8];
uniform vec4 u_light_col[8];

varying vec2 v_world_pos;
varying vec2 v_local_pos;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	v_local_pos = VERTEX;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec4 src = COLOR;
	if (src.a <= 0.002 || u_lighting_enabled <= 0.01) {
		COLOR = src;
	} else {
		// Sombras de chao e cones translucidos (alpha < 0.78) nao recebem sombreamento 3D de torso
		if (src.a < 0.78) {
			COLOR = src;
		} else {
			vec3 albedo = src.rgb;
			float max_c = max(albedo.r, max(albedo.g, albedo.b));
			float min_c = min(albedo.r, min(albedo.g, albedo.b));
			float sat = (max_c > 0.001) ? ((max_c - min_c) / max_c) : 0.0;
			float luma = dot(albedo, vec3(0.299, 0.587, 0.114));

			// Classificacao automatica de material PBR por cor
			float is_ink = 1.0 - smoothstep(0.05, 0.12, max_c);
			float is_white_core = smoothstep(0.84, 0.96, min_c);
			float is_jewel = smoothstep(0.42, 0.72, sat) * smoothstep(0.45, 0.78, max_c);
			// Latao dourado (vermelho alto, verde medio, azul baixo)
			float is_brass = smoothstep(0.60, 0.80, albedo.r) * smoothstep(0.40, 0.60, albedo.g) * (1.0 - smoothstep(0.32, 0.52, albedo.b));
			float is_emissive = max(is_white_core, is_jewel * mix(0.75, 1.0, step(0.5, u_material_mode)));

			// 1. Coordenadas normalizadas do volume da entidade -> Normal 3D esculpida!
			float nx = clamp(v_local_pos.x / max(u_entity_width * 0.52, 8.0), -0.92, 0.92);
			float ny = clamp((v_local_pos.y - u_center_y_offset) / max(u_entity_height * 0.54, 10.0), -0.92, 0.92);
			float nz_sq = max(0.08, 1.0 - (nx * nx * 0.72 + ny * ny * 0.45));
			float nz = sqrt(nz_sq);

			// 2. Micro-relevo pictorico / metal martelado / fibra de manto (elimina aspecto plano de vetor!)
			vec2 grain_coord = v_local_pos * 0.24;
			float g1 = vnoise(grain_coord) - 0.5;
			float g2 = vnoise(grain_coord * 2.1 + vec2(4.7, 9.2)) - 0.5;
			float brush_grain = (g1 * 0.65 + g2 * 0.35);

			float bump_amt = mix(0.22, 0.34, step(0.5, u_material_mode));
			vec3 surf_n = normalize(vec3(nx + g1 * bump_amt, ny * 0.75 + g2 * bump_amt, nz));
			vec3 view_dir = normalize(vec3(0.0, 0.22, 0.975));

			// Varia o albedo sutilmente com textura pictorica de pincel/tinta (nunca uniforme demais)
			vec3 textured_albedo = albedo * (1.0 + brush_grain * mix(0.14, 0.08, is_ink));

			// 3. Avaliacao 3D de todas as 8 luzes da Catedral (Rosacea + 4 Braseiros + Entidades)
			vec3 diffuse_sum = vec3(0.0);
			vec3 spec_sum = vec3(0.0);
			vec3 rim_sum = vec3(0.0);

			float roughness = mix(0.46, 0.20, is_brass);
			roughness = mix(roughness, 0.16, is_jewel);
			if (u_material_mode > 0.5) {
				roughness = mix(roughness, 0.18, 0.55);
			}
			float shininess = mix(72.0, 12.0, roughness);
			float fresnel_edge = pow(max(1.0 - max(dot(surf_n, view_dir), 0.0), 0.0001), 2.3);

			// Altura 3D aproximada deste pixel acima do chao
			float pixel_z = max(4.0, -v_local_pos.y);

			for (int i = 0; i < 8; i++) {
				vec4 lp = u_light_pos[i];
				vec4 lc = u_light_col[i];
				if (lc.a <= 0.001 || lp.w <= 1.0) {
					continue;
				}
				vec3 delta_3d = vec3(
					lp.x - v_world_pos.x,
					(lp.y - v_world_pos.y) / u_y_scale,
					lp.z - pixel_z
				);
				float dist = length(delta_3d);
				vec3 l_dir = delta_3d / max(dist, 0.001);

				float norm_d = dist / (lp.w * 1.15);
				float atten = clamp(1.0 - norm_d * norm_d, 0.0, 1.0);
				atten = atten * atten / (1.0 + norm_d * norm_d * 0.95);

				// Wrapped Half-Lambert (modelagem dramatica de armadura/capa sem chapar sombras)
				float ndotl = dot(surf_n, l_dir);
				float wrap_diff = clamp((ndotl + 0.32) / 1.32, 0.0, 1.0);

				vec3 half_v = normalize(l_dir + view_dir);
				float ndoth = max(dot(surf_n, half_v), 0.0);
				float spec = pow(max(ndoth, 0.0001), shininess) * mix(0.28, 1.05, max(is_brass, is_jewel));

				// Rim-light recortado apenas no lado voltado para a luz (quente dos braseiros, frio da Rosacea!)
				float side_facing = smoothstep(-0.20, 0.65, ndotl);
				float rim = fresnel_edge * side_facing;

				vec3 rad = lc.rgb * lc.a * atten;
				diffuse_sum += rad * wrap_diff;
				spec_sum += rad * spec;
				rim_sum += rad * rim;
			}

			// 4. Luz Rebatida do Piso de Vitral (Fake Raytraced GI de baixo para cima)
			float bottom_mask = smoothstep(-0.15, 0.85, ny);
			vec3 floor_gi = u_floor_bounce_color.rgb * bottom_mask * (0.20 + 0.14 * fresnel_edge);

			// 5. Composicao final por classe de material
			// Gradiente vertical 3D (ombros/elmo mais iluminados, base/botas mais ancoradas na sombra)
			float top_sculpt = clamp(0.84 - ny * 0.22, 0.62, 1.12);
			vec3 lit_armor = textured_albedo * (0.30 * top_sculpt + diffuse_sum * 0.86)
				+ spec_sum * mix(vec3(0.88, 0.94, 1.0), textured_albedo * 1.45, is_brass) * 0.72
				+ rim_sum * mix(0.56, 0.76, step(0.5, u_material_mode))
				+ floor_gi * textured_albedo * 1.35;

			// Translucent backlit stained glass para cristais/asas
			vec3 backlit_glass = textured_albedo * (0.76 * top_sculpt + diffuse_sum * 0.48)
				+ spec_sum * 0.78
				+ rim_sum * 0.56;

			vec3 body_col = mix(lit_armor, backlit_glass, clamp(is_jewel * 0.82 + step(1.5, u_material_mode) * 0.22, 0.0, 1.0));

			// Preserva tinta preta aveludada (e a pupila ogival do Serafim!) sempre nitida
			vec3 ink_col = textured_albedo * 0.76 + rim_sum * 0.08;
			vec3 composed = mix(body_col, ink_col, is_ink);

			// Impulso HDR controlado APENAS nos picos luminosos (nunca estoura a pupila escura!)
			float hdr_boost = 1.0 + (1.0 - is_ink) * (is_emissive * mix(0.24, 0.28, step(1.5, u_material_mode)) + is_white_core * 0.16);
			composed *= hdr_boost;

			vec3 out_rgb = mix(src.rgb, composed, u_lighting_enabled);
			COLOR = vec4(out_rgb, src.a);
		}
	}
}
