#include "/lib/common.glsl"

uniform int frameCounter;
uniform int heldItemId;
uniform int heldItemId2;

uniform float viewWidth;
uniform float viewHeight;
ivec2 view = ivec2(viewWidth + 0.1, viewHeight + 0.1);
ivec2 lowResView = view / 8;
uniform vec3 eyePosition;
uniform vec3 cameraPosition;
uniform mat4 gbufferProjection;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform sampler2D colortex1;
uniform sampler2D colortex8;
uniform sampler2D blockAtlas;

#include "/lib/vx/SSBOs.glsl"
#include "/lib/vx/raytrace.glsl"

void main() {
	#ifdef PER_BLOCK_LIGHT
		/*RENDERTARGETS:3*/
		gl_FragData[0] = vec4(0.0, 0.0, 0.0, 1.0);
		return;
	#endif
	// Fast skip entire full-res shadow prepass when there are no nearby blocklights or held lights
	#if HELD_LIGHTING_MODE > 0
		bool hasHeldLight = (heldItemId > 0 && heldItemId <= 9999) || (heldItemId2 > 0 && heldItemId2 <= 9999);
	#else
		const bool hasHeldLight = false;
	#endif
	if (numLights == 0 && !hasHeldLight) {
		/*RENDERTARGETS:3*/
		gl_FragData[0] = vec4(0.0, 0.0, 0.0, 1.0);
		return;
	}
	ivec2 coords = ivec2(gl_FragCoord.xy);
	ivec2 tileCoords = coords / lowResView;
	float visibility = 0.0;
	while (all(lessThan(tileCoords, ivec2(8)))) {
		ivec2 subOffset = ivec2(r2Seq(frameCounter) * 8.0);
		ivec2 localCoords = min((coords % lowResView) * 8 + subOffset, view - 1);
		if (all(lessThan(localCoords, view))) {
			vec4 normalDepthData = texelFetch(colortex8, localCoords, 0);
			vec4 materialData = texelFetch(colortex1, localCoords, 0);
			if (length(normalDepthData.xyz) > 0.5) {
				vec4 pos = vec4(vec2(localCoords) + 0.5, 1.0 - normalDepthData.w, 1.0);
				pos.xy /= vec2(view);
				pos.xyz = 2.0 * pos.xyz - 1.0;
				pos = gbufferModelViewInverse * (gbufferProjectionInverse * pos);
				vec3 playerPos = pos.xyz / pos.w;
				float viewDist = length(playerPos);
				vec3 vxPos = playerPos + 8.0 * fract(0.125 * cameraPosition);
				vxPos += max(0.05, 0.01 * viewDist) * normalDepthData.xyz;
				vec3 halfGrid = vec3(pointerGridSize) * (POINTER_VOLUME_RES * 0.5);
				if (all(greaterThanEqual(vxPos, -halfGrid)) && all(lessThanEqual(vxPos, halfGrid))) {
					int lightNum = tileCoords.x + (tileCoords.y << 3);
					ivec3 pgc = ivec3(vxPos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
					int lightCount = readVolumePointer(pgc, 4);
					int lightStripLoc = readVolumePointer(pgc, 5) + 1;
					if (lightCount > lightNum || lightNum >= 62) {
						light_t thisLight;
						thisLight.pos = vec3(0.0);
						thisLight.size = vec3(0.0);
						thisLight.packedColor = 0;
						thisLight.brightnessMat = 0;
						float maxRadius = 0.0;
						if (lightNum < 62) {
							thisLight = lights[readLightPointer(lightStripLoc + lightNum)];
							maxRadius = float(thisLight.brightnessMat >> 16);
						} else {
							#ifndef HELD_LIGHT_OCCLUSION_CHECK
								visibility = 1.0;
								break;
							#endif
							int itemId = lightNum == 62 ? heldItemId : heldItemId2;
							if (itemId <= 0 || itemId > 9999) {
								break;
							} else {
								vec3 bodyRelPos =
									-gbufferModelViewInverse[0].xyz * (float(lightNum) - 62.5) -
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
								maxRadius = float(10 * HELD_LIGHTING_MODE);
							}
						}
						vec3 dir = thisLight.pos - vxPos;
						// Radius early-out: skip rays to lights outside their attenuation range
						if (dot(dir, dir) >= maxRadius * maxRadius) break;

						if (dot(dir, normalDepthData.xyz) > 0.0 || materialData.a < 0.75) {
							vec3 rnd = fract(hash33(vec3(localCoords, 0.0)) + r3Seq(frameCounter + lightNum * 17));
							vec3 jitter = rnd * 1.92 - 0.96;
							if (dot(jitter, dir) > 0.0) jitter = -jitter;
							vec3 jitterSize = min(thisLight.size, vec3(BLOCKLIGHT_SOURCE_SIZE * 0.2));
							vec3 offset = jitter * jitterSize;
							vec3 sssOffset = materialData.a < 0.75 ? max(viewDist * 0.03, 0.3) * normalize(dir) : vec3(0.0);

							vec3 trans = raytraceShadow(vxPos + sssOffset, dir + offset - sssOffset, thisLight.pos, thisLight.size, blockAtlas);
							float maxT = max(max(trans.r, trans.g), trans.b);
							float minT = min(min(trans.r, trans.g), trans.b);
							if (maxT < 0.01) {
								visibility = 0.0;
							} else if (minT > 0.99) {
								visibility = 1.0;
							} else {
								visibility = 0.5;
							}
						}
					}
				}
			}
		}
		break;
	}
	/*RENDERTARGETS:3*/
	gl_FragData[0] = vec4(visibility, 0.0, 0.0, 1.0);
}
