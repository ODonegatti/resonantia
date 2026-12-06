shader_type canvas_item;
render_mode blend_add;

// Feixes volumetricos prismáticos (god-rays) descendo da Rosacea sobre a arena.
// 100% compativel com WebGL2 (GL Compatibility).

uniform vec2 u_origin = vec2(0.5, 0.24);
uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_bass : hint_range(0.0, 1.0) = 0.4;
uniform float u_high : hint_range(0.0, 1.0) = 0.25;
uniform float u_section_intensity : hint_range(0.0, 1.0) = 0.35;
uniform float u_time = 0.0;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);

const vec3 COL_CYAN = vec3(0.0, 0.898, 1.0);
const vec3 COL_AMETHYST = vec3(0.659, 0.333, 0.969);
const vec3 COL_EMERALD = vec3(0.063, 0.725, 0.506);

void fragment() {
	vec2 delta = UV - u_origin;
	delta.x *= 1.7777; // Corrige proporcao 16:9 (1280/720)
	float dist = length(delta);
	float angle = (dist > 0.0001) ? atan(delta.y, delta.x) : 0.0;

	// Cone direcional suave apontando para baixo sobre o piso da arena
	float downward = smoothstep(-0.35, 0.65, sin(angle));

	// Feixes multiplos sobrepostos sem usar pow() com base negativa
	float ray_a = 0.5 + 0.5 * sin(angle * 11.0 + u_time * 0.22);
	float ray_b = 0.5 + 0.5 * sin(angle * 19.0 - u_time * 0.34);
	float ray_c = 0.5 + 0.5 * cos(angle * 7.0 + u_time * 0.14);
	float beam = (ray_a * ray_a) * 0.52 + (ray_b * ray_b) * 0.28 + (ray_c * ray_c) * 0.20;

	float radial_falloff = exp(-dist * 2.15) * smoothstep(0.04, 0.20, dist);
	float intensity = beam * radial_falloff * (0.32 + 0.68 * downward);
	intensity *= (0.11 + 0.16 * u_section_intensity + 0.19 * u_pulse + 0.08 * u_bass);

	// Dispersao cromatica sutil entre Ciano, Ametista e cor da secao ativa
	float tint_mix = 0.5 + 0.5 * sin(angle * 4.0 + u_time * 0.3);
	vec3 ray_color = mix(COL_AMETHYST, u_accent_color.rgb, 0.52);
	ray_color = mix(ray_color, COL_CYAN, tint_mix * (0.28 + 0.35 * u_high));
	ray_color = mix(ray_color, COL_EMERALD, (1.0 - tint_mix) * 0.12);

	COLOR = vec4(ray_color * intensity, clamp(intensity, 0.0, 0.65));
}
