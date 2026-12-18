////////////////////////////////////////
// Half-Res Temporally Upscaled Clouds //
// Renders into colortex14 (0.5 x 0.5) //
////////////////////////////////////////

//Common//
#include "/lib/common.glsl"

//////////Fragment Shader//////////Fragment Shader//////////Fragment Shader//////////
#ifdef FRAGMENT_SHADER

noperspective in vec2 texCoord;
flat in vec3 upVec, sunVec;

//Uniforms//
uniform int isEyeInWater;
uniform int frameCounter;

uniform float far, near;
uniform float viewWidth, viewHeight;
uniform float blindness;
uniform float darknessFactor;
uniform float frameTimeCounter;

uniform vec3 skyColor;
uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;

uniform sampler2D colortex14;
uniform sampler2D depthtex0;
uniform sampler2D noisetex;
#ifdef DISTANT_HORIZONS
	uniform int dhRenderDistance;
	uniform mat4 dhProjectionInverse;
	uniform sampler2D dhDepthTex0;
#endif

#ifdef CLOUDS_REIMAGINED
	uniform ivec2 eyeBrightness;
	uniform sampler2D colortex3;
	#ifdef REALTIME_SHADOWS
		uniform sampler2DShadow shadowtex0;
	#endif
#endif

//Common Variables//
float SdotU = dot(sunVec, upVec);
float sunFactor = SdotU < 0.0 ? clamp(SdotU + 0.375, 0.0, 0.75) / 0.75 : clamp(SdotU + 0.03125, 0.0, 0.0625) / 0.0625;
float sunVisibility = clamp(SdotU + 0.0625, 0.0, 0.125) / 0.125;
float sunVisibility2 = sunVisibility * sunVisibility;
float shadowTimeVar1 = abs(sunVisibility - 0.5) * 2.0;
float shadowTimeVar2 = shadowTimeVar1 * shadowTimeVar1;
float shadowTime = shadowTimeVar2 * shadowTimeVar2;
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);

ivec2 iView = ivec2(viewWidth + 0.5, viewHeight + 0.5);
vec2 view = vec2(viewWidth, viewHeight);

//Includes//
#include "/lib/util/spaceConversion.glsl"
#include "/lib/colors/skyColors.glsl"
#ifdef CLOUDS_ACTIVATE
	#include "/lib/atmospherics/clouds/mainClouds.glsl"
#endif
#ifdef ATM_COLOR_MULTS
	#include "/lib/colors/colorMultipliers.glsl"
#endif

void main() {
	vec4 clouds = vec4(0.0);

	#ifdef CLOUDS_ACTIVATE
		// Exact half-res pixel center (no spatial jitter -> zero checkerboard shimmer)
		vec2 fullUV = texCoord;
		ivec2 fullCoord = clamp(ivec2(fullUV * view), ivec2(0), iView - 1);

		float z0 = texelFetch(depthtex0, fullCoord, 0).r;
		if (z0 > 0.56) {
			vec4 screenPos = vec4(fullUV, z0, 1.0);
			vec4 viewPos = gbufferProjectionInverse * (screenPos * 2.0 - 1.0);
			viewPos /= viewPos.w;
			float lViewPos = length(viewPos.xyz);
			vec3 nViewPos = viewPos.xyz / max(lViewPos, 0.0001);
			vec3 playerPos = ViewToPlayer(viewPos.xyz);
			float skyFade = (z0 >= 1.0) ? 1.0 : clamp((length(playerPos.xz) / far - 0.8) * 5.0, 0.0, 1.0);

			#ifdef DISTANT_HORIZONS
				if (z0 >= 1.0) {
					float dhZ0 = texelFetch(dhDepthTex0, fullCoord, 0).r;
					if (dhZ0 < 1.0) {
						vec4 dhViewPos = dhProjectionInverse * (vec4(fullUV, dhZ0, 1.0) * 2.0 - 1.0);
						dhViewPos /= dhViewPos.w;
						viewPos = dhViewPos;
						lViewPos = length(viewPos.xyz);
						nViewPos = viewPos.xyz / max(lViewPos, 0.0001);
						playerPos = ViewToPlayer(viewPos.xyz);
						skyFade = clamp((length(playerPos.xz) / max(float(dhRenderDistance), far) - 0.85) * 6.0, 0.0, 1.0);
					}
				}
			#endif

			float dither = texture2D(noisetex, gl_FragCoord.xy / 128.0).b;
			#ifdef TAA
				dither = fract(dither + 1.61803398875 * mod(float(frameCounter), 3600.0));
			#endif

			float VdotU = dot(nViewPos, upVec);
			float VdotS = dot(nViewPos, sunVec);
			float cloudLinearDepth = 1.0;

			clouds = GetClouds(cloudLinearDepth, skyFade, playerPos, viewPos.xyz, lViewPos, VdotS, VdotU, dither);

			#ifdef ATM_COLOR_MULTS
				clouds.rgb *= GetAtmColorMult();
			#endif

			// Rotation-only sky-infinity temporal reprojection for silky-smooth dithered clouds
			#ifdef TAA
				vec3 worldDir = normalize(mat3(gbufferModelViewInverse) * nViewPos);
				vec3 prevViewDir = mat3(gbufferPreviousModelView) * worldDir;
				if (prevViewDir.z < -0.001) {
					vec4 prevClip = gbufferPreviousProjection * vec4(prevViewDir, 1.0);
					vec2 prevUV = prevClip.xy / prevClip.w * 0.5 + 0.5;
					if (all(greaterThan(prevUV, vec2(0.002))) && all(lessThan(prevUV, vec2(0.998)))) {
						vec4 prevClouds = texture2D(colortex14, prevUV);
						float alphaDiff = abs(prevClouds.a - clouds.a);
						if (alphaDiff <= 0.35) {
							float histWeight = 0.82 * (1.0 - smoothstep(0.15, 0.35, alphaDiff));
							clouds = mix(clouds, prevClouds, histWeight);
						}
					}
				}
			#endif
		}
	#endif

	/* RENDERTARGETS:14 */
	gl_FragData[0] = clouds;
}

#endif

//////////Vertex Shader//////////Vertex Shader//////////Vertex Shader//////////
#ifdef VERTEX_SHADER

noperspective out vec2 texCoord;
flat out vec3 upVec, sunVec;

void main() {
	gl_Position = ftransform();
	texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	upVec = normalize(gbufferModelView[1].xyz);
	sunVec = GetSunVector();
}

#endif
