#include "/lib/common.glsl"

const ivec3 workGroups = ivec3(4, 2, 4);

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"

void main() {
	ivec3 cellCoord = ivec3(gl_GlobalInvocationID.xyz);
	int localLightCount = readVolumePointer(cellCoord, 4);
	if (localLightCount <= 0) return;

	int topPtrs[64];
	float topScores[64];
	int count = 0;

	vec3 midPos = ((vec3(cellCoord) + 0.5) * 4.0 - vec3(pointerGridSize) * 0.5) * POINTER_VOLUME_RES + vec3(0.001, 0.002, -0.001);
	int lightStripLoc = readVolumePointer(cellCoord, 5) + 1;

	for (int k = 0; k < localLightCount; k++) {
		int thisPointer = readLightPointer(lightStripLoc + k);
		light_t thisLight = lights[thisPointer];
		float score = float(thisLight.brightnessMat >> 16) - length(midPos - thisLight.pos);
		if (score < 0.0) continue;
		if (count == 64 && score <= topScores[63]) continue;

		// Binary search insertion point in descending topScores[0..count-1]
		int lo = 0;
		int hi = count;
		while (lo < hi) {
			int mid = (lo + hi) >> 1;
			if (topScores[mid] >= score) lo = mid + 1;
			else hi = mid;
		}
		int endIdx = min(count, 63);
		for (int j = endIdx; j > lo; j--) {
			topScores[j] = topScores[j - 1];
			topPtrs[j] = topPtrs[j - 1];
		}
		topPtrs[lo] = thisPointer;
		topScores[lo] = score;
		if (count < 64) count++;
	}

	for (int k = 0; k < count; k++) {
		writeLightPointer(lightStripLoc + k, topPtrs[k]);
	}
	writeLightPointer(lightStripLoc - 1, count + 1);
	writeVolumePointer(cellCoord, 4, count);
}