shader_type spatial;
render_mode cull_disabled, unshaded;

uniform float motion_seconds = 0.0;
varying vec3 cloth_dye;
varying vec4 authored;
varying float facet_light;
const float PI_VALUE = 3.14159265;
vec3 tilt_x(vec3 p, float a) {
	float c=cos(a);float s=sin(a);return vec3(p.x,p.y*c-p.z*s,p.y*s+p.z*c);
}
vec3 tilt_y(vec3 p, float a) {
	float c=cos(a);float s=sin(a);return vec3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c);
}
vec3 tilt_z(vec3 p, float a) {
	float c=cos(a);float s=sin(a);return vec3(p.x*c-p.y*s,p.x*s+p.y*c,p.z);
}
void vertex() {
	cloth_dye=INSTANCE_CUSTOM.rgb;
	if(dot(cloth_dye,cloth_dye)<0.0001){cloth_dye=vec3(1.0);}
	authored=vec4(UV,UV2);
	// Sixteen modes × 128 samples fit exact 11-bit half-float packing.
	float code=floor(INSTANCE_CUSTOM.a*2048.0+0.5);
	float action=floor(code/128.0);
	float step_index=mod(code,128.0);
	float phase=step_index/128.0*TAU;
	float progress=step_index/127.0;
	float part=floor(CUSTOM0.x+0.5);
	bool effect=part==5.0;
	bool arm=part==1.0||part==2.0||effect;
	bool leg=part==3.0||part==4.0;
	float side=part==1.0||part==3.0||effect?1.0:-1.0;
	vec3 pivot=CUSTOM0.yzw;
	float hip=CUSTOM1.x;
	float knee_y=CUSTOM1.y;
	float elbow_y=CUSTOM1.z;
	float shoulder=CUSTOM1.w;
	float angle=0.0;
	float joint_angle=0.0;
	float arm_yaw=0.0;
	float arm_roll=0.0;
	float body_lean=0.0;
	float root_tilt=0.0;
	float root_twist=0.0;
	float root_y=0.0;
	float bob=0.0;
	float height_scale=1.0;
	float breathe=sin(motion_seconds*(TAU*0.75)+phase);
	if(action==1.0||action==12.0){
		bool run=action==12.0;
		float gait_clock=motion_seconds*(TAU*(run?3.75:2.5))+phase;
		float gait=sin(gait_clock);
		angle=(leg?(run?0.83:0.55):(run?-0.72:-0.48))*side*gait;
		joint_angle=leg?max(0.0,-side*gait)*(run?1.0:0.52):(run?-0.55:-0.14);
		body_lean=run?0.16:0.065;
		bob=(run?0.075:0.035)*(1.0-cos(2.0*gait_clock));
	}else if(action==2.0){
		float g=0.5+0.5*sin(motion_seconds*(TAU*1.25)+phase);
		angle=arm?-0.35-(side>0.0?0.80:0.51)*g:-0.11*g;
		joint_angle=arm?-0.55*g:0.25*g;
		body_lean=0.19+g*0.36;root_y=-0.04*g;
	}else if(action==3.0){
		float w=sin(motion_seconds*(TAU*1.75)+phase);
		angle=arm?-0.66+0.56*w*side:0.0;
		joint_angle=arm?-0.45-0.3*w*side:0.0;
		body_lean=0.055+0.06*w;
	}else if(action==4.0){
		float eat=0.5+0.5*sin(motion_seconds*TAU+phase);
		angle=arm&&side>0.0?-0.70-0.35*eat:0.0;
		joint_angle=arm&&side>0.0?-1.0-0.50*eat:0.0;
		body_lean=0.06*eat;
	}else if(action==5.0){
		height_scale=0.87+0.014*breathe;
		angle=arm?0.11+0.025*breathe*side:0.0;
	}else if(action==6.0){
		height_scale=0.96+0.012*breathe;angle=arm?-0.60+0.036*breathe*side:-0.08;
		joint_angle=arm?-0.35:0.16;
	}else if(action==7.0){ // Timed fictional slash gesture; no simulated damage.
		float prep=smoothstep(0.0,0.24,progress);
		float sweep=smoothstep(0.24,0.65,progress);
		float back=smoothstep(0.65,1.0,progress);
		float stroke=prep*(1.0-sweep);
		float follow=sweep*(1.0-back);
		angle=arm?(side>0.0?-0.65-1.55*stroke+0.25*follow:-0.52):-0.09*follow;
		joint_angle=arm?(side>0.0?-0.32-0.50*stroke:-0.38):0.15*follow;
		arm_yaw=arm&&side>0.0?(0.85*stroke-0.95*follow):0.0;
		arm_roll=arm&&side>0.0?(-0.42*stroke+0.22*follow):0.0;
		body_lean=0.23*follow-0.10*stroke;
		root_tilt=-0.10*follow;root_y=-0.02*follow;
	}else if(action==8.0){ // Recoil, recover; only a matching native hit.
		float recoil=sin(clamp(progress,0.0,1.0)*PI_VALUE);
		angle=arm?-0.34-0.45*recoil:0.18*recoil;
		joint_angle=arm?-0.55*recoil:0.34*recoil;
		arm_roll=arm?side*0.25*recoil:0.0;
		body_lean=-0.25*recoil;root_tilt=0.25*recoil;root_y=-0.07*recoil;
	}else if(action==9.0){ // Bounded nonliving fall visual, not a live actor.
		float fall=smoothstep(0.0,1.0,progress);
		root_tilt=-PI_VALUE*0.5*fall;
		root_y=0.135*sin(fall*PI_VALUE*0.5);
		angle=arm?0.38*sin(fall*PI_VALUE):0.12*sin(fall*PI_VALUE);
		joint_angle=arm?-0.20:0.28*sin(fall*PI_VALUE);
		arm_roll=arm?side*0.35*fall:0.0;
	}else if(action==10.0||action==14.0||(action==15.0&&step_index>=64.0)){ // Sleep / lying down.
		float blend=action==15.0?1.0-smoothstep(0.0,1.0,mod(step_index,64.0)/63.0):(action==14.0?smoothstep(0.0,1.0,progress):1.0);
		root_tilt=-PI_VALUE*0.5*blend;
		root_twist=PI_VALUE*0.46*blend;
		root_y=max(0.11,shoulder*0.94)*sin(blend*PI_VALUE*0.5);
		angle=arm?(side>0.0?-0.42:0.12)*blend:-0.55*blend;
		joint_angle=arm?(side>0.0?-0.80:-0.30)*blend:0.88*blend;
		arm_roll=arm?side*0.30*blend:0.0;
		height_scale=1.0+0.008*breathe*blend;
	}else if(action==11.0||action==13.0||action==15.0){ // Seated rest / sit down.
		float blend=action==15.0?1.0-smoothstep(0.0,1.0,step_index/63.0):(action==13.0?smoothstep(0.0,1.0,progress):1.0);
		angle=leg?-PI_VALUE*0.46*blend:-0.48*blend;
		joint_angle=leg?0.50*blend:-0.56*blend;
		root_y=-hip*0.74*blend;
		body_lean=0.07*blend+0.016*breathe*blend;
	}else{
		height_scale=1.0+0.013*breathe;
		angle=arm?0.075*breathe*side:0.0;
	}
	// A second articulation bends the lower part around the actual per-race
	// knee/elbow ring, then rotates the entire limb around its parent joint.
	if(arm||leg){
		float j_y=leg?knee_y:elbow_y;
		vec3 j=leg?vec3(pivot.x/0.94+0.006*side,j_y,0.017):vec3(side*(shoulder+0.030),j_y,0.003);
		// Continuous bend at the shared joint ring avoids a separate moving seam.
		float lower=1.0-smoothstep(j_y-0.045,j_y+0.035,VERTEX.y);
		VERTEX=j+tilt_x(VERTEX-j,joint_angle*lower);
		NORMAL=tilt_x(NORMAL,joint_angle*lower);
		VERTEX=pivot+tilt_z(tilt_y(tilt_x(VERTEX-pivot,angle),arm_yaw),arm_roll);
		NORMAL=tilt_z(tilt_y(tilt_x(NORMAL,angle),arm_yaw),arm_roll);
	}
	float upper=smoothstep(0.18,0.75,VERTEX.y);
	VERTEX.z+=body_lean*VERTEX.y*upper;
	VERTEX.y=VERTEX.y*height_scale+bob*upper;
	VERTEX=tilt_x(tilt_y(VERTEX,root_twist),root_tilt);
	VERTEX.y=max(0.0,VERTEX.y+root_y);
	vec3 scene_normal=normalize(mat3(MODEL_MATRIX)*tilt_x(tilt_y(NORMAL,root_twist),root_tilt-body_lean*upper));
	facet_light=0.66+0.43*max(0.0,dot(scene_normal,normalize(vec3(0.37,0.84,0.42))));
	// Stylized fictional slash streak, shown solely during the native one-shot.
	// No functional weapon or inventory item is created.
	if(effect){
		float visible=smoothstep(0.16,0.32,progress)*(1.0-smoothstep(0.67,0.88,progress));
		if(action!=7.0 || visible<=0.01){VERTEX=vec3(0.0);}
		facet_light=0.8+0.5*visible;
	}
}
void fragment(){
	vec3 tint=mix(vec3(0.47),clamp(cloth_dye,vec3(0.0),vec3(1.0)),0.71);
	if(all(greaterThan(cloth_dye,vec3(0.999)))){tint=vec3(1.0);}
	ALBEDO=mix(authored.rgb,authored.rgb*tint,clamp(authored.a,0.0,1.0))*facet_light;
}
