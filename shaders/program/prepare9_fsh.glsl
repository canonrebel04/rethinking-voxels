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

// Octahedral normal encoding/decoding (high-precision 2-channel storage in colortex11.rg)
vec2 octEncode(vec3 n) {
	n /= max(abs(n.x) + abs(n.y) + abs(n.z), 0.0001);
	if (n.z < 0.0) {
		n.xy = (1.0 - abs(n.yx)) * vec2(n.x >= 0.0 ? 1.0 : -1.0, n.y >= 0.0 ? 1.0 : -1.0);
	}
	return n.xy;
}

vec3 octDecode(vec2 f) {
	vec3 n = vec3(f.x, f.y, 1.0 - abs(f.x) - abs(f.y));
	float t = max(-n.z, 0.0);
	n.x += n.x >= 0.0 ? -t : t;
	n.y += n.y >= 0.0 ? -t : t;
	return normalize(n);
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
		gl_FragData[2] = vec4(0.0, 0.0, 1.0, 0.0);
		return;
	#endif

	ivec2 pixelCoord = ivec2(gl_FragCoord.xy);
	vec4 ndFull = texelFetch(colortex8, pixelCoord, 0);
	float depth = 1.0 - ndFull.w;
	float linDepthFull = GetLinearDepth(depth);
	float nLenFull = length(ndFull.xyz);
	vec3 curNormal = nLenFull > 0.5 ? (ndFull.xyz / nLenFull) : vec3(0.0, 1.0, 0.0);

	// Full-resolution temporal reconstruction from 2x2 rotating half-res samples:
	// - Stationary: exact unblurred raytraced sample on traced pixel + full-res history hold -> razor-sharp edges
	// - Moving: consistent 4-tap depth+normal bilateral upsample on ALL pixels -> zero 2x2 jagged checkerboard
	ivec2 jitter = offsets[frameCounter & 3];
	bool isTracedPixel = all(equal(pixelCoord & 1, jitter));
	ivec2 exactHR = clamp(pixelCoord >> 1, ivec2(0), halfView - 1);
	vec2 hrPos = (vec2(pixelCoord) - vec2(jitter)) * 0.5;
	ivec2 nearestHR = clamp(ivec2(hrPos + 0.5), ivec2(0), halfView - 1);

	// Temporal Reprojection & Motion Detection first so we pick the right reconstruction path
	vec4 prevPos = vec4(gl_FragCoord.xy / view, depth, 1.0) * 2.0 - 1.0;
	if (depth > 0.56) prevPos = reprojectionMatrix * prevPos;
	prevPos = prevPos * 0.5 / prevPos.w + 0.5;

	bool inBounds = all(greaterThan(prevPos.xy, vec2(0.0))) && all(lessThan(prevPos.xy, vec2(1.0)));
	float pixelMove = length((prevPos.xy - gl_FragCoord.xy / view) * view);
	float camMove = length(cameraPosition - previousCameraPosition);
	bool isMoving = (camMove > 0.004) || (pixelMove > 0.5);

	vec4 prevCol = isMoving ? texture2D(colortex12, prevPos.xy) : texelFetch(colortex12, pixelCoord, 0);
	vec4 prevAux = isMoving ? texture2D(colortex11, prevPos.xy) : texelFetch(colortex11, pixelCoord, 0);
	vec3 prevNormal = octDecode(prevAux.rg);
	float prevHist = clamp(prevAux.b, 0.0, 32.0);
	float prevVar = max(prevAux.a, 0.0);

	float prevDepth0 = GetLinearDepth(prevPos.z);
	float prevDepth1 = GetLinearDepth(1.0 - prevCol.a);
	float ddepth = abs(prevDepth0 - prevDepth1) / max(abs(prevDepth0), 0.0001);
	bool normalValid = (nLenFull < 0.5) || (dot(curNormal, prevNormal) > 0.88);
	bool valid = inBounds && (ddepth < 0.04) && normalValid;

	vec3 color = vec3(0.0);
	if (!isMoving && isTracedPixel) {
		color = texelFetch(colortex10, exactHR, 0).rgb;
	} else {
		// 4-tap Joint-Bilateral Spatial Upsample (consistent across all 4 sub-pixels during motion -> smooth edges)
		ivec2 baseCoord = clamp(ivec2(floor(hrPos)), ivec2(0), halfView - 1);
		vec2 f = clamp(hrPos - vec2(baseCoord), vec2(0.0), vec2(1.0));
		float invSigmaZ = 1.0 / (0.015 * linDepthFull + 0.0015);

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
					wN = pow(max(dot(curNormal, ndH.xyz / nLenH), 0.0), 16.0);
				}
				float w = bW * wZ * wN * max(sLight.a, 0.001);
				color += sLight.rgb * w;
				wSum += w;
			}
		}
		if (wSum > 0.0001) {
			color /= wSum;
		} else {
			color = texelFetch(colortex10, nearestHR, 0).rgb;
		}
	}

	// 3x3 Half-Res Neighborhood Moments for Motion Clamping & Dynamic-Light Detection
	vec3 m1 = vec3(0.0);
	vec3 m2 = vec3(0.0);
	float lM1 = 0.0;
	float lM2 = 0.0;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			ivec2 nCoord = clamp(nearestHR + ivec2(dx, dy), ivec2(0), halfView - 1);
			vec3 c = texelFetch(colortex10, nCoord, 0).rgb;
			m1 += c;
			m2 += c * c;
			float lum = GetLuminance(c);
			lM1 += lum;
			lM2 += lum * lum;
		}
	}
	vec3 mu = m1 * (1.0 / 9.0);
	vec3 sigma = sqrt(max(m2 * (1.0 / 9.0) - mu * mu, vec3(0.0)));
	float spatialVar = max(lM2 * (1.0 / 9.0) - (lM1 * (1.0 / 9.0)) * (lM1 * (1.0 / 9.0)), 0.0);

	// Low-noise dynamic-light change check (only triggers when whole 3x3 mean shifts strongly)
	float meanDiff = length(mu - prevCol.xyz);
	float sigmaMag = length(sigma);
	bool lightChanged = (meanDiff > sigmaMag * 3.0 + 0.25);

	float histLen = prevHist;
	float newVar = spatialVar;

	if (!valid) {
		histLen = 1.0;
		newVar = spatialVar;
	} else if (isMoving) {
		// Moving camera: smooth temporal blend with generous variance box keeps edges clean (not jagged)
		vec3 clampedPrev = clamp(prevCol.xyz, max(mu - 2.1 * sigma, vec3(0.0)), mu + 2.1 * sigma);
		histLen = min(prevHist + 0.5, 16.0);
		float blendFactor = clamp(1.0 - 1.0 / histLen, 0.0, 0.90);
		color = mix(color, clampedPrev, blendFactor);
		newVar = mix(spatialVar, prevVar, blendFactor * 0.85);
	} else {
		// Stationary camera: lock full-res pixels cleanly for rock-still, razor-sharp, noise-free shadows
		if (lightChanged) {
			histLen = 2.0;
		}
		if (isTracedPixel) {
			histLen = min(histLen + 1.0, 32.0);
			float blendFactor = clamp(1.0 - 1.0 / histLen, 0.0, 0.968);
			color = mix(color, prevCol.xyz, blendFactor);
			newVar = mix(spatialVar, prevVar, blendFactor * 0.88);
		} else if (histLen >= 2.0) {
			// Hold converged full-res history (never smear crisp edges with half-res interpolation)
			color = prevCol.xyz;
			newVar = prevVar;
		} else {
			color = mix(color, prevCol.xyz, 0.5);
			newVar = mix(spatialVar, prevVar, 0.5);
		}
	}

	/*RENDERTARGETS:1,12,11*/
	gl_FragData[0] = vec4(1.0);
	gl_FragData[1] = vec4(color, 1.0 - depth);
	gl_FragData[2] = vec4(octEncode(curNormal), histLen, newVar);
}
