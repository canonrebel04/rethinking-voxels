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
			// True uncorrelated 3D spatial hash (eliminates diagonal IGN beat-pattern sawtoothing)
			vec3 pixelHash = hash33(vec3(localCoords, 0.0));

			// Hybrid Exact + Weighted Reservoir Sampling (RIS) Direct Blocklight:
			// - Fully visible tiles (visible >= 0.99): exact, 0 shadow rays
			// - Edge tiles with <= 4 lights: exact per-light shadow rays (razor-sharp normal rooms)
			// - Edge tiles with > 4 lights (Nether / torch-dense builds): 4-sample constant-luminance RIS (caps rays at 4, zero motion grain!)
			const int EXACT_EDGE_LIMIT = 4;
			const int RIS_SAMPLES = 4;
			int edgeCount = 0;
			int exactLightNum[EXACT_EDGE_LIMIT];
			vec3 exactLightCol[EXACT_EDGE_LIMIT];
			vec3 exactLightPos[EXACT_EDGE_LIMIT];
			vec3 exactLightSize[EXACT_EDGE_LIMIT];
			vec3 exactSssOffset[EXACT_EDGE_LIMIT];

			float risWsum = 0.0;
			int risLightNum[RIS_SAMPLES];
			float risWeight[RIS_SAMPLES];
			vec3 risLightCol[RIS_SAMPLES];
			vec3 risLightPos[RIS_SAMPLES];
			vec3 risLightSize[RIS_SAMPLES];
			vec3 risSssOffset[RIS_SAMPLES];
			for (int s = 0; s < RIS_SAMPLES; s++) {
				risLightNum[s] = -1;
				risWeight[s] = 0.0;
				risLightCol[s] = vec3(0.0);
				risLightPos[s] = vec3(0.0);
				risLightSize[s] = vec3(0.0);
				risSssOffset[s] = vec3(0.0);
			}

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
				thisLight.pos = vec3(0.0);
				thisLight.size = vec3(0.0);
				thisLight.packedColor = 0;
				thisLight.brightnessMat = 0;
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

					if (visible >= 0.99) {
						lightCol += thisLightColor;
					} else {
						if (edgeCount < EXACT_EDGE_LIMIT) {
							exactLightNum[edgeCount] = lightNum1;
							exactLightCol[edgeCount] = thisLightColor;
							exactLightPos[edgeCount] = thisLight.pos;
							exactLightSize[edgeCount] = thisLight.size;
							exactSssOffset[edgeCount] = sssOffset;
						}
						float w = max(GetLuminance(thisLightColor), 1e-4);
						risWsum += w;
						vec2 risRndA = fract(pixelHash.xy + r2Seq(frameCounter * 11 + edgeCount * 37 + lightNum1 * 7));
						vec2 risRndB = fract(pixelHash.yz + r2Seq(frameCounter * 17 + edgeCount * 53 + lightNum1 * 13 + 97));
						float risU[4] = float[4](risRndA.x, risRndA.y, risRndB.x, risRndB.y);
						for (int s = 0; s < RIS_SAMPLES; s++) {
							if (risU[s] * risWsum < w) {
								risLightNum[s] = lightNum1;
								risWeight[s] = w;
								risLightCol[s] = thisLightColor;
								risLightPos[s] = thisLight.pos;
								risLightSize[s] = thisLight.size;
								risSssOffset[s] = sssOffset;
							}
						}
						edgeCount++;
					}
				}
			}

			if (edgeCount > 0 && edgeCount <= EXACT_EDGE_LIMIT) {
				for (int e = 0; e < edgeCount; e++) {
					vec3 dir = exactLightPos[e] - vxPos;
					vec3 rnd = fract(pixelHash + r3Seq(frameCounter + exactLightNum[e] * 17));
					vec3 jitter = rnd * 1.92 - 0.96;
					if (dot(jitter, dir) > 0.0) jitter = -jitter;
					vec3 jitterSize = min(exactLightSize[e], vec3(BLOCKLIGHT_SOURCE_SIZE * 0.2));
					vec3 offset = jitter * jitterSize;
					vec3 trans = raytraceShadow(vxPos + exactSssOffset[e], dir + offset - exactSssOffset[e], exactLightPos[e], exactLightSize[e], blockAtlas);
					lightCol += exactLightCol[e] * trans;
				}
			} else if (edgeCount > EXACT_EDGE_LIMIT && risWsum > 0.0) {
				float invK = 1.0 / float(RIS_SAMPLES);
				for (int s = 0; s < RIS_SAMPLES; s++) {
					if (risLightNum[s] >= 0 && risWeight[s] > 0.0) {
						vec3 dir = risLightPos[s] - vxPos;
						vec3 rnd = fract(pixelHash + r3Seq(frameCounter + risLightNum[s] * 17 + s * 53));
						vec3 jitter = rnd * 1.92 - 0.96;
						if (dot(jitter, dir) > 0.0) jitter = -jitter;
						vec3 jitterSize = min(risLightSize[s], vec3(BLOCKLIGHT_SOURCE_SIZE * 0.2));
						vec3 offset = jitter * jitterSize;
						vec3 trans = raytraceShadow(vxPos + risSssOffset[s], dir + offset - risSssOffset[s], risLightPos[s], risLightSize[s], blockAtlas);
						lightCol += risLightCol[s] * trans * (risWsum * invK / risWeight[s]);
					}
				}
			}

			// Real-Time 1-Bounce Raytraced Global Illumination with MIS Irradiance Guiding
			// Combines 6-directional irradianceCache guiding lobe + cosine-hemisphere BRDF via Veach balance heuristic
			#if GI_STRENGTH > 0
				vec3 giRnd3 = fract(pixelHash + r3Seq(frameCounter * 5 + 3));
				vec3 giDir;
				float misThroughput = 1.0;

				vec3 smoothAmbientBounce = vec3(0.0);
				bool hasGuide = false;
				vec3 guideAxis = surfNormal;
				float guideKappa = 2.0;
				#ifdef IRRADIANCECACHE
					vec3 localCachePos = vxPos + 0.5 * surfNormal;
					if (all(lessThan(abs(localCachePos), halfGrid - 0.5))) {
						smoothAmbientBounce = readIrradianceCache(localCachePos, surfNormal) * 0.28;
						// Extract dominant incoming light direction from the 6 directional irradiance cache slices
						float lNegX = GetLuminance(readIrradianceCache(localCachePos, 0));
						float lNegY = GetLuminance(readIrradianceCache(localCachePos, 1));
						float lNegZ = GetLuminance(readIrradianceCache(localCachePos, 2));
						float lPosX = GetLuminance(readIrradianceCache(localCachePos, 3));
						float lPosY = GetLuminance(readIrradianceCache(localCachePos, 4));
						float lPosZ = GetLuminance(readIrradianceCache(localCachePos, 5));
						vec3 irrVec = vec3(lPosX - lNegX, lPosY - lNegY, lPosZ - lNegZ);
						float irrSum = lNegX + lNegY + lNegZ + lPosX + lPosY + lPosZ;
						float irrLen = length(irrVec);
						if (irrLen > 0.02 * max(irrSum, 1e-4) && dot(irrVec / irrLen, surfNormal) > -0.15) {
							// Bias slightly into the upper hemisphere so guided samples stay valid
							guideAxis = normalize(irrVec / irrLen + surfNormal * 0.35);
							guideKappa = clamp(4.5 * (irrLen / max(irrSum, 1e-4)), 1.5, 6.0);
							hasGuide = true;
						}
					}
				#endif

				if (hasGuide) {
					if (giRnd3.z < 0.5) {
						giDir = samplePowerCosine(guideAxis, guideKappa, giRnd3.xy);
					} else {
						giDir = sampleCosineHemisphere(surfNormal, giRnd3.xy);
					}
					float NdotGI = dot(giDir, surfNormal);
					if (NdotGI > 0.01) {
						float pdfCos = NdotGI * 0.31830988618;
						float pdfGuide = pdfPowerCosine(giDir, guideAxis, guideKappa);
						// 1-sample MIS balance heuristic: strictly bounded in [0, 2.0] (zero fireflies)
						misThroughput = pdfCos / max(0.5 * pdfCos + 0.5 * pdfGuide, 1e-6);
					} else {
						misThroughput = 0.0;
					}
				} else {
					giDir = sampleCosineHemisphere(surfNormal, giRnd3.xy);
				}

				#if GI_STRENGTH <= 2
					const float giMaxDist = 8.0;
				#elif GI_STRENGTH <= 3
					const float giMaxDist = 12.0;
				#else
					const float giMaxDist = 16.0;
				#endif

				vec3 giSample = vec3(0.0);
				if (misThroughput > 0.001) {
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
								vec3 hitPlayerPos = giHit.pos - vxCamFract + 0.22 * hitNormal;
								vec3 sPos = mat3(shadowModelView) * hitPlayerPos + shadowModelView[3].xyz;
								sPos = vec3(shadowProjection[0].x, shadowProjection[1].y, shadowProjection[2].z) * sPos + shadowProjection[3].xyz;
								float distb = length(sPos.xy);
								float distortFactor = distb * shadowMapBias + (1.0 - shadowMapBias);
								sPos.xy /= distortFactor;
								sPos.z *= 0.2;
								sPos = sPos * 0.5 + 0.5;
								sPos.z -= 0.0012;
								if (all(greaterThan(sPos.xy, vec2(0.0))) && all(lessThan(sPos.xy, vec2(1.0)))) {
									float sunVis = shadow2D(shadowtex0, sPos).x;
									#ifdef OVERWORLD
										float dayFactor = clamp((worldLightVec.y + 0.08) * 5.0, 0.0, 1.0);
										vec3 sunBounceCol = mix(vec3(0.08, 0.11, 0.18), vec3(1.0, 0.93, 0.82), dayFactor) * (1.0 - 0.65 * rainFactor);
									#else
										vec3 sunBounceCol = vec3(0.45, 0.35, 0.65);
									#endif
									hitIrr += sunBounceCol * (sunVis * hitNdotL * 0.35);
								}
							}
						#endif

						giSample = hitAlbedo * hitIrr * misThroughput;
						// Relaxed firefly clamp (MIS guiding lowers variance so we keep richer color bleed)
						float giPeak = max(giSample.r, max(giSample.g, giSample.b));
						if (giPeak > 0.45) giSample *= (0.45 + 0.10 * log(giPeak / 0.45 + 1.0)) / giPeak;
					}
					#ifdef OVERWORLD
					else {
						// Sky-Escape GI Bounce: ray missed voxel geometry and escaped to the sky
						float skyUp = smoothstep(-0.1, 0.7, giDir.y);
						#ifdef REALTIME_SHADOWS
							vec3 worldLightVec = normalize(mat3(gbufferModelViewInverse) * shadowLightPosition);
							float sunHeight = worldLightVec.y;
							float dayFactor = clamp((sunHeight + 0.08) * 5.0, 0.0, 1.0);
							float sunsetFactor = clamp(1.0 - abs(sunHeight) * 4.0, 0.0, 1.0) * (1.0 - 0.7 * rainFactor);
							float sunAlign = pow(max(dot(giDir, worldLightVec), 0.0), 4.0) * dayFactor;
							vec3 skyTint = mix(vec3(0.06, 0.09, 0.16), vec3(0.32, 0.52, 0.85), dayFactor);
							skyTint = mix(skyTint, vec3(0.85, 0.42, 0.22), sunsetFactor * 0.55);
							skyTint += vec3(0.75, 0.65, 0.48) * sunAlign * 0.35 * (1.0 - 0.75 * rainFactor);
							skyTint = mix(skyTint, vec3(0.22, 0.26, 0.32) * (0.25 + 0.75 * dayFactor), rainFactor * 0.75);
						#else
							vec3 skyTint = vec3(0.28, 0.45, 0.75) * (1.0 - 0.55 * rainFactor);
						#endif
						giSample = skyTint * (skyUp * misThroughput * 0.32);
						float giPeak = max(giSample.r, max(giSample.g, giSample.b));
						if (giPeak > 0.35) giSample *= (0.35 + 0.08 * log(giPeak / 0.35 + 1.0)) / giPeak;
					}
					#endif
				}
				lightCol += (giSample * 0.40 + smoothAmbientBounce * 0.60) * (float(GI_STRENGTH) * 0.14);
			#endif
		}
	}

	/*RENDERTARGETS:10*/
	float lightColBrightness = max(max(lightCol.x, lightCol.y), max(lightCol.z, 0.000000001));
	vec3 compressedLight = lightCol / lightColBrightness * log(lightColBrightness * 0.4 + 1.0);
	gl_FragData[0] = vec4(compressedLight, validSample);
}
