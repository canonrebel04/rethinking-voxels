#include "/lib/common.glsl"

layout(local_size_x = 64) in;

const ivec3 workGroups = ivec3(2048, 1, 1);

#ifdef ACCURATE_RT
#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"

const int threadCount = workGroups.x * 64;
const int strideSize = max(MAX_TRIS / threadCount, 1);

void main() {
	int threadNum = int(gl_GlobalInvocationID.x);
	for (int i = strideSize * threadNum; i < strideSize * (threadNum + 1); i++) {
		if (i >= numFaces) break;
		tri_t thisTri = tris[i];
		int bp = thisTri.bvhParent;
		ivec3 pointerGridCoord = ivec3(
			bp & 511,
			(bp >> 9) & 511,
			(bp >> 18) & 511
		) >> 1;
		int globalAddr = readVolumePointer(pointerGridCoord, 1);
		if (globalAddr < maxStripIndex) {
			int localAddr = incrementTriPointer(globalAddr);
			if (localAddr <= readVolumePointer(pointerGridCoord, 0)) {
				writeTriPointer(globalAddr + localAddr, i);
			}
		}
	}
}
#else
void main() {}
#endif