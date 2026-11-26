#version 450

layout(set = 3, binding = 0, std140) uniform Shape {
    vec4 bounds;
    vec4 color;
    vec4 radii;
} shape;
layout(location = 0) out vec4 pixel;

void main() {
    vec2 halfSize = shape.bounds.zw * 0.5;
    vec2 local = gl_FragCoord.xy - shape.bounds.xy - halfSize;
    vec2 q = abs(local) - halfSize + shape.radii.x;
    float distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - shape.radii.x;
    float width = max(fwidth(distance), 1.0);
    float coverage = clamp(0.5 - distance / width, 0.0, 1.0);
    if (shape.radii.y > 0.0) {
        float z = max(distance, 0.0) / shape.radii.y;
        coverage = exp(-0.5 * z * z);
    }
    pixel = vec4(shape.color.rgb, coverage * shape.color.a);
}
