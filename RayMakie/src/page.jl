# A figure as part of a web page, drawn by this backend on the page's own GPU (WebGPU).
# What is here needs no web framework; the methods that render into a Bonito page are
# in the extension for Bonito (ext/RayMakieBonitoExt.jl).

"""
    WithConfig(fig::Makie.FigureLike; screen_config...)

`fig` as part of a Bonito app or of a notebook's output, rendered by RayMakie in the
page that shows it: on a WebGPU device of that page, which all figures of the page
share ([`page_device`](@ref)). Plots of 3D scenes are ray traced, the others are
rasterized, as in a window.

`screen_config` are settings of [`ScreenConfig`](@ref) for this figure. Without any, the
figure is a viewport that adds a sample per frame for as long as nothing moves
(`samples = 1`, `accumulate = true`), traced in software (`hw_accel = false`: WebGPU
has no ray tracing hardware to offer).

```julia
App() do
    fig = Figure()
    mesh!(LScene(fig[1, 1]), Sphere(Point3f(0), 1f0))
    DOM.div(RayMakie.WithConfig(fig; max_depth = 8))
end
```

(The same name and use as `WGLMakie.WithConfig`. It is an object of its own because
`WGLMakie` renders a bare figure in a Bonito page, whichever backend is active.)
"""
struct WithConfig
    fig::Makie.FigureLike
    config::Dict{Symbol, Any}
end
WithConfig(fig::Makie.FigureLike; screen_config...) = WithConfig(fig, Dict{Symbol, Any}(screen_config))

"""
    page_device(session; memory = 576 * 2^20, max_heap_size = 128 * 2^20, portable_compute = true,
                options...) -> device

The WebGPU device of the page of `session` (a `Bonito.Session`), which the figures of
that page render on: opened the first time it is asked for, with these settings (those
of `Mantle.webgpudevice`), and retired when the page is closed. An app that wants other
settings asks for the device itself, before its figures do.

`portable_compute` keeps to the compute limits every WebGPU device has, so that the
kernels a figure needs do not depend on the GPU of whoever opens the page.
"""
function page_device end

"""
    PageFigure

A figure that a page shows through [`WithConfig`](@ref), as its session knows it: the
`scene`, and the `screen` that renders it once the page has the figure's element and
its device (`nothing` until then). If that could not be set up, `failure` says why.
"""
mutable struct PageFigure
    const scene::Makie.Scene
    screen::Union{Nothing, Screen}
    failure::Union{Nothing, Exception}
end
PageFigure(scene::Makie.Scene) = PageFigure(scene, nothing, nothing)

"""
    page_figures(session) -> Vector{PageFigure}

The figures that the page of `session` (a `Bonito.Session`) shows through
[`WithConfig`](@ref) at the moment, those of its sub-sessions included: for whatever
has to wait for them or to act on them from outside, a test or a tool that operates
an app.
"""
function page_figures end
