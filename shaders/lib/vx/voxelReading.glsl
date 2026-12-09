#ifndef READING
#define READING

#include "/lib/vx/SSBOs.glsl"

struct vxData {
	vec3 lower;
	vec3 upper;
	vec3 midcoord;
	vec3 lightcol;
	ivec2 texelcoord;
	int spritesize;
	int mat;
	int lightlevel;
	int skylight;
	bool trace;
	bool full;
	bool cuboid;
	bool alphatest;
	bool emissive;
	bool crossmodel;
	bool connectsides;
	bool entity;
};

//read data from the voxel map (excluding flood fill data)
#ifndef ACCURATE_RT
vxData unpackVxMap(uvec4 packedData) {
	vxData data;
	if (packedData.x == 0u) {
		data.lightcol = vec3(0.0);
		data.texelcoord = ivec2(-1);
		data.lower = vec3(0.0);
		data.upper = vec3(0.0);
		data.midcoord = vec3(0.5);
		data.mat = -1;
		data.full = false;
		data.cuboid = false;
		data.alphatest = false;
		data.trace = false;
		data.emissive = false;
		data.crossmodel = false;
		data.spritesize = 0;
		data.lightlevel = 0;
		data.skylight = 15;
		data.connectsides = false;
		data.entity = false;
	} else {
		data.lightcol = vec3(
			packedData.z & 255u,
			(packedData.z >> 8u) & 255u,
			(packedData.z >> 16u) & 255u
		) * (1.0 / 255.0);
		data.texelcoord = ivec2(
			packedData.y & 65535u,
			packedData.y >> 16u
		);
		data.mat = int(packedData.x & 65535u);
		uint type = packedData.z >> 24u;
		data.alphatest = (type & 1u) != 0u;
		data.crossmodel = (type & 2u) != 0u;
		data.full = (type & 4u) != 0u;
		data.emissive = (type & 8u) != 0u;
		data.cuboid = ((type & 16u) != 0u) && !data.full;
		data.trace = (type & 32u) == 0u;
		data.connectsides = (type & 64u) != 0u;
		data.entity = (type & 128u) != 0u;
		data.spritesize = 1 << int((packedData.w >> 24u) & 15u);
		data.lightlevel = int(packedData.x >> 16u);
		data.skylight = int((packedData.w >> 28u) & 15u);
		if (data.cuboid) {
			data.lower = vec3(
				packedData.w & 15u,
				(packedData.w >> 4u) & 15u,
				(packedData.w >> 8u) & 15u
			) * (1.0 / 16.0);
			data.upper = vec3(
				((packedData.w >> 12u) & 15u) + 1u,
				((packedData.w >> 16u) & 15u) + 1u,
				((packedData.w >> 20u) & 15u) + 1u
			) * (1.0 / 16.0);
		} else {
			data.lower = vec3(0.0);
			data.upper = vec3(1.0);
		}
		if (data.crossmodel || data.entity) {
			data.midcoord = vec3(
				packedData.w & 255u,
				(packedData.w >> 8u) & 255u,
				(packedData.w >> 16u) & 255u
			) * (1.0 / 256.0);
		} else {
			data.midcoord = vec3(0.5);
		}
	}
	return data;
}

vxData readVxMap(ivec3 coords) {
	return unpackVxMap(readVoxelVolume(coords, 1));
}
#else
vxData readVxMap(ivec3 coords) {
	vxData data;
	data.lightcol = vec3(0.0);
	data.texelcoord = ivec2(-1);
	data.lower = vec3(0.0);
	data.upper = vec3(0.0);
	data.midcoord = vec3(0.5);
	data.mat = -1;
	data.full = false;
	data.cuboid = false;
	data.alphatest = false;
	data.trace = false;
	data.emissive = false;
	data.crossmodel = false;
	data.spritesize = 0;
	data.lightlevel = 0;
	data.skylight = 15;
	data.connectsides = false;
	data.entity = false;
	return data;
}
#endif

vxData readVxMap(vec3 vxPos) {
	ivec3 coord = ivec3(vxPos + pointerGridSize * POINTER_VOLUME_RES / 2);
	return readVxMap(coord);
}
#endif