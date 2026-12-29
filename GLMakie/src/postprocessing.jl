################################################################################
# Utilities
################################################################################

using Makie: FilterOptions, compare

struct PostprocessPrerender end

function (sp::PostprocessPrerender)()
    glDepthMask(GL_TRUE)
    glDisable(GL_DEPTH_TEST)
    glDisable(GL_BLEND)
    glDisable(GL_CULL_FACE)
    return
end

rcpframe(x) = 1.0f0 ./ Vec2f(x[1], x[2])

"""
    PostProcessRenderObject(screen, inputs, shader; kwargs...)

Creates a `RenderObject` with some default settings useful for post-processors.

## Default Keyword Arguments:

- `prerender = PostprocessPrerender()`: turns off depth testing, blending and face culling
- `postrender = EmptyPostrender()`: does nothing
- `primitive = GL_TRIANGLES`: render OpenGL triangles
- `indices = 3`: Renders 4 vertices, 2 triangles (`(0, 1, 2), (1, 2, 3)`)
- `instances = nothing`: No instanced rendering
"""
function PostProcessRenderObject(
        screen, inputs::Dict{Symbol, Any}, shader;
        prerender = PostprocessPrerender(),
        postrender = GLAbstraction.EmptyPostrender(),
        indices = 3, instances = nothing, primitive = GLAbstraction.GL_TRIANGLES
    )
    get!(inputs, :indices, indices)
    get!(inputs, :instances, instances)
    get!(inputs, :gl_primitive, primitive)
    robj = RenderObject(screen.glscreen, inputs)
    add_instructions!(robj, :main, shader, pre = prerender, post = postrender)
    return robj
end


struct RenderPass{Name} <: GLRenderStage
    robj::RenderObject
end

# TODO: What's a good place for these?
struct StandardPrerender end

function enabletransparency()
    glDisable(GL_BLEND)
    glEnablei(GL_BLEND, 0)
    # This does:
    # target.rgb = source.a * source.rgb + (1 - source.a) * target.rgb
    # target.a = 0 * source.a + 1 * target.a
    # the latter is required to keep target.a = 1 for the OIT pass
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ZERO, GL_ONE)
    return
end

function handle_overdraw(overdraw)
    if Bool(overdraw)
        # Disable depth testing if overdrawing
        glDisable(GL_DEPTH_TEST)
    else
        glEnable(GL_DEPTH_TEST)
        glDepthFunc(GL_LEQUAL)
    end
    return
end

function (sp::StandardPrerender)(overdraw::UInt8)
    glDepthMask(GL_TRUE)
    enabletransparency()

    handle_overdraw(overdraw)

    # Disable cullface for now, until all rendering code is corrected!
    glDisable(GL_CULL_FACE)
    # glCullFace(GL_BACK)

    return
end

struct OITPrerender end

function (pre::OITPrerender)(overdraw::UInt8)
    # disable depth buffer writing
    glDepthMask(GL_FALSE)

    # Blending
    glEnable(GL_BLEND)
    glBlendEquation(GL_FUNC_ADD)

    # buffer 0 contains weight * color.rgba, should do sum
    # destination <- 1 * source + 1 * destination
    glBlendFunci(0, GL_ONE, GL_ONE)

    # buffer 1 is objectid, do nothing
    glDisablei(GL_BLEND, 1)

    # buffer 2 is color.a, should do product
    # destination <- 0 * source + (source) * destination
    glBlendFunci(2, GL_ZERO, GL_SRC_COLOR)

    handle_overdraw(overdraw)

    # Disable cullface for now, until all rendering code is corrected!
    glDisable(GL_CULL_FACE)
    # glCullFace(GL_BACK)

    return
end


################################################################################
### Screen Render Stages
################################################################################


struct ScreenClearStage <: GLRenderStage end

construct(::Val{:ScreenClear}, screen, inputs, parent) = ScreenClearStage()

function run_stage(screen, fb, glscenes, ::ScreenClearStage, parent)
    # Clear stencil, depth, objectid (and color, but that should not be needed)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_STENCIL_TEST)
    glDepthMask(GL_TRUE)
    glClearColor(0, 0, 0, 0)
    glClearStencil(0)
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT)
    return
end


struct SceneProxyStage <: GLRenderStage
    compositor::SceneGroupCompositor
end

construct(::Val{:SceneProxy}, screen, inputs, parent) = SceneProxyStage(SceneGroupCompositor(screen))
destroy!(stage::SceneProxyStage, preserve) = destroy!(stage.compositor)
on_resize(stage::SceneProxyStage, w, h) = resize!(stage.compositor, w, h)

function run_stage(screen, framebuffer, glscenes, stage::SceneProxyStage, parent, capture)
    require_context(screen.glscreen)

    glEnable(GL_SCISSOR_TEST)
    compositor = stage.compositor
    empty!(compositor.open_groups)

    # render each scene with its own render graph back to front
    for (idx, glscene) in enumerate(glscenes)
        scene = glscene.scene
        close_finished_groups!(compositor, framebuffer, scene)
        # A hidden ancestor hides the whole subtree, whatever the scene's own `visible`
        Makie.scene_visible(scene) || continue
        # An empty scene still clips and fades its descendants
        Makie.needs_group(scene) && open_group!(compositor, framebuffer, scene, screen.px_per_unit[])
        !scene.clear[] && isempty(scene.plots) && continue

        render_scene(screen, glscene, glscene.render_plan, idx, capture)
    end
    close_all_groups!(compositor, framebuffer)

    glDisable(GL_SCISSOR_TEST)

    return
end

pixel_rect(area::Rect2, ppu) = (round.(Int, ppu .* minimum(area))..., round.(Int, ppu .* widths(area))...)

scene_pixel_viewport(scene, ppu) = pixel_rect(viewport(scene)[], ppu)

"""
    SceneRaster(scene, ppu, framebuffer_size)

How the clip space of `scene` maps to the framebuffer. Usually the scene has its
own GL viewport and `frame` is the identity. If its content is transformed or may
leave the viewport, the GL viewport covers the framebuffer and `frame` places the
scene in it.
"""
struct SceneRaster
    viewport::NTuple{4, Int}
    frame::Mat4f
    device_to_figure_px::Mat3f
    transformed::Bool
end

function SceneRaster(scene::Scene, ppu, framebuffer_size)
    if Makie.stays_in_viewport(scene)
        return SceneRaster(scene_pixel_viewport(scene, ppu), Mat4f(I), Mat3f(I), false)
    end
    frame = Makie.scene_frame_matrix(scene)
    device_to_figure_px = Makie.frame_scaling(ppu) * inv(Makie.cumulative_frame_transform(scene)) * Makie.frame_scaling(1 / ppu)
    return SceneRaster((0, 0, framebuffer_size...), frame, Mat3f(device_to_figure_px), true)
end

function render_scene(screen, glscene::GLScene, render_plan::GLRenderPlan, scene_idx, capture)
    # This is the per-scene part of the render pipeline. It's rendering is
    # restricted to the scene, so set the appropriate viewport and scissor.
    # Dispatched to from SceneProxy RenderPass in postprocessing.jl
    ppu = screen.px_per_unit[]
    # The scissor is the part of the viewport inside all ancestor viewports, so
    # content moved outside an enclosing scene (e.g. a scrolled ScrollArea) is
    # cut off. Checked first: the viewport of a scene that hasn't been laid out
    # yet is the empty `Rect2i()` sentinel, which doesn't round to pixels.
    clip = pixel_rect(Makie.effective_clip(glscene.scene), ppu)
    (clip[3] <= 0 || clip[4] <= 0) && return
    area = SceneRaster(glscene.scene, ppu, framebuffer_size(screen)).viewport

    for (stage_idx, (stage, framebuffer, parent)) in enumerate(render_plan)
        # scene related setup can happen once here.
        # TODO: Consider updating lighting, camera, ppu uniforms here?
        require_context(screen.glscreen)
        set_draw_buffers(framebuffer)
        glScissor(clip...)
        glViewport(area...)
        run_stage(screen, framebuffer, glscene, stage, parent)
        capture((scene_idx, stage_idx))
    end
    return
end

function construct(::Val{:FXAA1}, screen, inputs, parent)
    filter_fxaa_in_shader = get(parent.attributes, :filter_in_shader, true)

    require_context(screen.glscreen)
    # calculate luma for FXAA
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/postprocess.frag"),
        view = Dict("FILTER_IN_SHADER" => filter_fxaa_in_shader ? "#define FILTER_IN_SHADER" : "")
    )
    filter_fxaa_in_shader || pop!(inputs, :objectid_buffer)
    robj = PostProcessRenderObject(screen, inputs, shader)

    return RenderPass{:FXAA1}(robj)
end

function construct(::Val{:FXAA2}, screen, inputs, parent)
    require_context(screen.glscreen)

    # perform FXAA
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/fxaa.frag")
    )
    inputs[:RCPFrame] = rcpframe(framebuffer_size(screen))
    robj = PostProcessRenderObject(screen, inputs, shader)

    return RenderPass{:FXAA2}(robj)
end

function run_stage(screen, framebuffer, glscenes, stage::RenderPass{:FXAA1}, parent)
    # FXAA - calculate LUMA
    GLAbstraction.render(stage.robj)
    return
end

function run_stage(screen, framebuffer, glscenes, stage::RenderPass{:FXAA2}, parent)
    # FXAA - perform anti-aliasing
    stage.robj[:RCPFrame] = rcpframe(size(framebuffer))
    GLAbstraction.render(stage.robj)
    return
end


struct BlitToScreen <: GLRenderStage
    source_framebuffer::GLFramebuffer
end

on_resize(stage::BlitToScreen, w, h) = resize!(stage.source_framebuffer, w, h)

function construct(::Val{:Display}, screen, stage)
    require_context(screen.glscreen)
    framebuffer = generate_framebuffer(screen.framebuffer_manager, stage.inputs)
    return BlitToScreen(framebuffer)
end

function run_stage(screen, framebuffer, glscenes, stage::BlitToScreen, parent)
    return copy_to_screen(screen, stage.source_framebuffer)
end

"""
    copy_to_screen(screen, framebuffer)

Copies the final render to the screen for displaying.

Can be extended for other window types by dispatching on `Screen{WindowType}`
"""
function copy_to_screen(screen, fb)
    glBindFramebuffer(GL_READ_FRAMEBUFFER, fb.id)
    glReadBuffer(get_attachment(fb, :color))

    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0)

    src_w, src_h = framebuffer_size(screen)
    trg_w, trg_h = makie_window_size(screen)

    glBlitFramebuffer(
        0, 0, src_w, src_h,
        0, 0, trg_w, trg_h,
        GL_COLOR_BUFFER_BIT, GL_LINEAR
    )

    return
end


################################################################################
### Scene Render Stages
################################################################################

# Note:
# All of these operate on a single GLScene as dispatched by the SceneProxyStage


struct SortPlots <: GLRenderStage end

construct(::Val{:ZSort}, screen, parent) = SortPlots()

function run_stage(screen, framebuffer, glscene, ::SortPlots, parent)
    get_zindex(@nospecialize(robj::RenderObject)) = robj.zindex
    sort!(glscene.renderobjects; by = get_zindex)
    return
end


struct ClearStage <: GLRenderStage end

construct(::Val{:SceneClear}, screen, inputs, parent) = ClearStage()

function run_stage(screen, framebuffer, glscene, stage::ClearStage, parent)
    # Always clear the depth buffer since each scene should have a fresh one
    glDepthMask(GL_TRUE)
    glClear(GL_DEPTH_BUFFER_BIT)

    # Only clear color buffers if the scene is set to clear
    scene = glscene.scene
    if scene.clear[]
        # clear color buffer to backgroundcolor
        c = scene.backgroundcolor[]
        glClearBufferfv(GL_COLOR, 0, Ref((red(c), green(c), blue(c), alpha(c))))
        # and remove any (now covered) objectids
        glClearBufferuiv(GL_COLOR, 1, Ref((UInt32(0), UInt32(0))))
    end

    return
end


"""
    struct RenderPlots <: GLRenderStage

A stage which renders plots. This includes filtering options to
distribute plots into, e.g. a pass for OIT.
"""
struct RenderPlots{Pre} <: GLRenderStage
    clear::Vector{Pair{Int, Vec4f}} # target index -> color

    ssao::FilterOptions
    transparency::FilterOptions

    robj_target_stage::String
    variant::Symbol
    prerender::Pre
end

# function variant_name(ssao::FilterOptions, transparency::FilterOptions)
#     return Symbol(:render_, Int(ssao), Int(transparency))
# end

function RenderPlots(
        parent, robj_target_stage, variant;
        clear = Pair{Int, Vec4f}[], prerender = StandardPrerender()
    )
    # Passes with different filters can use the same shader outputs.
    ssao = Makie.to_filter_option(get(parent.attributes, :ssao, 2))
    transparency = Makie.to_filter_option(get(parent.attributes, :transparency, 2))
    # name of the instructions we run to render a RenderObject
    # variant = variant_name(ssao, transparency)
    return RenderPlots(clear, ssao, transparency, robj_target_stage, variant, prerender)
end

function construct(::Val{:Render}, screen, inputs, parent)
    return RenderPlots(parent, "#define DEFAULT_TARGET", :default_render)
end

function construct(::Val{Symbol("SSAO Render")}, screen, inputs, parent)
    return RenderPlots(parent, "#define SSAO_TARGET", :ssao_render, clear = [3 => Vec4f(0), 4 => Vec4f(0)])
end

function construct(::Val{Symbol("OIT Render")}, screen, inputs, parent)
    # HDR_color containing sums clears to 0
    # OIT_weight containing products clears to 1
    return RenderPlots(
        parent, "#define OIT_TARGET", :oit_render,
        clear = [1 => Vec4f(0), 3 => Vec4f(1)], prerender = OITPrerender()
    )
end

function contains_robj_variant(glscene, name::Symbol)
    return any(robj -> haskey(robj.variants, name), glscene.renderobjects)
end

has_alpha_layers(glscene) = any(robj -> !isempty(robj.alpha_layers), glscene.renderobjects)

function scene_group_compositor(screen)
    stages = screen.render_context.render_plan.stages
    return stages[findfirst(stage -> stage isa SceneProxyStage, stages)].compositor
end

function run_stage(screen, framebuffer, glscene, stage::RenderPlots, parent)
    contains_robj_variant(glscene, stage.variant) || return

    # Somehow errors in here get ignored silently!?
    try
        require_context(screen.glscreen)

        # This is clearing specific to how we render plots, not scene related clearing
        ppu = screen.px_per_unit[]
        raster = SceneRaster(glscene.scene, ppu, size(framebuffer))
        if !isempty(stage.clear)
            for (idx, color) in stage.clear
                idx <= framebuffer.counter || break
                glClearBufferfv(GL_COLOR, idx - 1, Ref(Tuple(color)))
            end
        end

        is_oit = stage.variant === :oit_render
        oit_scale = is_oit ? Float32(to_value(parent.attributes[:transparency_weight_scale])) : 0.0f0
        function draw(elem)
            elem.visible || return
            instructions = get(elem.variants, stage.variant, nothing)
            instructions === nothing && return
            elem[:px_per_unit] = ppu
            elem[:scene_frame] = raster.frame
            elem[:device_to_figure_px] = raster.device_to_figure_px
            is_oit && (elem[:oit_scale] = oit_scale)

            stage.prerender(elem[:overdraw]::UInt8)
            render(elem, instructions)
            return
        end

        if has_alpha_layers(glscene)
            compositor = scene_group_compositor(screen)
            robjs = filter(elem -> elem.visible && haskey(elem.variants, stage.variant), glscene.renderobjects)
            Makie.draw_in_layers(draw, robjs, elem -> elem.alpha_layers) do draw_layer, alpha
                draw_faded(draw_layer, compositor, framebuffer, glscene.scene, raster.viewport, ppu, alpha)
            end
        else
            foreach(draw, glscene.renderobjects)
        end
    catch e
        @error "Error while rendering!" exception = e
        rethrow(e)
    end
    return
end

function construct(::Val{:OIT}, screen, inputs, parent)
    @debug "Creating OIT postprocessor"
    require_context(screen.glscreen)

    # Based on https://jcgt.org/published/0002/02/09/, see #1390
    # OIT setup
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/OIT_blend.frag")
    )
    prerender = () -> begin
        glDepthMask(GL_TRUE)
        glDisable(GL_DEPTH_TEST)
        glDisable(GL_CULL_FACE)
        glEnable(GL_BLEND)
        # shader computes:
        # src.rgb = sum_color / sum_weight * (1 - prod_alpha)
        # src.a = prod_alpha
        # blending: (assumes opaque.a = 1)
        # opaque.rgb = 1 * src.rgb + src.a * opaque.rgb
        # opaque.a   = 0 * src.a   + 1 * opaque.a
        glBlendFuncSeparate(GL_ONE, GL_SRC_ALPHA, GL_ZERO, GL_ONE)
    end
    robj = PostProcessRenderObject(screen, inputs, shader, prerender = prerender)
    return RenderPass{:OIT}(robj)
end

function run_stage(screen, framebuffer, glscene, stage::RenderPass{:OIT}, parent)
    contains_robj_variant(glscene, :oit_render) || return

    # Blend transparent onto opaque
    # The scissor bounds the resolve; texture coordinates span the framebuffer.
    glViewport(0, 0, size(framebuffer)...)
    GLAbstraction.render(stage.robj)
    return
end

function construct(::Val{:SSAO1}, screen, inputs, parent)
    require_context(screen.glscreen)

    # SSAO setup
    kernel = parent.attributes[:kernel]
    noise = parent.attributes[:noise]
    N_samples = length(kernel)

    # compute occlusion
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/SSAO.frag"),
        view = Dict(
            "N_samples" => "$N_samples"
        )
    )
    inputs[:kernel] = kernel
    inputs[:noise] = Texture(screen.glscreen, noise, minfilter = :nearest, x_repeat = :repeat)
    inputs[:noise_scale] = Vec2f(0.25f0 .* size(screen))
    inputs[:projection] = Mat4f(I)
    inputs[:bias] = 0.025f0
    inputs[:radius] = 0.5f0
    inputs[:scene_viewport] = Vec4f(0, 0, 1, 1)
    inputs[:ndc_to_uv] = Mat2f(I)
    robj = PostProcessRenderObject(screen, inputs, shader)

    return RenderPass{:SSAO1}(robj)
end

function construct(::Val{:SSAO2}, screen, inputs, parent)
    require_context(screen.glscreen)

    # blur occlusion and combine with color
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/SSAO_blur.frag")
    )
    inputs[:inv_texel_size] = rcpframe(size(screen))
    inputs[:blur_range] = Int32(2)
    inputs[:scene_viewport] = Vec4f(0, 0, 1, 1)
    prerender = () -> begin
        PostprocessPrerender()()
        glEnablei(GL_BLEND, 0)
        glBlendFuncSeparate(GL_ZERO, GL_SRC_COLOR, GL_ZERO, GL_ONE)
    end
    robj = PostProcessRenderObject(screen, inputs, shader; prerender)

    return RenderPass{:SSAO2}(robj)
end

# (x, y, w, h) of the area containing this scene's positions and normals, in texture coordinates
function ssao_sample_bounds(scene, raster::SceneRaster, ppu, wh)
    area = raster.transformed ? pixel_rect(Makie.effective_clip(scene), ppu) : raster.viewport
    return Vec4f(area) ./ Vec4f(wh..., wh...)
end

function run_stage(screen, framebuffer, glscene, stage::RenderPass{:SSAO1}, parent)
    # Skip SSAO if nothing renders to SSAO buffers in RenderPlots. Note that
    # without this, the clearing in RenderPlots needs to run
    contains_robj_variant(glscene, :ssao_render) || return

    data = stage.robj.uniforms
    scene = glscene.scene

    # update uniforms
    data[:projection] = Mat4f(scene.camera.projection[])
    data[:bias] = Float32(to_value(parent.attributes[:bias]))
    data[:radius] = Float32(to_value(parent.attributes[:radius]))
    wh = size(framebuffer)
    data[:noise_scale] = Vec2f(0.25f0 .* wh)
    ppu = screen.px_per_unit[]
    raster = SceneRaster(scene, ppu, wh)
    data[:scene_viewport] = ssao_sample_bounds(scene, raster, ppu, wh)
    data[:ndc_to_uv] = Mat2f(0.5f0 .* raster.frame[Vec(1, 2), Vec(1, 2)] .* Vec2f(raster.viewport[3:4] ./ wh))
    glViewport(0, 0, wh...)
    GLAbstraction.render(stage.robj)

    return
end

function run_stage(screen, framebuffer, glscene, stage::RenderPass{:SSAO2}, parent)
    contains_robj_variant(glscene, :ssao_render) || return

    data = stage.robj.uniforms
    scene = glscene.scene
    wh = size(framebuffer)
    data[:blur_range] = Int32(to_value(parent.attributes[:blur]))
    data[:inv_texel_size] = rcpframe(wh)
    ppu = screen.px_per_unit[]
    data[:scene_viewport] = ssao_sample_bounds(scene, SceneRaster(scene, ppu, wh), ppu, wh)
    glViewport(0, 0, wh...)
    GLAbstraction.render(stage.robj)

    return
end


#=
struct MSAAResolve <: GLRenderStage
    input_framebuffer::GLFramebuffer
    output_framebuffer::GLFramebuffer
end

function on_resize(stage::MSAAResolve, w, h)
    resize!(stage.input_framebuffer, w, h)
    resize!(stage.output_framebuffer, w, h)
    return
end

function construct(::Val{:MSAAResolve}, screen, stage::Makie.LoweredStage)
    require_context(screen.glscreen)
    manager = screen.framebuffer_manager
    input_framebuffer = generate_framebuffer(manager, stage.inputs)
    output_framebuffer = generate_framebuffer(manager, stage.outputs)
    return MSAAResolve(input_framebuffer, output_framebuffer)
end

function run_stage(screen, framebuffer, glscenes, stage::MSAAResolve, parent)
    w, h = size(stage.output_framebuffer)
    flag = GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT

    for attachment in each_attachment(stage.input_framebuffer)
        glBindFramebuffer(GL_READ_FRAMEBUFFER, stage.input_framebuffer.id)
        glReadBuffer(attachment)
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, stage.output_framebuffer.id)
        glDrawBuffer(attachment)

        glBlitFramebuffer(0, 0, w, h, 0, 0, w, h, flag, GL_NEAREST)

        # would we be copying the depth and stencil buffers again otherwise?
        flag = GL_COLOR_BUFFER_BIT
    end

    return
end
=#
