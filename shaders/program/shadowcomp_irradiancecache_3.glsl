#include "/lib/common.glsl"

const ivec3 workGroups = ivec3(16, 8, 16);

layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;

#ifdef IRRADIANCECACHE

#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"

uniform int frameCounter;
uniform float frameTime;
uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

shared vec4 lightCols[64];
shared vec3 lightPositions[64];

void main() {
	const mat3 eye = mat3(1.0);
	ivec3 camOffset = ivec3(8.01 * (floor(0.125 * cameraPosition) - floor(0.125 * previousCameraPosition)));
	bool doLighting = ((uint(frameCounter) + gl_WorkGroupID.x + gl_WorkGroupID.y + gl_WorkGroupID.z) & 7u) == 0u;

	// Fast path: skip ~117 MB/frame of redundant 7-slice 3D image identity copies when stationary and not updating
	if (!doLighting && camOffset == ivec3(0)) return;

	const ivec3 totalSize = int(POINTER_VOLUME_RES + 0.5) * pointerGridSize;
	ivec3 iGlobalInvocationID = ivec3(gl_GlobalInvocationID);
	iGlobalInvocationID =
		iGlobalInvocationID * ivec3(greaterThan(camOffset, ivec3(-1))) +
		(totalSize - iGlobalInvocationID - 1) * ivec3(lessThan(camOffset, ivec3(0)));
	ivec3 oldCacheCoord = iGlobalInvocationID + camOffset;

	if (!doLighting) {
		for (int k = 0; k < 7; k++) {
			writeIrradianceCache(iGlobalInvocationID, k, readIrradianceCache(oldCacheCoord, k));
		}
		return;
	}

	vec3 pos = vec3(iGlobalInvocationID) - POINTER_VOLUME_RES * vec3(pointerGridSize) * 0.5 + 0.5;
	ivec3 pgc = (iGlobalInvocationID / int(POINTER_VOLUME_RES + 0.5)) >> 2;
	int lightCount = min(64, readVolumePointer(pgc, 4));
	if (gl_LocalInvocationID.z == 0u) {
		int lightStripLoc = readVolumePointer(pgc, 5) + 1;
		int lightNum = int(gl_LocalInvocationID.x) + (int(gl_LocalInvocationID.y) << 3);
		if (lightNum < lightCount) {
			light_t thisLight = lights[readLightPointer(lightStripLoc + lightNum)];
			lightPositions[lightNum] = thisLight.pos;
			lightCols[lightNum] = vec4(
				float(thisLight.packedColor & 255),
				float((thisLight.packedColor >> 8) & 255),
				float((thisLight.packedColor >> 16) & 255),
				float(thisLight.brightnessMat >> 16)
			) * vec4(1.0 / 255.0, 1.0 / 255.0, 1.0 / 255.0, 1.0);
		}
	}
	barrier();
	groupMemoryBarrier();

	uvec4 occlusionData = readOcclusionVolume(iGlobalInvocationID);
	vec4 irrCacheData[7];
	for (int k = 0; k < 7; k++) irrCacheData[k] = vec4(0.0);

	for (int n = 0; n < lightCount; n++) {
		if (((occlusionData[n >> 5] >> (n & 31)) & 1u) == 0u) continue;
		vec3 dir = lightPositions[n] - pos;
		float dist = length(dir);
		float maxR = lightCols[n].a;
		if (dist >= maxR) continue;
		float falloff = 1.0 - dist / maxR;
		float brightness = 0.0625 * maxR * falloff * falloff;
		if (brightness > 0.01) {
			vec4 thisAdjustedCol = vec4(lightCols[n].xyz, 1.0) * brightness;
			irrCacheData[6] += thisAdjustedCol;
			for (int k = 0; k < 3; k++) {
				if (abs(dir[k]) > 0.5) {
					float dirsgn = dir[k] > 0.0 ? 1.0 : -1.0;
					irrCacheData[k + 3 * int(dir[k] > 0.0)] += abs(normalize(dir - 0.5 * dirsgn * eye[k])[k]) * thisAdjustedCol;
				} else {
					irrCacheData[k] += abs(normalize(dir - 0.5 * eye[k])[k]) * thisAdjustedCol;
					irrCacheData[k + 3] += abs(normalize(dir + 0.5 * eye[k])[k]) * thisAdjustedCol;
				}
			}
		}
	}

	// Occlusion-masked 2-Bounce Irradiance Cache Feedback: diffuse only between open air cells
	// (prevents light from ever leaking through 1-block-thick roofs or walls)
	#if GI_STRENGTH > 0
		#ifndef ACCURATE_RT
			uvec4 selfVox = readVoxelVolume(iGlobalInvocationID, 1);
			bool selfSolid = (selfVox.x != 0u) && ((selfVox.z & (1u << 29u)) == 0u);
		#else
			bool selfSolid = readVolumePointer(iGlobalInvocationID >> 1, 0) > 0;
		#endif
		if (!selfSolid) {
			const ivec3 dirs[6] = ivec3[6](
				ivec3( 1, 0, 0), ivec3(-1, 0, 0),
				ivec3( 0, 1, 0), ivec3( 0,-1, 0),
				ivec3( 0, 0, 1), ivec3( 0, 0,-1)
			);
			vec3 bounceAccum = vec3(0.0);
			for (int d = 0; d < 6; d++) {
				ivec3 nbVoxel = clamp(iGlobalInvocationID + dirs[d], ivec3(0), totalSize - 1);
				#ifndef ACCURATE_RT
					uvec4 nbVox = readVoxelVolume(nbVoxel, 1);
					bool nbSolid = (nbVox.x != 0u) && ((nbVox.z & (1u << 29u)) == 0u);
				#else
					bool nbSolid = readVolumePointer(nbVoxel >> 1, 0) > 0;
				#endif
				if (!nbSolid) {
					ivec3 nbOld = clamp(oldCacheCoord + dirs[d], ivec3(0), totalSize - 1);
					bounceAccum += readIrradianceCache(nbOld, 6).rgb;
				}
			}
			vec4 indirectBounce = vec4(bounceAccum * (0.028 * float(GI_STRENGTH) * 0.25), 0.0);
			for (int k = 0; k < 7; k++) {
				irrCacheData[k] += indirectBounce;
			}
		}
	#endif

	float lightLen = max(max(irrCacheData[6].x, irrCacheData[6].y), irrCacheData[6].z);
	float scale = 3.0 * log(lightLen * (1.0 / 3.0) + 1.0) / (lightLen + 0.0001);
	bool canBlend = (camOffset == ivec3(0));
	for (int k = 0; k < 7; k++) {
		vec4 fresh = irrCacheData[k] * scale;
		if (canBlend) {
			vec4 prev = readIrradianceCache(iGlobalInvocationID, k);
			fresh = mix(prev, fresh, 0.5);
		}
		writeIrradianceCache(iGlobalInvocationID, k, fresh);
	}
}

#else
void main() {}
#endif
