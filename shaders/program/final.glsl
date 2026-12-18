////////////////////////////////////////
// Complementary Reimagined by EminGT //
////////////////////////////////////////

//Common//
#include "/lib/common.glsl"

//////////Fragment Shader//////////Fragment Shader//////////Fragment Shader//////////
#ifdef FRAGMENT_SHADER
#ifndef IS_IRIS
	#ifdef IRIS_FEATURE_ENTITY_TRANSLUCENT
		#define OLD
	#endif
	#include "/lib/misc/irisRequired.glsl"
#else
noperspective in vec2 texCoord;

//Uniforms//
uniform int frameCounter;
uniform float viewWidth, viewHeight;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform sampler2D shadowcolor0;
uniform sampler2D colortex3;

#ifdef UNDERWATER_DISTORTION
	uniform int isEyeInWater;

	uniform float frameTimeCounter;
#endif

//SSBOs//
#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"

//Pipeline Constants//
#include "/lib/pipelineSettings.glsl"

//Common Variables//

//Common Functions//
#if IMAGE_SHARPENING > 0
	vec2 viewD = 1.0 / vec2(viewWidth, viewHeight);

	// AMD RCAS (Robust Contrast Adaptive Sharpening) - crisp detail with zero edge halo ringing
	void SharpenImage(inout vec3 color, vec2 texCoordM) {
		vec3 n = texture2D(colortex3, texCoordM + vec2( 0.0,      viewD.y)).rgb;
		vec3 s = texture2D(colortex3, texCoordM + vec2( 0.0,     -viewD.y)).rgb;
		vec3 e = texture2D(colortex3, texCoordM + vec2( viewD.x,  0.0    )).rgb;
		vec3 w = texture2D(colortex3, texCoordM + vec2(-viewD.x,  0.0    )).rgb;

		float lC = GetLuminance(color);
		float lN = GetLuminance(n);
		float lS = GetLuminance(s);
		float lE = GetLuminance(e);
		float lW = GetLuminance(w);

		float mnL = min(lC, min(min(lN, lS), min(lE, lW)));
		float mxL = max(lC, max(max(lN, lS), max(lE, lW)));

		float peak = min(0.025 * float(IMAGE_SHARPENING), 0.16);
		float hitMin = mnL / max(4.0 * mxL, 0.0001);
		float hitMax = (1.0 - mxL) / min(4.0 * mnL - 4.0, -0.0001);
		float lobe = max(-hitMin, hitMax);
		float weight = clamp(lobe, -peak, 0.0);

		color = clamp((color + (n + s + e + w) * weight) / (1.0 + 4.0 * weight), vec3(0.0), vec3(1.0));
	}
#endif

//Includes//
#ifdef MC_ANISOTROPIC_FILTERING
	#include "/lib/util/textRendering.glsl"

	void beginTextM(int textSize, vec2 offset) {
		beginText(ivec2(vec2(viewWidth, viewHeight) * texCoord) / textSize, ivec2(0 + offset.x, viewHeight / textSize - offset.y));
		text.bgCol = vec4(0.0);
	}
#endif

//Program//
//#define DEBUG_COLORTEX colortex12
//uniform sampler2D DEBUG_COLORTEX;
void main() {
	vec2 texCoordM = texCoord;

	#ifdef UNDERWATER_DISTORTION
		if (isEyeInWater == 1)
			texCoordM += WATER_REFRACTION_INTENSITY * 0.00035 * sin((texCoord.x + texCoord.y) * 25.0 + frameTimeCounter * 3.0);
	#endif

	vec3 color = texture2D(colortex3, texCoordM).rgb;

	#if IMAGE_SHARPENING > 0
		SharpenImage(color, texCoordM);
	#endif

	//clear SSBOs
	if (gl_FragCoord.x + gl_FragCoord.y < 1.5) {
		#ifdef ACCURATE_RT
			numFaces = 0;
		#endif
		numLights = 0;
		gbufferPreviousModelViewInverse = gbufferModelViewInverse;
		gbufferPreviousProjectionInverse = gbufferProjectionInverse;
	}

	//color = texelFetch(DEBUG_COLORTEX, ivec2(gl_FragCoord.xy), 0).rgb;
	#ifdef MC_ANISOTROPIC_FILTERING
		color.rgb = mix(color.rgb, vec3(0.0), 0.75);

		beginTextM(8, vec2(6, 10));
		text.fgCol = vec4(1.0, 0.0, 0.0, 1.0);
		printString((_I, _m, _p, _o, _r, _t, _a, _n, _t, _space, _I, _s, _s, _u, _e, _space));
		endText(color.rgb);

		beginTextM(4, vec2(15, 30));
		printLine();
		text.fgCol = vec4(1.0, 1.0, 1.0, 1.0);
		printString((
			_P, _l, _e, _a, _s, _e, _space, _g, _o, _space, _t, _o, _space,
			_E, _S, _C, _space, _minus, _space, _O, _p, _t, _i, _o, _n, _s, _space, _minus, _space
		));
		printLine();
		printString((
			_V, _i, _d, _e, _o, _space, _S, _e, _t, _t, _i, _n, _g, _s, _space, _minus, _space,
			_Q, _u, _a, _l, _i, _t, _y, _space, _minus, _space
		));
		printLine();
		printString((
			_a, _n, _d, _space, _d, _i, _s, _a, _b, _l, _e, _space,
			_A, _n, _i, _s, _o, _t, _r, _o, _p, _i, _c, _space, _F, _i, _l, _t, _e, _r, _i, _n, _g, _dot
		));
		endText(color.rgb);
	#endif

	/* DRAWBUFFERS:0 */
	gl_FragData[0] = vec4(color, 1.0);
	if (gl_FragCoord.x < -1000) {
		gl_FragData[0] = texelFetch(shadowcolor0, texelCoord, 0);
	}
}

#endif
#endif
//////////Vertex Shader//////////Vertex Shader//////////Vertex Shader//////////
#ifdef VERTEX_SHADER

noperspective out vec2 texCoord;

//Uniforms//

//Attributes//

//Common Variables//

//Common Functions//

//Includes//

//Program//
void main() {
	gl_Position = ftransform();
	texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
}

#endif
