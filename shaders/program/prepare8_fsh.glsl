#include "/lib/common.glsl"

uniform int frameCounter;
uniform float near;
uniform float far;
uniform float viewWidth;
uniform float viewHeight;
ivec2 view = ivec2(viewWidth + 0.5, viewHeight + 0.5);
ivec2 halfView = max(view / 2, ivec2(1));

uniform sampler2D colortex8;
uniform sampler2D colortex10;

const ivec2[4] offsets = ivec2[4](
	ivec2(0, 0),
	ivec2(1, 0),
	ivec2(1, 1),
	ivec2(0, 1)
);

const float kernel[3] = float[3](0.25, 0.5, 0.25);

float GetLinearDepth(float depth) {
	return (2.0 * near) / (far + near - depth * (far - near));
}

void main() {
	#ifdef PER_BLOCK_LIGHT
		/*RENDERTARGETS:10*/
		gl_FragData[0] = vec4(0.0);
		return;
	#endif

	ivec2 coord = ivec2(gl_FragCoord.xy);
	vec4 centerLight = texelFetch(colortex10, coord, 0);

	#ifdef DENOISING
		ivec2 jitter = offsets[frameCounter & 3];
		ivec2 fullCoord0 = min(coord * 2 + jitter, view - 1);
		vec4 nd0 = texelFetch(colortex8, fullCoord0, 0);
		float nLen0 = length(nd0.xyz);

		if (nLen0 > 0.5 && centerLight.a > 0.5) {
			vec3 n0 = nd0.xyz / nLen0;
			float z0 = GetLinearDepth(1.0 - nd0.w);
			float l0 = GetLuminance(centerLight.rgb);
			float invSigmaZ = 1.0 / (0.015 * z0 + 0.002);
			float invSigmaL = 1.0 / (0.35 + 0.65 * l0);

			vec3 accum = centerLight.rgb * 0.25;
			float wSum = 0.25;

			for (int dy = -1; dy <= 1; dy++) {
				for (int dx = -1; dx <= 1; dx++) {
					if (dx == 0 && dy == 0) continue;
					ivec2 nCoord = coord + ivec2(dx, dy);
					if (any(lessThan(nCoord, ivec2(0))) || any(greaterThanEqual(nCoord, halfView))) continue;

					vec4 sLight = texelFetch(colortex10, nCoord, 0);
					if (sLight.a < 0.5) continue;

					ivec2 fullCoord1 = min(nCoord * 2 + jitter, view - 1);
					vec4 nd1 = texelFetch(colortex8, fullCoord1, 0);
					float nLen1 = length(nd1.xyz);
					if (nLen1 < 0.5) continue;

					vec3 n1 = nd1.xyz / nLen1;
					float z1 = GetLinearDepth(1.0 - nd1.w);
					float l1 = GetLuminance(sLight.rgb);

					float wN = pow(max(dot(n0, n1), 0.0), 16.0);
					float wZ = exp(-abs(z1 - z0) * invSigmaZ);
					float wL = exp(-abs(l1 - l0) * invSigmaL);
					float w = kernel[dx + 1] * kernel[dy + 1] * wN * wZ * wL;

					accum += sLight.rgb * w;
					wSum += w;
				}
			}
			centerLight.rgb = accum / max(wSum, 0.0001);
		}
	#endif

	/*RENDERTARGETS:10*/
	gl_FragData[0] = centerLight;
}
