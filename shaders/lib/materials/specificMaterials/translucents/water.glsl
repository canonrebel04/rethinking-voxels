#if MC_VERSION >= 11300
    vec3 glColorM = glColor.rgb;
    //glColorM.g = max(glColorM.g, 0.35); Used to do this for unknown reasons but it breaks some custom biome colors
    glColorM = sqrt1(glColorM) * vec3(1.0, 0.85, 0.8);

    #if WATER_STYLE < 3
        vec3 colorPM = pow2(colorP.rgb);
        color.rgb = colorPM * glColorM;
    #else
        vec3 colorPM = vec3(0.25);
        color.rgb = 0.375 * glColorM;
    #endif
#else
    #if WATER_STYLE < 3
        color.rgb = mix(color.rgb, vec3(GetLuminance(color.rgb)), 0.88);
        color.rgb = pow2(color.rgb) * vec3(2.3, 3.5, 3.1) * 0.9;
    #else
        color.rgb = vec3(0.13, 0.2, 0.27);
    #endif
#endif

#if WATERCOLOR_R != 100 || WATERCOLOR_G != 100 || WATERCOLOR_B != 100
    #define WATERCOLOR_RM WATERCOLOR_R * 0.01
    #define WATERCOLOR_GM WATERCOLOR_G * 0.01
    #define WATERCOLOR_BM WATERCOLOR_B * 0.01
    color.rgb *= vec3(WATERCOLOR_RM, WATERCOLOR_GM, WATERCOLOR_BM);
#endif

#define PHYSICS_OCEAN_INJECTION
#if defined GENERATED_NORMALS && (WATER_STYLE >= 2 || defined PHYSICS_OCEAN)
    noGeneratedNormals = true;
#endif

#ifdef GBUFFERS_WATER
    lmCoordM.y = min(lmCoord.y * 1.07, 1.0); // Iris/Sodium skylight inconsistency workaround

    reflectMult = 1.0;

	#if WATER_QUALITY >= 2
		materialMask = OSIEBCA * 241.0; // Water (enables refraction at Medium+)
	#endif

    #if WATER_QUALITY >= 2 || WATER_STYLE >= 2
        vec2 wind = vec2(frameTimeCounter * 0.018, 0.0);
        vec3 worldPos = playerPos + cameraPosition;
        vec2 waterPos = worldPos.xz * 16.0;
        #if WATER_STYLE < 3
            waterPos = floor(waterPos);
        #endif
        #if WATER_STYLE >= 4
            waterPos *= 0.002;
        #else
            waterPos = 0.002 * (waterPos + worldPos.y * 32.0);
        #endif
    #endif

    #if WATER_STYLE >= 2 || RAIN_PUDDLES >= 1 && WATER_STYLE == 1
        #if WATER_STYLE >= 2
            vec3 normalMap = vec3(0.0, 0.0, 1.0);
            vec2 waterPosM = waterPos;

            #define WATER_BUMPINESS_M WATER_BUMPINESS * 0.8

            #if WATER_STYLE < 3
                normalMap.xy += texture2D(noisetex, waterPosM + wind * 0.5).rg - 0.5;
                waterPosM *= 0.5;
                normalMap.xy -= texture2D(noisetex, waterPosM - wind).rg - 0.5;
                waterPosM *= 0.5;
                normalMap.xy -= texture2D(noisetex, waterPosM + wind).rg - 0.5;
                normalMap.xy *= WATER_BUMPINESS_M;
            #else
                // Fast 6-tap multi-scale directional wave normal (2.6x fewer taps than 16-tap parallax heightmap)
                waterPosM *= 0.35;
                vec2 w1 = wind * vec2(0.85, 0.35);
                vec2 w2 = wind * vec2(-0.65, 0.55);
                vec2 w3 = wind * vec2(0.40, -0.75);

                vec2 n1 = texture2D(noisetex, waterPosM * 0.85 + w1).rg - 0.5;
                vec2 n2 = texture2D(noisetex, waterPosM * 1.65 + w2).rg - 0.5;
                vec2 n3 = texture2D(noisetex, waterPosM * 3.10 + w3).rg - 0.5;
                vec2 n4 = texture2D(noisetex, waterPosM * 0.45 - w1 * 0.5).rg - 0.5;

                // Distance-fade high-frequency ripples to eliminate horizon aliasing
                float rippleFade = clamp(1.0 - lViewPos / 96.0, 0.15, 1.0);
                vec2 waveGrad = n4 * 1.1 + n1 * 0.95 + n2 * (0.65 * rippleFade) + n3 * (0.35 * rippleFade);
                normalMap.xy = waveGrad * (WATER_BUMPINESS_M * 1.45);
            #endif

            normalMap.xy *= 0.03 * lmCoordM.y + 0.01;

            if (rainFactor > 0.01 && lmCoordM.y > 0.85 && NdotU > 0.5) {
                float rpFade = clamp(1.0 - lViewPos / 48.0, 0.0, 1.0);
                if (rpFade > 0.001) {
                    vec2 rippleGrad = vec2(0.0);
                    vec2 rpBase = worldPos.xz * 1.4;
                    for (int rk = 0; rk < 2; rk++) {
                        vec2 rpUv = rpBase * (rk == 0 ? 1.0 : 1.73) + vec2(float(rk) * 3.7, float(rk) * 1.9);
                        vec2 rpCell = floor(rpUv);
                        vec2 rpF = fract(rpUv);
                        vec3 rpH = hash33(vec3(rpCell, float(rk) * 17.3));
                        float rpT = fract(frameTimeCounter * (1.25 + 0.35 * rpH.z) + rpH.z);
                        vec2 rpD = rpF - (0.26 + 0.48 * rpH.xy);
                        float rpDist = length(rpD);
                        float rpRad = rpT * 0.22;
                        float rpRing = sin((rpDist - rpRad) * 58.0) * exp(-abs(rpDist - rpRad) * 28.0) * (1.0 - rpT) * smoothstep(0.0, 0.08, rpT);
                        rippleGrad += (rpDist > 1e-4 ? rpD / rpDist : vec2(0.0)) * rpRing;
                    }
                    normalMap.xy += rippleGrad * (0.016 * rainFactor * smoothstep(0.85, 0.96, lmCoordM.y) * rpFade);
                }
            }
        #else
            float pNormalMult = 0.02 * rainFactor * isRainy * pow2(lmCoordM.y);

            if (pNormalMult > 0.0005) {       
                vec2 puddlePos = floor((playerPos.xz + cameraPosition.xz) * 16.0) * 0.00625;

                vec2 puddleWind = vec2(frameTimeCounter) * 0.015;
                vec2 pNormalCoord1 = puddlePos + vec2(puddleWind.x, puddleWind.y);
                vec2 pNormalCoord2 = puddlePos + vec2(puddleWind.x * -1.5, puddleWind.y * -1.0);
                vec3 pNormalNoise1 = texture2D(noisetex, pNormalCoord1).rgb;
                vec3 pNormalNoise2 = texture2D(noisetex, pNormalCoord2).rgb;
                
                vec3 normalMap = vec3((pNormalNoise1.xy + pNormalNoise2.xy - vec2(1.0)) * pNormalMult, 1.0);
        #endif

            normalM = clamp(normalize(normalMap * tbnMatrix), vec3(-1.0), vec3(1.0));

        #if WATER_STYLE == 1
            }
        #endif

        #if WATER_STYLE >= 3
            fresnel = clamp(1.0 + dot(normalM, nViewPos), 0.0, 1.0);
        #endif
    #endif

    float fresnel2 = pow2(fresnel);
    float fresnel4 = pow2(fresnel2);
    
    #if MC_VERSION >= 11300
        // Blending 
        translucentMultCalculated = true;
        translucentMult.rgb = normalize(sqrt2(glColor.rgb));
        translucentMult.g *= 0.88;
    #endif

    #if WATER_QUALITY >= 2
        if (isEyeInWater != 1) {
            // Noise Coloring
            float noise = texture2D(noisetex, (waterPos + wind) * 0.25).g;
                noise = noise - 0.5;
                noise *= 0.25;
            color.rgb = pow(color.rgb, vec3(1.0 + noise));
            //

            float depthT = texelFetch(depthtex1, texelCoord, 0).r;
            vec3 screenPosT = vec3(screenCoord, depthT);
            #ifdef TAA
                vec3 viewPosT = ScreenToView(vec3(TAAJitter(screenPosT.xy, -0.5), screenPosT.z));
            #else
                vec3 viewPosT = ScreenToView(screenPosT);
            #endif
            float lViewPosT = length(viewPosT);
            float lViewPosDif = lViewPos - lViewPosT;
            
            #if WATER_STYLE < 3
                color.a = sqrt1(color.a);
            #else
                color.a = 0.98;
            #endif

            // Beer-Lambert RGB depth absorption (crystal turquoise shallows -> deep oceanic blue)
            float waterDepth = max(lViewPosT - lViewPos, 0.0);
            vec3 absorption = exp(-waterDepth * vec3(0.38, 0.13, 0.06));
            float waterFog = clamp(1.0 - dot(absorption, vec3(0.25, 0.45, 0.30)), 0.0, 1.0);
            color.a *= 0.22 + 0.78 * waterFog;
            color.rgb *= mix(vec3(0.55, 0.88, 1.15), vec3(1.85 - 0.85 * waterFog), absorption);
        
            // Water Foam
            if (NdotU > 0.99) {
                vec3 matrixM = vec3(
                    gbufferModelViewInverse[0].y,
                    gbufferModelViewInverse[1].y,
                    gbufferModelViewInverse[2].y
                );
                float playerPosTY = dot(matrixM, viewPosT) + gbufferModelViewInverse[3].y;
                float yPosDif = playerPosTY - playerPos.y;

                #if WATER_STYLE < 3 && MC_VERSION >= 11300
                    float dotColorPM = dot(colorPM, colorPM);
                    float foamThreshold = min(pow2(dotColorPM) * 1.6, 1.2);
                    vec4 foamColor = vec4(0.9, 0.95, 1.05, 1.0);
                #else
                    float foamThreshold = pow2(texture2D(noisetex, waterPos * 4.0 + wind * 0.5).g) * 1.6;
                    vec4 foamColor = vec4(0.45, 0.475, 0.525, 1.0);
                #endif
                float foam = pow2(clamp((foamThreshold + yPosDif) / foamThreshold, 0.0, 1.0));
                #ifndef END
                    foam *= 0.4 + 0.25 * lmCoord.y;
                #else
                    foam *= 0.6;
                #endif
                foam *= clamp((fract(worldPos.y) - 0.7) * 10.0, 0.0, 1.0);

                color = mix(color, foamColor, foam);
                reflectMult = 1.0 - foam;
            }
        } else {
            noDirectionalShading = true;

            reflectMult = 0.5;
            //color.a *= 0.5;

            #if MC_VERSION < 11300 && WATER_STYLE >= 3
                color.a = 0.7;
            #endif

            float snellWindow = 1.0 - max0(0.5 - fresnel4) * 2.0;
            color.a = mix(color.a, 1.0, snellWindow);
            //color.rgb = mix(color.rgb, waterFogColor * 2.0, snellWindow);
            translucentMult.rgb *= 1.0 - 0.5 * snellWindow;
            //translucentMult.rgb *= 0.5 + 0.5 * max0(0.1 - pow2(fresnel4)) * 10.0;
            //subsurfaceMode = 2;
        }
    #else
        shadowMult = vec3(0.0); 
    #endif

    // Final Tweaks
    reflectMult *= 0.5 + 0.5 * NdotUmax0;

    #if WATER_STYLE >= 3
        color.rgb *= 1.0 + pow2(fresnel);
    #endif

    color.a = mix(color.a, 1.0, fresnel4);

    // Highlight
    #if WATER_STYLE < 3
        smoothnessG = 0.5;
        highlightMult = min(pow2(pow2(dot(colorP.rgb, colorP.rgb) * 0.4)), 0.5) * (16.0 - 15.0 * fresnel2) * (sunVisibility > 0.5 ? 1.0 : 0.5);
    #else
        smoothnessG = 0.5;
        highlightMult = 0.4 - 0.375 * fresnel2;
    #endif
#endif
