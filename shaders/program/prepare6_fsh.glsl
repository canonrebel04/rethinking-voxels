#include "/lib/common.glsl"

uniform int heldItemId;
uniform int heldItemId2;
uniform float viewWidth;
uniform float viewHeight;
ivec2 view = ivec2(viewWidth + 0.1, viewHeight + 0.1);
ivec2 lowResView = view / 8;
uniform sampler2D colortex3;

#include "/lib/vx/SSBOs.glsl"

#define BLUR_SIZE 2

void main() {
	#ifdef PER_BLOCK_LIGHT
		/*RENDERTARGETS:3*/
		gl_FragData[0] = vec4(0.0, 0.0, 0.0, 1.0);
		return;
	#endif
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
	if (all(lessThan(tileCoords, ivec2(8)))) {
		ivec2 localCoords = coords % lowResView;
		ivec2 lowerBound = max(ivec2(-BLUR_SIZE), -localCoords);
		ivec2 upperBound = min(ivec2(BLUR_SIZE + 1), lowResView - localCoords);
		float minV = 1.0;
		float maxV = 0.0;
		for (int x = lowerBound.x; x < upperBound.x; x++) {
			for (int y = lowerBound.y; y < upperBound.y; y++) {
				float s = texelFetch(colortex3, coords + ivec2(x, y), 0).x;
				minV = min(minV, s);
				maxV = max(maxV, s);
			}
		}
		// Conservative 5x5 tile visibility envelope:
		// 0.0 only if entire 5x5 neighborhood is blocked; 1.0 only if entire 5x5 is lit;
		// 0.5 near any shadow boundary so prepare7 ALWAYS traces exact per-pixel shadow edges!
		if (maxV < 0.01) visibility = 0.0;
		else if (minV > 0.99) visibility = 1.0;
		else visibility = 0.5;
	}
	/*RENDERTARGETS:3*/
	gl_FragData[0] = vec4(visibility, 0.0, 0.0, 1.0);
}
