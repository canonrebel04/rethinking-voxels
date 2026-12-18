////////////////////////////////////////
// Half-Resolution Volumetric Lighting //
// Renders into colortex13 (0.5 x 0.5) //
////////////////////////////////////////

//Common//
#include "/lib/common.glsl"

//////////Fragment Shader//////////Fragment Shader//////////Fragment Shader//////////
#ifdef FRAGMENT_SHADER

flat in float vlFactor;
noperspective in vec2 texCoord;
flat in vec3 upVec, sunVec;

//Uniforms//
uniform int isEyeInWater;
uniform int frameCounter;

uniform float viewWidth, viewHeight;
uniform float frameTimeCounter;
uniform float far, near;
uniform float blindness;
uniform float darknessFactor;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform vec3 skyColor;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;

uniform sampler2D colortex0;
uniform sampler2D colortex3;
uniform sampler2D colortex13;
uniform sampler2D depthtex0;
uniform sampler2D depthtex1;
uniform sampler2D noisetex;
#ifdef DISTANT_HORIZONS
	uniform mat4 dhProjectionInverse;
	uniform sampler2D dhDepthTex0;
#endif

#ifdef LIGHTSHAFTS_ACTIVE
	uniform sampler2D shadowtex0;
	uniform sampler2DShadow shadowtex1;
	uniform sampler2D shadowcolor1;
#endif

#ifndef PER_BLOCK_LIGHT
	#define PER_BLOCK_LIGHT
#endif

vec2 view = vec2(viewWidth, viewHeight);
ivec2 iView = ivec2(viewWidth + 0.5, viewHeight + 0.5);

//Common Variables//
float SdotU = dot(sunVec, upVec);
float sunFactor = SdotU < 0.0 ? clamp(SdotU + 0.375, 0.0, 0.75) / 0.75 : clamp(SdotU + 0.03125, 0.0, 0.0625) / 0.0625;

#if defined LIGHTSHAFTS_ACTIVE || (defined NETHER && defined VOLUMETRIC_BLOCKLIGHT)
	float sunVisibility = clamp(SdotU + 0.0625, 0.0, 0.125) / 0.125;
	float sunVisibility2 = sunVisibility * sunVisibility;
	float shadowTimeVar1 = abs(sunVisibility - 0.5) * 2.0;
	float shadowTimeVar2 = shadowTimeVar1 * shadowTimeVar1;
	float shadowTime = shadowTimeVar2 * shadowTimeVar2;
	float vlTime = min(abs(SdotU) - 0.05, 0.15) / 0.15;

	#ifdef OVERWORLD
		vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
	#else
		vec3 lightVec = sunVec;
	#endif

	#ifdef END
		#include "/lib/atmospherics/enderBeams.glsl"
	#endif
	#include "/lib/atmospherics/volumetricLight.glsl"
	#ifdef ATM_COLOR_MULTS
		#include "/lib/colors/colorMultipliers.glsl"
	#endif
#endif

float GetLinearDepthVL(float depth) {
	return (2.0 * near) / (far + near - depth * (far - near));
}

void main() {
	// Exact half-res pixel center (zero 2x2 checkerboard jitter shimmer)
	ivec2 halfCoord = ivec2(gl_FragCoord.xy);
	ivec2 fullCoord = min(halfCoord * 2, iView - 1);
	vec2 fullUV = (vec2(fullCoord) + 0.5) / view;

	float z0 = texelFetch(depthtex0, fullCoord, 0).r;
	float z1 = texelFetch(depthtex1, fullCoord, 0).r;
	float linZ1 = GetLinearDepthVL(z1);

	vec4 volumetricLight = vec4(0.0);

	#if defined LIGHTSHAFTS_ACTIVE || (defined NETHER && defined VOLUMETRIC_BLOCKLIGHT)
		vec3 color = texelFetch(colortex0, fullCoord, 0).rgb;
		float vlFactorM = vlFactor;
		vec3 translucentMult = 1.0 - texelFetch(colortex3, fullCoord, 0).rgb;

		vec4 screenPos = vec4(fullUV, z0, 1.0);
		vec4 viewPos = gbufferProjectionInverse * (screenPos * 2.0 - 1.0);
		viewPos /= viewPos.w;
		vec3 nViewPos = normalize(viewPos.xyz);

		#if defined OVERWORLD && defined REALTIME_SHADOWS || defined END
			float VdotL = dot(nViewPos, lightVec);
			float VdotU = dot(nViewPos, upVec);
		#else
			float VdotL = 0.0;
			float VdotU = 0.0;
		#endif

		float dither = texture2D(noisetex, fullUV * view / 128.0).b;
		#ifdef TAA
			dither = fract(dither + 1.61803398875 * mod(float(frameCounter), 3600.0));
		#endif

		vec4 screenPos1 = vec4(fullUV, z1, 1.0);
		vec4 viewPos1 = gbufferProjectionInverse * (screenPos1 * 2.0 - 1.0);
		viewPos1 /= viewPos1.w;
		#ifdef DISTANT_HORIZONS
			if (z1 >= 1.0) {
				float dhZ0 = texelFetch(dhDepthTex0, fullCoord, 0).r;
				if (dhZ0 < 1.0) {
					vec4 dhViewPos = dhProjectionInverse * (vec4(fullUV, dhZ0, 1.0) * 2.0 - 1.0);
					dhViewPos /= dhViewPos.w;
					if (length(dhViewPos.xyz) < length(viewPos1.xyz)) {
						viewPos1 = dhViewPos;
					}
				}
			}
		#endif
		float lViewPos1 = length(viewPos1.xyz);

		volumetricLight = GetVolumetricLight(color, vlFactorM, translucentMult, lViewPos1, nViewPos, VdotL, VdotU, fullUV, z0, z1, dither);

		#ifdef ATM_COLOR_MULTS
			volumetricLight.rgb *= GetAtmColorMult();
		#endif

		// Depth-validated matrix temporal reprojection removes volumetric dither noise during motion
		vec4 prevWorldPos = gbufferModelViewInverse * viewPos1 + vec4(cameraPosition - previousCameraPosition, 0.0);
		vec4 prevClip = gbufferPreviousProjection * (gbufferPreviousModelView * prevWorldPos);
		if (prevClip.w > 0.0001) {
			vec2 prevUV = prevClip.xy / prevClip.w * 0.5 + 0.5;
			if (all(greaterThan(prevUV, vec2(0.002))) && all(lessThan(prevUV, vec2(0.998)))) {
				vec4 prevVL = texture2D(colortex13, prevUV);
				float depthDiff = abs(prevVL.a - linZ1) / max(linZ1, 0.001);
				if (depthDiff < 0.08) {
					volumetricLight.rgb = mix(volumetricLight.rgb, prevVL.rgb, 0.76);
				}
			}
		}
	#endif

	/* RENDERTARGETS:13 */
	gl_FragData[0] = vec4(volumetricLight.rgb, linZ1);
}

#endif

//////////Vertex Shader//////////Vertex Shader//////////Vertex Shader//////////
#ifdef VERTEX_SHADER

flat out float vlFactor;
noperspective out vec2 texCoord;
flat out vec3 upVec, sunVec;

#if LIGHTSHAFT_BEHAVIOUR == 1 || defined END
	uniform float viewWidth, viewHeight;
	uniform sampler2D colortex4;
#endif

void main() {
	gl_Position = ftransform();
	texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

	upVec = normalize(gbufferModelView[1].xyz);
	sunVec = GetSunVector();

	#if LIGHTSHAFT_BEHAVIOUR == 1 || defined END
		vlFactor = texelFetch(colortex4, ivec2(viewWidth - 1.0, viewHeight - 1.0), 0).a;
	#else
		#if LIGHTSHAFT_BEHAVIOUR == 2
			vlFactor = 0.0;
		#elif LIGHTSHAFT_BEHAVIOUR == 3
			vlFactor = 1.0;
		#endif
	#endif
}

#endif
