shader_type spatial;
render_mode cull_disabled, specular_disabled;
uniform float motion_seconds = 0.0;
varying vec3 animal_pigment;
vec3 turn_x(vec3 p,float a){float c=cos(a),s=sin(a);return vec3(p.x,c*p.y-s*p.z,s*p.y+c*p.z);}
vec3 turn_y(vec3 p,float a){float c=cos(a),s=sin(a);return vec3(c*p.x+s*p.z,p.y,-s*p.x+c*p.z);}
void vertex(){
	animal_pigment=vec3(UV,UV2.x);
	float joint = CUSTOM0.x;
	vec3 pivot = CUSTOM0.yzw;
	float activity = INSTANCE_CUSTOM.y;
	float phase = motion_seconds * 6.2831853 * (activity > 0.75 ? 4.0 : 2.0) + INSTANCE_CUSTOM.x*6.2831853;
	float walking = step(0.1,activity);
	if(joint>0.5 && joint<4.5){
		float sign_dir = (joint==1.0 || joint==4.0) ? 1.0 : -1.0;
		float angle = sin(phase)*sign_dir*mix(0.35,0.68,step(0.75,activity))*walking;
		VERTEX = pivot+turn_x(VERTEX-pivot,angle);
		NORMAL = turn_x(NORMAL,angle);
	}
	if(joint>4.5){
		float angle = sin(phase)*mix(0.20,0.55,walking);
		VERTEX=pivot+turn_y(VERTEX-pivot,angle);
		NORMAL=turn_y(NORMAL,angle);
	}
	VERTEX.y+=walking*abs(sin(phase))*0.025;
}
void fragment(){ALBEDO=animal_pigment;ROUGHNESS=0.88;}
