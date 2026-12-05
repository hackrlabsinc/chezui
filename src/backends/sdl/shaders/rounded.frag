#version 450

layout(set = 3, binding = 0, std140) uniform Shape {
    vec4 bounds;
    vec4 color;
    vec4 radii;
} shape;
layout(location = 0) out vec4 pixel;

float segmentDistance(vec2 p, vec2 a, vec2 b) {
    vec2 v = b-a;
    return length(p-a-v*clamp(dot(p-a,v)/max(dot(v,v),0.0001),0.0,1.0));
}

void main() {
    vec2 halfSize = shape.bounds.zw * 0.5;
    vec2 local = gl_FragCoord.xy - shape.bounds.xy - halfSize;
    vec2 q = abs(local) - halfSize + shape.radii.x;
    float distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - shape.radii.x;
    if (shape.radii.z < 0.0) {
        // An outline -z pixels wide, inside the rounded edge.
        float line = -shape.radii.z;
        distance = abs(distance + line * 0.5) - line * 0.5;
    }
    if (shape.radii.z > 0.0) {
        vec2 p = gl_FragCoord.xy - shape.bounds.xy;
        vec2 size = shape.bounds.zw;
        vec2 a = size * vec2(.22,.52), b = size * vec2(.42,.70), c = size * vec2(.79,.31);
        float first = length(b-a), second = length(c-b);
        float travel = (first+second)*shape.radii.z;
        distance = segmentDistance(p,a,mix(a,b,min(1.0,travel/first)));
        if (travel > first) distance = min(distance,segmentDistance(p,b,mix(b,c,(travel-first)/second)));
        distance -= min(size.x,size.y)*.049;
    }
    if (shape.radii.w >= 1.0 && shape.radii.w < 2.0) {
        // Ring segment with round caps covering 80% of a turn; fract(w) is the start rotation.
        const float tau = 6.28318530718;
        vec2 size = shape.bounds.zw;
        float ring = min(size.x, size.y) * 0.375;
        float thickness = min(size.x, size.y) * 0.0833;
        float start = fract(shape.radii.w - 1.0) * tau;
        float sweep = 0.8 * tau;
        float angle = mod(atan(local.y, local.x) - start, tau);
        if (angle <= sweep) {
            distance = abs(length(local) - ring) - thickness;
        } else {
            vec2 a = ring * vec2(cos(start), sin(start));
            vec2 b = ring * vec2(cos(start + sweep), sin(start + sweep));
            distance = min(length(local - a), length(local - b)) - thickness;
        }
    }
    float width = max(fwidth(distance), 1.0);
    float coverage = clamp(0.5 - distance / width, 0.0, 1.0);
    if (shape.radii.y > 0.0) {
        float z = max(distance, 0.0) / shape.radii.y;
        coverage = exp(-0.5 * z * z);
    }
    vec3 rgb = shape.color.rgb;
    if (shape.radii.w >= 2.0) {
        // Lit from above: raised faces brighten at the top, sunken wells darken there.
        float amount = fract(shape.radii.w);
        float y = clamp((gl_FragCoord.y - shape.bounds.y) / max(shape.bounds.w, 1.0), 0.0, 1.0);
        float lit = shape.radii.w >= 3.0 ? y : 1.0 - y;
        rgb = mix(mix(rgb, vec3(0.0), amount * 0.55), mix(rgb, vec3(1.0), amount * 0.7), smoothstep(0.0, 1.0, lit));
    }
    pixel = vec4(rgb, coverage * shape.color.a);
}
