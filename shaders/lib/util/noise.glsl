#ifdef WATERHEIGHT
	float GetWaterHeightMap(vec2 waterPos, vec3 nViewPos, vec2 wind) {
		float waveNoise = 0;
		vec2 noiseA = 0.5 - texture2D(noisetex, waterPos - wind * 0.6).rg;
		vec2 noiseB = 0.5 - texture2D(noisetex, waterPos * 2.0 + wind).rg;
		waveNoise = noiseA.r - noiseA.r * noiseB.r + noiseB.r * 0.6 + (noiseA.g + noiseB.g) * 2.5;
		return waveNoise;
	}
#endif
#ifdef HASH33
	vec3 hash33(vec3 p3) {
		p3 = fract(p3 * vec3(.1031, .1030, .0973));
		p3 += dot(p3, p3.yxz+33.33);
		return fract((p3.xxy + p3.yxx)*p3.zyx);
	}

	// Interleaved Gradient Noise (Jimenez) for low-discrepancy spatial dithering
	float vxIGN(vec2 p) {
		return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
	}

	// R2 & R3 low-discrepancy quasirandom sequences (Martin Roberts)
	vec2 r2Seq(int n) {
		return fract(float(n & 16383) * vec2(0.7548776662466927, 0.5698402909980532));
	}

	vec3 r3Seq(int n) {
		return fract(float(n & 16383) * vec3(0.8191725133961645, 0.6710436067037893, 0.5497004779019703));
	}

	// Cosine-weighted hemisphere sampling around a unit normal (Duff et al. ONB)
	vec3 sampleCosineHemisphere(vec3 n, vec2 u) {
		float phi = 6.28318530718 * u.x;
		float cosTheta = sqrt(max(1.0 - u.y, 0.0));
		float sinTheta = sqrt(max(u.y, 0.0));
		float s = n.z >= 0.0 ? 1.0 : -1.0;
		float a = -1.0 / (s + n.z);
		float b = n.x * n.y * a;
		vec3 t = vec3(1.0 + s * n.x * n.x * a, s * b, -s * n.x);
		vec3 bt = vec3(b, s + n.y * n.y * a, -n.y);
		return normalize(t * (cos(phi) * sinTheta) + bt * (sin(phi) * sinTheta) + n * cosTheta);
	}

	// Power-cosine lobe sampling around a guiding axis (used for MIS irradiance-guided GI)
	vec3 samplePowerCosine(vec3 axis, float kappa, vec2 u) {
		float phi = 6.28318530718 * u.x;
		float cosAlpha = pow(max(1.0 - u.y, 1e-6), 1.0 / (kappa + 1.0));
		float sinAlpha = sqrt(max(1.0 - cosAlpha * cosAlpha, 0.0));
		float s = axis.z >= 0.0 ? 1.0 : -1.0;
		float a = -1.0 / (s + axis.z);
		float b = axis.x * axis.y * a;
		vec3 t = vec3(1.0 + s * axis.x * axis.x * a, s * b, -s * axis.x);
		vec3 bt = vec3(b, s + axis.y * axis.y * a, -axis.y);
		return normalize(t * (cos(phi) * sinAlpha) + bt * (sin(phi) * sinAlpha) + axis * cosAlpha);
	}

	float pdfPowerCosine(vec3 dir, vec3 axis, float kappa) {
		float cosAlpha = max(dot(dir, axis), 0.0);
		return (kappa + 1.0) * 0.15915494309 * pow(cosAlpha, kappa);
	}

	// GGX microfacet half-vector importance sampling + NDF (used for MIS voxel glossy reflections)
	vec3 sampleGGXHalfVector(vec3 n, float alpha, vec2 u) {
		float a2 = alpha * alpha;
		float phi = 6.28318530718 * u.x;
		float cosTheta = sqrt(max((1.0 - u.y) / (1.0 + (a2 - 1.0) * u.y), 0.0));
		float sinTheta = sqrt(max(1.0 - cosTheta * cosTheta, 0.0));
		float s = n.z >= 0.0 ? 1.0 : -1.0;
		float a = -1.0 / (s + n.z);
		float b = n.x * n.y * a;
		vec3 t = vec3(1.0 + s * n.x * n.x * a, s * b, -s * n.x);
		vec3 bt = vec3(b, s + n.y * n.y * a, -n.y);
		return normalize(t * (cos(phi) * sinTheta) + bt * (sin(phi) * sinTheta) + n * cosTheta);
	}

	float ggxNDF(float NdotH, float alpha) {
		float a2 = alpha * alpha;
		float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
		return a2 / max(3.14159265359 * denom * denom, 1e-6);
	}

	// Veach MIS balance heuristic
	float misBalanceHeuristic(float pdfA, float pdfB) {
		return pdfA / max(pdfA + pdfB, 1e-6);
	}
#endif
