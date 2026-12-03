"""
    render_frame(screen[; resize_buffer = true])

Renders a single frame of a `screen`
"""
function render_frame(screen::Screen; resize_buffers = true)
    if isempty(screen.framebuffer_manager) || isnothing(screen.scene) || !isopen(screen)
        return
    end

    nw = to_native(screen)
    gl_switch_context!(nw)
    GLAbstraction.require_context(nw)

    # Resize framebuffer to window size
    if resize_buffers
        ppu = screen.px_per_unit[]
        new_size = round.(Int, ppu .* size(screen.scene))
        resize!(screen.framebuffer_manager, new_size...)
        resize!(screen.render_context, new_size...)
    end

    render_frame(screen, screen.render_context.scenes, screen.render_context.render_pipeline)

    GLAbstraction.require_context(to_native(screen))

    return
end

# TODO: extend this to any kind of buffer
# TODO: figure out how to use this with SceneProxy. I.e. how to get capture an
# outout when executing a scene render pipeline
# See colorbuffer implementation
"""
    stage_output(screen, identifier[, buffername = :color; format = JuliaNative])

Records the output of a stage to an image an returns it.

If `identifier` is an `Integer`, the image will be captured immediately after
the stage with that index finished rendering.
If `identifier` is a `Tuple` of two integers it will be interpreted as a scene
and a stage index. The image will be captured within the addressed scene after
the addressed scene render stage finishes.
"""
function stage_output(
        screen::Screen, identifier, buffername = :color;
        format::Makie.ImageStorageFormat = Makie.JuliaNative
    )
    if !isopen(screen)
        error("Screen not open!")
    end
    gl_switch_context!(screen.glscreen)
    framebuffer = if identifier isa Integer
        global_pipeline = screen.render_context.render_pipeline
        global_pipeline.framebuffers[identifier]
    else
        glscene = screen.render_context.scenes[identifier[1]]
        glscene.render_pipeline.framebuffers[identifier[2]]
    end
    ctex = get_buffer(framebuffer, buffername)
    pollevents(screen, Makie.BackendTick)
    poll_updates(screen)

    img = _stage_output(screen, identifier, ctex)

    if screen.config.visible
        GLFW.SwapBuffers(to_native(screen))
    else
        glFinish()
    end

    if format == Makie.GLNative
        return img
    elseif format == Makie.JuliaNative
        return PermutedDimsArray(view(img, :, size(img, 2):-1:1), (2, 1))
    end
end

function _stage_output(
        screen::Screen, stage_index, ctex::Texture{<:Union{RGBA{N0f8}, VecTypes{4, UInt8}}, 2},
    )

    global_pipeline = screen.render_context.render_pipeline

    if size(ctex) != size(screen.framecache)
        screen.framecache = Matrix{RGB{N0f8}}(undef, size(ctex))
    end

    function capture(index)
        index == stage_index || return
        glFinish()
        fast_color_data!(screen.framecache, ctex)
        return
    end
    render_frame(screen, screen.render_context.scenes, global_pipeline, capture)

    return screen.framecache
end


function _stage_output(screen::Screen, stage_index, ctex::Texture{T, 2}) where {T}
    global_pipeline = screen.render_context.render_pipeline
    output = Matrix{T}(undef, size(ctex))

    function capture(index)
        if index == stage_index
            glFinish()
            GLAbstraction.bind(ctex)
            glPixelStorei(GL_PACK_ALIGNMENT, 1)
            glGetTexImage(ctex.texturetype, 0, ctex.format, ctex.pixeltype, output)
            GLAbstraction.bind(ctex, 0)
        end
        return
    end

    render_frame(screen, screen.render_context.scenes, global_pipeline, capture)

    return output
end
