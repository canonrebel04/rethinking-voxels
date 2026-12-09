#include "/lib/common.glsl"

const ivec3 workGroups = ivec3(16, 8, 16);

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

#ifdef ACCURATE_RT

uniform int frameCounter;
uniform sampler2D blockAtlas;

#define WRITE_TO_SSBOS
#include "/lib/vx/SSBOs.glsl"
#include "/lib/materials/shadowchecks_precise.glsl"

#define LOCAL_MAX_LIGHTCOUNT 8
void main() {
	ivec3 cellCoord = ivec3(gl_GlobalInvocationID.xyz);
	int triCountHere = readVolumePointer(cellCoord, 0);
	if (triCountHere <= 0) return;

	vec3 thisVoxelLower = vec3(cellCoord) - vec3(pointerGridSize) * 0.5;
	int triStripStart = readVolumePointer(cellCoord, 1);
	triCountHere = min(triCountHere, maxStripIndex - triStripStart);
	int mats[LOCAL_MAX_LIGHTCOUNT];
	ivec3 locs[LOCAL_MAX_LIGHTCOUNT];
	int nLights = 0;
	int lightClumps[LOCAL_MAX_TRIS/2][LOCAL_MAX_LIGHTCOUNT];
	int lightClumpTriCounts[LOCAL_MAX_LIGHTCOUNT];
	vec3 lowerBound = vec3(100000.0);
	vec3 upperBound = vec3(-100000.0);
	for (int i = 0; i < LOCAL_MAX_LIGHTCOUNT; i++) {
		mats[i] = -1;
		locs[i] = ivec3(-1);
		lightClumpTriCounts[i] = 0;
	}
	for (int i = 1; i <= triCountHere; i++) {
		int thisTriId = readTriPointer(triStripStart + i);
		tri_t thisTri = tris[thisTriId];
		vec3 lower0 = min(min(
			thisTri.pos[0],
			thisTri.pos[1]),
			thisTri.pos[2]
		);
		vec3 upper0 = max(max(
			thisTri.pos[0],
			thisTri.pos[1]),
			thisTri.pos[2]
		);
		lowerBound = min(lower0, lowerBound);
		upperBound = max(upper0, upperBound);
		int mat = int(thisTri.matBools & 65535u);
		if (getEmissive(mat)) {
			vec3 avgPos = 0.5 * (lower0 + upper0);
			vec3 localPos = avgPos / POINTER_VOLUME_RES - thisVoxelLower;
			ivec3 loc = ivec3(greaterThan(localPos, vec3(0.5)));
			bool newLight = true;
			for (int j = 0; j < nLights; j++) {
				vec3 dpos = abs(localPos - vec3(locs[j]) * 0.5 - 0.25);
				if (mats[j] == mat && max(max(dpos.x, dpos.y), dpos.z) < 0.27) {
					newLight = false;
					lightClumps[lightClumpTriCounts[j]][j] = thisTriId;
					if (lightClumpTriCounts[j] < LOCAL_MAX_TRIS / 2 - 1) lightClumpTriCounts[j]++;
				}
			}
			if (newLight && nLights < LOCAL_MAX_LIGHTCOUNT) {
				mats[nLights] = mat;
				locs[nLights] = loc;
				lightClumps[0][nLights] = thisTriId;
				lightClumpTriCounts[nLights] = 1;
				nLights++;
			}
		}
	}
	lowerBound = lowerBound / POINTER_VOLUME_RES - vec3(cellCoord) + vec3(pointerGridSize) * 0.5;
	upperBound = upperBound / POINTER_VOLUME_RES - vec3(cellCoord) + vec3(pointerGridSize) * 0.5;
	ivec3 lowerBoundQuantized = clamp(ivec3(clamp(lowerBound, vec3(0.0), vec3(1.0)) * 31.0 - 0.9), ivec3(0), ivec3(31));
	ivec3 upperBoundQuantized = clamp(ivec3(clamp(upperBound, vec3(0.0), vec3(1.0)) * 31.0 + 0.9), ivec3(0), ivec3(31));
	int packedBounds =
		lowerBoundQuantized.x +
		(lowerBoundQuantized.y << 5) +
		(lowerBoundQuantized.z << 10) +
		(upperBoundQuantized.x << 15) +
		(upperBoundQuantized.y << 20) +
		(upperBoundQuantized.z << 25);
	writeVolumePointer(cellCoord, 2, packedBounds);
	for (int i = 0; i < nLights; i++) {
		int mat = mats[i];
		vec3 lower = vec3( 100000.0);
		vec3 upper = vec3(-100000.0);
		bool detectLightCol = false;
		bool avgBound = false;
		vec3 lightCol = getLightCol(mat);
		float lightColSamples = 0.0;
		if (lightCol == vec3(0.0)) {
			detectLightCol = true;
		}
		if (
			mat == 10496 ||
			mat == 10497 ||
			mat == 10528 ||
			mat == 10529 ||
			mat == 12604 ||
			mat == 12605
		) avgBound = true;
		for (int j = 0; j < lightClumpTriCounts[i]; j++) {
			tri_t thisTri = tris[lightClumps[j][i]];
			vec3 thisLower = min(min(
				thisTri.pos[0],
				thisTri.pos[1]),
				thisTri.pos[2]
			);
			vec3 thisUpper = max(max(
				thisTri.pos[0],
				thisTri.pos[1]),
				thisTri.pos[2]
			);
			if (avgBound) {
				vec3 avg0 = 0.5 * (thisLower + thisUpper);
				lower = min(lower, avg0);
				upper = max(upper, avg0);
			} else {
				lower = min(lower, thisLower);
				upper = max(upper, thisUpper);
			}
			if (detectLightCol) {
				ivec2 texCoord = (
					ivec2(thisTri.texCoord[0] & 65535u, thisTri.texCoord[0] >> 16u) +
					ivec2(thisTri.texCoord[1] & 65535u, thisTri.texCoord[1] >> 16u) +
					ivec2(thisTri.texCoord[2] & 65535u, thisTri.texCoord[2] >> 16u)
				) / 3;
				vec4 lightCol0 = texelFetch(blockAtlas, texCoord, 0);
				lightCol += lightCol0.rgb * lightCol0.a;
				lightColSamples += lightCol0.a;
			}
		}
		if (detectLightCol) {
			lightCol /= max(lightColSamples, 0.0001);
			lightCol = 0.97 * lightCol + 0.03;
		}
		vec3 avg = 0.5 * (upper + lower);
		#ifdef CORRECT_CUBOID_OFFSETS
			vec3 size = max(0.5 * (upper - lower), vec3(0.01));
		#else
			vec3 size = vec3(BLOCKLIGHT_SOURCE_SIZE);
		#endif
		int lightLevel = getLightLevel(mat);
		light_t thisLight;
		thisLight.pos = avg;
		thisLight.size = size;
		thisLight.packedColor = int(255.0 * lightCol.x + 0.5) + (int(255.0 * lightCol.y + 0.5) << 8) + (int(255.0 * lightCol.z + 0.5) << 16);
		thisLight.brightnessMat = mat + (lightLevel << 16);
		int globalLightId = atomicAdd(numLights, 1);
		if (globalLightId < MAX_LIGHTS) {
			lights[globalLightId] = thisLight;
		} else {
			break;
		}
		ivec3 coords = ivec3(thisLight.pos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
		int rangeCells = lightLevel / int(4.01 * POINTER_VOLUME_RES) + 1;
		ivec3 lBound = max(coords - rangeCells, ivec3(0));
		ivec3 uBound = min(coords + rangeCells, (pointerGridSize >> 2) - 1);
		for (int x = lBound.x; x <= uBound.x; x++) {
			for (int y = lBound.y; y <= uBound.y; y++) {
				for (int z = lBound.z; z <= uBound.z; z++) {
					incrementVolumePointer(ivec3(x, y, z), 4);
				}
			}
		}
	}
}
#else
void main() {}
#endif
