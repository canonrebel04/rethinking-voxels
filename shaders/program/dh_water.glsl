////////////////////////////////////////
// Distant Horizons Water Program     //
// Matches Rethinking Voxels Water    //
////////////////////////////////////////

//Common//
#include "/lib/common.glsl"

//////////Fragment Shader//////////Fragment Shader//////////Fragment Shader//////////
#ifdef FRAGMENT_SHADER

flat in int mat;

in vec2 lmCoord;
in vec3 normal;
in vec3 playerPos;
in vec3 viewPos;
in vec4 glColor;

flat in vec3 upVec, sunVec, northVec, eastVec;

//Uniforms//
uniform int isEyeInWater;
uniform int frameCounter;

uniform float viewWidth, viewHeight;
uniform float far, near;
uniform float frameTimeCounter;
uniform float blindness;
uniform float darknessFactor;
uniform float darknessLightFactor;
uniform float nightVision;

uniform vec3 skyColor;
uniform vec3 cameraPosition;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
#ifdef DISTANT_HORIZONS
	uniform mat4 dhProjectionInverse;
	uniform float dhFarPlane, dhNearPlane;
	uniform sampler2D dhDepthTex1;
#endif

uniform sampler2D depthtex0;
uniform sampler2D noisetex;

//Common Variables//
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
#include "/lib/colors/skyColors.glsl"
#ifdef OVERWORLD
	#include "/lib/atmospherics/sky.glsl"
#endif
#include "/lib/atmospherics/fog/mainFog.glsl"
#ifdef LIGHT_COLOR_MULTS
	#include "/lib/colors/colorMultipliers.glsl"
#endif

void main() {
	// Depth-accurate cull against vanilla solid terrain (islands in front occlude DH water,
	// while underwater vanilla kelp/seabed behind DH water does NOT punch holes through it)
	ivec2 fragCoord = ivec2(gl_FragCoord.xy);
	float lViewPos = length(viewPos);
	float vanillaDepth = texelFetch(depthtex0, fragCoord, 0).r;
	if (vanillaDepth < 1.0) {
		vec2 uv = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
		vec4 vPosVanilla = gbufferProjectionInverse * vec4(vec3(uv, vanillaDepth) * 2.0 - 1.0, 1.0);
		vPosVanilla /= vPosVanilla.w;
		if (length(vPosVanilla.xyz) <= lViewPos + 0.25) discard;
	}

	float dither = texture2D(noisetex, gl_FragCoord.xy / 128.0).b;
	float distXZ = length(playerPos.xz);
	float vanillaWaterCutoff = max(far - 14.0, 16.0);
	if (distXZ < vanillaWaterCutoff + dither * 14.0) discard;

	vec3 nViewPos = viewPos / max(lViewPos, 0.0001);
	float VdotU = dot(nViewPos, upVec);
	float VdotS = dot(nViewPos, sunVec);

	vec4 color = glColor;
	vec3 normalM = normalize(normal);

	bool isDhWater = false;
	#ifdef DH_BLOCK_WATER
		isDhWater = (mat == DH_BLOCK_WATER);
	#endif

	float dhCloudShadow = 1.0;
	#ifdef OVERWORLD
		vec3 dhWorldPos = playerPos + cameraPosition;
		vec3 worldLightVec = mat3(gbufferModelViewInverse) * lightVec;
		vec2 cloudPos = dhWorldPos.xz + worldLightVec.xz / max(worldLightVec.y, 0.25) * max(CLOUD_ALT1 - dhWorldPos.y, 0.0);
		vec2 cloudUV = cloudPos * 0.00045 + vec2(frameTimeCounter * 0.0035, frameTimeCounter * 0.0012);
		float c1 = texture2D(noisetex, cloudUV).r;
		float c2 = texture2D(noisetex, cloudUV * 2.3 - vec2(frameTimeCounter * 0.0015, 0.0)).r;
		dhCloudShadow = mix(1.0, 0.58, smoothstep(0.46, 0.72, c1 * 0.65 + c2 * 0.35) * sunVisibility * invRainFactor);
	#endif

	if (isDhWater) {
		// Smooth hardware-filtered noise wave normals (zero Moire striping at long DH distances)
		vec3 worldPos = playerPos + cameraPosition;
		vec2 waterUV = worldPos.xz * 0.008;
		vec2 wind = vec2(frameTimeCounter * 0.008, 0.0);
		float waveFade = clamp(1.0 - lViewPos / 320.0, 0.0, 1.0) * 0.028;
		vec2 n1 = texture2D(noisetex, waterUV + wind).rg - 0.5;
		vec2 n2 = texture2D(noisetex, waterUV * 2.1 - wind * 0.7).rg - 0.5;
		vec2 waveXY = (n1 + n2 * 0.5) * waveFade;
		vec3 worldNormal = normalize(vec3(waveXY.x, 1.0, waveXY.y));
		normalM = normalize(mat3(gbufferModelView) * worldNormal);

		// Beer-Lambert underwater depth tint using solid DH terrain behind DH water
		float waterDepth = 8.0;
		#ifdef DISTANT_HORIZONS
			float dhZ1 = texelFetch(dhDepthTex1, fragCoord, 0).r;
			if (dhZ1 < 1.0) {
				vec2 uv = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
				vec4 dhPos1 = dhProjectionInverse * vec4(vec3(uv, dhZ1) * 2.0 - 1.0, 1.0);
				dhPos1 /= dhPos1.w;
				waterDepth = clamp(length(dhPos1.xyz) - lViewPos, 4.0, 24.0);
			}
		#endif

		// Match Fantasy / Reimagined water.glsl base color and lighting
		vec3 glColorM = sqrt(max(color.rgb, vec3(0.0))) * vec3(1.0, 0.85, 0.8);
		vec3 waterTint = 0.375 * glColorM;
		#if WATERCOLOR_R != 100 || WATERCOLOR_G != 100 || WATERCOLOR_B != 100
			waterTint *= vec3(WATERCOLOR_R, WATERCOLOR_G, WATERCOLOR_B) * 0.01;
		#endif

		vec3 absorption = exp(-waterDepth * vec3(0.38, 0.13, 0.06));
		float waterFog = clamp(1.0 - dot(absorption, vec3(0.25, 0.45, 0.30)), 0.0, 1.0);
		vec3 deepTint = waterTint * mix(vec3(0.45, 0.72, 0.98), vec3(1.15 - 0.45 * waterFog), absorption);

		float ambScale = float(AMBIENT_MULT) * 0.01;
		#ifdef OVERWORLD
			vec3 waterLit = deepTint * (lightColor * shadowTime * dhCloudShadow + ambientColor * ambScale);
		#else
			vec3 waterLit = deepTint * (lightColor + ambientColor * ambScale);
		#endif

		// Exact match to gbuffers_water.glsl Fresnel + GetSky reflection
		float fresnel = clamp(1.0 + dot(normalM, nViewPos), 0.0, 1.0);
		float fresnelM = pow2(fresnel);

		vec3 reflectDir = reflect(nViewPos, normalM);
		float RVdotU = dot(reflectDir, upVec);
		float RVdotS = dot(reflectDir, sunVec);

		#ifdef OVERWORLD
			vec3 skyRef = GetSky(RVdotU, RVdotS, dither, true, true);
			float skyLightFactor = pow2(max(clamp((lmCoord.y - 0.03125) / 0.9375, 0.0, 1.0) - 0.7, 0.0) * 3.33333);
			skyRef = mix(waterLit * 0.5, skyRef, skyLightFactor);
			#ifdef ATM_COLOR_MULTS
				skyRef *= GetAtmColorMult();
			#endif
			float spec = pow(max(dot(reflectDir, lightVec), 0.0), 72.0);
			skyRef += spec * lightColor * shadowTime * dhCloudShadow * invRainFactor * 3.0;
		#elif defined NETHER
			vec3 skyRef = netherSkyColor;
		#else
			vec3 skyRef = endSkyColor;
		#endif

		color.rgb = mix(waterLit, skyRef, fresnelM);
		color.a = clamp(0.72 + 0.24 * waterFog + fresnelM * 0.20, 0.72, 0.98);
	} else {
		// Distant translucent blocks (ice, stained glass)
		float NdotLM = max0(dot(normalM, lightVec) + 0.4) * 0.714;
		color.rgb *= (lightColor * shadowTime * dhCloudShadow * NdotLM + ambientColor * (float(AMBIENT_MULT) * 0.01));
	}

	float skyFade = 0.0;
	DoFog(color.rgb, skyFade, lViewPos, playerPos, VdotU, VdotS, dither);
	if (!isDhWater) color.a *= 1.0 - skyFade;

	/* DRAWBUFFERS:03 */
	gl_FragData[0] = color;
	gl_FragData[1] = vec4(0.0, 0.0, 0.0, 0.0);
}

#endif

//////////Vertex Shader//////////Vertex Shader//////////Vertex Shader//////////
#ifdef VERTEX_SHADER

flat out int mat;

out vec2 lmCoord;
out vec3 normal;
out vec3 playerPos;
out vec3 viewPos;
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
	vec4 vPos = gl_ModelViewMatrix * gl_Vertex;
	viewPos = vPos.xyz;
	playerPos = (gbufferModelViewInverse * vPos).xyz;
	gl_Position = gl_ProjectionMatrix * vPos;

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
