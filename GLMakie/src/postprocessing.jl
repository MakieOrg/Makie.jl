################################################################################
# Utilities
################################################################################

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



@enum FilterOptions begin
    FilterFalse = 0
    FilterTrue = 1
    FilterAny = 2
end
compare(val::Bool, filter::FilterOptions) = (filter == FilterAny) || (val == Int(filter))
compare(val::Integer, filter::FilterOptions) = (filter == FilterAny) || (val == Int(filter))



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
### Global Pipeline Stages
################################################################################



struct ScreenClearStage <: GLRenderStage end

construct(::Val{:ScreenClear}, screen, inputs, parent) = ScreenClearStage()

function run_stage(screen, fb, glscenes, ::ScreenClearStage)
    # Clear stencil, depth, objectid (and color, but that should not be needed)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_STENCIL_TEST)
    glDepthMask(GL_TRUE)
    glClearStencil(0)
    glClear(GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT)
    haskey(fb, :color) && glClearBufferfv(GL_COLOR, fb.name2idx[:color] - 1, Ref(ntuple(_ -> 0.0f0, 4)))
    clear_objectid!(fb)
    return
end



struct SceneProxyStage <: GLRenderStage end

construct(::Val{:SceneProxy}, screen, inputs, parent) = SceneProxyStage()

function run_stage(screen, framebuffer, glscenes, ::SceneProxyStage)
    glEnable(GL_SCISSOR_TEST)
    try
        for glscene in glscenes
            scene = glscene.scene
            scene.visible[] && (scene.clear[] || !isempty(glscene.renderobjects)) || continue
            render_scene(screen, glscene, glscene.render_pipeline)
        end
    finally
        glDisable(GL_SCISSOR_TEST)
    end
    return
end

function scene_pixel_viewport(scene, ppu)
    area = viewport(scene)[]
    return (round.(Int, ppu .* minimum(area))..., round.(Int, ppu .* widths(area))...)
end

function render_scene(screen, glscene::GLScene, pipeline::GLRenderGraph)
    area = scene_pixel_viewport(glscene.scene, screen.px_per_unit[])
    (area[3] <= 0 || area[4] <= 0) && return

    for (stage, framebuffer) in pipeline
        require_context(screen.glscreen)
        set_draw_buffers(framebuffer)
        glScissor(area...)
        glViewport(area...)
        run_stage(screen, framebuffer, glscene, stage)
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

function run_stage(screen, framebuffer, glscenes, stage::RenderPass{:FXAA1})
    GLAbstraction.render(stage.robj)
    return
end

function run_stage(screen, framebuffer, glscenes, stage::RenderPass{:FXAA2})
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

function run_stage(screen, framebuffer, glscenes, stage::BlitToScreen)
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
### Scene Pipeline Stages
################################################################################

# Note:
# All of these operate on a single GLScene as dispatched by the SceneProxyStage


struct SortPlots <: GLRenderStage end

construct(::Val{:ZSort}, screen, parent) = SortPlots()

function run_stage(screen, framebuffer, glscene, ::SortPlots)
    get_zindex(robj::RenderObject) = robj.zindex
    sort!(glscene.renderobjects; by = get_zindex)
    return
end



struct ClearStage <: GLRenderStage end

construct(::Val{:SceneClear}, screen, inputs, parent) = ClearStage()

function run_stage(screen, framebuffer, glscene, stage::ClearStage)
    return clear_scene!(framebuffer, glscene)
end

function clear_scene!(framebuffer, glscene)
    scene = glscene.scene

    # Always clear the depth buffer since each scene should have a fresh one
    glDepthMask(GL_TRUE)
    glClearDepth(1)
    glClear(GL_DEPTH_BUFFER_BIT)

    # Only clear color buffers if the scene is set to clear
    if scene.clear[]
        c = scene.backgroundcolor[]
        glClearBufferfv(GL_COLOR, framebuffer.name2idx[:color] - 1, Ref((red(c), green(c), blue(c), alpha(c))))
        clear_objectid!(framebuffer)
    end

    return
end

function clear_objectid!(framebuffer)
    if haskey(framebuffer, :objectid)
        glClearBufferuiv(GL_COLOR, framebuffer.name2idx[:objectid] - 1, Ref(ntuple(_ -> UInt32(0), 4)))
    end
    return
end


"""
    struct RenderPlots <: GLRenderStage

A render pipeline stage which renders plots. This includes filtering options to
distribute plots into, e.g. a pass for OIT.
"""
struct RenderPlots{Pre} <: GLRenderStage
    clear::Vector{Pair{Int, Vec4f}} # target index -> color

    ssao::FilterOptions
    transparency::FilterOptions
    fxaa::FilterOptions

    target::Symbol
    variant::Symbol
    prerender::Pre

    function RenderPlots(clear, ssao, transparency, fxaa, target, prerender::Pre) where {Pre}
        variant = Symbol(target, '_', Int(ssao), Int(transparency), Int(fxaa))
        return new{Pre}(clear, ssao, transparency, fxaa, target, variant, prerender)
    end
end

function construct(::Val{:Render}, screen, inputs, parent, target = :forward_render_objectid)
    # can't do FilterOptions(::FilterOptions) ???
    ssao = FilterOptions(get(parent.attributes, :ssao, 2))
    fxaa = FilterOptions(get(parent.attributes, :fxaa, 2))
    transparency = FilterOptions(get(parent.attributes, :transparency, 2))
    return RenderPlots(
        [3 => Vec4f(0), 4 => Vec4f(0)], ssao, transparency, fxaa,
        target, StandardPrerender()
    )
end

function construct(::Val{Symbol("SSAO Render")}, screen, inputs, parent)
    return construct(Val{:Render}(), screen, inputs, parent, :forward_render_objectid_geom)
end

function construct(::Val{Symbol("OIT Render")}, screen, inputs, parent)
    # HDR_color containing sums clears to 0
    # OIT_weight containing products clears to 1
    clear = [1 => Vec4f(0), 3 => Vec4f(1)]
    return RenderPlots(
        clear, FilterAny, FilterTrue, FilterAny,
        :forward_render_objectid_oit, OITPrerender()
    )
end

function run_stage(screen, framebuffer, glscene, stage::RenderPlots)
    for (idx, color) in stage.clear
        idx <= framebuffer.counter || continue
        glClearBufferfv(GL_COLOR, idx - 1, Ref(Tuple(color)))
    end

    ppu = screen.px_per_unit[]
    for elem in glscene.renderobjects
        elem.visible || continue
        instructions = get(elem.variants, stage.variant, nothing)
        instructions === nothing && continue
        elem[:px_per_unit] = ppu
        stage.prerender(elem[:overdraw]::UInt8)
        render(elem, instructions)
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

function run_stage(screen, framebuffer, glscene, stage::RenderPass{:OIT})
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

function run_stage(screen, framebuffer, glscene, stage::RenderPass{:SSAO1})
    data = stage.robj.uniforms
    scene = glscene.scene

    # update uniforms
    data[:projection] = Mat4f(scene.camera.projection[])
    data[:bias] = scene.ssao.bias[]
    data[:radius] = scene.ssao.radius[]
    wh = size(framebuffer)
    data[:noise_scale] = Vec2f(0.25f0 .* wh)
    data[:scene_viewport] = Vec4f(scene_pixel_viewport(scene, screen.px_per_unit[])) ./ Vec4f(wh..., wh...)
    glViewport(0, 0, wh...)
    GLAbstraction.render(stage.robj)

    return
end

function run_stage(screen, framebuffer, glscene, stage::RenderPass{:SSAO2})
    data = stage.robj.uniforms
    scene = glscene.scene
    wh = size(framebuffer)
    data[:blur_range] = scene.ssao.blur[]
    data[:inv_texel_size] = rcpframe(wh)
    data[:scene_viewport] = Vec4f(scene_pixel_viewport(scene, screen.px_per_unit[])) ./ Vec4f(wh..., wh...)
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

function run_stage(screen, framebuffer, glscenes, stage::MSAAResolve)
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
