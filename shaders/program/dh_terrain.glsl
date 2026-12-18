////////////////////////////////////////
// Distant Horizons Terrain Program   //
// Matches Rethinking Voxels Lighting //
////////////////////////////////////////

//Common//
#include "/lib/common.glsl"

//////////Fragment Shader//////////Fragment Shader//////////Fragment Shader//////////
#ifdef FRAGMENT_SHADER

flat in int mat;

in vec2 lmCoord;
in vec3 normal;
in vec3 playerPos;
in vec4 glColor;

flat in vec3 upVec, sunVec, northVec, eastVec;

//Uniforms//
uniform int isEyeInWater;

uniform float viewWidth, viewHeight;
uniform float far, near;
uniform float frameTimeCounter;
uniform float blindness;
uniform float darknessFactor;
uniform float darknessLightFactor;
uniform float nightVision;

uniform vec3 skyColor;
uniform vec3 cameraPosition;

uniform mat4 gbufferModelViewInverse;

uniform sampler2D depthtex0;
uniform sampler2D noisetex;

//Common Variables//
float NdotU = dot(normal, upVec);
float NdotUmax0 = max(NdotU, 0.0);
float SdotU = dot(sunVec, upVec);
float sunFactor = SdotU < 0.0 ? clamp(SdotU + 0.375, 0.0, 0.75) / 0.75 : clamp(SdotU + 0.03125, 0.0, 0.0625) / 0.0625;
float sunVisibility = clamp(SdotU + 0.0625, 0.0, 0.125) / 0.125;
float sunVisibility2 = sunVisibility * sunVisibility;
float shadowTimeVar1 = abs(sunVisibility - 0.5) * 2.0;
float shadowTimeVar2 = shadowTimeVar1 * shadowTimeVar1;
float shadowTime = shadowTimeVar2 * shadowTimeVar2;

#ifdef OVERWORLD
	vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#else
	vec3 lightVec = sunVec;
#endif

//Includes//
#include "/lib/colors/lightAndAmbientColors.glsl"
#ifdef LIGHT_COLOR_MULTS
	#include "/lib/colors/colorMultipliers.glsl"
#endif

float DhHash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

void main() {
	// Pixel-exact cull where vanilla terrain already rendered
	float vanillaDepth = texelFetch(depthtex0, ivec2(gl_FragCoord.xy), 0).r;
	if (vanillaDepth < 1.0) discard;

	vec4 color = glColor;

	// Subtle world-space procedural block grain so DH LODs don't look flat
	vec3 worldBlock = floor(playerPos + cameraPosition + 0.001);
	float grain = (DhHash31(worldBlock) - 0.5) * 0.08;
	#ifdef DH_BLOCK_LEAVES
		if (mat == DH_BLOCK_LEAVES) grain *= 1.5;
	#endif
	color.rgb = clamp(color.rgb * (1.0 + grain), vec3(0.0), vec3(1.0));

	// Directional face shading matching Complementary / Rethinking Voxels
	float NdotN = dot(normal, northVec);
	float directionShade = 1.0;
	#ifdef DIRECTIONAL_SHADING
		directionShade = 0.85 + 0.15 * NdotUmax0 - 0.05 * abs(NdotN);
	#endif

	// Subtle normal/height ridge contrast on distant terrain
	float slopeContrast = mix(0.88, 1.06, NdotUmax0);
	float ridgeHeight = clamp((worldBlock.y - 64.0) * 0.002, -0.05, 0.08);
	directionShade *= slopeContrast + ridgeHeight * (1.0 - 0.5 * NdotUmax0);

	vec2 lm = clamp((lmCoord - 0.03125) / 0.9375, 0.0, 1.0);
	float lightmapYM = lm.y;
	float lightmapY2 = lightmapYM * lightmapYM;
	float lightmapXM = pow2(lm.x);

	// Sun / Moon direct + ambient lighting
	#if defined OVERWORLD || defined END
		float NdotL = dot(normal, lightVec);
		float NdotLM = max0(NdotL + 0.4) * 0.714;
		#ifdef DH_BLOCK_LEAVES
			if (mat == DH_BLOCK_LEAVES) NdotLM = mix(NdotLM, 0.88, 0.5);
		#endif
		#ifdef END
			NdotLM = pow(NdotLM, 0.33333);
		#endif

		float skyLightShadowMult = smoothstep(0.15, 0.88, lightmapYM);
		float ambScale = float(AMBIENT_MULT) * 0.01;
		#ifdef OVERWORLD
			vec3 worldPos = playerPos + cameraPosition;
			vec3 worldLightVec = mat3(gbufferModelViewInverse) * lightVec;
			vec2 cloudPos = worldPos.xz + worldLightVec.xz / max(worldLightVec.y, 0.25) * max(CLOUD_ALT1 - worldPos.y, 0.0);
			vec2 cloudUV = cloudPos * 0.00045 + vec2(frameTimeCounter * 0.0035, frameTimeCounter * 0.0012);
			float c1 = texture2D(noisetex, cloudUV).r;
			float c2 = texture2D(noisetex, cloudUV * 2.3 - vec2(frameTimeCounter * 0.0015, 0.0)).r;
			float dhCloudShadow = mix(1.0, 0.58, smoothstep(0.46, 0.72, c1 * 0.65 + c2 * 0.35) * sunVisibility * invRainFactor);
			vec3 shadowLighting = lightColor * shadowTime * (0.95 + 0.15 * noonFactor) * NdotLM * dhCloudShadow;
			float ambientMult = (0.45 + 0.55 * lightmapY2) * ambScale;
		#else
			vec3 shadowLighting = lightColor * NdotLM;
			float ambientMult = 0.65 * ambScale;
		#endif
		vec3 sceneLighting = shadowLighting * skyLightShadowMult + ambientColor * ambientMult;
	#else
		// Nether
		vec3 sceneLighting = ambientColor * (0.7 + 0.3 * NdotUmax0) * (float(AMBIENT_MULT) * 0.01);
	#endif

	#ifdef LIGHT_COLOR_MULTS
		sceneLighting *= GetLightColorMult();
	#endif

	// Distant blocklight + restrained emissive LOD materials (no neon kelp/sea-pickle fireflies)
	vec3 blockLighting = lightmapXM * vec3(1.0, 0.68, 0.38) * 1.4;
	vec3 emission = vec3(0.0);
	#ifdef DH_BLOCK_LAVA
		if (mat == DH_BLOCK_LAVA) emission = vec3(1.4, 0.45, 0.10);
	#endif
	#ifdef DH_BLOCK_ILLUMINATED
		if (mat == DH_BLOCK_ILLUMINATED && lm.x > 0.55) emission = color.rgb * (0.4 * lm.x);
	#endif

	vec3 minLighting = vec3(0.008 + 0.008 * float(MINIMUM_LIGHT_MODE));
	vec3 nightVisionLighting = nightVision * vec3(0.5, 0.5, 0.75);

	color.rgb *= directionShade * (sceneLighting + blockLighting + minLighting + nightVisionLighting);
	color.rgb += emission;
	color.rgb *= pow2(1.0 - darknessLightFactor);

	float skyLightFactor = pow2(max(lmCoord.y - 0.7, 0.0) * 3.33333);

	/* DRAWBUFFERS:015 */
	gl_FragData[0] = vec4(color.rgb, 1.0);
	gl_FragData[1] = vec4(0.0, 0.0, skyLightFactor, 1.0);
	gl_FragData[2] = vec4(mat3(gbufferModelViewInverse) * normal, 1.0);
}

#endif

//////////Vertex Shader//////////Vertex Shader//////////Vertex Shader//////////
#ifdef VERTEX_SHADER

flat out int mat;

out vec2 lmCoord;
out vec3 normal;
out vec3 playerPos;
out vec4 glColor;

flat out vec3 upVec, sunVec, northVec, eastVec;

//Uniforms//
#ifdef TAA
	uniform float viewWidth, viewHeight;
#endif
uniform mat4 gbufferModelViewInverse;

//Includes//
#ifdef TAA
	#include "/lib/util/jitter.glsl"
#endif

void main() {
	vec4 viewPos = gl_ModelViewMatrix * gl_Vertex;
	playerPos = (gbufferModelViewInverse * viewPos).xyz;
	gl_Position = gl_ProjectionMatrix * viewPos;

	#ifdef TAA
		gl_Position.xy = TAAJitter(gl_Position.xy, gl_Position.w);
	#endif

	#ifdef DISTANT_HORIZONS
		mat = dhMaterialId;
	#else
		mat = 0;
	#endif

	glColor = gl_Color;
	lmCoord = clamp(gl_MultiTexCoord2.xy, 0.0, 1.0);
	normal = normalize(gl_NormalMatrix * gl_Normal);

	upVec = normalize(gbufferModelView[1].xyz);
	eastVec = normalize(gbufferModelView[0].xyz);
	northVec = normalize(gbufferModelView[2].xyz);
	sunVec = GetSunVector();
}

#endif
