#ifndef LIGHTING
	#define LIGHTING
	#ifndef COLORTEX12
		#define COLORTEX12
		uniform sampler2D colortex12;
	#endif
	#include "/lib/vx/voxelMapping.glsl"
	#include "/lib/vx/SSBOs.glsl"

	#ifdef PER_BLOCK_LIGHT
		vec3 getBlockLight(vec3 vxPos, vec3 worldNormal, int mat, bool doScattering) {
			if (length(worldNormal) > 0.01)
				return readIrradianceCache(vxPos + 0.5 * worldNormal, worldNormal);
			else
				return readIrradianceCache(vxPos, 6);
		}
	#else
		vec3 getBlockLight(vec3 vxPos, vec3 worldNormal, int mat, bool doScattering) {
			vec3 screenPos = gl_FragCoord.xyz / vec3(textureSize(colortex12, 0), 1);
			vec4 prevCol = texture2D(colortex12, screenPos.xy);

			#if defined GBUFFERS_TERRAIN && defined IRRADIANCECACHE
				// Prevent seeing behind-the-wall room lighting on close foreground walls during camera motion
				float tracedDepth = 1.0 - prevCol.a;
				if (gl_FragCoord.z > 0.56 && tracedDepth > gl_FragCoord.z + 0.008) {
					vec3 fb = length(worldNormal) > 0.01
						? readIrradianceCache(vxPos + 0.5 * worldNormal, worldNormal)
						: readIrradianceCache(vxPos, 6);
					float fbB = max(max(fb.x, fb.y), max(fb.z, 0.000000001));
					return (fb / fbB * log(fbB * 0.4 + 1.0)) * 2.0;
				}
			#endif

			return prevCol.xyz * 2;
		}
	#endif

	vec3 getBlockLight(vec3 vxPos, vec3 normal, int mat) {
		return getBlockLight(vxPos, normal, mat, false);
	}
	vec3 getBlockLight(vec3 vxPos) {
		return getBlockLight(vxPos, vec3(0), 0, false);
	}
#endif
