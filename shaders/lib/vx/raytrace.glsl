#ifndef RAYTRACE
	#define RAYTRACE
	#include "/lib/vx/SSBOs.glsl"
	#ifndef ACCURATE_RT
		#include "/lib/vx/voxelReading.glsl"
	#endif

	const mat3 eye = mat3(1.0);

	struct ray_hit_t {
		vec4 rayColor;
		vec4 transColor;
		int triId;
		int transTriId;
		vec3 pos;
		vec3 transPos;
		vec3 normal;
		vec3 transNormal;
	};

	#ifndef ACCURATE_RT
		// Fast branchless slab AABB intersection returning hit t (or 10000.0 on miss) and setting hit axis n
		float slabIntersect(vec3 pos, vec3 invDir, vec3 bmin, vec3 bmax, float minT, float maxT, inout int hitAxis) {
			vec3 t0 = (bmin - pos) * invDir;
			vec3 t1 = (bmax - pos) * invDir;
			vec3 tNearV = min(t0, t1);
			vec3 tFarV  = max(t0, t1);
			float tNear = max(max(tNearV.x, tNearV.y), tNearV.z);
			float tFar  = min(min(tFarV.x,  tFarV.y),  tFarV.z);
			if (tFar < max(tNear, minT) || tNear >= maxT) return 10000.0;
			float tHit = (tNear >= minT) ? tNear : tFar;
			if (tHit >= maxT) return 10000.0;
			vec3 testV = (tNear >= minT) ? tNearV : tFarV;
			if (tNear >= minT) {
				hitAxis = (testV.x >= testV.y && testV.x >= testV.z) ? 0 : ((testV.y >= testV.z) ? 1 : 2);
			} else {
				hitAxis = (testV.x <= testV.y && testV.x <= testV.z) ? 0 : ((testV.y <= testV.z) ? 1 : 2);
			}
			return tHit;
		}

		// Cuboid intersection algorithm (vectorized slab test; only allocates connect cuboids when needed)
		float aabbIntersect(vxData data, vec3 pos, vec3 dir, inout int n) {
			float dirLen = max(length(dir), 0.00001);
			float minT = -0.00005 / dirLen;
			vec3 safeDir = vec3(
				abs(dir.x) < 1e-7 ? (dir.x < 0.0 ? -1e-7 : 1e-7) : dir.x,
				abs(dir.y) < 1e-7 ? (dir.y < 0.0 ? -1e-7 : 1e-7) : dir.y,
				abs(dir.z) < 1e-7 ? (dir.z < 0.0 ? -1e-7 : 1e-7) : dir.z
			);
			vec3 invDir = 1.0 / safeDir;
			vec3 offset = 0.001 * eye[n] * sign(dir[n]);
			vec3 localPos = fract(pos + offset) - offset;

			float w = 10000.0;
			bool renderMainCuboid = true;

			if (data.connectsides) {
				bvec2 renderConnectCuboids = bvec2(false);
				vec3 cMin0 = vec3(min(data.lower + 0.0625, 0.4375));
				vec3 cMax0 = vec3(max(data.upper - 0.0625, 0.5625));
				vec3 cMin1 = cMin0;
				vec3 cMax1 = cMax0;
				float yLow  = abs(data.lower.x - 0.375) < 0.01 ? 0.375 : 0.0;
				float yHigh = abs(data.lower.x - 0.25)  < 0.01 ? 0.875 : (abs(data.lower.x - 0.375) < 0.01 ? 0.9375 : 1.0);
				cMin0.y = yLow; cMax0.y = yHigh;
				cMin1.y = yLow; cMax1.y = yHigh;

				const vec3 halfGrid = vec3(pointerGridSize) * (POINTER_VOLUME_RES * 0.5);
				for (int k = 0; k < 4; k++) {
					vec3 blockOffset = vec3(float((k & 1) * 2 - 1)) * vec3(float(1 - (k >> 1)), 0.0, float(k >> 1));
					vec3 thisOffsetPos = pos + offset + blockOffset;
					if (all(greaterThan(thisOffsetPos, -halfGrid)) && all(lessThan(thisOffsetPos, halfGrid))) {
						vxData offsetData = readVxMap(thisOffsetPos);
						if ((offsetData.connectsides && !(abs(offsetData.lower.x - 0.375) < 0.01 ^^ abs(data.lower.x - 0.375) < 0.01)) || (offsetData.full && !offsetData.alphatest)) {
							if (k == 0)      { cMin0.x = 0.0; renderConnectCuboids.x = true; }
							else if (k == 1) { cMax0.x = 1.0; renderConnectCuboids.x = true; }
							else if (k == 2) { cMin1.z = 0.0; renderConnectCuboids.y = true; }
							else             { cMax1.z = 1.0; renderConnectCuboids.y = true; }
						}
					}
				}
				if (abs(data.lower.x - 0.25) < 0.01 &&
					((renderConnectCuboids == bvec2(true, false) && cMin0.x < 0.01 && cMax0.x > 0.99) ||
					 (renderConnectCuboids == bvec2(false, true) && cMin1.z < 0.01 && cMax1.z > 0.99))) {
					renderMainCuboid = false;
				}
				if (renderConnectCuboids.x) {
					int ax = n;
					float w0 = slabIntersect(localPos, invDir, cMin0, cMax0, minT, w, ax);
					if (w0 < w) { w = w0; n = ax; }
				}
				if (renderConnectCuboids.y) {
					int ax = n;
					float w1 = slabIntersect(localPos, invDir, cMin1, cMax1, minT, w, ax);
					if (w1 < w) { w = w1; n = ax; }
				}
			}

			if (renderMainCuboid) {
				int ax = n;
				float wm = slabIntersect(localPos, invDir, data.lower, data.upper, minT, w, ax);
				if (wm < w) { w = wm; n = ax; }
			}
			return w;
		}

		// Returns color data of the block at pos, when hit by ray in direction dir
		vec4 handledata(vxData data, sampler2D atlas, inout vec3 pos, inout vec3 dir, int n) {
			if (!data.crossmodel) {
				if (data.cuboid) {
					float w = aabbIntersect(data, pos, dir, n);
					if (w > 9999.0) return vec4(0.0);
					pos += w * dir;
				}
				vec2 spritecoord = vec2(n != 0 ? fract(pos.x) : fract(pos.z), n != 1 ? fract(-pos.y) : fract(pos.z));
				ivec2 texcoord = data.texelcoord - data.spritesize + ivec2(2.0 * float(data.spritesize) * spritecoord);
				vec4 color = texelFetch(atlas, texcoord, 0);
				if (!data.alphatest) color.a = 1.0;
				else if (color.a > 0.1 && color.a < 0.9) color.a = min(pow(color.a, TRANSLUCENT_LIGHT_TINT), 0.8);
				color.rgb *= data.emissive ? vec3(1.0) : data.lightcol;
				dir = -eye[n] * sign(dir);
				return color;
			}
			vec3 offset = 0.001 * eye[n] * sign(dir[n]);
			vec3 blockInnerPos0 = fract(pos + offset) - offset;
			vec3 blockInnerPos = blockInnerPos0 - vec3(data.midcoord.x, 0.0, data.midcoord.z);
			float denom0 = dir.x + dir.z;
			float denom1 = dir.z - dir.x;
			float w0 = abs(denom0) > 1e-6 ? (-blockInnerPos.x - blockInnerPos.z) / denom0 : -1.0;
			float w1 = abs(denom1) > 1e-6 ? ( blockInnerPos.x - blockInnerPos.z) / denom1 : -1.0;
			vec3 p0 = blockInnerPos + w0 * dir + vec3(0.5, 0.0, 0.5);
			vec3 p1 = blockInnerPos + w1 * dir + vec3(0.5, 0.0, 0.5);
			bool valid0 = (max(max(abs(p0.x - 0.5), 0.8 * abs(p0.y - 0.5)), abs(p0.z - 0.5)) < 0.4) && w0 > -0.0001;
			bool valid1 = (max(max(abs(p1.x - 0.5), 0.8 * abs(p1.y - 0.5)), abs(p1.z - 0.5)) < 0.4) && w1 > -0.0001;
			vec4 color0 = valid0 ? texelFetch(atlas, ivec2(vec2(data.texelcoord) + (float(data.spritesize) - 0.5) * (1.0 - p0.xy * 2.0)), 0) : vec4(0.0);
			vec4 color1 = valid1 ? texelFetch(atlas, ivec2(vec2(data.texelcoord) + (float(data.spritesize) - 0.5) * (1.0 - p1.xy * 2.0)), 0) : vec4(0.0);
			color0.xyz *= data.emissive ? vec3(1.0) : data.lightcol;
			color1.xyz *= data.emissive ? vec3(1.0) : data.lightcol;
			valid0 = valid0 && color0.a > 0.1;
			valid1 = valid1 && color1.a > 0.1;
			if (w0 < w1) {
				pos += (valid0 ? w0 : (valid1 ? w1 : 0.0)) * dir;
				dir = valid0 ?
					-vec3(0.7071, 0.0, 0.7071) * sign(dot(dir, vec3(1.0, 0.0, 1.0))) :
					(valid1 ? -vec3(0.7071, 0.0, -0.7071) * sign(dot(dir, vec3(1.0, 0.0, -1.0))) : vec3(0.0));
				return vec4(color0.xyz * color0.a, color0.a) + (1.0 - color0.a) * vec4(color1.xyz * color1.a, color1.a);
			} else {
				pos += (valid1 ? w1 : (valid0 ? w0 : 0.0)) * dir;
				dir = valid1 ?
					-vec3(0.7071, 0.0, -0.7071) * sign(dot(dir, vec3(1.0, 0.0, -1.0))) :
					(valid0 ? -vec3(0.7071, 0.0, 0.7071) * sign(dot(dir, vec3(1.0, 0.0, 1.0))) : vec3(0.0));
				return vec4(color1.xyz * color1.a, color1.a) + (1.0 - color1.a) * vec4(color0.xyz * color0.a, color0.a);
			}
		}

		// 2-level hierarchical empty-space-skipping integer DDA voxel raytracer
		ray_hit_t raytrace(bool lowDetail, vec3 pos0, vec3 dir, sampler2D atlas) {
			const ivec3 vxSize = pointerGridSize * 2;
			const vec3 vxHalf = vec3(pointerGridSize);

			ray_hit_t returnVal;
			returnVal.pos = pos0 + dir;
			returnVal.transPos = vec3(-10000.0);
			returnVal.transColor = vec4(0.0);
			returnVal.rayColor = vec4(0.0);
			returnVal.normal = vec3(0.0);
			returnVal.transNormal = vec3(0.0);
			returnVal.transTriId = -1;
			returnVal.triId = -1;

			vec3 safeDir = vec3(
				abs(dir.x) < 1e-7 ? (dir.x < 0.0 ? -1e-7 : 1e-7) : dir.x,
				abs(dir.y) < 1e-7 ? (dir.y < 0.0 ? -1e-7 : 1e-7) : dir.y,
				abs(dir.z) < 1e-7 ? (dir.z < 0.0 ? -1e-7 : 1e-7) : dir.z
			);
			vec3 invDir = 1.0 / safeDir;
			vec3 tDelta = abs(invDir);
			ivec3 stepDir = ivec3(greaterThanEqual(safeDir, vec3(0.0))) * 2 - 1;
			ivec3 stepPos = max(stepDir, ivec3(0));

			vec3 g0 = pos0 + vxHalf;
			vec3 tb0 = (vec3(0.0) - g0) * invDir;
			vec3 tb1 = (vec3(vxSize) - g0) * invDir;
			vec3 tNearV = min(tb0, tb1);
			vec3 tFarV  = max(tb0, tb1);
			float tEnter = max(0.0, max(max(tNearV.x, tNearV.y), tNearV.z));
			float tExit  = min(1.0, min(min(tFarV.x,  tFarV.y),  tFarV.z));
			if (tEnter >= tExit) return returnVal;

			float t = tEnter;
			vec3 startG = g0 + (t + 1e-5) * dir;
			ivec3 voxelCoord = clamp(ivec3(floor(startG)), ivec3(0), vxSize - 1);
			vec3 tMax = (vec3(voxelCoord + stepPos) - g0) * invDir;
			int lastAxis = (tMax.x < tMax.y && tMax.x < tMax.z) ? 0 : ((tMax.y < tMax.z) ? 1 : 2);

			vec4 rayColor = vec4(0.0);
			vec4 oldRayColor = vec4(0.0);
			int mat = 0;
			vec3 hitPos = pos0 + dir;

			ivec3 cachedCoarse = ivec3(-1);
			int coarseMask = 0;
			ivec3 cachedMacro = ivec3(-1);
			int macroMask = 0;

			for (int k = 0; k < 512 && t < tExit && rayColor.a < 0.999; k++) {
				// Level-2 (4x4x4) coarse empty-space check
				ivec3 coarseCoord = voxelCoord >> 2;
				if (coarseCoord != cachedCoarse) {
					cachedCoarse = coarseCoord;
					coarseMask = readVolumePointer(coarseCoord, 6);
				}
				if (coarseMask == 0) {
					ivec3 cellMin = coarseCoord << 2;
					ivec3 cellExit = cellMin + (stepPos << 2);
					vec3 tCell = (vec3(cellExit) - g0) * invDir;
					int exAxis = (tCell.x <= tCell.y && tCell.x <= tCell.z) ? 0 : ((tCell.y <= tCell.z) ? 1 : 2);
					t = tCell[exAxis];
					if (t >= tExit) break;
					ivec3 nextVox = clamp(ivec3(floor(g0 + t * dir)), cellMin, cellMin + 3);
					nextVox[exAxis] = cellExit[exAxis] + (stepDir[exAxis] > 0 ? 0 : -1);
					voxelCoord = nextVox;
					if (any(lessThan(voxelCoord, ivec3(0))) || any(greaterThanEqual(voxelCoord, vxSize))) break;
					lastAxis = exAxis;
					tMax = (vec3(voxelCoord + stepPos) - g0) * invDir;
					continue;
				}

				// Level-1 (2x2x2) macro empty-space check
				ivec3 macroCoord = voxelCoord >> 1;
				if (macroCoord != cachedMacro) {
					cachedMacro = macroCoord;
					int coarseBit = (macroCoord.x & 1) | ((macroCoord.y & 1) << 1) | ((macroCoord.z & 1) << 2);
					macroMask = ((coarseMask & (1 << coarseBit)) != 0) ? readVolumePointer(macroCoord, 3) : 0;
				}
				if (macroMask == 0) {
					ivec3 cellMin = macroCoord << 1;
					ivec3 cellExit = cellMin + (stepPos << 1);
					vec3 tCell = (vec3(cellExit) - g0) * invDir;
					int exAxis = (tCell.x <= tCell.y && tCell.x <= tCell.z) ? 0 : ((tCell.y <= tCell.z) ? 1 : 2);
					t = tCell[exAxis];
					if (t >= tExit) break;
					ivec3 nextVox = clamp(ivec3(floor(g0 + t * dir)), cellMin, cellMin + 1);
					nextVox[exAxis] = cellExit[exAxis] + (stepDir[exAxis] > 0 ? 0 : -1);
					voxelCoord = nextVox;
					if (any(lessThan(voxelCoord, ivec3(0))) || any(greaterThanEqual(voxelCoord, vxSize))) break;
					lastAxis = exAxis;
					tMax = (vec3(voxelCoord + stepPos) - g0) * invDir;
					continue;
				}

				// Sub-voxel occupancy test before touching 16-byte voxelVolume SSBO
				int subBit = (voxelCoord.x & 1) | ((voxelCoord.y & 1) << 1) | ((voxelCoord.z & 1) << 2);
				if ((macroMask & (1 << subBit)) != 0) {
					uvec4 packedData = readVoxelVolume(voxelCoord, 1);
					if (packedData.x != 0u) {
						uint type = packedData.z >> 24u;
						if (lowDetail && (type & 5u) == 4u) {
							returnVal.pos = pos0 + t * dir;
							returnVal.normal = -eye[lastAxis] * float(stepDir[lastAxis]);
							returnVal.rayColor = vec4(0.0, 0.0, 0.0, 1.0);
							return returnVal;
						}
						if ((type & 32u) == 0u) {
							vxData voxeldata = unpackVxMap(packedData);
							vec3 pos = pos0 + t * dir;
							returnVal.normal = dir;
							vec4 newColor = handledata(voxeldata, atlas, pos, returnVal.normal, lastAxis);
							if (k == 0 && dot(pos - pos0, dir) <= 0.0001) newColor.a = 0.0;
							else if (dot(pos - pos0, dir) < 0.0) newColor.a = 0.0;

							bool samemat = (voxeldata.mat == mat);
							mat = 0;
							if (newColor.a > 0.1) {
								mat = voxeldata.mat;
								hitPos = pos;
							} else {
								returnVal.normal = vec3(0.0);
							}
							if (samemat) newColor.a = clamp(10.0 * newColor.a - 9.0, 0.0, 1.0);
							oldRayColor = rayColor;
							rayColor.rgb += (1.0 - rayColor.a) * newColor.a * newColor.rgb;
							rayColor.a += (1.0 - rayColor.a) * newColor.a;
							if (oldRayColor.a < 0.1 && rayColor.a > 0.1 && rayColor.a < 0.9) {
								returnVal.transPos = pos;
								returnVal.transNormal = returnVal.normal;
							}
							if (rayColor.a >= 0.999) break;
						}
					}
				}

				// Unit DDA step
				if (tMax.x < tMax.y) {
					if (tMax.x < tMax.z) {
						t = tMax.x;
						tMax.x += tDelta.x;
						voxelCoord.x += stepDir.x;
						lastAxis = 0;
					} else {
						t = tMax.z;
						tMax.z += tDelta.z;
						voxelCoord.z += stepDir.z;
						lastAxis = 2;
					}
				} else {
					if (tMax.y < tMax.z) {
						t = tMax.y;
						tMax.y += tDelta.y;
						voxelCoord.y += stepDir.y;
						lastAxis = 1;
					} else {
						t = tMax.z;
						tMax.z += tDelta.z;
						voxelCoord.z += stepDir.z;
						lastAxis = 2;
					}
				}
				if (any(lessThan(voxelCoord, ivec3(0))) || any(greaterThanEqual(voxelCoord, vxSize))) break;
			}

			returnVal.rayColor = rayColor;
			returnVal.transColor = oldRayColor;
			returnVal.pos = hitPos;
			return returnVal;
		}

		ray_hit_t raytrace(vec3 pos0, vec3 dir, sampler2D atlas) {
			return raytrace(false, pos0, dir, atlas);
		}

		// Dedicated high-speed shadow transmittance raytracer with opaque fast-exit
		// Returns RGB transmittance: vec3(0.0) = blocked, vec3(1.0) = clear, colored = stained glass/water
		vec3 raytraceShadow(vec3 pos0, vec3 dir, vec3 targetPos, vec3 targetHalfSize, sampler2D atlas) {
			const ivec3 vxSize = pointerGridSize * 2;
			const vec3 vxHalf = vec3(pointerGridSize);
			vec3 invTargetBound = 1.0 / (max(targetHalfSize, vec3(0.5)) + 0.02);

			vec3 safeDir = vec3(
				abs(dir.x) < 1e-7 ? (dir.x < 0.0 ? -1e-7 : 1e-7) : dir.x,
				abs(dir.y) < 1e-7 ? (dir.y < 0.0 ? -1e-7 : 1e-7) : dir.y,
				abs(dir.z) < 1e-7 ? (dir.z < 0.0 ? -1e-7 : 1e-7) : dir.z
			);
			vec3 invDir = 1.0 / safeDir;
			vec3 tDelta = abs(invDir);
			ivec3 stepDir = ivec3(greaterThanEqual(safeDir, vec3(0.0))) * 2 - 1;
			ivec3 stepPos = max(stepDir, ivec3(0));

			vec3 g0 = pos0 + vxHalf;
			vec3 tb0 = (vec3(0.0) - g0) * invDir;
			vec3 tb1 = (vec3(vxSize) - g0) * invDir;
			vec3 tNearV = min(tb0, tb1);
			vec3 tFarV  = max(tb0, tb1);
			float tEnter = max(0.0, max(max(tNearV.x, tNearV.y), tNearV.z));
			float tExit  = min(1.0, min(min(tFarV.x,  tFarV.y),  tFarV.z));
			if (tEnter >= tExit) return vec3(1.0);

			float t = tEnter;
			vec3 startG = g0 + (t + 1e-5) * dir;
			ivec3 voxelCoord = clamp(ivec3(floor(startG)), ivec3(0), vxSize - 1);
			vec3 tMax = (vec3(voxelCoord + stepPos) - g0) * invDir;
			int lastAxis = (tMax.x < tMax.y && tMax.x < tMax.z) ? 0 : ((tMax.y < tMax.z) ? 1 : 2);

			vec3 transmittance = vec3(1.0);
			int mat = 0;

			ivec3 cachedCoarse = ivec3(-1);
			int coarseMask = 0;
			ivec3 cachedMacro = ivec3(-1);
			int macroMask = 0;

			for (int k = 0; k < 256 && t < tExit; k++) {
				ivec3 coarseCoord = voxelCoord >> 2;
				if (coarseCoord != cachedCoarse) {
					cachedCoarse = coarseCoord;
					coarseMask = readVolumePointer(coarseCoord, 6);
				}
				if (coarseMask == 0) {
					ivec3 cellMin = coarseCoord << 2;
					ivec3 cellExit = cellMin + (stepPos << 2);
					vec3 tCell = (vec3(cellExit) - g0) * invDir;
					int exAxis = (tCell.x <= tCell.y && tCell.x <= tCell.z) ? 0 : ((tCell.y <= tCell.z) ? 1 : 2);
					t = tCell[exAxis];
					if (t >= tExit) break;
					ivec3 nextVox = clamp(ivec3(floor(g0 + t * dir)), cellMin, cellMin + 3);
					nextVox[exAxis] = cellExit[exAxis] + (stepDir[exAxis] > 0 ? 0 : -1);
					voxelCoord = nextVox;
					if (any(lessThan(voxelCoord, ivec3(0))) || any(greaterThanEqual(voxelCoord, vxSize))) break;
					lastAxis = exAxis;
					tMax = (vec3(voxelCoord + stepPos) - g0) * invDir;
					continue;
				}

				ivec3 macroCoord = voxelCoord >> 1;
				if (macroCoord != cachedMacro) {
					cachedMacro = macroCoord;
					int coarseBit = (macroCoord.x & 1) | ((macroCoord.y & 1) << 1) | ((macroCoord.z & 1) << 2);
					macroMask = ((coarseMask & (1 << coarseBit)) != 0) ? readVolumePointer(macroCoord, 3) : 0;
				}
				if (macroMask == 0) {
					ivec3 cellMin = macroCoord << 1;
					ivec3 cellExit = cellMin + (stepPos << 1);
					vec3 tCell = (vec3(cellExit) - g0) * invDir;
					int exAxis = (tCell.x <= tCell.y && tCell.x <= tCell.z) ? 0 : ((tCell.y <= tCell.z) ? 1 : 2);
					t = tCell[exAxis];
					if (t >= tExit) break;
					ivec3 nextVox = clamp(ivec3(floor(g0 + t * dir)), cellMin, cellMin + 1);
					nextVox[exAxis] = cellExit[exAxis] + (stepDir[exAxis] > 0 ? 0 : -1);
					voxelCoord = nextVox;
					if (any(lessThan(voxelCoord, ivec3(0))) || any(greaterThanEqual(voxelCoord, vxSize))) break;
					lastAxis = exAxis;
					tMax = (vec3(voxelCoord + stepPos) - g0) * invDir;
					continue;
				}

				int subBit = (voxelCoord.x & 1) | ((voxelCoord.y & 1) << 1) | ((voxelCoord.z & 1) << 2);
				if ((macroMask & (1 << subBit)) != 0) {
					uvec4 packedData = readVoxelVolume(voxelCoord, 1);
					if (packedData.x != 0u) {
						uint type = packedData.z >> 24u;
						if ((type & 32u) == 0u) {
							vec3 pos = pos0 + t * dir;
							// Fast-exit for solid full opaque blocks (no atlas fetch or full unpack needed!)
							if ((type & 5u) == 4u) {
								vec3 dist = abs(pos - targetPos) * invTargetBound;
								if (max(max(dist.x, dist.y), dist.z) < 1.0) return transmittance;
								if (k > 0 || t > 0.001) return vec3(0.0);
							} else {
								vxData voxeldata = unpackVxMap(packedData);
								vec3 dummyNormal = dir;
								vec4 newColor = handledata(voxeldata, atlas, pos, dummyNormal, lastAxis);
								if (k == 0 && dot(pos - pos0, dir) <= 0.0001) newColor.a = 0.0;
								else if (dot(pos - pos0, dir) < 0.0) newColor.a = 0.0;

								if (newColor.a > 0.1) {
									bool samemat = (voxeldata.mat == mat);
									mat = voxeldata.mat;
									if (samemat) newColor.a = clamp(10.0 * newColor.a - 9.0, 0.0, 1.0);
									if (newColor.a > 0.9) {
										vec3 dist = abs(pos - targetPos) * invTargetBound;
										if (max(max(dist.x, dist.y), dist.z) < 1.0) return transmittance;
										return vec3(0.0);
									}
									// NaN-safe colored translucent attenuation
									float maxC = max(max(newColor.r, newColor.g), max(newColor.b, 0.001));
									vec3 tint = newColor.rgb / sqrt(maxC);
									float pass = clamp(1.0 - newColor.a, 0.0, 1.0);
									transmittance *= mix(tint * clamp(4.0 * pass, 0.0, 1.0), vec3(1.0), pass * 0.5);
									if (max(max(transmittance.r, transmittance.g), transmittance.b) < 0.01) return vec3(0.0);
								} else {
									mat = 0;
								}
							}
						}
					}
				}

				if (tMax.x < tMax.y) {
					if (tMax.x < tMax.z) {
						t = tMax.x;
						tMax.x += tDelta.x;
						voxelCoord.x += stepDir.x;
						lastAxis = 0;
					} else {
						t = tMax.z;
						tMax.z += tDelta.z;
						voxelCoord.z += stepDir.z;
						lastAxis = 2;
					}
				} else {
					if (tMax.y < tMax.z) {
						t = tMax.y;
						tMax.y += tDelta.y;
						voxelCoord.y += stepDir.y;
						lastAxis = 1;
					} else {
						t = tMax.z;
						tMax.z += tDelta.z;
						voxelCoord.z += stepDir.z;
						lastAxis = 2;
					}
				}
				if (any(lessThan(voxelCoord, ivec3(0))) || any(greaterThanEqual(voxelCoord, vxSize))) break;
			}
			return transmittance;
		}
	#endif

	bool isInBounds(vec3 v, vec3 lower, vec3 upper) {
		return all(greaterThanEqual(v, lower)) && all(lessThanEqual(v, upper));
	}

	// Branchless Möller–Trumbore ray-triangle intersection (returns vec3(u, v, t) or vec3(-1.0) on miss)
	vec3 rayTriangleIntersect(vec3 pos0, vec3 dir, vec3 v0, vec3 e1, vec3 e2, bool backFaceCulling) {
		vec3 pvec = cross(dir, e2);
		float det = dot(e1, pvec);
		if (backFaceCulling ? (det < 1e-7) : (abs(det) < 1e-7)) return vec3(-1.0);
		float invDet = 1.0 / det;
		vec3 tvec = pos0 - v0;
		float u = dot(tvec, pvec) * invDet;
		if (u < 0.0 || u > 1.0) return vec3(-1.0);
		vec3 qvec = cross(tvec, e1);
		float v = dot(dir, qvec) * invDet;
		if (v < 0.0 || (u + v) > 1.0) return vec3(-1.0);
		float t = dot(e2, qvec) * invDet;
		return vec3(u, v, t);
	}

	vec2 boundsIntersectFast(vec3 pos0, vec3 invDir, vec3 lower0, vec3 upper0) {
		vec3 t0 = (lower0 - pos0) * invDir;
		vec3 t1 = (upper0 - pos0) * invDir;
		vec3 tMin = min(t0, t1);
		vec3 tMax = max(t0, t1);
		float w0 = max(max(tMin.x, tMin.y), tMin.z);
		float w1 = min(min(tMax.x, tMax.y), tMax.z);
		return (w0 <= w1) ? vec2(w0, w1) : vec2(1.0, -1.0);
	}

	#ifdef ACCURATE_RT
		ray_hit_t betterRayTrace(vec3 pos0, vec3 dir, sampler2D atlas, bool backFaceCulling) {
			vec3 worldPos0 = pos0;
			vec3 worldDir = dir;
			pos0 *= 1.0 / POINTER_VOLUME_RES;
			dir *= 1.0 / POINTER_VOLUME_RES;

			ray_hit_t returnVal;
			returnVal.rayColor = vec4(0.0);
			returnVal.transColor = vec4(0.0);
			returnVal.transPos = vec3(-10000.0);
			returnVal.transTriId = -1;
			returnVal.triId = -1;
			returnVal.normal = vec3(0.0);
			returnVal.transNormal = vec3(0.0);

			vec3 safeDir = vec3(
				abs(dir.x) < 1e-7 ? (dir.x < 0.0 ? -1e-7 : 1e-7) : dir.x,
				abs(dir.y) < 1e-7 ? (dir.y < 0.0 ? -1e-7 : 1e-7) : dir.y,
				abs(dir.z) < 1e-7 ? (dir.z < 0.0 ? -1e-7 : 1e-7) : dir.z
			);
			vec3 invDir = 1.0 / safeDir;
			vec3 stp = abs(invDir);
			vec3 progress = -(vec3(lessThan(safeDir, vec3(0.0))) * fract(pos0) + vec3(greaterThanEqual(safeDir, vec3(0.0))) * (fract(pos0) - 1.0)) * invDir;

			float dirlen = max(length(dir), 0.0001);
			float w = 0.001 / dirlen;
			int i = (stp.x < stp.y && stp.x < stp.z) ? 0 : ((stp.y < stp.z) ? 1 : 2);
			progress[i] -= stp[i];

			vec3 dirsgn = sign(safeDir);
			vec3 eyeOffsets[3];
			eyeOffsets[0] = vec3(0.0001 * dirsgn.x, 0.0, 0.0);
			eyeOffsets[1] = vec3(0.0, 0.0001 * dirsgn.y, 0.0);
			eyeOffsets[2] = vec3(0.0, 0.0, 0.0001 * dirsgn.z);

			bool wasInRange = false;
			vec4 rayColor = vec4(0.0);
			float hitW = 1.0;
			float transHitW = 1.0;

			for (int k = 0; w < hitW && k < 200 && rayColor.a < 0.999; k++) {
				vec3 pos = pos0 + w * dir + eyeOffsets[i];
				if (isInBounds(pos, -vec3(pointerGridSize) * 0.5, vec3(pointerGridSize) * 0.5)) {
					wasInRange = true;
					ivec3 coords = ivec3(pos + vec3(pointerGridSize) * 0.5);
					int triCountCell = readVolumePointer(coords, 0);
					if (triCountCell > 0) {
						int packedBounds = readVolumePointer(coords, 2);
						vec3 lowerBound = vec3(
							packedBounds & 31,
							(packedBounds >> 5) & 31,
							(packedBounds >> 10) & 31
						) * (1.0 / 31.0) + vec3(coords - (pointerGridSize >> 1));
						vec3 upperBound = vec3(
							(packedBounds >> 15) & 31,
							(packedBounds >> 20) & 31,
							(packedBounds >> 25) & 31
						) * (1.0 / 31.0) + vec3(coords - (pointerGridSize >> 1));

						vec2 vxBoundIsct = boundsIntersectFast(pos0, invDir, lowerBound, upperBound);
						if (vxBoundIsct.y > 0.0 && vxBoundIsct.x <= hitW) {
							int triLocHere = readVolumePointer(coords, 1);
							int triCountHere = readTriPointer(triLocHere) - 1;
							for (int j = 1; j <= triCountHere; j++) {
								int thisTriId = readTriPointer(triLocHere + j);
								tri_t thisTri = tris[thisTriId];
								vec3 v0 = thisTri.pos[0];
								vec3 e1 = thisTri.pos[1] - v0;
								vec3 e2 = thisTri.pos[2] - v0;
								vec3 hitPos = rayTriangleIntersect(worldPos0, worldDir, v0, e1, e2, backFaceCulling);
								if (hitPos.z <= 0.0 || hitPos.z > hitW) continue;

								ivec2 coord0 = ivec2(thisTri.texCoord[0] & 65535u, thisTri.texCoord[0] >> 16u);
								vec2 coord = vec2(coord0);
								vec2 offsetDir = vec2(0.0);
								for (int tIdx = 0; tIdx < 2; tIdx++) {
									ivec2 coord1 = ivec2(thisTri.texCoord[tIdx + 1] & 65535u, thisTri.texCoord[tIdx + 1] >> 16u);
									vec2 dcoord = vec2(coord1 - coord0);
									dcoord += sign(dcoord);
									coord += hitPos[tIdx] * dcoord;
									offsetDir += sign(dcoord) * (1.0 - abs(offsetDir));
								}
								coord -= 0.5 * offsetDir;
								vec4 newColor = (((thisTri.matBools >> 16u) & 1u) == 0u) ? texelFetch(atlas, ivec2(coord + 0.5), 0) : vec4(1.0);
								if (newColor.a < 0.1) continue;

								vec4 vertexCol0 = vec4(
									thisTri.vertexCol[0] & 255u,
									(thisTri.vertexCol[0] >> 8u) & 255u,
									(thisTri.vertexCol[0] >> 16u) & 255u,
									(thisTri.vertexCol[0] >> 24u) & 255u
								);
								vec4 vertexCol = vertexCol0;
								for (int tIdx = 0; tIdx < 2; tIdx++) {
									vec4 vertexCol1 = vec4(
										thisTri.vertexCol[tIdx + 1] & 255u,
										(thisTri.vertexCol[tIdx + 1] >> 8u) & 255u,
										(thisTri.vertexCol[tIdx + 1] >> 16u) & 255u,
										(thisTri.vertexCol[tIdx + 1] >> 24u) & 255u
									);
									vertexCol += hitPos[tIdx] * (vertexCol1 - vertexCol0);
								}
								newColor *= vertexCol * (1.0 / 255.0);
								if (transHitW < hitPos.z) rayColor += (1.0 - rayColor.a) * newColor * vec2(1.0, newColor.a).yyyx;
								else                      rayColor = newColor + (1.0 - newColor.a) * rayColor * vec2(1.0, rayColor.a).yyyx;

								vec3 cnormal = cross(e1, e2);
								if (newColor.a > 0.9) {
									if (hitPos.z < hitW) {
										hitW = hitPos.z;
										returnVal.pos = pos0 + hitPos.z * dir;
										returnVal.normal = normalize(cnormal);
										returnVal.triId = thisTriId;
									}
								} else if (hitPos.z < transHitW) {
									transHitW = hitPos.z;
									returnVal.transPos = pos0 + hitPos.z * dir;
									returnVal.transTriId = thisTriId;
									returnVal.transNormal = normalize(cnormal);
									returnVal.transColor = newColor;
								}
							}
						}
					}
				} else if (wasInRange) break;

				progress[i] += stp[i];
				if (progress.x < progress.y) {
					i = (progress.x < progress.z) ? 0 : 2;
				} else {
					i = (progress.y < progress.z) ? 1 : 2;
				}
				w = progress[i];
			}

			if (rayColor.a < 0.999) {
				returnVal.pos = pos0 + dir;
			}
			returnVal.rayColor = rayColor;
			returnVal.pos *= POINTER_VOLUME_RES;
			returnVal.transPos *= POINTER_VOLUME_RES;
			return returnVal;
		}

		ray_hit_t betterRayTrace(vec3 pos0, vec3 dir, sampler2D atlas) {
			return betterRayTrace(pos0, dir, atlas, true);
		}

		vec3 raytraceShadow(vec3 pos0, vec3 dir, vec3 targetPos, vec3 targetHalfSize, sampler2D atlas) {
			ray_hit_t rayHit = betterRayTrace(pos0, dir, atlas, false);
			if (rayHit.rayColor.a < 0.9) {
				if (rayHit.rayColor.a < 0.1) return vec3(1.0);
				float maxC = max(max(rayHit.rayColor.r, rayHit.rayColor.g), max(rayHit.rayColor.b, 0.001));
				return (rayHit.rayColor.rgb / sqrt(maxC)) * clamp(4.0 - 4.0 * rayHit.rayColor.a, 0.0, 1.0);
			}
			// Reject non-emissive solid occluders immediately (zero roof/wall leakage),
			// while allowing rays to hit any face of the emitter block itself even when CORRECT_CUBOID_OFFSETS is off
			bool hitEmissive = (rayHit.triId >= 0) && (((tris[rayHit.triId].matBools >> 17u) & 1u) != 0u);
			if (!hitEmissive) return vec3(0.0);
			vec3 dist = abs(targetPos - rayHit.pos) / (max(targetHalfSize, vec3(0.5)) + 0.02);
			if (max(max(dist.x, dist.y), dist.z) >= 1.0) return vec3(0.0);
			if (rayHit.transColor.a < 0.1) return vec3(1.0);
			float maxC = max(max(rayHit.transColor.r, rayHit.transColor.g), max(rayHit.transColor.b, 0.001));
			return (rayHit.transColor.rgb / sqrt(maxC)) * clamp(4.0 - 4.0 * rayHit.transColor.a, 0.0, 1.0);
		}
	#endif

#endif
