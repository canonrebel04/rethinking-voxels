#include "/lib/common.glsl"

flat in mat4 reprojectionMatrix;

uniform int frameCounter;

uniform float viewWidth;
uniform float viewHeight;
vec2 view = vec2(viewWidth, viewHeight);
ivec2 iView = ivec2(viewWidth + 0.5, viewHeight + 0.5);
ivec2 halfView = max(iView / 2, ivec2(1));

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

uniform sampler2D colortex8;
uniform sampler2D colortex10;
uniform sampler2D colortex11;
uniform sampler2D colortex12;

uniform float near;
uniform float far;

float GetLinearDepth(float depth) {
	return (2.0 * near) / (far + near - depth * (far - near));
}

const ivec2[4] offsets = ivec2[4](
	ivec2(0, 0),
	ivec2(1, 0),
	ivec2(1, 1),
	ivec2(0, 1)
);

void main() {
	#ifdef PER_BLOCK_LIGHT
		/*RENDERTARGETS:1,12,11*/
		gl_FragData[0] = vec4(1.0);
		gl_FragData[1] = vec4(0.0);
		gl_FragData[2] = vec4(0.5, 0.5, 0.5, 0.0);
		return;
	#endif

	ivec2 pixelCoord = ivec2(gl_FragCoord.xy);
	vec4 ndFull = texelFetch(colortex8, pixelCoord, 0);
	float depth = 1.0 - ndFull.w;
	float linDepthFull = GetLinearDepth(depth);
	float nLenFull = length(ndFull.xyz);
	vec3 curNormal = nLenFull > 0.5 ? (ndFull.xyz / nLenFull) : vec3(0.0);

	// 4-tap Joint-Bilateral Spatial Upsampling from half-res colortex10
	ivec2 jitter = offsets[frameCounter & 3];
	vec2 hrPos = (vec2(pixelCoord) - vec2(jitter)) * 0.5;
	ivec2 baseCoord = clamp(ivec2(floor(hrPos)), ivec2(0), halfView - 1);
	vec2 f = clamp(hrPos - vec2(baseCoord), vec2(0.0), vec2(1.0));
	float invSigmaZ = 1.0 / (0.02 * linDepthFull + 0.002);

	vec3 color = vec3(0.0);
	float wSum = 0.0;
	for (int dy = 0; dy <= 1; dy++) {
		for (int dx = 0; dx <= 1; dx++) {
			ivec2 hCoord = min(baseCoord + ivec2(dx, dy), halfView - 1);
			vec4 sLight = texelFetch(colortex10, hCoord, 0);
			float bW = (dx == 0 ? (1.0 - f.x) : f.x) * (dy == 0 ? (1.0 - f.y) : f.y);

			ivec2 fullTap = min(hCoord * 2 + jitter, iView - 1);
			vec4 ndH = texelFetch(colortex8, fullTap, 0);
			float zH = GetLinearDepth(1.0 - ndH.w);
			float wZ = exp(-abs(zH - linDepthFull) * invSigmaZ);

			float wN = 1.0;
			float nLenH = length(ndH.xyz);
			if (nLenFull > 0.5 && nLenH > 0.5) {
				wN = pow(max(dot(curNormal, ndH.xyz / nLenH), 0.0), 8.0);
			}
			float w = bW * wZ * wN * max(sLight.a, 0.001);
			color += sLight.rgb * w;
			wSum += w;
		}
	}
	ivec2 nearestHR = clamp(ivec2(hrPos + 0.5), ivec2(0), halfView - 1);
	if (wSum > 0.0001) {
		color /= wSum;
	} else {
		color = texelFetch(colortex10, nearestHR, 0).rgb;
	}

	// 3x3 Half-Res Neighborhood Moments for Variance Clamping
	vec3 m1 = vec3(0.0);
	vec3 m2 = vec3(0.0);
	float mCount = 0.0;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			ivec2 nCoord = clamp(nearestHR + ivec2(dx, dy), ivec2(0), halfView - 1);
			vec3 c = texelFetch(colortex10, nCoord, 0).rgb;
			m1 += c;
			m2 += c * c;
			mCount += 1.0;
		}
	}
	vec3 mu = m1 / mCount;
	vec3 sigma = sqrt(max(m2 / mCount - mu * mu, vec3(0.0)));

	// Temporal Reprojection with Normal + Depth Disocclusion & Adaptive History Length
	vec4 prevPos = vec4(gl_FragCoord.xy / view, depth, 1.0) * 2.0 - 1.0;
	if (depth > 0.56) prevPos = reprojectionMatrix * prevPos;
	prevPos = prevPos * 0.5 / prevPos.w + 0.5;

	bool inBounds = all(greaterThan(prevPos.xy, vec2(0.0))) && all(lessThan(prevPos.xy, vec2(1.0)));
	vec4 prevCol = texture2D(colortex12, prevPos.xy);
	vec4 prevAux = texture2D(colortex11, prevPos.xy);
	vec3 prevNormal = prevAux.xyz * 2.0 - 1.0;
	float prevHist = prevAux.w * 32.0;

	float prevDepth0 = GetLinearDepth(prevPos.z);
	float prevDepth1 = GetLinearDepth(1.0 - prevCol.a);
	float ddepth = abs(prevDepth0 - prevDepth1) / max(abs(prevDepth0), 0.0001);
	bool normalValid = (nLenFull < 0.5) || (dot(curNormal, prevNormal) > 0.85);
	bool valid = inBounds && (ddepth < 0.05) && normalValid;

	float camMove = length(cameraPosition - previousCameraPosition);
	float clampWidth = camMove < 0.01 ? 2.5 : 1.65;
	vec3 clampedPrev = clamp(prevCol.xyz, max(mu - clampWidth * sigma, vec3(0.0)), mu + clampWidth * sigma);

	float histLen = valid ? min(prevHist + 1.0, 20.0) : 1.0;
	float blendFactor = valid ? clamp(1.0 - 1.0 / histLen, 0.0, 0.94) : 0.0;
	color = mix(color, clampedPrev, blendFactor);

	/*RENDERTARGETS:1,12,11*/
	gl_FragData[0] = vec4(1.0);
	gl_FragData[1] = vec4(color, 1.0 - depth);
	gl_FragData[2] = vec4(curNormal * 0.5 + 0.5, histLen * (1.0 / 32.0));
}
