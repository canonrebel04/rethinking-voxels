#include "/lib/common.glsl"

const ivec3 workGroups = ivec3(16, 8, 16);

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

#ifndef ACCURATE_RT

uniform int frameCounter;

#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"
#include "/lib/vx/voxelReading.glsl"

shared uint coarseOcc[8];

void main() {
	const vec3 defaultLightSize = 0.5 * vec3(BLOCKLIGHT_SOURCE_SIZE);
	const int intpointerVolumeRes = int(POINTER_VOLUME_RES + 0.001);

	uint localLinear = gl_LocalInvocationID.x + (gl_LocalInvocationID.y << 2u) + (gl_LocalInvocationID.z << 4u);
	if (localLinear < 8u) coarseOcc[localLinear] = 0u;
	barrier();

	ivec3 cellCoord = ivec3(gl_GlobalInvocationID.xyz);
	int nLights = 0;
	light_t localLights[intpointerVolumeRes * intpointerVolumeRes * intpointerVolumeRes];
	int localLightLevels[intpointerVolumeRes * intpointerVolumeRes * intpointerVolumeRes];
	uint occMask = 0u;

	for (int x0 = 0; x0 < intpointerVolumeRes; x0++) {
		for (int y0 = 0; y0 < intpointerVolumeRes; y0++) {
			for (int z0 = 0; z0 < intpointerVolumeRes; z0++) {
				ivec3 blockCoord = (cellCoord << 1) + ivec3(x0, y0, z0);
				if (readVoxelVolume(blockCoord, 0).x == 0u) {
					writeVoxelVolume(blockCoord, 1, uvec4(0u));
					continue;
				}
				writeVoxelVolume(blockCoord, 0, uvec4(0u));
				uvec4 packedData = readVoxelVolume(blockCoord, 1);
				if (packedData.x == 0u) continue;

				// Bit 29 of packedData.z is `notrace` (bit 5 of type byte)
				if ((packedData.z & (1u << 29u)) == 0u) {
					occMask |= 1u << uint(x0 | (y0 << 1) | (z0 << 2));
				}

				// Bit 27 of packedData.z is `emissive` (bit 3 of type byte)
				if ((packedData.z & (1u << 27u)) != 0u) {
					vxData thisVoxelData = unpackVxMap(packedData);
					light_t thisLight;
					thisLight.pos = vec3(blockCoord) - POINTER_VOLUME_RES * vec3(pointerGridSize) * 0.5;
					if (thisVoxelData.cuboid) {
						thisLight.pos += 0.5 * (thisVoxelData.upper + thisVoxelData.lower);
						#ifdef CORRECT_CUBOID_OFFSETS
							thisLight.size = 0.5 * (thisVoxelData.upper - thisVoxelData.lower);
						#else
							thisLight.size = defaultLightSize;
						#endif
					} else {
						thisLight.pos += thisVoxelData.midcoord;
						#ifdef CORRECT_CUBOID_OFFSETS
							thisLight.size = thisVoxelData.full ? vec3(0.5) : defaultLightSize;
						#else
							thisLight.size = defaultLightSize;
						#endif
					}
					thisLight.packedColor = int(thisVoxelData.lightcol.x * 255.9) + (int(thisVoxelData.lightcol.y * 255.9) << 8) + (int(thisVoxelData.lightcol.z * 255.9) << 16);
					thisLight.brightnessMat = thisVoxelData.mat + (thisVoxelData.lightlevel << 16);
					#ifdef CLUMP_LIGHTS
					bool alreadyHadThisOne = false;
					for (int k = 0; k < nLights; k++)
						if (localLights[k].brightnessMat == thisLight.brightnessMat) {
							alreadyHadThisOne = true;
							vec3 jointLower = min(localLights[k].pos - localLights[k].size, thisLight.pos - thisLight.size);
							vec3 jointUpper = max(localLights[k].pos + localLights[k].size, thisLight.pos + thisLight.size);
							localLights[k].pos = 0.5 * (jointLower + jointUpper);
							localLights[k].size = 0.5 * (jointUpper - jointLower);
							break;
						}
					if (alreadyHadThisOne) continue;
					#endif
					localLightLevels[nLights] = thisVoxelData.lightlevel;
					localLights[nLights++] = thisLight;
				}
			}
		}
	}

	// Write Level-1 (2x2x2) occupancy mask into slot 3
	writeVolumePointer(cellCoord, 3, int(occMask));

	// Build & write Level-2 (4x4x4) coarse occupancy mask into slot 6 via shared memory
	uint subIdx = (gl_LocalInvocationID.x >> 1u) | ((gl_LocalInvocationID.y >> 1u) << 1u) | ((gl_LocalInvocationID.z >> 1u) << 2u);
	uint subBit = (gl_LocalInvocationID.x & 1u) | ((gl_LocalInvocationID.y & 1u) << 1u) | ((gl_LocalInvocationID.z & 1u) << 2u);
	if (occMask != 0u) atomicOr(coarseOcc[subIdx], 1u << subBit);
	barrier();
	if (subBit == 0u) {
		writeVolumePointer(cellCoord >> 1, 6, int(coarseOcc[subIdx]));
	}

	for (int n = 0; n < nLights; n++) {
		int globalLightId = atomicAdd(numLights, 1);
		if (globalLightId >= MAX_LIGHTS) break;
		lights[globalLightId] = localLights[n];
		ivec3 coords = ivec3(localLights[n].pos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
		int rangeCells = localLightLevels[n] / int(4.01 * POINTER_VOLUME_RES) + 1;
		ivec3 lowerBound = max(coords - rangeCells, ivec3(0));
		ivec3 upperBound = min(coords + rangeCells, (pointerGridSize >> 2) - 1);
		for (int x = lowerBound.x; x <= upperBound.x; x++) {
			for (int y = lowerBound.y; y <= upperBound.y; y++) {
				for (int z = lowerBound.z; z <= upperBound.z; z++) {
					incrementVolumePointer(ivec3(x, y, z), 4);
				}
			}
		}
	}
}
#else
void main() {}
#endif