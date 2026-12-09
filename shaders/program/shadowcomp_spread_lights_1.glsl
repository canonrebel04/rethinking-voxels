#include "/lib/common.glsl"

const ivec3 workGroups = ivec3(1024, 1, 1);

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"

void main() {
	if (int(gl_GlobalInvocationID.x) >= numLights) return;
	light_t thisLight = lights[gl_GlobalInvocationID.x];
	ivec3 coords = ivec3(thisLight.pos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
	int lightlevel = thisLight.brightnessMat >> 16;
	int rangeCells = lightlevel / int(4.01 * POINTER_VOLUME_RES) + 1;
	ivec3 lowerBound = max(coords - rangeCells, ivec3(0));
	ivec3 upperBound = min(coords + rangeCells, (pointerGridSize >> 2) - 1);
	for (int x = lowerBound.x; x <= upperBound.x; x++) {
		for (int y = lowerBound.y; y <= upperBound.y; y++) {
			for (int z = lowerBound.z; z <= upperBound.z; z++) {
				int globalCoord = readVolumePointer(ivec3(x, y, z), 5);
				int localCoord = incrementLightPointer(globalCoord);
				if (localCoord <= readVolumePointer(ivec3(x, y, z), 4))
					writeLightPointer(globalCoord + localCoord, int(gl_GlobalInvocationID.x));
			}
		}
	}
}