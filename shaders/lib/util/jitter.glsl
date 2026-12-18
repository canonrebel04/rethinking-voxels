// Jitter offset from Chocapic13
uniform float framemod8;
uniform float velocity;

vec2 jitterOffsets[8] = vec2[8](
						vec2( 0.125,-0.375),
						vec2(-0.125, 0.375),
						vec2( 0.625, 0.125),
						vec2( 0.375,-0.625),
						vec2(-0.625, 0.625),
						vec2(-0.875,-0.125),
						vec2( 0.375,-0.875),
						vec2( 0.875, 0.875)
						);
							   
vec2 TAAJitter(vec2 coord, float w) {
	vec2 offset = jitterOffsets[int(framemod8)] * (w / vec2(viewWidth, viewHeight));
	// Keep subpixel AA active while walking instead of zeroing jitter at velocity > 0.0025
	offset *= 0.45 * mix(1.0, 0.35, clamp(velocity * 25.0, 0.0, 1.0));
	return coord + offset;
}