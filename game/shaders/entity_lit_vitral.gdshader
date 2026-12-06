shader_type canvas_item;
render_mode unshaded;

// Shader de Iluminacao 2.5D PBR + Textura Pictorica para Entidades (otimizado 60 FPS WebGL2).

uniform float u_lighting_enabled : hint_range(0.0, 1.0) = 1.0;
uniform float u_web_fast : hint_range(0.0, 1.0) = 0.0;
uniform float u_entity_width = 56.0;
uniform float u_entity_height = 84.0;
uniform float u_center_y_offset = -38.0;
uniform float u_material_mode : hint_range(0.0, 2.0) = 0.0;
uniform float u_time = 0.0;
uniform vec4 u_floor_bounce_color : source_color = vec4(0.32, 0.22, 0.65, 1.0);
uniform float u_y_scale = 0.82;
uniform int u_light_count = 8;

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
	if (src.a <= 0.002 || u_lighting_enabled <= 0.01 || src.a < 0.78) {
		COLOR = src;
	} else {
		vec3 albedo = src.rgb;
		float max_c = max(albedo.r, max(albedo.g, albedo.b));
		float min_c = min(albedo.r, min(albedo.g, albedo.b));
		float sat = (max_c > 0.001) ? ((max_c - min_c) / max_c) : 0.0;

		float is_ink = 1.0 - smoothstep(0.05, 0.12, max_c);
		float is_white_core = smoothstep(0.84, 0.96, min_c);
		float is_jewel = smoothstep(0.42, 0.72, sat) * smoothstep(0.45, 0.78, max_c);
		float is_brass = smoothstep(0.60, 0.80, albedo.r) * smoothstep(0.40, 0.60, albedo.g) * (1.0 - smoothstep(0.32, 0.52, albedo.b));
		float is_emissive = max(is_white_core, is_jewel * mix(0.75, 1.0, step(0.5, u_material_mode)));

		float nx = clamp(v_local_pos.x / max(u_entity_width * 0.52, 8.0), -0.92, 0.92);
		float ny = clamp((v_local_pos.y - u_center_y_offset) / max(u_entity_height * 0.54, 10.0), -0.92, 0.92);
		float nz = sqrt(max(0.08, 1.0 - (nx * nx * 0.72 + ny * ny * 0.45)));

		// Ruido pictorico no Desktop; no perfil WebGL2 rapido usa normal limpa (zero hash/noise por pixel!)
		float g1 = (u_web_fast > 0.5) ? 0.0 : (vnoise(v_local_pos * 0.26) - 0.5);
		float bump_amt = mix(0.22, 0.34, step(0.5, u_material_mode));
		vec3 surf_n = normalize(vec3(nx + g1 * bump_amt, ny * 0.75 - g1 * bump_amt * 0.7, nz));
		vec3 view_dir = vec3(0.0, 0.22, 0.975);

		vec3 textured_albedo = albedo * (1.0 + g1 * mix(0.14, 0.08, is_ink));

		vec3 diffuse_sum = vec3(0.0);
		vec3 spec_sum = vec3(0.0);
		vec3 rim_sum = vec3(0.0);

		float roughness = mix(mix(0.46, 0.20, is_brass), 0.16, is_jewel);
		if (u_material_mode > 0.5) {
			roughness = mix(roughness, 0.18, 0.55);
		}
		float shininess = mix(68.0, 12.0, roughness);
		float ndotv = max(dot(surf_n, view_dir), 0.0);
		float inv_v = 1.0 - ndotv;
		float fresnel_edge = inv_v * inv_v * sqrt(max(inv_v, 0.0001));

		float pixel_z = max(4.0, -v_local_pos.y);
		float inv_y_scale = 1.0 / max(u_y_scale, 0.1);
		float spec_mul = mix(0.28, 1.02, max(is_brass, is_jewel));

		int max_l = (u_web_fast > 0.5) ? min(u_light_count, 3) : min(u_light_count, 8);
		for (int i = 0; i < 8; i++) {
			if (i >= max_l) {
				break;
			}
			vec4 lp = u_light_pos[i];
			vec4 lc = u_light_col[i];
			if (lc.a <= 0.001 || lp.w <= 1.0) {
				continue;
			}
			float rad_lim = lp.w * 1.15;
			vec3 delta_3d = vec3(
				lp.x - v_world_pos.x,
				(lp.y - v_world_pos.y) * inv_y_scale,
				lp.z - pixel_z
			);
			float dist2 = dot(delta_3d, delta_3d);
			float max_r2 = rad_lim * rad_lim;
			if (dist2 >= max_r2) {
				continue;
			}
			float dist = sqrt(dist2);
			vec3 l_dir = delta_3d / max(dist, 0.001);

			float norm_d2 = dist2 / max_r2;
			float atten = 1.0 - norm_d2;
			atten = (atten * atten) / (1.0 + norm_d2 * 0.95);

			float ndotl = dot(surf_n, l_dir);
			float wrap_diff = clamp((ndotl + 0.32) * 0.7575, 0.0, 1.0);
			vec3 rad = lc.rgb * lc.a * atten;

			diffuse_sum += rad * wrap_diff;
			rim_sum += rad * (fresnel_edge * smoothstep(-0.20, 0.65, ndotl));

			vec3 half_v = normalize(l_dir + view_dir);
			float ndoth = max(dot(surf_n, half_v), 0.0);
			if (ndoth > 0.18) {
				float sp = 0.0;
				if (u_web_fast > 0.5) {
					float s2 = ndoth * ndoth;
					float s4 = s2 * s2;
					sp = s4 * s4;
				} else {
					sp = pow(ndoth, shininess);
				}
				spec_sum += rad * (sp * spec_mul);
			}
		}

		float bottom_mask = smoothstep(-0.15, 0.85, ny);
		vec3 floor_gi = u_floor_bounce_color.rgb * bottom_mask * (0.20 + 0.14 * fresnel_edge);

		float top_sculpt = clamp(0.84 - ny * 0.22, 0.62, 1.12);
		vec3 lit_armor = textured_albedo * (0.30 * top_sculpt + diffuse_sum * 0.86)
			+ spec_sum * mix(vec3(0.88, 0.94, 1.0), textured_albedo * 1.45, is_brass) * 0.72
			+ rim_sum * mix(0.56, 0.76, step(0.5, u_material_mode))
			+ floor_gi * textured_albedo * 1.35;

		vec3 backlit_glass = textured_albedo * (0.76 * top_sculpt + diffuse_sum * 0.48)
			+ spec_sum * 0.78
			+ rim_sum * 0.56;

		vec3 body_col = mix(lit_armor, backlit_glass, clamp(is_jewel * 0.82 + step(1.5, u_material_mode) * 0.22, 0.0, 1.0));
		vec3 ink_col = textured_albedo * 0.76 + rim_sum * 0.08;
		vec3 composed = mix(body_col, ink_col, is_ink);

		float hdr_boost = 1.0 + (1.0 - is_ink) * (is_emissive * mix(0.24, 0.28, step(1.5, u_material_mode)) + is_white_core * 0.16);
		composed *= hdr_boost;

		COLOR = vec4(mix(src.rgb, composed, u_lighting_enabled), src.a);
	}
}
