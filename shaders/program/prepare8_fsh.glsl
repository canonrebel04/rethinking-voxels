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
uniform sampler2D colortex11;

const ivec2[4] offsets = ivec2[4](
	ivec2(0, 0),
	ivec2(1, 0),
	ivec2(1, 1),
	ivec2(0, 1)
);

// Crisp 3x3 edge-preserving bilateral kernel (no stride-3 edge smearing, 4 fewer taps)
const ivec2[8] atrousOffsets = ivec2[8](
	ivec2(-1, -1), ivec2( 0, -1), ivec2( 1, -1),
	ivec2(-1,  0),                ivec2( 1,  0),
	ivec2(-1,  1), ivec2( 0,  1), ivec2( 1,  1)
);

const float[8] atrousWeights = float[8](
	0.0625, 0.125, 0.0625,
	0.125,         0.125,
	0.0625, 0.125, 0.0625
);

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

			// Dual-regime denoiser:
			// - Bright lit areas / sharp direct-light edges (l0 >= 0.14): skip spatial blur completely for razor-sharp edges + higher FPS!
			// - Dark shadow interiors (l0 < 0.14): smooth 3x3 normal+depth-strict bilateral filter removes GI noise cleanly
			float darkInterior = 1.0 - smoothstep(0.02, 0.14, l0);
			if (darkInterior > 0.02) {
				float prevVar = max(texelFetch(colortex11, fullCoord0, 0).a, 0.0);
				float invSigmaZ = 1.0 / (0.012 * z0 + 0.0015);
				float sigmaL = 0.02 + (0.14 + sqrt(prevVar) * 1.4) * darkInterior;
				float invSigmaL = 1.0 / max(sigmaL, 0.01);

				float centerWeight = mix(0.85, 0.20, darkInterior);
				vec3 accum = centerLight.rgb * centerWeight;
				float wSum = centerWeight;

				for (int i = 0; i < 8; i++) {
					ivec2 nCoord = coord + atrousOffsets[i];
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

					float wN = pow(max(dot(n0, n1), 0.0), 32.0);
					float wZ = exp(-abs(z1 - z0) * invSigmaZ);
					float wL = exp(-abs(l1 - l0) * invSigmaL);
					float w = atrousWeights[i] * wN * wZ * wL;

					accum += sLight.rgb * w;
					wSum += w;
				}
				centerLight.rgb = accum / max(wSum, 0.0001);
			}
		}
	#endif

	/*RENDERTARGETS:10*/
	gl_FragData[0] = centerLight;
}
