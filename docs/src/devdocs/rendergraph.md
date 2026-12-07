# Render Graph

The `RenderGraph` abstracts the stages GLMakie goes through when rendering.
It controls the order in which plots are rendered, which post processors are used and how they connect.
In this section we will explain how the `RenderGraph` works and can be modified.
Note that this is both an advanced topic and an early implementation.
The graph and especially the default stages may change in the future as we figure out how to best organize them.

## Render Stages

A `RenderStage` is a stage in the render graph which represents some action performed during rendering.
Typically this is the execution of a post processing shader which takes some inputs and produces some outputs.
It can also be rendering of plots to some outputs, or something completely CPU side like sorting plots.

As an example, let's say we want to add a color filter like Sepia to the rendering graph.
This filter should run at the end of rendering, taking the rendered image as an input and applying a color transformation to each pixel to produce a new output image.
A `RenderStage` representing this would look like this:

```@example
using Makie
using Makie: N0f8

Makie.RenderStage(
    :Tint,
    inputs = [:color => Makie.BufferFormat(4, N0f8)],
    outputs = [:color => Makie.BufferFormat(4, N0f8)],
    color_transform = Makie.Mat3f(
        # sepia filter
        0.393, 0.349, 0.272,
        0.769, 0.686, 0.534,
        0.189, 0.168, 0.131
    )
)
```

This creates a `RenderStage` with the name `:Tint`, one input and output buffer each named `:color` and an attribute called `color_transform`.
Any keyword argument other than `inputs`, `outputs` and `samples` will be interpreted as an attribute.
Inputs and outputs can also be passed as arguments, input first, output second.

### BufferFormat

The `BufferFormat` is a type that defines the format of a buffer needed to hold the input or output data of a `RenderStage`.
In the example above the color input and output both use `BufferFormat(4, N0f8)`.
In OpenGL terms this corresponds to `GL_RGBA8` texture, i.e. a texture with 4 channels carrying 8 bit normalized floats.
In Julia terms this could be understood as representing a `Matrix{RGBA{N0f8}}` or more generally a `Matrix{NTuple{N, N0f8}}`.

`BufferFormat` carry various other settings that apply to textures, such as minification and magnification filters, edge behavior (repeat), mipmap settings and a sample number for msaa.
You can find their default values in the docstring.

When inputs and outputs of different stages are connected, the `BufferFormat` makes sure that the output can actually be used as an input.
I.e. it makes sure that the types compatible and that settings match.
While doing so the format may be upgraded.
For example a `N0f8` may upgrade to `Float16` or an undetermined `magfilter` may be set to a specific option.

## RenderGraph Object

The `RenderGraph` holds on to multiple stages and tracks the connections between them.
The stages execute in the order they are added and the connections describe the flow of data between them.

GLMakie has two classes of render graphs.
The first is the screen render graph.
It handles any task that runs once per frame, regardless of how many scenes there are.
There is always exactly one of these per `GLMakie.Screen`.
The other is the scene render graph.
It handles any task that happens runs per scene, such as scene clearing, plot rendering, oit and ssao.
There is one of these per `Makie.Scene`.

The two graphs are implicitly connected by the `SceneProxyStage`, `InputStage` and `OutputStage`.
A screen render graph includes one `SceneProxyStage` which acts as a placeholder for the scene render graphs.
Its inputs and outputs mark the buffers that each scene render graph may connect to.
The scene render graphs start with an `InputStage` and end with an `OutputStage`.
These represent the inputs and outputs of the parent `SceneProxyStage` respectively.
By connecting to the input and output stage, a scene render graph subscribes to the buffers the `SceneProxyStage` makes available.

A minimal scene graph can clear its viewport and render plots in one pass.

```@example base_graph
using Makie
graph = Makie.RenderGraph()
input = push!(graph, Makie.InputStage())
clear = push!(graph, Makie.SceneClearStage())
render = push!(graph, Makie.PlotRenderStage())
output = push!(graph, Makie.OutputStage())
Makie.connect!(graph, input, output)
Makie.connect!(graph, clear, output)
Makie.connect!(graph, render, output)
graph
```

The `connect!()` function connects buffers of two stages.
The most verbose version `connect!(graph, stage1, name1, stage2, name2)` connects the output `name1` from `stage1` to the input `name2` in `stage2`.
For convenience `connect!(graph, stage1, stage2, name)` connects buffers with `name1 = name2 = name` and `connect!(graph, stage1, stage2)` connects all buffers with matching names between the given stages.

Use `graph[:StageName]` to access a uniquely named stage and edit its `attributes`.

Set `render_graph` in the Makie theme to set the default for each scene, or assign `scene.render_graph` before displaying a scene to override it.

```@figure base_graph backend=GLMakie
using GLMakie
GLMakie.activate!(px_per_unit = 1) # hide

with_theme(render_graph = graph) do
    f, a, p = scatter(Circle(Point2f(0), 1.2))
    mesh!(a, Circle(Point2f(0), 0.9))
    f
end
```

## Backend Implementation of Stages

For GLMakie to be able to use a `RenderStage` it needs to have a backend implementation.
This implementation includes:
- A struct inheriting from `GLMakie.GLRenderStage`. For post processors this can be a `GLMakie.RenderPass` holding a render object.
- A `GLMakie.construct(::Val{name}, screen, inputs, stage)` method to set up the stage. `inputs` is a `Dict{Symbol, Any}` containing textures matching the inputs of the stage. This dict can be used as a uniform dict for the RenderObject the render stage may need.
- A `GLMakie.run_stage(screen, framebuffer, scenes, stage, parent)` method to execute it. `parent` is the lowered stage and shares its attribute dictionary with the original stage. The runner binds the output framebuffer and sets glViewport and glScissor before calling it. For a scene render stage, the third argument is a single scene.

Explaining everything that goes into these methods in detail is beyond the scope of section.
Instead we return to the color tinting example and briefly explain what that implementation would look like.

```@figure backend=GLMakie
using Makie: N0f8

function GLMakie.construct(::Val{:Tint}, screen, inputs, stage)
    # Create the shader that applies the color transformation.
    # For the vertex shader we can reuse "fullscreen.vert". It renders two
    # triangles covering the full screen and produces uv coordinates for full-
    # screen texture access

    # For the fragment shader we add a new shader here, which reads a color
    # from an input texture, applies the color transformation and writes the
    # result to the color buffer in `framebuffer`.
    frag_shader = """
    {{GLSL_VERSION}}

    in vec2 frag_uv;
    out vec4 fragment_color;

    uniform sampler2D color_buffer; // \$(name of input)_buffer
    uniform mat3 color_transform;   // from RenderStage attributes

    void main(void) {
        vec4 c = texture(color_buffer, frag_uv).rgba;
        fragment_color = vec4(color_transform * c.rgb, c.a);
    }
    """

    # Create a GLMakie Shader that will get compiled during its first use
    shader = GLMakie.LazyShader(
        screen.shader_cache,
        GLMakie.loadshader("postprocessing/fullscreen.vert"),
        GLMakie.ShaderSource(frag_shader, :frag)
    )

    # Uniforms (and vertex buffers) are passed to a RenderObject via a
    # Dict{Symbol, Any}. The Symbols represent the uniform names and the values
    # inform the representation in the shader. E.g. a Float32 will be passed
    # as a float uniform, a Texture as a OpenGL texture/sampler and a GLBuffer
    # as a vertex buffer.

    # We need two uniforms here, the color buffer representing the :color input
    # of the stage and the color transform. The buffer is already in `inputs`,
    # so we just add the transform:
    inputs[:color_transform] = stage.attributes[:color_transform]

    # We then create a RenderObject:
    # This function does some additional setup for full screen post processors,
    # like setting indices and disabling depth buffering, blending, etc
    robj = GLMakie.PostProcessRenderObject(screen, inputs, shader)

    # Rendering of a RenderObject happens in 3 stages:
    # 1. the prerender function runs
    # 2. uniforms, buffers and the shader program are bound and get updated
    # 3. render(primitive, indices, instances, N_vertices) is called
    # 4. the postrender function runs

    return GLMakie.RenderPass{:Tint}(robj)
end

# This runs as a stage in the render loop for each frame
function GLMakie.run_stage(screen, framebuffer, scenes, stage::GLMakie.RenderPass{:Tint}, parent)
    stage.robj[:color_transform] = parent.attributes[:color_transform]
    GLMakie.GLAbstraction.render(stage.robj)
    return
end

tint_stage = Makie.RenderStage(
    :Tint,
    inputs = [:color => Makie.BufferFormat(4, N0f8)],
    outputs = [:color => Makie.BufferFormat(4, N0f8)],
    color_transform = Makie.Mat3f(
        # sepia filter
        0.393, 0.349, 0.272,
        0.769, 0.686, 0.534,
        0.189, 0.168, 0.131
    )
)

graph = Makie.RenderGraph()
clear = push!(graph, Makie.ScreenClearStage())
scenes = push!(graph, Makie.SceneProxyStage())
push!(graph, tint_stage)
display_stage = push!(graph, Makie.DisplayStage())
Makie.connect!(graph, clear, scenes)
Makie.connect!(graph, clear, tint_stage, :color)
Makie.connect!(graph, scenes, tint_stage, :color)
Makie.connect!(graph, tint_stage, display_stage, :color)
Makie.connect!(graph, :objectid)
Makie.connect!(graph, :depth)

update_theme!(GLMakie = (screen_render_graph = graph,))
image(rotr90(Makie.loadasset("cow.png")))
```
