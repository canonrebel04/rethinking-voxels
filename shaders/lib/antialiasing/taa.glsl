const float regularEdge = 20.0;
const float extraEdgeMult = 3.0;

vec3 RGBToYCoCg(vec3 c) {
	return vec3(
		 0.25 * c.r + 0.5 * c.g + 0.25 * c.b,
		 0.5  * c.r             - 0.5  * c.b,
		-0.25 * c.r + 0.5 * c.g - 0.25 * c.b
	);
}

vec3 YCoCgToRGB(vec3 y) {
	float tmp = y.x - y.z;
	return max(vec3(tmp + y.y, y.x + y.z, tmp - y.y), vec3(0.0));
}

// 5-tap Catmull-Rom bicubic history sampling (eliminates TAA softness during motion)
vec4 SampleHistoryCatmullRom(sampler2D tex, vec2 uv, vec2 texSize) {
	vec2 samplePos = uv * texSize;
	vec2 texPos1 = floor(samplePos - 0.5) + 0.5;
	vec2 f = samplePos - texPos1;
	vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
	vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
	vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
	vec2 w3 = f * f * (-0.5 + 0.5 * f);

	vec2 w12 = w1 + w2;
	vec2 offset12 = w2 / max(w12, vec2(0.0001));
	vec2 invSize = 1.0 / texSize;

	vec2 tc0  = (texPos1 - 1.0) * invSize;
	vec2 tc3  = (texPos1 + 2.0) * invSize;
	vec2 tc12 = (texPos1 + offset12) * invSize;

	vec4 result = vec4(0.0);
	result += texture2D(tex, vec2(tc12.x, tc0.y))  * (w12.x * w0.y);
	result += texture2D(tex, vec2(tc0.x,  tc12.y)) * (w0.x  * w12.y);
	result += texture2D(tex, vec2(tc12.x, tc12.y)) * (w12.x * w12.y);
	result += texture2D(tex, vec2(tc3.x,  tc12.y)) * (w3.x  * w12.y);
	result += texture2D(tex, vec2(tc12.x, tc3.y))  * (w12.x * w3.y);

	float wSum = (w12.x * w0.y) + (w0.x * w12.y) + (w12.x * w12.y) + (w3.x * w12.y) + (w12.x * w3.y);
	return max(result / max(wSum, 0.0001), vec4(0.0));
}

// Previous frame reprojection from Chocapic13
vec3 Reprojection3D(vec3 pos, vec3 cameraOffset) {
	pos = pos * 2.0 - 1.0;

	vec4 viewPosPrev = gbufferProjectionInverse * vec4(pos, 1.0);
	viewPosPrev /= viewPosPrev.w;
	viewPosPrev = gbufferModelViewInverse * viewPosPrev;

	vec4 previousPosition = viewPosPrev + vec4(cameraOffset, 0.0);
	previousPosition = gbufferPreviousModelView * previousPosition;
	previousPosition = gbufferPreviousProjection * previousPosition;
	return previousPosition.xyz / previousPosition.w * 0.5 + 0.5;
}

ivec2 neighbourhoodOffsets[8] = ivec2[8](
	ivec2(-1, -1),
	ivec2( 0, -1),
	ivec2( 1, -1),
	ivec2(-1,  0),
	ivec2( 1,  0),
	ivec2(-1,  1),
	ivec2( 0,  1),
	ivec2( 1,  1)
);

// YCoCg Variance Clipping (reduces ghosting & fireflies vs RGB min/max box clamping)
void NeighbourhoodClamping(vec3 color, inout vec3 tempColor, float depth, inout float edge) {
	vec3 yCenter = RGBToYCoCg(color);
	vec3 m1 = yCenter;
	vec3 m2 = yCenter * yCenter;
	float lindepth = min(0.5, GetLinearDepth(depth));
	for (int i = 0; i < 8; i++) {
		ivec2 texelCoordM = texelCoord + neighbourhoodOffsets[i];

		float depthCheck = texelFetch(depthtex1, texelCoordM, 0).r;
		if (abs(min(0.5, GetLinearDepth(depthCheck)) - lindepth) * (0.5 / lindepth + 1.0) > 0.05) {
			edge = regularEdge;

			if (int(texelFetch(colortex1, texelCoordM, 0).g * 255.1) == 253)
				edge *= extraEdgeMult;
		}

		vec3 yClr = RGBToYCoCg(texelFetch(colortex3, texelCoordM, 0).rgb);
		m1 += yClr;
		m2 += yClr * yClr;
	}
	vec3 mu = m1 * (1.0 / 9.0);
	vec3 sigma = sqrt(max(m2 * (1.0 / 9.0) - mu * mu, vec3(0.0)));
	const float gamma = 1.25;
	vec3 yHist = RGBToYCoCg(tempColor);
	yHist = clamp(yHist, mu - gamma * sigma, mu + gamma * sigma);
	tempColor = YCoCgToRGB(yHist);
}

void DoTAA(inout vec3 color, inout vec3 temp, float depth) {
	int materialMask = int(texelFetch(colortex1, texelCoord, 0).g * 255.1);

	if (materialMask == 254) {
		return;
	}

	#ifdef CUSTOM_PBR
		if (depth <= 0.56) return;
	#endif

	vec3 coord = vec3(texCoord, depth);
	vec3 cameraOffset = cameraPosition - previousCameraPosition;
	vec3 prvCoord = Reprojection3D(coord, cameraOffset);

	vec2 view = vec2(viewWidth, viewHeight);
	vec4 tempColor = SampleHistoryCatmullRom(colortex2, prvCoord.xy, view);
	if (tempColor.xyz == vec3(0.0)) {
		temp = color;
		return;
	}

	float edge = 0.0;
	NeighbourhoodClamping(color, tempColor.xyz, depth, edge);

	if (materialMask == 253)
		edge *= extraEdgeMult;

	vec2 velocity = (texCoord - prvCoord.xy) * view;
	float blendFactor = float(prvCoord.x > 0.0 && prvCoord.x < 1.0 &&
	                          prvCoord.y > 0.0 && prvCoord.y < 1.0);
	float blendConstant = 0.65;
	float blendMinimum = 0.25;
	float blendVariable = 0.27;
	float velocityFactor = dot(velocity, velocity) * 8.0;

	blendFactor *= clamp(max(exp(-velocityFactor) * blendVariable + blendConstant - length(cameraOffset) * edge, blendMinimum), 0.0, 0.92);

	color = mix(color, tempColor.xyz, blendFactor);
	temp = color;
}
