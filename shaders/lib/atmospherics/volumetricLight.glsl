// Volumetric tracing from Robobo1221, highly modified

#include "/lib/colors/lightAndAmbientColors.glsl"
#include "/lib/vx/getLighting.glsl"

float GetDepth(float depth) {
	return 2.0 * near * far / (far + near - (2.0 * depth - 1.0) * (far - near));
}

float GetDistX(float dist) {
	return (far * (dist - near)) / (dist * (far - near));
}

vec4 DistortShadow(vec4 shadowpos, float distortFactor) {
	shadowpos.xy *= 1.0 / distortFactor;
	shadowpos.z = shadowpos.z * 0.2;
	shadowpos = shadowpos * 0.5 + 0.5;

	return shadowpos;
}

vec4 GetVolumetricLight(inout vec3 color, inout float vlFactor, vec3 translucentMult, float lViewPos, vec3 nViewPos, float VdotL, float VdotU, vec2 texCoord, float z0, float z1, float dither) {
	if (max(blindness, darknessFactor) > 0.1) return vec4(0.0);
	vec4 volumetricLight = vec4(0.0);
	vec3 volumetricBlockLight = vec3(0.0);

	#ifdef OVERWORLD
		vec3 vlColor = lightColor;
		vec3 vlColorReducer = vec3(1.0);
		float vlSceneIntensity = isEyeInWater != 1 ? vlFactor : 1.0;
		float vlMult = 1.0;

		if (sunVisibility < 0.5) {
			vlSceneIntensity = 0.0;
			vlMult = 0.6 + 0.4 * max0(far - lViewPos) / far;
			vlColor = normalize(pow(vlColor, vec3(1.0 - max0(1.0 - 1.5 * nightFactor))));
			vlColor *= 0.0766 + 0.0766 * vsBrightness;
		} else {
			vlColorReducer = 1.0 / sqrt(vlColor);
		}

		float VdotLM = max((VdotL + 1.0) / 2.0, 0.0);
		// Henyey-Greenstein forward-scattering Mie phase for richer sun shafts
		const float mieG = 0.55;
		float miePhase = (1.0 - mieG * mieG) / (4.0 * 3.14159265 * pow(max(1.0 + mieG * mieG - 2.0 * mieG * VdotL, 0.05), 1.5));
		float VdotUmax0 = max(VdotU, 0.0);
		float VdotUM = mix(pow2(1.0 - VdotUmax0), 1.0, 0.5 * vlSceneIntensity);
		      VdotUM = smoothstep1(VdotUM);
			  VdotUM = pow(VdotUM, min(lViewPos / far, 1.0) * (3.0 - 2.0 * vlSceneIntensity));
		vlMult *= mix(VdotUM * (VdotLM * 0.75 + clamp(miePhase * 0.65, 0.0, 1.35)), 0.5 + 0.5 * VdotLM, rainFactor2) * vlTime;
		vlMult *= mix(pow2(invNoonFactor) * 0.875 + 0.125, 1.0, max(vlSceneIntensity, rainFactor2));
		vlMult *= mix(0.25, 1.0, max(sunVisibility, invRainFactor));

		#if LIGHTSHAFT_QUALITY == 4
			int sampleCount = vlSceneIntensity < 0.5 ? 30 : 50;
		#elif LIGHTSHAFT_QUALITY == 3
			int sampleCount = vlSceneIntensity < 0.5 ? 15 : 30;
		#elif LIGHTSHAFT_QUALITY == 2
			int sampleCount = vlSceneIntensity < 0.5 ? 10 : 20;
		#elif LIGHTSHAFT_QUALITY == 1
			int sampleCount = vlSceneIntensity < 0.5 ? 6 : 12;
		#endif
		#ifndef TAA
			sampleCount *= 2;
		#endif
	#else
		float vlSceneIntensity = 0.0;

		#if LIGHTSHAFT_QUALITY == 4
			int sampleCount = 20;
		#elif LIGHTSHAFT_QUALITY == 3
			int sampleCount = 16;
		#elif LIGHTSHAFT_QUALITY == 2
			int sampleCount = 12;
		#elif LIGHTSHAFT_QUALITY == 1
			int sampleCount = 10;
		#elif LIGHTSHAFT_QUALITY == 0
			int sampleCount = 8;
		#endif
	#endif

	float addition = 1.0;
	float maxDist = mix(max(far, 96.0) * 0.55, 80.0, vlSceneIntensity);
	float distMult = maxDist / (sampleCount + addition);
	float sampleMultIntense = isEyeInWater != 1 ? 1.0 : 0.85;

	float depth0 = GetDepth(z0);
	float depth1 = GetDepth(z1);
	#ifdef END
		if (z0 == 1.0) depth0 = 1000.0;
		if (z1 == 1.0) depth1 = 1000.0;
	#endif

	// Fast but inaccurate perspective distortion approximation
	float viewFactor = 1.0 - 0.7 * pow2(dot(nViewPos.xy, nViewPos.xy));
	maxDist *= viewFactor;
	distMult *= viewFactor;
	
	#ifdef OVERWORLD
		float maxCurrentDist = min(depth1, maxDist);
	#else
		float maxCurrentDist = min(depth1, far);
	#endif

	// Hoist all 4x4 matrix multiplies out of the raymarch loop: ray is linear in view, player, and ortho shadow space
	vec3 viewRayUnit = nViewPos / max(-nViewPos.z, 0.0001);
	vec3 playerOrigin = gbufferModelViewInverse[3].xyz;
	vec3 playerRayDir = mat3(gbufferModelViewInverse) * viewRayUnit;
	#if defined REALTIME_SHADOWS && !defined NETHER
		vec4 shadowOrigin4 = shadowProjection * (shadowModelView * vec4(playerOrigin, 1.0));
		float invShadowW = 1.0 / shadowOrigin4.w;
		vec3 shadowOrigin = shadowOrigin4.xyz * invShadowW;
		vec3 shadowRayDir = (shadowProjection * (shadowModelView * vec4(playerRayDir, 0.0))).xyz * invShadowW;
	#endif

	for (int i = 0; i < sampleCount; i++) {
		float currentDist = (i + dither) * distMult + addition;

		if (currentDist > maxCurrentDist) break;

		vec3 playerPos = playerOrigin + currentDist * playerRayDir;
		#ifdef END
			vec4 enderBeamSample = vec4(DrawEnderBeams(VdotU, playerPos), 1.0);
			enderBeamSample /= sampleCount;
		#endif
		
		#ifdef VOLUMETRIC_BLOCKLIGHT
			float blSampleMult = smoothstep(0.4, 2.2, currentDist) / float(sampleCount);
		#endif

		float shadowSample = 1.0;
		vec3 vlSample = vec3(1.0);
		#if defined REALTIME_SHADOWS && !defined NETHER
			vec3 wpos = shadowOrigin + currentDist * shadowRayDir;
			float distb = length(wpos.xy);
			float distortFactor = 1.0 - shadowMapBias + distb * shadowMapBias;
			vec3 shadowPosition = vec3(wpos.xy / distortFactor, wpos.z * 0.2) * 0.5 + 0.5;
		#endif
		#ifdef OVERWORLD
			float percentComplete = currentDist / maxDist;
			float sampleMult = mix(percentComplete * 3.0, sampleMultIntense, max(rainFactor, vlSceneIntensity));
			if (currentDist < 5.0) sampleMult *= smoothstep1(clamp(currentDist / 5.0, 0.0, 1.0));
			sampleMult /= sampleCount;
		#elif defined NETHER
			blSampleMult *= VBL_NETHER_MULT;
		#else
			blSampleMult *= VBL_END_MULT;
		#endif

		#ifdef VOLUMETRIC_BLOCKLIGHT
			vec3 blSample = vec3(0.0);
			vec3 vxPos = getVxPos(playerPos);
			if (isInRange(vxPos, 2)) {
				blSample = getBlockLight(vxPos);
			}
		#endif
		#if defined REALTIME_SHADOWS && !defined NETHER
			vec2 spNDC = shadowPosition.xy * 2.0 - 1.0;
			if (dot(spNDC, spNDC) < 1.0) {
				shadowSample = texture2D(shadowtex0, shadowPosition.xy).x;
				shadowSample = clamp((shadowSample - shadowPosition.z) * 65536.0, 0.0, 1.0);
				vlSample = vec3(shadowSample);

				if (shadowSample == 0.0) {
					float testsample = shadow2D(shadowtex1, shadowPosition.xyz).z;
					if (testsample == 1.0) {
						vec3 colsample = texture2D(shadowcolor1, shadowPosition.xy).rgb * 4.0;
						colsample *= colsample;
						vlSample = colsample * (1.0 - vlSample) + vlSample;
						#ifdef OVERWORLD
							vlSample *= vlColorReducer;
						#endif
					}
				} else {
					// For water-tinting the water surface when observed from below the surface
					if (translucentMult != vec3(1.0) && currentDist > depth0) {
						if (isEyeInWater == 1) {
							vec3 translucentMultM = translucentMult * 2.8;
							vlSample *= pow(translucentMultM, vec3(sunVisibility * 3.0 * clamp01(playerPos.y * 0.03)));
						} else {
							vlSample *= 0.1 + 0.9 * pow2(pow2(translucentMult * 1.7));
						}
					}
					
					if (isEyeInWater == 1 && translucentMult == vec3(1.0)) vlSample = vec3(0.0);
				}
			}
		#endif
		if (currentDist > depth0)  {
			#if defined REALTIME_SHADOWS && !defined NETHER
				vlSample *= translucentMult;
			#endif
			#ifdef VOLUMETRIC_BLOCKLIGHT
				blSample *= translucentMult;
			#endif
		}
		#ifdef VOLUMETRIC_BLOCKLIGHT
			volumetricBlockLight += blSample * blSampleMult;
		#endif

		#if defined REALTIME_SHADOWS && !defined NETHER
			#ifdef OVERWORLD
				volumetricLight += vec4(vlSample, shadowSample) * sampleMult;
			#elif defined END
				volumetricLight += vec4(vlSample, shadowSample) * enderBeamSample;
			#endif
		#endif
	}

	#ifdef OVERWORLD
		volumetricLight.rgb *= vlMult * pow(vlColor, vec3(0.5 + 0.5 * mix(invNoonFactor, (1.0 + sunFactor), rainFactor)));

		#if LIGHTSHAFT_DAY_I != 100 || LIGHTSHAFT_NIGHT_I != 100
			#define LIGHTSHAFT_DAY_IM LIGHTSHAFT_DAY_I * 0.01
			#define LIGHTSHAFT_NIGHT_IM LIGHTSHAFT_NIGHT_I * 0.01
			volumetricLight.rgb *= mix(LIGHTSHAFT_NIGHT_IM, LIGHTSHAFT_DAY_IM, sunVisibility);
		#endif

		#if LIGHTSHAFT_RAIN_I != 100
			#define LIGHTSHAFT_RAIN_IM LIGHTSHAFT_RAIN_I * 0.01
			volumetricLight.rgb *= mix(1.0, LIGHTSHAFT_RAIN_IM, rainFactor);
		#endif
	#endif
	#ifdef VOLUMETRIC_BLOCKLIGHT
		volumetricLight.rgb += BLOCKLIGHT_SHAFT_STRENGTH * volumetricBlockLight;	
	#endif

	volumetricLight = max(volumetricLight, vec4(0.0));
	volumetricLight.a = min(volumetricLight.a, 1.0);

	return volumetricLight;
}
