#ifndef INCLUDE_SKY
#define INCLUDE_SKY

#include "/lib/colors/lightAndAmbientColors.glsl"
#include "/lib/colors/skyColors.glsl"

#ifdef CAVE_FOG
    #include "/lib/atmospherics/fog/caveFactor.glsl"
#endif

vec3 GetSky(float VdotU, float VdotS, float dither, bool doGlare, bool doGround) {
    // Prepare variables
    float nightFactorM = sqrt3(nightFactor) * 0.4;
    float VdotSM1 = pow2(max(VdotS, 0.0));
    float VdotSM2 = pow2(VdotSM1);
    float VdotSM3 = pow2(pow2(max(-VdotS, 0.0)));
    float VdotSML = sunVisibility > 0.5 ? VdotS : -VdotS;

    float VdotUmax0 = max(VdotU, 0.0);
    float VdotUmax0M = 1.0 - pow2(VdotUmax0);

    // Prepare colors
    vec3 upColor = mix(nightUpSkyColor * (1.0 + nightFactorM * VdotSM3 * 1.5), dayUpSkyColor, sunFactor);
    vec3 middleColor = mix(nightMiddleSkyColor, dayMiddleSkyColor * (1.0 + VdotSM2 * 0.3), sunFactor);
    vec3 downColor = mix(nightDownSkyColor, dayDownSkyColor, sunFactor);
         downColor = mix(upColor, downColor, invRainFactor);

    // Mix the colors
        #if ATMOSPHERE_MODE == 1
            // Physical Rayleigh + Mie + Ozone spherical-shell atmospheric scattering (Hillaire-inspired)
            float muV = max(VdotU, 0.0);
            float muS = clamp(dot(sunVec, upVec), -0.25, 1.0);
            float viewAir = 1.0 / (muV + 0.14);
            float sunAir  = 1.0 / (max(muS, 0.0) + 0.12);

            const vec3 betaR = vec3(0.058, 0.135, 0.331);
            const vec3 betaO = vec3(0.065, 0.188, 0.0085); // Ozone twilight belt
            const vec3 betaM = vec3(0.021);

            vec3 opticalDepthV = (betaR * 1.15 + betaO * 0.45 + betaM) * viewAir;
            vec3 opticalDepthS = (betaR * 0.95 + betaO * 0.65 + betaM * 1.2) * sunAir;
            vec3 transmittanceS = exp(-opticalDepthS * 0.55);
            vec3 transmittanceV = exp(-opticalDepthV * 0.45);

            float phaseR = 0.75 * (1.0 + VdotS * VdotS);
            float mieG = 0.72;
            float phaseM = (1.0 - mieG * mieG) / (4.0 * 3.14159265 * pow(max(1.0 + mieG * mieG - 2.0 * mieG * VdotS, 0.04), 1.5));

            vec3 scatterDay = (betaR * phaseR * 1.45 + betaM * clamp(phaseM * 1.6, 0.0, 2.5))
                            * (1.0 - transmittanceV) / max(betaR + betaM, vec3(0.001))
                            * (transmittanceS * 0.75 + vec3(0.18, 0.24, 0.36));

            // Blend physical scattering smoothly with Complementary night/rain palette
            float VdotUM1 = pow2(1.0 - VdotUmax0);
                  VdotUM1 = pow(VdotUM1, 1.0 - VdotSM2 * 0.4);
                  VdotUM1 = mix(VdotUM1, 1.0, rainFactor2 * 0.2);
            vec3 classicSky = mix(upColor, middleColor, VdotUM1);
            float VdotUM2 = pow2(1.0 - abs(VdotU));
                  VdotUM2 = VdotUM2 * VdotUM2 * (3.0 - 2.0 * VdotUM2);
                  VdotUM2 *= (0.7 - nightFactorM + VdotSM1 * (0.3 + nightFactorM)) * invNoonFactor * sunFactor;
            classicSky = mix(classicSky, sunsetDownSkyColor * (1.0 + VdotSM1 * 0.3), VdotUM2 * invRainFactor);

            vec3 finalSky = mix(classicSky, scatterDay * 0.55 + classicSky * 0.48, sunFactor * invRainFactor * 0.85);
        #else
            // Set sky gradient
            float VdotUM1 = pow2(1.0 - VdotUmax0);
                  VdotUM1 = pow(VdotUM1, 1.0 - VdotSM2 * 0.4);
                  VdotUM1 = mix(VdotUM1, 1.0, rainFactor2 * 0.2);
            vec3 finalSky = mix(upColor, middleColor, VdotUM1);

            // Add sunset color
            float VdotUM2 = pow2(1.0 - abs(VdotU));
                  VdotUM2 = VdotUM2 * VdotUM2 * (3.0 - 2.0 * VdotUM2);
                  VdotUM2 *= (0.7 - nightFactorM + VdotSM1 * (0.3 + nightFactorM)) * invNoonFactor * sunFactor;
            finalSky = mix(finalSky, sunsetDownSkyColor * (1.0 + VdotSM1 * 0.3), VdotUM2 * invRainFactor);
        #endif

        // Add sky ground with fake light scattering
        float VdotUM3 = min(max(-VdotU + 0.1, 0.0) / 0.35, 1.0);
              VdotUM3 = smoothstep1(VdotUM3);
        vec3 scatteredGroundMixer = vec3(VdotUM3 * VdotUM3, sqrt1(VdotUM3), sqrt3(VdotUM3));
             scatteredGroundMixer = mix(vec3(VdotUM3), scatteredGroundMixer, 0.75);
             scatteredGroundMixer *= 0.42 * invRainFactor;
        finalSky = mix(finalSky, downColor, scatteredGroundMixer);
    //

    // Sky Ground
    if (doGround)
        finalSky *= smoothstep1(pow2(1.0 + min(VdotU, 0.0)));

    // Apply Underwater Fog
    if (isEyeInWater == 1)
        finalSky = mix(finalSky * 3.0, waterFogColor, VdotUmax0M);

    // Sun/Moon Glare
    if (doGlare) {
        if (0.0 < VdotSML) {
            float glareScatter = (4.0 - 3.5 * rainFactor2) * (2.0 - clamp01(VdotS * 1000.0));
            float VdotSM4 = pow(abs(VdotS), glareScatter);

            float visfactor = 0.075;
            float glare = visfactor / (1.0 - (1.0 - visfactor) * VdotSM4) - visfactor;

            glare *= 0.5 - sunVisibility * 0.25 + noonFactor * 0.35;
            glare *= 1.0 - rainFactor * (0.96 - sqrt1(nightFactor) * 0.2 - 0.2 * sunVisibility);

            float glareWaterFactor = isEyeInWater * sunVisibility;
            vec3 glareColor = mix(vec3(0.38, 0.4, 0.5) * 0.7, sqrt(lightColor * 1.4), sunVisibility);
                 glareColor = glareColor + glareWaterFactor * vec3(7.0);

            finalSky += glare * shadowTime * glareColor;
        }
    }

    #ifdef CAVE_FOG
        // Apply Cave Fog
        finalSky = mix(finalSky, caveFogColor, GetCaveFactor() * VdotUmax0M);
    #endif

    // Dither to fix banding
    finalSky += (dither - 0.5) / 128.0;

    return finalSky;
}

vec3 GetLowQualitySky(float VdotU, float VdotS, float dither, bool doGlare, bool doGround) {
    // Prepare variables
    float VdotUmax0 = max(VdotU, 0.0);
    float VdotUmax0M = 1.0 - pow2(VdotUmax0);

    // Prepare colors
    vec3 upColor = mix(nightUpSkyColor, dayUpSkyColor, sunFactor);
    vec3 middleColor = mix(nightMiddleSkyColor, dayMiddleSkyColor, sunFactor);
    vec3 downColor = mix(nightDownSkyColor, dayDownSkyColor, sunFactor);
         downColor = mix(upColor, downColor, invRainFactor);

    // Mix the colors
        // Set sky gradient
        float VdotUM1 = pow2(1.0 - VdotUmax0);
              VdotUM1 = mix(VdotUM1, 1.0, rainFactor2 * 0.2);
        vec3 finalSky = mix(upColor, middleColor, VdotUM1);

        // Add sunset color
        float VdotUM2 = pow2(1.0 - abs(VdotU));
              VdotUM2 *= invNoonFactor * sunFactor * (0.8 + 0.2 * VdotS);
        finalSky = mix(finalSky, sunsetDownSkyColor * (shadowTime * 0.6 + 0.2), VdotUM2 * invRainFactor);
    //

    // Sky Ground
    finalSky *= pow2(pow2(1.0 + min(VdotU, 0.0)));

    // Apply Underwater Fog
    if (isEyeInWater == 1)
        finalSky = mix(finalSky, waterFogColor, VdotUmax0M);

    // Sun/Moon Glare
    finalSky *= 1.0 + mix(nightFactor, 0.5 + 0.7 * noonFactor, VdotS * 0.5 + 0.5) * pow2(pow2(pow2(VdotS)));

    #ifdef CAVE_FOG
        // Apply Cave Fog
        finalSky = mix(finalSky, caveFogColor, GetCaveFactor() * VdotUmax0M);
    #endif

    return finalSky;
}

#endif