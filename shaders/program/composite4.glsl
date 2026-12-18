////////////////////////////////////////
// Complementary Reimagined by EminGT //
////////////////////////////////////////

//Common//
#include "/lib/common.glsl"

//Varyings//
varying vec2 texCoord;

//////////Fragment Shader//////////Fragment Shader//////////Fragment Shader//////////
#ifdef FRAGMENT_SHADER

//Uniforms//
uniform float viewWidth, viewHeight;

uniform sampler2D colortex0;

//Pipeline Constants//
const bool colortex0MipmapEnabled = true;

//Common Functions//
// 13-tap Jimenez (Call of Duty) hardware-bilinear downsample filter (3.77x fewer fetches than 7x7)
vec3 BloomTile(float lod, vec2 offset, vec2 rescale) {
	vec3 bloom = vec3(0.0);
	float scale = exp2(lod);
	vec2 coord = (texCoord - offset) * scale;
	float padding = 0.5 + 0.005 * scale;

	if (abs(coord.x - 0.5) < padding && abs(coord.y - 0.5) < padding) {
		vec2 d = rescale * scale;
		vec2 d2 = d * 2.0;

		vec3 c  = texture2D(colortex0, coord).rgb;
		vec3 i0 = texture2D(colortex0, coord + vec2(-d.x, -d.y)).rgb;
		vec3 i1 = texture2D(colortex0, coord + vec2( d.x, -d.y)).rgb;
		vec3 i2 = texture2D(colortex0, coord + vec2(-d.x,  d.y)).rgb;
		vec3 i3 = texture2D(colortex0, coord + vec2( d.x,  d.y)).rgb;

		vec3 e0 = texture2D(colortex0, coord + vec2(-d2.x,  0.0 )).rgb;
		vec3 e1 = texture2D(colortex0, coord + vec2( d2.x,  0.0 )).rgb;
		vec3 e2 = texture2D(colortex0, coord + vec2( 0.0 , -d2.y)).rgb;
		vec3 e3 = texture2D(colortex0, coord + vec2( 0.0 ,  d2.y)).rgb;

		vec3 o0 = texture2D(colortex0, coord + vec2(-d2.x, -d2.y)).rgb;
		vec3 o1 = texture2D(colortex0, coord + vec2( d2.x, -d2.y)).rgb;
		vec3 o2 = texture2D(colortex0, coord + vec2(-d2.x,  d2.y)).rgb;
		vec3 o3 = texture2D(colortex0, coord + vec2( d2.x,  d2.y)).rgb;

		if (lod < 2.5) {
			float wc  = 0.125   / (1.0 + GetLuminance(c));
			float wi0 = 0.125   / (1.0 + GetLuminance(i0));
			float wi1 = 0.125   / (1.0 + GetLuminance(i1));
			float wi2 = 0.125   / (1.0 + GetLuminance(i2));
			float wi3 = 0.125   / (1.0 + GetLuminance(i3));
			float we0 = 0.0625  / (1.0 + GetLuminance(e0));
			float we1 = 0.0625  / (1.0 + GetLuminance(e1));
			float we2 = 0.0625  / (1.0 + GetLuminance(e2));
			float we3 = 0.0625  / (1.0 + GetLuminance(e3));
			float wo0 = 0.03125 / (1.0 + GetLuminance(o0));
			float wo1 = 0.03125 / (1.0 + GetLuminance(o1));
			float wo2 = 0.03125 / (1.0 + GetLuminance(o2));
			float wo3 = 0.03125 / (1.0 + GetLuminance(o3));

			float wSum = wc + wi0 + wi1 + wi2 + wi3 + we0 + we1 + we2 + we3 + wo0 + wo1 + wo2 + wo3;
			bloom = (c * wc
			       + i0 * wi0 + i1 * wi1 + i2 * wi2 + i3 * wi3
			       + e0 * we0 + e1 * we1 + e2 * we2 + e3 * we3
			       + o0 * wo0 + o1 * wo1 + o2 * wo2 + o3 * wo3) / max(wSum, 1e-6);
		} else {
			bloom = c * 0.125
			      + (i0 + i1 + i2 + i3) * 0.125
			      + (e0 + e1 + e2 + e3) * 0.0625
			      + (o0 + o1 + o2 + o3) * 0.03125;
		}
	}

	return pow(bloom / 128.0, vec3(0.25));
}

//Includes//

//Program//
void main() {
    vec3 blur = vec3(0.0);

    #ifdef BLOOM
        vec2 rescale = 1.0 / vec2(1920.0, 1080.0);

        #if defined OVERWORLD || defined END
            blur += BloomTile(2.0, vec2(0.0      , 0.0   ), rescale);
            blur += BloomTile(3.0, vec2(0.0      , 0.26  ), rescale);
            blur += BloomTile(4.0, vec2(0.135    , 0.26  ), rescale);
            blur += BloomTile(5.0, vec2(0.2075   , 0.26  ), rescale) * 0.8;
            blur += BloomTile(6.0, vec2(0.135    , 0.3325), rescale) * 0.8;
            blur += BloomTile(7.0, vec2(0.160625 , 0.3325), rescale) * 0.6;
            blur += BloomTile(8.0, vec2(0.1784375, 0.3325), rescale) * 0.4;
        #else
            blur += BloomTile(2.0, vec2(0.0      , 0.0   ), rescale);
            blur += BloomTile(3.0, vec2(0.0      , 0.26  ), rescale);
            blur += BloomTile(4.0, vec2(0.135    , 0.26  ), rescale);
            blur += BloomTile(5.0, vec2(0.2075   , 0.26  ), rescale);
            blur += BloomTile(6.0, vec2(0.135    , 0.3325), rescale);
            blur += BloomTile(7.0, vec2(0.160625 , 0.3325), rescale);
            blur += BloomTile(8.0, vec2(0.1784375, 0.3325), rescale) * 0.6;
        #endif
    #endif

    /* DRAWBUFFERS:3 */
	gl_FragData[0] = vec4(blur, 1.0);
}

#endif

//////////Vertex Shader//////////Vertex Shader//////////Vertex Shader//////////
#ifdef VERTEX_SHADER

//Uniforms//

//Attributes//

//Common Variables//

//Common Functions//

//Includes//

//Program//
void main() {
	texCoord = gl_MultiTexCoord0.xy;
	
	gl_Position = ftransform();
}

#endif
