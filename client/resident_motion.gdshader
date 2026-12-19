shader_type spatial;
render_mode cull_disabled, unshaded;

uniform float motion_seconds = 0.0;

varying vec3 cloth_dye;
varying vec4 authored;
varying float facet_light;

vec3 tilt_x(vec3 point, float radians) {
	float rot_c = cos(radians);
	float rot_s = sin(radians);
	return vec3(point.x, point.y * rot_c - point.z * rot_s,
		point.y * rot_s + point.z * rot_c);
}

void vertex() {
	cloth_dye = INSTANCE_CUSTOM.rgb;
	if (dot(cloth_dye, cloth_dye) < 0.0001) { cloth_dye = vec3(1.0); }
	authored = vec4(UV, UV2);

	// RGB remains the tribe color. Alpha packs an exact 11-bit unsigned
	// normalized mode/phase value (also exact in Compatibility's binary16).
	float motion_data = floor(INSTANCE_CUSTOM.a * 2048.0 + 0.5);
	float action = floor(motion_data * (1.0 / 256.0));
	float phase = fract(motion_data * (1.0 / 256.0)) * TAU;
	// CUSTOM0 stores part (+X arm, -X arm, +X leg, -X leg) and local pivot.
	float part = floor(CUSTOM0.x + 0.5);
	bool arm = part == 1.0 || part == 2.0;
	bool leg = part == 3.0 || part == 4.0;
	float side = part == 1.0 || part == 3.0 ? 1.0 : -1.0;
	vec3 pivot = CUSTOM0.yzw;
	float angle = 0.0;
	float body_lean = 0.0;
	float bob = 0.0;
	float height_scale = 1.0;
	float breathe = sin(motion_seconds * (TAU * 0.75) + phase);
	if (action == 1.0) {
		float motion = motion_seconds * (TAU * 2.5) + phase;
		float gait = sin(motion);
		angle = (leg ? 0.55 : -0.48) * side * gait;
		body_lean = 0.065;
		bob = 0.035 * (1.0 - cos(2.0 * motion));
	} else if (action == 2.0) { // Gather from the ground / a natural source.
		float gather = 0.5 + 0.5 * sin(motion_seconds * (TAU * 1.25) + phase);
		angle = arm ? -0.32 - (side > 0.0 ? 0.92 : 0.57) * gather : 0.0;
		body_lean = 0.09 + gather * 0.17;
		height_scale = 1.0 - gather * 0.055;
	} else if (action == 3.0) { // A back-and-forth craft/build gesture.
		float work = sin(motion_seconds * (TAU * 1.75) + phase);
		angle = arm ? -0.66 + 0.56 * work * side : 0.0;
		body_lean = 0.055 + 0.06 * work;
	} else if (action == 4.0) { // Bring one hand toward the face.
		float eat = 0.5 + 0.5 * sin(motion_seconds * TAU + phase);
		angle = arm && side > 0.0 ? -1.42 - 0.50 * eat : 0.0;
		body_lean = 0.06 * eat;
	} else if (action == 5.0) { // Relaxed, lower stance, still visibly breathing.
		height_scale = 0.87 + 0.014 * breathe;
		angle = arm ? 0.11 + 0.025 * breathe * side : 0.0;
	} else if (action == 6.0) { // Abstract ready posture, no authored strikes.
		height_scale = 0.96 + 0.012 * breathe;
		angle = arm ? -0.68 + 0.036 * breathe * side : 0.0;
	} else {
		height_scale = 1.0 + 0.013 * breathe;
		angle = arm ? 0.075 * breathe * side : 0.0;
	}
	if (arm || leg) {
		VERTEX = pivot + tilt_x(VERTEX - pivot, angle);
		NORMAL = tilt_x(NORMAL, angle);
	}
	// Keep feet on the ground. The weight prevents the fixed ankle from
	// translating forwards during a leaning gesture.
	float upper = smoothstep(0.18, 0.75, VERTEX.y);
	VERTEX.z += body_lean * VERTEX.y * upper;
	VERTEX.y = max(0.0, VERTEX.y * height_scale + bob * upper);
	vec3 scene_normal = normalize(mat3(MODEL_MATRIX) * tilt_x(NORMAL, -body_lean * upper));
	facet_light = 0.66 + 0.43 * max(0.0, dot(scene_normal, normalize(vec3(0.37, 0.84, 0.42))));
}

void fragment() {
	vec3 tint = mix(vec3(0.47), clamp(cloth_dye, vec3(0.0), vec3(1.0)), 0.71);
	if (all(greaterThan(cloth_dye, vec3(0.999)))) { tint = vec3(1.0); }
	ALBEDO = mix(authored.rgb, authored.rgb * tint, clamp(authored.a, 0.0, 1.0)) * facet_light;
}
