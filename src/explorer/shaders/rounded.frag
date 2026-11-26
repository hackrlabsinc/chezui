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
    float width = max(fwidth(distance), 1.0);
    float coverage = clamp(0.5 - distance / width, 0.0, 1.0);
    if (shape.radii.y > 0.0) {
        float z = max(distance, 0.0) / shape.radii.y;
        coverage = exp(-0.5 * z * z);
    }
    pixel = vec4(shape.color.rgb, coverage * shape.color.a);
}
