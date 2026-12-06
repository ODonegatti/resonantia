shader_type canvas_item;
render_mode blend_add, unshaded;

// Feixes volumetricos arquitetonicos (god-rays) descendo da Rosacea sobre a plataforma 3/4.
// Inspiracao: Curse of the Dead Gods / Blasphemous. 100% WebGL2 Compatibility.

uniform vec2 u_origin = vec2(0.5, 0.25);
uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_bass : hint_range(0.0, 1.0) = 0.4;
uniform float u_high : hint_range(0.0, 1.0) = 0.25;
uniform float u_section_intensity : hint_range(0.0, 1.0) = 0.35;
uniform float u_time = 0.0;
uniform float u_web_fast : hint_range(0.0, 1.0) = 0.0;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);

const vec3 COL_CYAN = vec3(0.0, 0.898, 1.0);
const vec3 COL_AMETHYST = vec3(0.659, 0.333, 0.969);
const vec3 COL_AMBER = vec3(0.961, 0.620, 0.043);

void fragment() {
	// Early-exit rapido fora do cone da Rosacea (economiza pixels fora da area de luz)
	if (u_web_fast < 0.5 && (abs(UV.x - u_origin.x) > 0.42 || UV.y < 0.05)) {
		discard;
	}
	vec2 delta = UV - u_origin;
	delta.x *= 1.7777;
	float dist = length(delta);
	float angle = (dist > 0.0001) ? atan(delta.y, delta.x) : 0.0;

	// Cone direcional focado para baixo (feixes atravessando a Rosacea ate o piso)
	float downward = smoothstep(-0.12, 0.72, sin(angle));
	float side_cone = smoothstep(0.18, 0.88, 1.0 - abs(cos(angle)) * 0.82);

	// Raios com contraste mais recortado (perfil WebGL2 usa 1 harmonica e falloff racional sem exp)
	float s1 = 0.5 + 0.5 * sin(angle * 16.0 + u_time * 0.14);
	float ray_sharp;
	float radial_falloff;
	if (u_web_fast > 0.5) {
		ray_sharp = smoothstep(0.40, 0.90, s1);
		float att = 1.0 / (1.0 + dist * 2.25);
		radial_falloff = att * att * smoothstep(0.04, 0.20, dist);
	} else {
		float s2 = 0.5 + 0.5 * sin(angle * 28.0 - u_time * 0.22);
		ray_sharp = smoothstep(0.42, 0.92, s1 * 0.68 + s2 * 0.32);
		radial_falloff = exp(-dist * 1.65) * smoothstep(0.04, 0.20, dist);
	}
	float intensity = ray_sharp * radial_falloff * downward * side_cone;
	intensity *= (0.18 + 0.24 * u_section_intensity + 0.26 * u_pulse + 0.10 * u_bass);

	// Dispersao prismatica controlada entre cor da secao, Ciano e toque Ambar no DROP
	float prism_split = 0.5 + 0.5 * sin(angle * 6.0 + 0.8);
	vec3 ray_color = mix(COL_AMETHYST, u_accent_color.rgb, 0.58);
	ray_color = mix(ray_color, COL_CYAN, prism_split * (0.24 + 0.34 * u_high));
	ray_color = mix(ray_color, COL_AMBER, (1.0 - prism_split) * u_section_intensity * 0.18);

	COLOR = vec4(ray_color * intensity, clamp(intensity, 0.0, 0.55));
}
