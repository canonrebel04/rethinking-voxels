uniform sampler2D shadowcolor0;
uniform sampler2DShadow shadowtex0;
uniform sampler2DShadow shadowtex1;

vec3 GetShadowPos(vec3 playerPos) {
    vec3 shadowPos = PlayerToShadow(playerPos);
    float distb = sqrt(shadowPos.x * shadowPos.x + shadowPos.y * shadowPos.y);
    float distortFactor = distb * shadowMapBias + (1.0 - shadowMapBias);
    shadowPos.xy /= distortFactor;
    shadowPos.z *= 0.2;
    return shadowPos * 0.5 + 0.5;
}

vec3 SampleBasicShadow(vec3 shadowPos, float colorMult, float colorPow) {
    float shadow0 = shadow2D(shadowtex0, vec3(shadowPos.st, shadowPos.z)).x;

    vec3 shadowcol = vec3(0.0);
    if (shadow0 < 1.0) {
        float shadow1 = shadow2D(shadowtex1, vec3(shadowPos.st, shadowPos.z)).x;
        if (shadow1 > 0.9999) {
            shadowcol = texture2D(shadowcolor0, shadowPos.st).rgb * shadow1;

            shadowcol *= colorMult;
            shadowcol = pow(shadowcol, vec3(colorPow));
        }
    }

    return shadowcol * (1.0 - shadow0) + shadow0;
}

float InterleavedGradientNoise() {
    float n = 52.9829189 * fract(0.06711056 * gl_FragCoord.x + 0.00583715 * gl_FragCoord.y);
    #if !defined GBUFFERS_ENTITIES && !defined GBUFFERS_HAND && !defined GBUFFERS_TEXTURED
        return fract(n + 1.61803398875 * mod(float(frameCounter), 3600.0));
    #else
        return fract(n);
    #endif
}

// Fixed rotated-grid Poisson/RGSS hardware PCF offsets (rock-still, razor-sharp, zero wobble & zero motion jaggies)
const vec2 shadowRGSS4[4] = vec2[4](
    vec2( 0.375,  0.125),
    vec2(-0.125,  0.375),
    vec2(-0.375, -0.125),
    vec2( 0.125, -0.375)
);

const vec2 shadowDisk8[8] = vec2[8](
    vec2( 0.25,  0.08), vec2(-0.08,  0.25),
    vec2(-0.25, -0.08), vec2( 0.08, -0.25),
    vec2( 0.52, -0.28), vec2( 0.28,  0.52),
    vec2(-0.52,  0.28), vec2(-0.28, -0.52)
);

vec3 SampleTAAFilteredShadow(vec3 shadowPos, float offset, bool leaves, float colorMult, float colorPow) {
    vec3 shadow = vec3(0.0);
    // Keep shadow edges crisp & sharp (hardware 2x2 PCF already smooths sub-texel edges cleanly)
    #ifdef SOFT_DISTANT_SHADOWS
        #if SHADOW_QUALITY >= 3
            // PCSS-Lite: cheap 4-tap blocker-distance check on shadowtex0 (zero temporal wobble)
            vec2 blockerSpread = vec2(offset * 1.6);
            float farBlocker = 0.0;
            for (int b = 0; b < 4; b++) {
                float zProbe = shadowPos.z - (0.0015 + float(b) * 0.0015);
                farBlocker += 1.0 - shadow2D(shadowtex0, vec3(shadowPos.st + shadowRGSS4[b] * blockerSpread, zProbe)).x;
            }
            float radius = offset * mix(0.35, 1.35, clamp(farBlocker * 0.25, 0.0, 1.0));
        #else
            float radius = offset * 0.65;
        #endif
    #else
        float radius = offset * 0.45;
    #endif
    float shadowPosZM = shadowPos.z;

    #if SHADOW_QUALITY == 1
        return SampleBasicShadow(shadowPos, colorMult, colorPow);
    #elif SHADOW_QUALITY <= 3
        for (int i = 0; i < 4; i++) {
            if (leaves) shadowPosZM = shadowPos.z - 0.08 * offset * (float(i) + 0.5) * 0.25;
            shadow += SampleBasicShadow(vec3(shadowPos.st + shadowRGSS4[i] * radius, shadowPosZM), colorMult, colorPow);
        }
        return shadow * 0.25;
    #else
        for (int i = 0; i < 8; i++) {
            if (leaves) shadowPosZM = shadowPos.z - 0.08 * offset * (float(i) + 0.5) * 0.125;
            shadow += SampleBasicShadow(vec3(shadowPos.st + shadowDisk8[i] * radius, shadowPosZM), colorMult, colorPow);
        }
        return shadow * 0.125;
    #endif
}

vec3 GetShadow(vec3 shadowPos, float lightmapY, float offset, bool leaves) {
    #if !defined ENTITY_SHADOWS && defined GBUFFERS_BLOCK
        offset *= 3.0;
    #else
        #ifdef OVERWORLD
            offset *= 1.0 + rainFactor2 * 2.0;
        #else
            offset *= 4.0;
        #endif
    #endif

    float colorMult = 1.2 + 3.8 * lightmapY; // Natural strength is 5.0
    float colorPow = 1.1 - 0.6 * pow2(pow2(pow2(lightmapY)));

    #ifdef SHADOW_FILTERING
        vec3 shadow = SampleTAAFilteredShadow(shadowPos, offset, leaves, colorMult, colorPow);
    #else
        vec3 shadow = SampleBasicShadow(shadowPos, colorMult, colorPow);
    #endif

    return shadow;
}