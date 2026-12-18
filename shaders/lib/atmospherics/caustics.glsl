#ifndef INCLUDE_CAUSTICS
#define INCLUDE_CAUSTICS

// Dual-layer Snell-refracted wave convergence caustics (2 texture fetches, shadow-masked by caller)
float GetWaterCaustics(vec3 worldPos, vec3 lightDirWorld) {
	vec2 projXZ = worldPos.xz - lightDirWorld.xz * (worldPos.y / max(lightDirWorld.y, 0.3));
	float t = frameTimeCounter * 0.032;
	vec2 uv1 = projXZ * 0.055 + vec2( t,  t * 0.65);
	vec2 uv2 = projXZ * 0.085 + vec2(-t * 0.8, t * 0.9);
	float w1 = texture2D(noisetex, uv1).g;
	float w2 = texture2D(noisetex, uv2).g;
	// Sharp bright filaments where counter-propagating wave crests converge
	float ridge1 = 1.0 - abs(w1 * 2.0 - 1.0);
	float ridge2 = 1.0 - abs(w2 * 2.0 - 1.0);
	float caustic = pow(clamp(ridge1 * ridge2, 0.0, 1.0), 2.5);
	return caustic * 1.45;
}

#endif
