shader_type canvas_item;
// Angoli arrotondati delle carte (come le carte vere, circa il 4,5% della larghezza), con bordo
// antialiasato. `aspect` = larghezza / altezza del rettangolo disegnato.

uniform float radius = 0.045;
uniform float aspect = 0.716;
// Solo per gli effetti (carta che muore): 0 = colori normali, 1 = scala di grigi scurita.
uniform float gray = 0.0;

void fragment() {
	// COLOR contiene già il colore della texture (filtro e mipmap del CanvasItem).
	// Coordinate in unità di larghezza: x in [0, 1], y in [0, 1 / aspect].
	vec2 size = vec2(1.0, 1.0 / aspect);
	vec2 p = UV * size;
	vec2 q = abs(p - size * 0.5) - (size * 0.5 - vec2(radius));
	float d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
	float aa = max(fwidth(d), 1e-5);
	COLOR.a *= clamp(0.5 - d / aa, 0.0, 1.0);
	float l = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
	COLOR.rgb = mix(COLOR.rgb, vec3(l * 0.6), gray);
}
