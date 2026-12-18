#ifdef OVERWORLD
    #include "/lib/atmospherics/sky.glsl"
#endif
#if defined END && defined DEFERRED1
    #include "/lib/atmospherics/enderBeams.glsl"
#endif
#ifdef IRRADIANCECACHE
    #include "/lib/vx/SSBOs.glsl"
#endif
#if (defined DEFERRED1 || defined GBUFFERS_WATER) && !defined PER_BLOCK_LIGHT
    #include "/lib/vx/raytrace.glsl"
    #ifdef GBUFFERS_WATER
        uniform sampler2D blockAtlas;
    #endif
#endif

vec3 nvec3(vec4 pos) {
    return pos.xyz/pos.w;
}

vec3 refPos = vec3(0.0);

vec4 GetReflection(vec3 normalM, vec3 viewPos, vec3 nViewPos, vec3 playerPos, float lViewPos, float z0,
                   sampler2D depthtex, float dither, float skyLightFactor, float fresnel,
                   float smoothness, vec3 geoNormal, vec3 color, vec3 shadowMult, float highlightMult) {
    vec3 rfragpos = vec3(0.0);
    float dist = 0.0;
    int sr = 0;
    vec2 rEdge = vec2(0.6, 0.53);
    vec3 normalMR = normalM;

    #if defined GBUFFERS_WATER && defined GENERATED_NORMALS && WATER_STYLE == 1
        normalMR = mix(geoNormal, normalM, 0.05);
    #endif

    vec3 nViewPosR = reflect(nViewPos, normalMR);
    float RVdotU = dot(normalize(nViewPosR), upVec);
    float RVdotS = dot(normalize(nViewPosR), sunVec);

    vec3 start = viewPos + normalMR * (lViewPos * 0.025 * (1.0 - fresnel) + 0.05);
    vec3 vector = reflect(nViewPos, normalize(normalMR));
    #ifdef GBUFFERS_WATER
        if (dot(normal, vector) < 0.0) vector = reflect(nViewPos, normalize(normal));
    #endif
    vector *= 0.5;
    vec3 viewPosRT = viewPos + vector;
    vec3 tvector = vector;

    float hitDepth = 1.0;
    bool hitDh = false;
    bool hasHit = false;
    vec3 bestRefPos = vec3(0.0, 0.0, 1.0);
    vec3 bestFragPos = vec3(0.0);
    bool bestHitDh = false;

    for (int i = 0; i < 32; i++) {
        if (viewPosRT.z > -near) break;
        refPos = nvec3(gbufferProjection * vec4(viewPosRT, 1.0)) * 0.5 + 0.5;
        #ifdef DISTANT_HORIZONS
            if (abs(refPos.x - 0.5) > rEdge.x || abs(refPos.y - 0.5) > rEdge.y || -viewPosRT.z > dhFarPlane) break;
        #else
            if (abs(refPos.x - 0.5) > rEdge.x || abs(refPos.y - 0.5) > rEdge.y || refPos.z >= 1.0) break;
        #endif

        hitDepth = texture2D(depthtex, refPos.xy).r;
        hitDh = false;
        if (hitDepth < 0.99997) {
            rfragpos = nvec3(gbufferProjectionInverse * vec4(vec3(refPos.xy, hitDepth) * 2.0 - 1.0, 1.0));
        } else {
            #ifdef DISTANT_HORIZONS
                float dhD = texture2D(dhDepthTex0, refPos.xy).r;
                if (dhD < 0.99997) {
                    hitDepth = dhD;
                    hitDh = true;
                    rfragpos = nvec3(dhProjectionInverse * vec4(vec3(refPos.xy, dhD) * 2.0 - 1.0, 1.0));
                } else {
                    rfragpos = viewPosRT * 100.0;
                }
            #else
                rfragpos = viewPosRT * 100.0;
            #endif
        }

        float err = length(viewPosRT - rfragpos);
        bool validHit = (hitDepth < 0.99997 && err < length(vector) * 3.0);
        #ifdef GBUFFERS_WATER
            if (validHit && dot(rfragpos - viewPos, upVec) < -0.15) {
                validHit = false;
            }
        #endif

        if (validHit) {
            hasHit = true;
            bestRefPos = refPos;
            bestFragPos = rfragpos;
            bestHitDh = hitDh;
            sr++;
            if (sr >= 6) break;
            tvector -= vector;
            vector *= 0.1;
        }
        vector *= 2.0;
        tvector += vector * (0.95 + 0.1 * dither);
        viewPosRT = start + tvector;
    }

    vec4 reflection = vec4(0.0);
    if (hasHit && (bestHitDh || bestRefPos.z < 0.99997)) {
        refPos = bestRefPos;
        rfragpos = bestFragPos;
        vec2 absPos = abs(refPos.xy - 0.5);
        vec2 cdist = absPos / rEdge;
        float border = clamp(1.0 - pow(max(cdist.x, cdist.y), 50.0), 0.0, 1.0);
        dist = length(start - rfragpos);
        reflection.a = border;

        float lViewPosRT = length(rfragpos);

        if (reflection.a > 0.001) {
            vec2 edgeFactor = pow2(pow2(pow2(cdist)));
            refPos.y += (dither - 0.5) * (0.05 * (edgeFactor.x + edgeFactor.y));

            #ifdef DEFERRED1
                float smoothnessDM = pow2(smoothness);
                float lodFactor = 1.0 - exp(-0.125 * (1.0 - smoothnessDM) * dist);
                float lod = log2(viewHeight / 8.0 * (1.0 - smoothnessDM) * lodFactor) * 0.45;
				#ifdef CUSTOM_PBR
					if (z0 <= 0.56) lod *= 2.22;
                #endif
                lod = max(lod - 1.0, 0.0);

                reflection.rgb = texture2DLod(colortex0, refPos.xy, lod).rgb;
            #else
                reflection = texture2D(gaux2, refPos.xy);
                reflection.rgb = pow2(reflection.rgb + 1.0);
            #endif

            /**/
	        float skyFade = 0.0;
	        DoFog(reflection.rgb, skyFade, lViewPosRT, ViewToPlayer(rfragpos.xyz), RVdotU, RVdotS, dither);

            edgeFactor.x = pow2(edgeFactor.x);
            edgeFactor = 1.0 - edgeFactor;
            reflection.a *= pow(edgeFactor.x * edgeFactor.y, 2.0 + 3.0 * GetLuminance(reflection.rgb));
        }

        float posDif = lViewPosRT - lViewPos;
        reflection.a *= clamp(posDif + 3.0, 0.0, 1.0);
    }
    #if defined DEFERRED1 && defined TEMPORAL_FILTER
        else refPos.z = 1.0;
    #endif

    if (reflection.a < 1.0) {
        #ifdef OVERWORLD
            vec3 skyReflection = GetSky(RVdotU, RVdotS, dither, true, true);

            /**/
            vec3 vlColorApprox = pow(lightColor, vec3(0.8)) * 0.6;
            skyReflection += vlColorApprox * rainFactor2;

            #ifdef ATM_COLOR_MULTS
                skyReflection *= atmColorMult;
            #endif
            
            #ifdef DEFERRED1
                skyReflection *= skyLightFactor;
            #else
                skyReflection = mix(color * 0.5, skyReflection, skyLightFactor);

                float specularHighlight = GGX(normalM, nViewPos, lightVec, max(dot(normalM, lightVec), 0.0), smoothness);
                skyReflection += specularHighlight * highlightColor * shadowMult * highlightMult * invRainFactor;
            #endif
        #elif defined END
            #ifdef DEFERRED1
                vec3 skyReflection = (endSkyColor + 0.4 * DrawEnderBeams(RVdotU, playerPos)) * skyLightFactor;
            #else
                vec3 skyReflection = endSkyColor * shadowMult;
            #endif

            #ifdef ATM_COLOR_MULTS
                skyReflection *= atmColorMult;
            #endif
        #else
            vec3 skyReflection = vec3(0.0);
        #endif

        #if defined DEFERRED1 && !defined PER_BLOCK_LIGHT
            // Voxel-Traced Glossy Reflections with GGX BRDF + Light NEE MIS (Veach Balance Heuristic)
            vec3 vxRefPos = playerPos + 8.0 * fract(0.125 * cameraPosition);
            vec3 halfGrid = vec3(pointerGridSize) * (POINTER_VOLUME_RES * 0.5);
            if (smoothness > 0.12 && all(lessThan(abs(vxRefPos), halfGrid - 0.5))) {
                vec3 V_w = normalize(mat3(gbufferModelViewInverse) * (-nViewPos));
                vec3 N_w = normalize(mat3(gbufferModelViewInverse) * normalize(normalM));
                float alpha = max(pow2(1.0 - smoothness), 0.04);
                vec3 rndRef = fract(hash33(vec3(gl_FragCoord.xy, 0.0)) + r3Seq(frameCounter * 3 + 11));

                ivec3 pgcRef = ivec3(vxRefPos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
                int cellLights = min(readVolumePointer(pgcRef, 4), 16);
                int cellStrip = readVolumePointer(pgcRef, 5) + 1;

                // 1) GGX BRDF-sampled voxel reflection ray (off-screen geometry + emissive blocks)
                // Tighten sampling lobe when TEMPORAL_FILTER is off to keep moving screen-edge reflections grain-free
                #ifdef TEMPORAL_FILTER
                    float alphaSample = alpha;
                #else
                    float alphaSample = max(alpha * 0.42, 0.025);
                #endif
                vec3 H_brdf = sampleGGXHalfVector(N_w, alphaSample, rndRef.xy);
                vec3 L_brdf = reflect(-V_w, H_brdf);
                if (dot(L_brdf, N_w) > 0.02) {
                    const float vxRefRange = 16.0;
                    vec3 rayOrigin = vxRefPos + 0.08 * N_w;
                    #ifdef ACCURATE_RT
                        ray_hit_t vxHit = betterRayTrace(rayOrigin, L_brdf * vxRefRange, blockAtlas, true);
                    #else
                        ray_hit_t vxHit = raytrace(false, rayOrigin, L_brdf * vxRefRange, blockAtlas);
                    #endif
                    if (vxHit.rayColor.a > 0.1) {
                        float hitDist = length(vxHit.pos - rayOrigin);
                        float vxFade = smoothstep(vxRefRange, vxRefRange * 0.65, hitDist);
                        vec3 hitAlbedo = pow(clamp(vxHit.rayColor.rgb / max(vxHit.rayColor.a, 0.001), 0.0, 1.0), vec3(1.8));
                        vec3 hitNormal = length(vxHit.normal) > 0.1 ? normalize(vxHit.normal) : -L_brdf;
                        vec3 hitIrr = skyReflection * (0.28 * skyLightFactor);
                        #ifdef IRRADIANCECACHE
                            vec3 hitCachePos = vxHit.pos + 0.5 * hitNormal;
                            if (all(lessThan(abs(hitCachePos), halfGrid - 0.5))) {
                                hitIrr += readIrradianceCache(hitCachePos, hitNormal) * 1.15;
                            }
                        #endif
                        vec3 vxRefCol = hitAlbedo * hitIrr;

                        // Weight emissive voxel hits with MIS balance heuristic against light NEE
                        #ifndef ACCURATE_RT
                            vec3 hitCheckPos = vxHit.pos + 0.02 * L_brdf;
                            if (all(lessThan(abs(hitCheckPos), halfGrid - 0.5))) {
                                vxData hitVx = readVxMap(hitCheckPos);
                                if (hitVx.emissive && hitVx.lightlevel > 0) {
                                    float NdotH_b = max(dot(N_w, H_brdf), 0.001);
                                    float VdotH_b = max(dot(V_w, H_brdf), 0.001);
                                    float pdfBrdf = ggxNDF(NdotH_b, alpha) * NdotH_b / max(4.0 * VdotH_b, 1e-4);
                                    float pdfLightApprox = (hitDist * hitDist) / max(float(max(cellLights, 1)) * 0.25, 0.25);
                                    float wMisBrdf = misBalanceHeuristic(pdfBrdf, pdfLightApprox);
                                    vxRefCol += hitVx.lightcol * (float(hitVx.lightlevel) * 0.08 * wMisBrdf);
                                }
                            }
                        #endif

                        skyReflection = mix(skyReflection, vxRefCol, vxFade * 0.85);
                    } else {
                        #ifdef IRRADIANCECACHE
                            vec3 indoorIrr = readIrradianceCache(vxRefPos + 0.25 * L_brdf, L_brdf);
                            skyReflection += indoorIrr * (1.0 - skyLightFactor * 0.65) * 0.55;
                        #endif
                    }
                }

                // 2) Direct Light NEE with 1-sample GGX-weighted RIS + Veach MIS balance heuristic
                if (cellLights > 0) {
                    float neeWsum = 0.0;
                    float bestW = 0.0;
                    vec3 bestPos = vec3(0.0);
                    vec3 bestSize = vec3(0.1);
                    vec3 bestCol = vec3(0.0);
                    float bestDist2 = 1.0;
                    float bestNdotH = 0.0;
                    float bestVdotH = 0.0;
                    float bestD = 0.0;

                    for (int li = 0; li < cellLights; li++) {
                        light_t lgt = lights[readLightPointer(cellStrip + li)];
                        vec3 lDir = lgt.pos - vxRefPos;
                        float lDist = length(lDir);
                        float lMaxR = float(lgt.brightnessMat >> 16);
                        if (lDist <= 0.05 || lDist >= lMaxR) continue;
                        vec3 lNorm = lDir / lDist;
                        float NdotL = dot(N_w, lNorm);
                        if (NdotL <= 0.02) continue;

                        vec3 H_l = normalize(V_w + lNorm);
                        float NdotH = max(dot(N_w, H_l), 0.0);
                        float VdotH = max(dot(V_w, H_l), 0.001);
                        float D = ggxNDF(NdotH, alpha);
                        float falloff = 1.0 - lDist / lMaxR;
                        float atten = 0.0625 * lMaxR * falloff * falloff;
                        vec3 lCol = vec3(
                            float(lgt.packedColor & 255),
                            float((lgt.packedColor >> 8) & 255),
                            float((lgt.packedColor >> 16) & 255)
                        ) * (atten / 255.0);

                        float w = max(GetLuminance(lCol) * D * NdotL, 0.0);
                        if (w <= 1e-5) continue;
                        neeWsum += w;
                        float u = fract(rndRef.z + float(li) * 0.61803398875);
                        if (u * neeWsum < w) {
                            bestW = w;
                            bestPos = lgt.pos;
                            bestSize = lgt.size;
                            bestCol = lCol;
                            bestDist2 = lDist * lDist;
                            bestNdotH = NdotH;
                            bestVdotH = VdotH;
                            bestD = D;
                        }
                    }

                    if (bestW > 1e-5 && neeWsum > 1e-5) {
                        vec3 lVec = bestPos - vxRefPos;
                        vec3 trans = raytraceShadow(vxRefPos + 0.08 * N_w, lVec, bestPos, bestSize, blockAtlas);
                        if (max(trans.r, max(trans.g, trans.b)) > 0.01) {
                            float pdfBrdf = bestD * bestNdotH / max(4.0 * bestVdotH, 1e-4);
                            float lightArea = max(bestSize.x * bestSize.y + bestSize.y * bestSize.z + bestSize.x * bestSize.z, 0.06);
                            float pdfLight = (bestW / neeWsum) * (bestDist2 / lightArea);
                            float wMisNee = misBalanceHeuristic(pdfLight, pdfBrdf);
                            #ifdef TEMPORAL_FILTER
                                float neeCap = 3.0;
                            #else
                                float neeCap = 1.6;
                            #endif
                            vec3 specNee = bestCol * trans * min(bestD * 0.12 * wMisNee * (neeWsum / bestW), neeCap);
                            skyReflection += specNee;
                        }
                    }
                }
            } else {
                #ifdef IRRADIANCECACHE
                    if (all(lessThan(abs(vxRefPos), halfGrid - 0.5))) {
                        vec3 reflectWorldDir = normalize(mat3(gbufferModelViewInverse) * nViewPosR);
                        vec3 indoorIrr = readIrradianceCache(vxRefPos + 0.25 * reflectWorldDir, reflectWorldDir);
                        skyReflection += indoorIrr * (1.0 - skyLightFactor * 0.65) * 0.65;
                    }
                #endif
            }
        #elif defined GBUFFERS_WATER && !defined PER_BLOCK_LIGHT
            // Fast 1-sample GGX-weighted RIS direct-light specular glint on water against local 8x8x8 cell light list
            vec3 vxRefPos = playerPos + 8.0 * fract(0.125 * cameraPosition);
            vec3 halfGrid = vec3(pointerGridSize) * (POINTER_VOLUME_RES * 0.5);
            if (all(lessThan(abs(vxRefPos), halfGrid - 0.5))) {
                vec3 V_w = normalize(mat3(gbufferModelViewInverse) * (-nViewPos));
                vec3 N_w = normalize(mat3(gbufferModelViewInverse) * normalize(normalMR));
                float alpha = clamp(pow2(1.0 - smoothness) * 0.5, 0.04, 0.16);
                vec3 rndRef = fract(hash33(vec3(gl_FragCoord.xy, 0.0)) + r3Seq(frameCounter * 3 + 11));

                ivec3 pgcRef = ivec3(vxRefPos / POINTER_VOLUME_RES + vec3(pointerGridSize) * 0.5) >> 2;
                int cellLights = min(readVolumePointer(pgcRef, 4), 16);
                int cellStrip = readVolumePointer(pgcRef, 5) + 1;

                if (cellLights > 0) {
                    float neeWsum = 0.0;
                    float bestW = 0.0;
                    vec3 bestPos = vec3(0.0);
                    vec3 bestSize = vec3(0.1);
                    vec3 bestCol = vec3(0.0);
                    float bestDist2 = 1.0;
                    float bestNdotH = 0.0;
                    float bestVdotH = 0.0;
                    float bestD = 0.0;

                    for (int li = 0; li < cellLights; li++) {
                        light_t lgt = lights[readLightPointer(cellStrip + li)];
                        vec3 lDir = lgt.pos - vxRefPos;
                        float lDist = length(lDir);
                        float lMaxR = float(lgt.brightnessMat >> 16);
                        if (lDist <= 0.05 || lDist >= lMaxR) continue;
                        vec3 lNorm = lDir / lDist;
                        float NdotL = dot(N_w, lNorm);
                        if (NdotL <= 0.02) continue;

                        vec3 H_l = normalize(V_w + lNorm);
                        float NdotH = max(dot(N_w, H_l), 0.0);
                        float VdotH = max(dot(V_w, H_l), 0.001);
                        float D = ggxNDF(NdotH, alpha);
                        float falloff = 1.0 - lDist / lMaxR;
                        float atten = 0.0625 * lMaxR * falloff * falloff;
                        vec3 lCol = vec3(
                            float(lgt.packedColor & 255),
                            float((lgt.packedColor >> 8) & 255),
                            float((lgt.packedColor >> 16) & 255)
                        ) * (atten / 255.0);

                        float w = max(GetLuminance(lCol) * D * NdotL, 0.0);
                        if (w <= 1e-5) continue;
                        neeWsum += w;
                        float u = fract(rndRef.z + float(li) * 0.61803398875);
                        if (u * neeWsum < w) {
                            bestW = w;
                            bestPos = lgt.pos;
                            bestSize = lgt.size;
                            bestCol = lCol;
                            bestDist2 = lDist * lDist;
                            bestNdotH = NdotH;
                            bestVdotH = VdotH;
                            bestD = D;
                        }
                    }

                    if (bestW > 1e-5 && neeWsum > 1e-5) {
                        vec3 lVec = bestPos - vxRefPos;
                        vec3 trans = raytraceShadow(vxRefPos + 0.08 * N_w, lVec, bestPos, bestSize, blockAtlas);
                        if (max(trans.r, max(trans.g, trans.b)) > 0.01) {
                            float pdfBrdf = bestD * bestNdotH / max(4.0 * bestVdotH, 1e-4);
                            float lightArea = max(bestSize.x * bestSize.y + bestSize.y * bestSize.z + bestSize.x * bestSize.z, 0.06);
                            float pdfLight = (bestW / neeWsum) * (bestDist2 / lightArea);
                            float wMisNee = misBalanceHeuristic(pdfLight, pdfBrdf);
                            vec3 specNee = bestCol * trans * min(bestD * 0.14 * wMisNee * (neeWsum / bestW), 2.0);
                            skyReflection += specNee;
                        }
                    }
                }
                #ifdef IRRADIANCECACHE
                    vec3 reflectWorldDir = normalize(mat3(gbufferModelViewInverse) * nViewPosR);
                    vec3 indoorIrr = readIrradianceCache(vxRefPos + 0.25 * reflectWorldDir, reflectWorldDir);
                    skyReflection += indoorIrr * (1.0 - skyLightFactor * 0.65) * 0.45;
                #endif
            }
        #elif defined IRRADIANCECACHE
            // Indoor colored blocklight reflection fallback when SSR misses off-screen
            vec3 vxRefPos = playerPos + 8.0 * fract(0.125 * cameraPosition);
            vec3 halfGrid = vec3(pointerGridSize) * (POINTER_VOLUME_RES * 0.5);
            if (all(lessThan(abs(vxRefPos), halfGrid - 0.5))) {
                vec3 reflectWorldDir = normalize(mat3(gbufferModelViewInverse) * nViewPosR);
                vec3 indoorIrr = readIrradianceCache(vxRefPos + 0.25 * reflectWorldDir, reflectWorldDir);
                skyReflection += indoorIrr * (1.0 - skyLightFactor * 0.65) * 0.65;
            }
        #endif

        reflection.rgb = mix(skyReflection, reflection.rgb, reflection.a);
    }

    return reflection;
}