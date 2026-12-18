////////////////////////////////////////
// Complementary Reimagined by EminGT //
// Composite1: Full-Res VL Upsample & //
// Refraction + Bloom Fog Combine     //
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
uniform float far, near;

uniform vec3 cameraPosition;

uniform mat4 gbufferProjectionInverse;

uniform sampler2D colortex0;
uniform sampler2D colortex4;
uniform sampler2D colortex13;
uniform sampler2D depthtex0;
uniform sampler2D depthtex1;

#if WATER_QUALITY >= 2
	uniform float frameTimeCounter;
	uniform mat4 gbufferProjection;
	uniform mat4 gbufferModelViewInverse;
	uniform sampler2D colortex1;
	uniform sampler2D noisetex;
#endif

#if defined AUTO_EXPOSURE || (defined OVERWORLD && LIGHTSHAFT_BEHAVIOUR == 1 && defined REALTIME_SHADOWS)
	uniform float frameTimeSmooth;
#endif

#if defined OVERWORLD && LIGHTSHAFT_BEHAVIOUR == 1 && defined REALTIME_SHADOWS
	uniform mat4 shadowModelViewInverse;
	uniform mat4 shadowProjectionInverse;
	uniform sampler2D shadowtex0;
#endif

//Pipeline Constants//
const bool colortex0MipmapEnabled = true;

vec2 view = vec2(viewWidth, viewHeight);
ivec2 iView = ivec2(viewWidth + 0.5, viewHeight + 0.5);
ivec2 halfView = max(iView / 2, ivec2(1));

//Common Variables//
float SdotU = dot(sunVec, upVec);
float sunFactor = SdotU < 0.0 ? clamp(SdotU + 0.375, 0.0, 0.75) / 0.75 : clamp(SdotU + 0.03125, 0.0, 0.0625) / 0.0625;

//Includes//
#include "/lib/atmospherics/fog/waterFog.glsl"

#if defined BLOOM_FOG && !defined MOTION_BLURRING
	#include "/lib/atmospherics/fog/bloomFog.glsl"
#endif

#if WATER_QUALITY >= 2
	vec3 ViewToPlayer(vec3 pos) {
		return mat3(gbufferModelViewInverse) * pos + gbufferModelViewInverse[3].xyz;
	}
	#include "/lib/materials/materialMethods/refraction.glsl"
#endif

float GetLinearDepthC1(float depth) {
	return (2.0 * near) / (far + near - depth * (far - near));
}

// 4-tap Depth-Aware Joint-Bilateral Upsample of Half-Res Volumetrics (colortex13)
vec3 UpsampleVolumetricLight(ivec2 pixelCoord, float linZ1) {
	vec2 hrPos = vec2(pixelCoord) * 0.5;
	ivec2 baseCoord = clamp(ivec2(floor(hrPos)), ivec2(0), halfView - 1);
	vec2 f = clamp(hrPos - vec2(baseCoord), vec2(0.0), vec2(1.0));
	float invSigmaZ = 1.0 / (0.015 * linZ1 + 0.001);

	vec3 accum = vec3(0.0);
	float wSum = 0.0;
	for (int dy = 0; dy <= 1; dy++) {
		for (int dx = 0; dx <= 1; dx++) {
			ivec2 hCoord = min(baseCoord + ivec2(dx, dy), halfView - 1);
			vec4 sVL = texelFetch(colortex13, hCoord, 0);
			float bW = (dx == 0 ? (1.0 - f.x) : f.x) * (dy == 0 ? (1.0 - f.y) : f.y);
			float wZ = exp(-abs(sVL.a - linZ1) * invSigmaZ);
			float w = bW * wZ;
			accum += sVL.rgb * w;
			wSum += w;
		}
	}
	if (wSum > 0.0001) return accum / wSum;
	return texelFetch(colortex13, clamp(ivec2(hrPos + 0.5), ivec2(0), halfView - 1), 0).rgb;
}

//Program//
void main() {
	vec3 color = texelFetch(colortex0, texelCoord, 0).rgb;
	vec3 tex4val = texelFetch(colortex4, texelCoord, 0).rgb;
	float z0 = texelFetch(depthtex0, texelCoord, 0).r;
	float z1 = texelFetch(depthtex1, texelCoord, 0).r;

	#if WATER_QUALITY >= 2 || (defined BLOOM_FOG && !defined MOTION_BLURRING)
		vec4 screenPos = vec4(texCoord, z0, 1.0);
		vec4 viewPos = gbufferProjectionInverse * (screenPos * 2.0 - 1.0);
		viewPos /= viewPos.w;
		float lViewPos = length(viewPos.xyz);
	#endif

	#if WATER_QUALITY >= 2
		DoRefraction(color, z0, z1, viewPos.xyz, lViewPos);
	#endif

	vec3 volumetricLight = vec3(0.0);
	float vlFactorM = vlFactor;

	#if defined LIGHTSHAFTS_ACTIVE || (defined NETHER && defined VOLUMETRIC_BLOCKLIGHT)
		float linZ1 = GetLinearDepthC1(z1);
		volumetricLight = UpsampleVolumetricLight(texelCoord, linZ1);
	#endif

	// Single-pixel adaptive lightshaft factor update (Overworld)
	#if defined OVERWORLD && LIGHTSHAFT_BEHAVIOUR == 1 && defined REALTIME_SHADOWS
		if (viewWidth + viewHeight - gl_FragCoord.x - gl_FragCoord.y < 1.5) {
			if (frameCounter % max(1, int(0.06666 / max(frameTimeSmooth, 0.0001) + 0.5)) == 0) {
				int salsX = 5;
				int salsY = 5;
				vec2 viewM = 1.0 / vec2(salsX, salsY);
				float salsSampleSum = 0.0;
				int salsSampleCount = 0;
				for (float i = 0.25; i < salsX; i++) {
					for (float h = 0.45; h < salsY; h++) {
						vec2 coord = 0.3 + 0.4 * viewM * vec2(i, h);
						float salsSample = texture2D(shadowtex0, coord).x;
						if (salsSample < 0.55) {
							vec3 salsShadowNDC = vec3(coord, salsSample) * 2.0 - 1.0;
							salsShadowNDC.z /= 0.2;
							float distb = length(salsShadowNDC.xy);
							float distortFactor = 1.0 - shadowMapBias + distb * shadowMapBias;
							salsShadowNDC.xy *= distortFactor;

							vec4 salsShadowViewPos = shadowProjectionInverse * vec4(salsShadowNDC, 1.0);
							salsShadowViewPos.xyz /= salsShadowViewPos.w;
							salsSampleSum += (shadowModelViewInverse * vec4(salsShadowViewPos.xyz, 1.0)).y;
							salsSampleCount++;
						}
					}
				}

				float salsCheck = salsSampleCount > 0 ? (salsSampleSum / float(salsSampleCount)) : 0.0;
				int reduceAmount = 2;

				int skyCheck = 0;
				for (float i = 0.1; i < 1.0; i += 0.2) {
					skyCheck += int(texelFetch(depthtex0, ivec2(view.x * i, view.y * 0.9), 0).x == 1.0);
				}
				if (skyCheck >= 4) {
					salsCheck = 0.0;
					reduceAmount = 3;
				}

				if (salsCheck > 7.0) {
					vlFactorM = min(vlFactorM + OSIEBCA, 1.0);
				} else {
					vlFactorM = max(vlFactorM - OSIEBCA * reduceAmount, 0.0);
				}
			}
		} else vlFactorM = 0.0;
	#endif

	#ifdef AUTO_EXPOSURE
		if (texelCoord == ivec2(0, 0)) {
			vec3 s0 = pow(max(textureLod(colortex0, vec2(0.25, 0.25), 7.0).rgb, vec3(0.0)), vec3(2.2));
			vec3 s1 = pow(max(textureLod(colortex0, vec2(0.75, 0.25), 7.0).rgb, vec3(0.0)), vec3(2.2));
			vec3 s2 = pow(max(textureLod(colortex0, vec2(0.25, 0.75), 7.0).rgb, vec3(0.0)), vec3(2.2));
			vec3 s3 = pow(max(textureLod(colortex0, vec2(0.75, 0.75), 7.0).rgb, vec3(0.0)), vec3(2.2));

			float l0 = log(max(GetLuminance(s0), 0.001));
			float l1 = log(max(GetLuminance(s1), 0.001));
			float l2 = log(max(GetLuminance(s2), 0.001));
			float l3 = log(max(GetLuminance(s3), 0.001));
			float avgLum = exp(0.25 * (l0 + l1 + l2 + l3));

			float targetExp = clamp(0.18 / max(avgLum, 0.001), 0.78, 1.35);
			float prevNorm = texelFetch(colortex4, ivec2(0, 0), 0).a;
			float prevExp = (prevNorm <= 0.001 || prevNorm >= 0.999) ? targetExp : mix(0.78, 1.35, prevNorm);
			float adaptRate = 1.0 - exp(-clamp(frameTimeSmooth, 0.001, 0.1) * 1.5);
			float adaptedExp = clamp(mix(prevExp, targetExp, adaptRate), 0.78, 1.35);
			vlFactorM = clamp((adaptedExp - 0.78) / (1.35 - 0.78), 0.004, 0.996);
		}
	#endif

	if (isEyeInWater == 1) {
		if (z0 == 1.0) color.rgb = waterFogColor;

		const vec3 underwaterMult = vec3(0.80, 0.87, 0.97);
		color.rgb *= underwaterMult * 0.85;

		volumetricLight.rgb *= pow2(underwaterMult * 0.71);
	} else if (isEyeInWater == 2) {
		if (z1 == 1.0) color.rgb = fogColor * 5.0;

		volumetricLight.rgb = vec3(0.0);
	}

	color = pow(color, vec3(2.2));

	#if defined LIGHTSHAFTS_ACTIVE || (defined NETHER && defined VOLUMETRIC_BLOCKLIGHT)
		#ifndef OVERWORLD
			volumetricLight.rgb *= volumetricLight.rgb;
		#endif
		color += volumetricLight.rgb;
	#endif

	#if defined BLOOM_FOG && !defined MOTION_BLURRING
		color *= GetBloomFog(lViewPos);
	#endif

	/* DRAWBUFFERS:0 */
	gl_FragData[0] = vec4(color, 1.0);

	#if defined AUTO_EXPOSURE || (LIGHTSHAFT_QUALITY > 0 && defined OVERWORLD && defined REALTIME_SHADOWS) || defined END
		/* DRAWBUFFERS:04 */
		gl_FragData[1] = vec4(tex4val, vlFactorM);
	#endif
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
