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



# TODO: maybe call this a PostProcessor?
# Vaguely leaning on Vulkan Terminology
struct RenderPass{Name} <: GLRenderStage
    framebuffer::GLFramebuffer
    robj::RenderObject
end

on_resize(stage::RenderPass, w, h) = resize!(stage.framebuffer, w, h)

function reconstruct(pass::RP, screen, framebuffer, inputs, ::Makie.RenderStage) where {RP <: RenderPass}
    for (k, v) in inputs
        if haskey(pass.robj.uniforms, k)
            pass.robj.uniforms[k] = v
        else
            @error("Input $k does not exist in recreated RenderPass.")
        end
    end
    return RP(framebuffer, pass.robj)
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



struct ScreenClearStage <: GLRenderStage
    framebuffer::GLFramebuffer
end

on_resize(stage::ScreenClearStage, w, h) = resize!(stage.framebuffer, w, h)
reconstruct(pass::ScreenClearStage, screen, framebuffer, inputs, stage) = pass
construct(::Val{:ScreenClear}, screen, framebuffer, inputs, parent) = ScreenClearStage(framebuffer)

function run_stage(screen, glscenes, stage::ScreenClearStage)
    # Clear stencil, depth, objectid (and color, but that should not be needed)
    fb = stage.framebuffer
    wh = size(fb)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_STENCIL_TEST)
    set_draw_buffers(fb)
    glViewport(0, 0, wh[1], wh[2])
    glClearColor(0, 0, 0, 0)
    glClearStencil(0)
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT)

    # prepare for stencil being used
    glEnable(GL_STENCIL_TEST)
    glStencilFunc(GL_EQUAL, 0, 0xff)
    return
end



struct SceneProxyStage <: GLRenderStage
    framebuffer::GLFramebuffer
end

construct(::Val{:SceneProxy}, screen, framebuffer, inputs, parent) = SceneProxyStage(framebuffer)

function prepare_stencil!(fb)
    wh = size(fb)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_STENCIL_TEST)
    set_draw_buffers(fb)
    glViewport(0, 0, wh[1], wh[2])
    glClearStencil(0)
    glClear(GL_STENCIL_BUFFER_BIT)

    # prepare for stencil being used
    glEnable(GL_STENCIL_TEST)
    glEnable(GL_SCISSOR_TEST)
    glStencilFunc(GL_EQUAL, 0, 0xff)
    return
end

function update_stencil!(screen, glscene, fb)
    GLAbstraction.bind(fb)

    # draw 1 to stencil buffer for every cleared scene viewport
    glStencilFunc(GL_ALWAYS, 0, 0xff)
    glClearStencil(1)
    ppu = screen.px_per_unit[]
    if glscene.scene.visible[] && glscene.scene.clear[]
        a = viewport(glscene.scene)[]
        rt = (round.(Int, ppu .* minimum(a))..., round.(Int, ppu .* widths(a))...)
        glScissor(rt...)
        glClear(GL_STENCIL_BUFFER_BIT)
    end

    # And reset to a useful stencil function
    glStencilFunc(GL_EQUAL, 0, 0xff)

    return
end


function run_stage(screen, glscenes, stage::SceneProxyStage)
    require_context(screen.glscreen)

    glEnable(GL_SCISSOR_TEST)
    ppu = screen.px_per_unit[]

    # render each scene with its own render graph back to front
    for glscene in glscenes
        scene = glscene.scene
        scene.visible[] || continue

        # scene related setup can happen once here.
        # TODO: Consider updating lighting, camera, ppu uniforms here?
        a = viewport(scene)[]
        rt = (round.(Int, ppu .* minimum(a))..., round.(Int, ppu .* widths(a))...)
        glScissor(rt...)
        glViewport(rt...)

        render_frame(screen, glscene, glscene.render_pipeline)
    end

    glDisable(GL_SCISSOR_TEST)

    #=
    TODO: Stencil to avoid drawing in occluded areas. This requires handling
    scene clearing beforehand in back to front order, as clear commands don't
    care about the stencil buffer.

    prepare_stencil!(stage.framebuffer)

    glEnable(GL_SCISSOR_TEST)
    glEnable(GL_STENCIL_TEST)
    ppu = screen.px_per_unit[]

    # render cleared scenes back to front so we can skip covered regions
    start = length(glscenes) + 1
    while start > 1
        # Find current clear = [true, false, ..., false] block
        stop = start - 1
        for i in stop:-1:1
            if (i == 1) || glscenes[i].scene.clear[]
                start = i
                break
            end
        end

        # render each scene with its own render graph back to front to get
        # correct scene-by-scene coverage on top of the cleared scene
        for glscene in view(glscenes, start:stop)
            scene = glscene.scene
            scene.visible[] || continue

            a = viewport(scene)[]
            rt = (round.(Int, ppu .* minimum(a))..., round.(Int, ppu .* widths(a))...)
            glScissor(rt...)
            glViewport(rt...)

            render_frame(screen, glscene, glscene.render_pipeline)
        end

        # update the stencil buffer to skip rendering in the space covered by
        # the cleared scene
        update_stencil!(screen, glscenes[start], stage.framebuffer)
    end

    glDisable(GL_STENCIL_TEST)
    glDisable(GL_SCISSOR_TEST)
    =#
    return
end



function construct(::Val{:FXAA1}, screen, framebuffer, inputs, parent)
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

    return RenderPass{:FXAA1}(framebuffer, robj)
end

function construct(::Val{:FXAA2}, screen, framebuffer, inputs, parent)
    require_context(screen.glscreen)

    # perform FXAA
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/fxaa.frag")
    )
    inputs[:RCPFrame] = rcpframe(size(framebuffer))
    robj = PostProcessRenderObject(screen, inputs, shader)

    return RenderPass{:FXAA2}(framebuffer, robj)
end

function run_stage(screen, glscenes, stage::RenderPass{:FXAA1})
    # FXAA - calculate LUMA
    set_draw_buffers(stage.framebuffer)
    # TODO: make scissor explicit?
    wh = size(stage.framebuffer)
    glViewport(0, 0, wh[1], wh[2])
    # TODO: is this still true?
    # necessary with negative SSAO bias...
    # glClearColor(1, 1, 1, 1)
    # glClear(GL_COLOR_BUFFER_BIT)
    GLAbstraction.render(stage.robj)
    return
end

function run_stage(screen, glscenes, stage::RenderPass{:FXAA2})
    # FXAA - perform anti-aliasing
    set_draw_buffers(stage.framebuffer)  # color buffer
    stage.robj[:RCPFrame] = rcpframe(size(stage.framebuffer))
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

function run_stage(screen, glscenes, stage::BlitToScreen)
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

function run_stage(screen, glscene, ::SortPlots)
    get_zindex(robj::RenderObject) = robj.zindex
    sort!(glscene.renderobjects; by = get_zindex)
    return
end



struct ClearStage <: GLRenderStage
    framebuffer::GLFramebuffer
end

on_resize(stage::ClearStage, w, h) = resize!(stage.framebuffer, w, h)
reconstruct(pass::ClearStage, screen, framebuffer, inputs, stage) = pass
construct(::Val{:SceneClear}, screen, framebuffer, inputs, parent) = ClearStage(framebuffer)

function run_stage(screen, glscene, stage::ClearStage)
    return clear_scene!(screen, glscene, stage.framebuffer)
end

function clear_scene!(screen, glscene, framebuffer)
    scene = glscene.scene

    # Always clear the depth buffer since each scene should have a fresh one
    set_draw_buffers(framebuffer, :depth)
    glClearDepth(1)
    glClear(GL_DEPTH_BUFFER_BIT)

    # Only clear color buffers if the scene is set to clear
    if scene.clear[]
        set_draw_buffers(framebuffer, :color)
        c = scene.backgroundcolor[]
        glClearColor(red(c), green(c), blue(c), alpha(c))
        glClear(GL_COLOR_BUFFER_BIT)
    end

    return
end



"""
    struct RenderPlots <: GLRenderStage

A render pipeline stage which renders plots. This includes filtering options to
distribute plots into, e.g. a pass for OIT.
"""
struct RenderPlots{Pre} <: GLRenderStage
    framebuffer::GLFramebuffer
    clear::Vector{Pair{Int, Vec4f}} # target index -> color

    ssao::FilterOptions
    transparency::FilterOptions
    fxaa::FilterOptions

    target::Symbol
    prerender::Pre
end

function construct(::Val{:Render}, screen, framebuffer, inputs, parent, target = :forward_render_objectid)
    # can't do FilterOptions(::FilterOptions) ???
    ssao = FilterOptions(get(parent.attributes, :ssao, 2))
    fxaa = FilterOptions(get(parent.attributes, :fxaa, 2))
    transparency = FilterOptions(get(parent.attributes, :transparency, 2))
    return RenderPlots(
        framebuffer, [3 => Vec4f(0), 4 => Vec4f(0)], ssao, transparency, fxaa,
        target, StandardPrerender()
    )
end

function construct(::Val{Symbol("SSAO Render")}, screen, framebuffer, inputs, parent)
    return construct(Val{:Render}(), screen, framebuffer, inputs, parent, :forward_render_objectid_geom)
end

function construct(::Val{Symbol("OIT Render")}, screen, framebuffer, inputs, parent)
    # HDR_color containing sums clears to 0
    # OIT_weight containing products clears to 1
    clear = [1 => Vec4f(0), 3 => Vec4f(1)]
    return RenderPlots(
        framebuffer, clear, FilterAny, FilterTrue, FilterAny,
        :forward_render_objectid_oit, OITPrerender()
    )
end

on_resize(stage::RenderPlots, w, h) = resize!(stage.framebuffer, w, h)


function run_stage(screen, glscene, stage::RenderPlots)
    # Somehow errors in here get ignored silently!?
    try
        require_context(screen.glscreen)
        GLAbstraction.bind(stage.framebuffer)

        # This is clearing specific to how we render plots, not scene related clearing
        wh = size(stage.framebuffer)
        for (idx, color) in stage.clear
            idx <= stage.framebuffer.counter || continue
            glDrawBuffer(stage.framebuffer.attachments[idx])
            glViewport(0, 0, wh[1], wh[2])
            glScissor(0, 0, wh[1], wh[2])
            glClearColor(color...)
            glClear(GL_COLOR_BUFFER_BIT)
        end

        ppu = screen.px_per_unit[]
        set_draw_buffers(stage.framebuffer)

        for elem in glscene.renderobjects
            elem.visible && haskey(elem.variants, stage.target) || continue
            elem[:px_per_unit] = ppu

            stage.prerender(elem[:overdraw]::UInt8)
            render(elem, elem.variants[stage.target])
        end
    catch e
        @error "Error while rendering!" exception = e
        rethrow(e)
    end
    return
end




function construct(::Val{:OIT}, screen, framebuffer, inputs, parent)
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
    return RenderPass{:OIT}(framebuffer, robj)
end

function run_stage(screen, glscene, stage::RenderPass{:OIT})
    # Blend transparent onto opaque
    set_draw_buffers(stage.framebuffer)
    GLAbstraction.render(stage.robj)
    return
end

function construct(::Val{:SSAO1}, screen, framebuffer, inputs, parent)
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
    robj = PostProcessRenderObject(screen, inputs, shader)

    return RenderPass{:SSAO1}(framebuffer, robj)
end

function construct(::Val{:SSAO2}, screen, framebuffer, inputs, parent)
    require_context(screen.glscreen)

    # blur occlusion and combine with color
    shader = LazyShader(
        screen.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("postprocessing/SSAO_blur.frag")
    )
    inputs[:inv_texel_size] = rcpframe(size(screen))
    inputs[:blur_range] = Int32(2)
    robj = PostProcessRenderObject(screen, inputs, shader)

    return RenderPass{:SSAO2}(framebuffer, robj)
end

function run_stage(screen, glscene, stage::RenderPass{:SSAO1})
    set_draw_buffers(stage.framebuffer)  # occlusion buffer

    data = stage.robj.uniforms
    scene = glscene.scene

    # update uniforms
    data[:projection] = Mat4f(scene.camera.projection[])
    data[:bias] = scene.ssao.bias[]
    data[:radius] = scene.ssao.radius[]
    data[:noise_scale] = Vec2f(0.25f0 .* size(stage.framebuffer))
    GLAbstraction.render(stage.robj)

    return
end

function run_stage(screen, glscene, stage::RenderPass{:SSAO2})
    # TODO: SSAO doesn't copy the full color buffer and writes to a buffer
    #       previously used for normals. Figure out a better solution than this:
    # glClearColor(0, 0, 0, 0)

    # SSAO - blur occlusion and apply to color
    set_draw_buffers(stage.framebuffer)  # color buffer

    data = stage.robj.uniforms
    scene = glscene.scene
    # update uniforms
    data[:blur_range] = scene.ssao.blur
    data[:inv_texel_size] = rcpframe(size(stage.framebuffer))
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

function run_stage(screen, glscenes, stage::MSAAResolve)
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