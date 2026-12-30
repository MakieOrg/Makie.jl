{{GLSL_VERSION}}

in vec2 position;
uniform mat4 scene_frame;

void main() {
    gl_Position = scene_frame * vec4(position, 0.0, 1.0);
}
