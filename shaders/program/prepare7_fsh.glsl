#include "/lib/common.glsl"

uniform float viewWidth;
uniform float viewHeight;
ivec2 view = ivec2(viewWidth + 0.1, viewHeight + 0.1);
ivec2 lowResView = view / 8;
uniform int frameCounter;
uniform int isEyeInWater;
uniform int heldItemId;
uniform int heldItemId2;
uniform vec3 eyePosition;
uniform vec3 cameraPosition;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform sampler2D colortex1;
uniform sampler2D colortex3;
uniform sampler2D colortex8;
uniform sampler2D blockAtlas;

#if GI_STRENGTH > 0 && defined REALTIME_SHADOWS && (defined OVERWORLD || defined END)
	uniform vec3 shadowLightPosition;
	uniform mat4 shadowModelView;
	uniform mat4 shadowProjection;
	uniform sampler2DShadow shadowtex0;
#endif

#include "/lib/vx/SSBOs.glsl"
#include "/lib/vx/raytrace.glsl"

const ivec2[4] offsets = ivec2[4](
	ivec2(0, 0),
	ivec2(1, 0),
	ivec2(1, 1),
	ivec2(0, 1)
);

void main() {
	#ifdef PER_BLOCK_LIGHT
		/*RENDERTARGETS:10*/
		gl_FragData[0] = vec4(0.0);
		return;
	#endif
	// Runs at true half-resolution (size.buffer.colortex10 = 0.5 0.5)
	ivec2 coords = ivec2(gl_FragCoord.xy);
	ivec2 localCoords = min(coords * 2 + offsets[frameCounter & 3], view - 1);
	vec3 lightCol = vec3(0.0);
	float validSample = 0.0;

	vec4 normalDepthData = texelFetch(colortex8, localCoords, 0);
	vec4 materialData = texelFetch(colortex1, localCoords, 0);
	if (length(normalDepthData.xyz) > 0.5) {
		validSample = 1.0;
		vec3 surfNormal = normalize(normalDepthData.xyz);
		vec4 pos = vec4(vec2(localCoords) + 0.5, 1.0 - normalDepthData.w, 1.0);
		pos.xy /= vec2(view);
		pos.xyz = 2.0 * pos.xyz - 1.0;
		pos = gbufferModelViewInverse * (gbufferProjectionInverse * pos);
		vec3 playerPos = pos.xyz / pos.w;
		float viewDist = length(playerPos);
		vec3 normPlayerPos = playerPos / max(viewDist, 0.0001);
		vec3 vxCamFract = 8.0 * fract(0.125 * cameraPosition);
		vec3 vxPos = playerPos + vxCamFract;
		vxPos += max(0.05, 0.01 * viewDist) * surfNormal;

		vec3 halfGrid = vec3(pointerGridSize) * (POINTER_VOLUME_RES * 0.5);
		if (all(greaterThanEqual(vxPos, -halfGrid)) && all(lessThanEqual(vxPos, halfGrid))) {
			ivec3 pgc = ivec3(vxPos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
			int lightCount = min(readVolumePointer(pgc, 4), 64);
			#if HELD_LIGHTING_MODE > 0
				lightCount = min(lightCount + 2, 64);
			#endif
			int lightStripLoc = readVolumePointer(pgc, 5) + 1;
			ivec2 roughCoords = min(localCoords >> 3, lowResView - 1);
			float pixelIGN = vxIGN(vec2(localCoords));

			for (int lightNum = 0; lightNum < lightCount; lightNum++) {
				#if HELD_LIGHTING_MODE > 0
					int lightNum1 = lightNum < lightCount - 2 ? lightNum : 64 + lightNum - lightCount;
				#else
					int lightNum1 = lightNum;
				#endif
				ivec2 tileCoords = ivec2(lightNum1 & 7, lightNum1 >> 3);
				float visible = texelFetch(colortex3, lowResView * tileCoords + roughCoords, 0).x;
				if (visible < 0.01) continue;

				light_t thisLight;
				#if HELD_LIGHTING_MODE > 0
					if (lightNum1 < 62) {
						thisLight = lights[readLightPointer(lightStripLoc + lightNum)];
					} else {
						int itemId = lightNum1 == 62 ? heldItemId : heldItemId2;
						if (itemId <= 0 || itemId > 9999) {
							continue;
						} else {
							vec3 bodyRelPos =
								-gbufferModelViewInverse[0].xyz * (float(lightNum1) - 62.5) -
								0.5 * vec3(
									normalize(
										gbufferModelViewInverse[2].xz -
										gbufferModelViewInverse[2].y * gbufferModelViewInverse[1].xz
									), 0.0).xzy -
								vec3(0.0, 0.5, 0.0);
							thisLight.pos = bodyRelPos + eyePosition - 8.0 * floor(0.125 * cameraPosition);
							#ifdef CORRECT_CUBOID_OFFSETS
								thisLight.size = vec3(0.1);
							#else
								thisLight.size = vec3(BLOCKLIGHT_SOURCE_SIZE * 0.5);
							#endif
							thisLight.brightnessMat = (10 * HELD_LIGHTING_MODE) << 16;
							thisLight.packedColor = ((itemId & 15) << 4) + (((itemId >> 4) & 15) << 12) + (((itemId >> 8) & 15) << 20);
						}
					}
				#else
					thisLight = lights[readLightPointer(lightStripLoc + lightNum)];
				#endif

				vec3 dir = thisLight.pos - vxPos;
				float dist = length(dir);
				float lightBrightness = float(thisLight.brightnessMat >> 16);
				if (dist >= lightBrightness) continue;

				vec3 normDir = dir / max(dist, 0.0001);
				vec3 sssOffset = vec3(0.0);
				float sssBrightness = 0.0;
				if (materialData.a < 0.75) {
					sssOffset = max(viewDist * 0.03, 0.3) * normDir;
					float VdotL = max(0.0, dot(normPlayerPos, normDir));
					float lightFactor = pow(VdotL, 10.0) * float(isEyeInWater == 0);
					sssBrightness = (abs(materialData.a - 0.5) < 0.25) ? (lightFactor * 0.5 + 0.3) : (lightFactor * 0.6);
				}

				float ndotl = sqrt(max(0.0, dot(normDir, surfNormal)));
				float falloff = 1.0 - dist / lightBrightness;
				float brightness = max(ndotl, sssBrightness) * 0.0625 * lightBrightness * falloff * falloff;
				if (brightness > 0.01) {
					vec3 thisLightColor = vec3(
						float(thisLight.packedColor & 255),
						float((thisLight.packedColor >> 8) & 255),
						float((thisLight.packedColor >> 16) & 255)
					) * (brightness / 255.0);

					if (visible < 0.99) {
						// Decorrelated low-discrepancy area-light sampling on front hemisphere
						vec3 rnd = fract(r3Seq(frameCounter * 7 + lightNum1) + pixelIGN);
						vec3 jitter = rnd * 1.96 - 0.98;
						if (dot(jitter, dir) > 0.0) jitter = -jitter;
						vec3 offset = jitter * thisLight.size;
						vec3 trans = raytraceShadow(vxPos + sssOffset, dir + offset - sssOffset, thisLight.pos, thisLight.size, blockAtlas);
						thisLightColor *= trans;
					}
					lightCol += thisLightColor;
				}
			}

			// Real-Time 1-Bounce Raytraced Global Illumination (colored blocklight + sun/moon bounce)
			#if GI_STRENGTH > 0
				vec2 giRnd = fract(r2Seq(frameCounter * 13 + 3) + vxIGN(vec2(localCoords) + 17.0));
				vec3 giDir = sampleCosineHemisphere(surfNormal, giRnd);
				const float giMaxDist = 12.0;
				#ifdef ACCURATE_RT
					ray_hit_t giHit = betterRayTrace(vxPos, giDir * giMaxDist, blockAtlas, true);
				#else
					ray_hit_t giHit = raytrace(false, vxPos, giDir * giMaxDist, blockAtlas);
				#endif

				if (giHit.rayColor.a > 0.1) {
					vec3 hitAlbedo = pow(clamp(giHit.rayColor.rgb / max(giHit.rayColor.a, 0.001), 0.0, 1.0), vec3(1.8));
					vec3 hitNormal = length(giHit.normal) > 0.1 ? normalize(giHit.normal) : -giDir;
					vec3 sampleVxPos = giHit.pos + 0.5 * hitNormal;

					// 1) Multi-bounce colored blocklight from 3D directional irradiance cache
					vec3 hitIrr = vec3(0.0);
					#ifdef IRRADIANCECACHE
						if (all(lessThan(abs(sampleVxPos), halfGrid - 0.5))) {
							hitIrr += readIrradianceCache(sampleVxPos, hitNormal);
						}
					#endif

					// 2) Direct Sun/Moon bounce via 1-tap hardware shadow map lookup
					#if defined REALTIME_SHADOWS && (defined OVERWORLD || defined END)
						vec3 worldLightVec = normalize(mat3(gbufferModelViewInverse) * shadowLightPosition);
						float hitNdotL = max(dot(hitNormal, worldLightVec), 0.0);
						if (hitNdotL > 0.01) {
							vec3 hitPlayerPos = giHit.pos - vxCamFract + 0.15 * hitNormal;
							vec3 sPos = mat3(shadowModelView) * hitPlayerPos + shadowModelView[3].xyz;
							sPos = vec3(shadowProjection[0].x, shadowProjection[1].y, shadowProjection[2].z) * sPos + shadowProjection[3].xyz;
							float distb = length(sPos.xy);
							float distortFactor = distb * shadowMapBias + (1.0 - shadowMapBias);
							sPos.xy /= distortFactor;
							sPos.z *= 0.2;
							sPos = sPos * 0.5 + 0.5;
							if (all(greaterThan(sPos.xy, vec2(0.0))) && all(lessThan(sPos.xy, vec2(1.0)))) {
								float sunVis = shadow2D(shadowtex0, sPos).x;
								#ifdef OVERWORLD
									float dayFactor = clamp((worldLightVec.y + 0.08) * 5.0, 0.0, 1.0);
									vec3 sunBounceCol = mix(vec3(0.08, 0.11, 0.18), vec3(1.0, 0.93, 0.82), dayFactor) * (1.0 - 0.65 * rainFactor);
								#else
									vec3 sunBounceCol = vec3(0.45, 0.35, 0.65);
								#endif
								hitIrr += sunBounceCol * (sunVis * hitNdotL * 0.85);
							}
						}
					#endif

					lightCol += hitAlbedo * hitIrr * (float(GI_STRENGTH) * 0.14);
				}
			#endif
		}
	}

	/*RENDERTARGETS:10*/
	float lightColBrightness = max(max(lightCol.x, lightCol.y), max(lightCol.z, 0.000000001));
	vec3 compressedLight = lightCol / lightColBrightness * log(lightColBrightness * 0.4 + 1.0);
	gl_FragData[0] = vec4(compressedLight, validSample);
}
