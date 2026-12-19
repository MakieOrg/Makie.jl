using PrecompileTools

macro compile(block)
    return quote
        let
            Makie.render_for_precompile(Screen, $(esc(block)))
            return nothing
        end
    end
end

# Exercise rendering without starting Electron during precompilation.
function Makie.render_for_precompile(::Type{<:Screen}, figlike)
    session = Session()
    app = App(() -> DOM.div(figlike))
    dom = Bonito.session_dom(session, app)
    show(IOBuffer(), dom)
    Makie.second_resolve(figlike, :wgl_renderobject)
    serialize_scene(session, Makie.get_scene(figlike))
    WGLMakie.poll_all_plots(Makie.get_scene(figlike))
    close(session)
    yield()
    return true
end

function Makie.cleanup_after_precompile(::Type{<:Screen})
    Bonito.cleanup_globals()
    Makie.cleanup_globals()
    return
end

"""
    WGLMakie.precompile_plot(figlike)
    WGLMakie.precompile_plot(f, figlike)

Serialize `figlike` the way displaying it does (without starting a browser), so that displaying
such plots gets compiled. Meant to be called inside a package's precompile workload, e.g. in a
package extension for WGLMakie:

```julia
using PrecompileTools, WGLMakie

@compile_workload begin
    WGLMakie.precompile_plot(my_plot_function(data))
end
```

With `f`, `f()` is called after the first serialization and the figure is serialized again
afterwards, to also compile the updates `f` causes, e.g. changing attributes. Picking needs the
browser, so hovers (e.g. for `DataInspector`) don't do anything.
"""
precompile_plot(figlike) = Makie.precompile_plot(WGLMakie, figlike)
precompile_plot(f, figlike) = Makie.precompile_plot(WGLMakie, f, figlike)

let
    @compile_workload begin
        WGLMakie.activate!()
        foreach(include, Makie.shared_precompile_paths(; interactive = true))
        # Cover binary messages and the first interaction/resize after display.
        let
            figlike = Makie.scatter(1:4; color = rand(4))
            session = Session()
            app = App(() -> DOM.div(figlike))
            dom = Bonito.session_dom(session, app)
            show(IOBuffer(), dom)
            data = WGLMakie.serialize_scene(session, Makie.get_scene(figlike))
            Bonito.serialize_binary(session, data)
            figlike.plot.color = rand(4)
            figlike.plot.markersize = 20.0f0
            Makie.xlims!(figlike.axis, 0, 5)
            resize!(Makie.get_scene(figlike), 850, 650)
            Makie.second_resolve(figlike, :wgl_renderobject)
            close(session)
            # Also cover scalar colors on a default-colored scatter.
            fig2 = Makie.scatter(rand(Point2f, 4))
            session2 = Session()
            WGLMakie.serialize_scene(session2, Makie.get_scene(fig2))
            fig2.plot.color = :red
            fig2.plot.markersize = 10.0f0
            Makie.xlims!(fig2.axis, 0, 5)
            Makie.second_resolve(fig2, :wgl_renderobject)
            close(session2)
        end
        # Loading Makie invalidates Bonito's serving methods; cache them again with a figure.
        Bonito.serve_workload(App(() -> DOM.div(Makie.scatter(1:4), Bonito.Slider(1:10))))
        # the canvas readback decodes a base64 png string (session2image)
        Bonito.Base64.base64decode(Bonito.Base64.base64encode(rand(UInt8, 256)))
        # Do not retain servers, figures or tasks in the package image.
        Bonito.cleanup_globals()
        Makie.cleanup_globals()
        nothing
    end
end

# Electron cannot run in a precompile workload; compile these entry points directly.
precompile(Base.display, (Bonito.HTTPServer.ElectronDisplay, Bonito.App))
precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:figure,), Tuple{Makie.FigureAxisPlot}}, typeof(Makie.colorbuffer), Screen, Makie.ImageStorageFormat})
precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:px_per_unit,), Tuple{Int64}}, typeof(Makie.colorbuffer), Makie.FigureAxisPlot})
# the resize/serialize task every real display runs once the browser reports
# the actual canvas size (the JS payload arrives as Vector{Any})
precompile(apply_real_size!, (Screen, Makie.Scene, Makie.TrackedTask, Observable{Union{Nothing, Dict{Symbol, Any}}}, Observable{Any}, Tuple{Int, Int}, Vector{Any}))
# the canvas readback that colorbuffer waits on
precompile(session2image, (Bonito.Session{Bonito.WebSocketConnection}, Makie.Scene))
# the 100Hz renderobject polling task every display starts
precompile(run_polling_loop, (Screen, Makie.Scene, Threads.Atomic{Bool}))
# post-init wiring + per-tick body: these only run once the browser finishes
# initializing, so the workload cannot reach them by execution
precompile(connect_post_init_events, (Screen, Makie.Scene))
precompile(scene_tick!, (Makie.Scene, Makie.Events, Makie.TickCallback, Makie.BudgetedTimer))
