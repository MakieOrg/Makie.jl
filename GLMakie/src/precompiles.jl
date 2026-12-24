using PrecompileTools

macro compile(block)
    return quote
        let
            figlike = $(esc(block))
            Makie.colorbuffer(figlike; px_per_unit = 1)
            Makie.second_resolve(figlike, :gl_renderobject)
            return nothing
        end
    end
end

function is_context_unavailable(err)
    return err isa GLFW.GLFWError && err.code in (
        GLFW.NOT_INITIALIZED, GLFW.API_UNAVAILABLE, GLFW.VERSION_UNAVAILABLE,
        GLFW.PLATFORM_ERROR, GLFW.FORMAT_UNAVAILABLE,
    )
end

function precompile_screen()
    try
        return singleton_screen(false)
    catch err
        is_context_unavailable(err) || rethrow()
        @info "Skipping GLMakie's OpenGL precompile workload because no usable context is available." exception = err
        return nothing
    end
end

let
    @setup_workload begin
        x = rand(5)
        @compile_workload begin
            # NULL can render with EGL or OSMesa. Only skip the workload when
            # context creation actually fails, so imports also work without drivers.
            screen = precompile_screen()
            if !isnothing(screen)
                GLMakie.activate!(visible = false)
                close(screen)
                destroy!(screen)

                foreach(include, Makie.shared_precompile_paths(; interactive = true))
                # Cover screen reuse through the same path as a second colorbuffer call.
                fig = scatter(x)
                Makie.colorbuffer(fig; px_per_unit = 1)
                Makie.colorbuffer(fig; px_per_unit = 1)
                display(plot(x); visible = false)

                screen = Screen(Scene(); visible = false)
                refresh_func = refreshwindowcb(screen)
                refresh_func(to_native(screen))
                close(screen)
                screen = empty_screen(false)
                close(screen)
                destroy!(screen)
                screen = empty_screen(false, false, nothing)
                destroy!(screen)
                config = Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}())
                screen = Screen(Scene(), config, nothing, MIME"image/png"(); visible = false, start_renderloop = false)
                close(screen)


                config = Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}())
                screen = Screen(Scene(), config; visible = false, start_renderloop = false)
                close(screen)

                closeall(; empty_shader = false)
                @assert isempty(SCREEN_REUSE_POOL)
                @assert isempty(ALL_SCREENS)
                @assert isempty(SINGLETON_SCREEN)
            end
            # Cleanup globals to avoid serializing stale state (fonts, figures, tasks)
            # Note: __init__ doesn't run during precompilation, so we must always clean up here
            Makie.cleanup_globals()
        end
    end
    nothing
end

precompile(Screen, (Scene, ScreenConfig))
precompile(FramebufferManager, (NTuple{2, Int},))
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{Float32}))
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{RGBAf}))
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{RGBf}))
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{RGBA{N0f8}}))
precompile(
    glTexImage,
    (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{GLAbstraction.DepthStencil_24_8})
)
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{Vec{2, GLuint}}))
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{RGBA{Float16}}))
precompile(glTexImage, (GLenum, Int, GLenum, Int, Int, Int, GLenum, GLenum, Ptr{N0f8}))
precompile(setindex!, (GLMakie.GLAbstraction.Texture{Float16, 2}, Matrix{Float32}, Rect2{Int32}))
precompile(getindex, (Makie.Text{Tuple{Vector{Point{2, Float32}}}}, Symbol))
precompile(getproperty, (Makie.Text{Tuple{Vector{Point{2, Float32}}}}, Symbol))
precompile(plot!, (Makie.Text{Tuple{Vector{Point{2, Float32}}}},))
precompile(Base.getindex, (Attributes, Symbol))
