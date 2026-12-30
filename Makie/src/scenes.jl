"""
    insert_scene!(screen, scene)

Adds a newly created scene to a backend screen. This is not expected to add
child scenes or plots.
"""
insert_scene!(screen, scene) = nothing

"""
    Scene TODO document this

## Constructors
$(SIGNATURES)

## Fields
$(FIELDS)
"""
mutable struct Scene <: AbstractScene
    "The parent of the Scene; if it is a top-level Scene, `parent == nothing`."
    parent::Union{Nothing, Scene}

    "[`Events`](@ref) associated with the Scene."
    events::Events

    "The current pixel area of the Scene."
    viewport::Observable{Rect2i}

    """
    Controls whether a scene clears its viewport to the background color.
    This will erase content from scenes that are behind this scene.
    """
    clear::Observable{Bool}

    """
    Affects the render order of the scene by controlling the position it occupies
    in `scene.parent.children`. A low z index (relative to sibling scenes) will
    move the scene to the back (start of parent.children) and a high z index
    will move it to the front (end of parent.children). Note that this only acts
    when the Scene is constructed.
    """
    const zindex::Int64

    "The `Camera` associated with the Scene."
    camera::Camera

    "The controls for the camera of the Scene."
    camera_controls::AbstractCamera

    "The [`Transformation`](@ref) of the Scene."
    transformation::Transformation

    "A transformation rescaling data to a Float32-save range."
    float32convert::Union{Nothing, Float32Convert}

    "The plots contained in the Scene."
    plots::Vector{Plot}

    """
    Contains the current set of plots, updating whenever a plot is added to or
    removed from this scene. Emptying the scene will empty the set in one go.
    """
    onplot::Observable{Set{Plot}}

    theme::Attributes

    """
    Vector of child scenes.

    Child scenes render on top of their parent in the order specified by this
    vector. Child scenes are added to a parent by calling `Scene(parent, ...)`.
    by `zindex` first and insertion order second. If a parent scene is set to
    `visible = false`, all child scenes will be hidden.
    """
    children::Vector{Scene}

    """
    The Screens which the Scene is displayed to.
    """
    current_screens::Vector{MakieScreen}

    """
    Controls how the scene renders in GLMakie.

    More specifically, this defines the steps taken when a scene is rendered.
    This includes clearing the rendered image within the scenes viewport, rendering
    plots and applying post-processing effects.

    The stages and connections in the render graph are considered constant after
    initialization. If you want to modify them, build a modified render graph
    outside the scene and create the scene (or modify the theme) with it.

    Some render stages within the graph also carry `attributes`. These can
    generally be changed at any time and will apply the next time a frame is
    rendered. This includes, for example, weights of order independent
    transparency (OIT) and screen space ambient occlusion (SSAO) settings.
    """
    const render_graph::RenderGraph

    # Attributes
    backgroundcolor::Observable{RGBAf}
    visible::Observable{Bool}
    # Owns the listeners `on(f, scene, obs)` and friends register; emptied by `empty!(scene)`
    lifetime::Observables.ObservableLifetime
    compute::ComputeGraph

    conversions::DimConversions
    isclosed::Bool
    # Can't type this, don't have the type yet
    data_inspector::Any

    """
    When `true`, this visible scene can block pointer input to overlapping
    sibling scenes, as used by modal dialogs.
    """
    captures_mouse::Bool

    """
    Wheel events for this scene. They reach the topmost and innermost scene under the
    mouse first and continue to the scenes below it until a listener consumes them.
    """
    const scroll::Observable{NTuple{2, Float64}}
    "The `MouseEventHandle`s of this scene, in the order in which they receive input."
    const mouse_handles::Vector{Any}

    "2D affine transform in figure pixels (with `0 0 1` as the last row), applied to this scene and its descendants on top of the parent's `frame_transform`."
    frame_transform::Observable{Mat3f}

    """
    Region this scene and its descendants are clipped to: `automatic` (the viewport),
    `nothing` (no clipping beyond the ancestors) or a shape in viewport-relative
    pixels (`Rect2`, `Circle`, `AnnularSector` or a polygon).
    """
    clip::Observable{Any}

    "Opacity of this scene and its descendants as a group."
    alpha::Observable{Float32}

    function Scene(
            parent::Union{Nothing, Scene},
            events::Events,
            viewport::Observable{Rect2i},
            clear::Observable{Bool},
            zindex::Int64,
            camera::Camera,
            camera_controls::AbstractCamera,
            transformation::Transformation,
            plots::Vector{AbstractPlot},
            theme::Attributes,
            children::Vector{Scene},
            current_screens::Vector{MakieScreen},
            render_graph::RenderGraph,
            backgroundcolor::Observable{RGBAf},
            visible::Observable{Bool},
            lights::Vector;
            lifetime = Observables.ObservableLifetime()
        )
        replace_computed_with_obs!(theme)
        scene = new(
            parent,
            events,
            viewport,
            clear,
            zindex,
            camera,
            camera_controls,
            transformation,
            nothing,
            plots,
            Observable(Set{Plot}()),
            theme,
            children,
            current_screens,
            render_graph,
            backgroundcolor,
            visible,
            lifetime,
            ComputeGraph(),
            DimConversions(),
            false,
            nothing,
            false,
            Observable((0.0, 0.0)),
            Any[],
            Observable(Mat3f(I)),
            Observable{Any}(automatic),
            Observable(1.0f0)
        )
        add_input!(scene.compute, :is3D, is3D(camera_controls))
        add_camera_computation!(scene.compute, scene)
        add_light_computation!(scene.compute, scene, lights)
        add_input!(scene.compute, :transform_func, transformation.transform_func)
        ComputePipeline.set_type!(scene.compute.transform_func, Any)
        add_input!(scene.compute, :cycle_counters, Dict{Symbol, Int}())
        on(scene, events.window_open) do open
            if !open
                scene.isclosed = true
            end
        end
        # Hiding a scene, or showing one that captures the mouse, can take the
        # pointer away from the handlers of an active gesture.
        on(scene, visible) do _
            mousegesture_active(events) && notify(events.mousegesture)
            return
        end

        owns_events = isnothing(parent) || parent.events !== events
        owns_events && route_events!(scene)

        # Only finalize the root scene!
        # Children can not go out of scope without their parent being finalized
        if isnothing(parent)
            finalizer(scene) do s
                @async try
                    free(s)
                catch e
                    @error "Error while freeing scene" exception = (e, catch_backtrace())
                end
            end
        else
            idx = length(parent.children)
            while idx > 0 && parent.children[idx].zindex > zindex
                idx -= 1
            end
            insert!(parent.children, idx + 1, scene)
        end

        # Backends can need the scene in the tree before inserting it.
        inserted = 0
        try
            for screen in scene.current_screens
                Base.invokelatest(insert_scene!, screen, scene)
                inserted += 1
            end
        finally
            if inserted < length(scene.current_screens)
                # Roll back only the screens that accepted the scene.
                resize!(scene.current_screens, inserted)
                delete!(scene)
            end
        end

        return scene
    end
end

function Base.setproperty!(x::Scene, f::Symbol, v)
    ty = fieldtype(Scene, f)
    if ty <: Observable
        # Yikes, Base calls convert which wraps the type as an Observable and
        # replaces the existing one instead of updating it.
        return getfield(x, f)[] = v
    else
        # do what Base does
        val = v isa ty ? v : convert(ty, v)
        return setfield!(x, f, val)
    end
end

function replace_computed_with_obs!(theme::Union{Dict, Attributes})
    for (key, val) in theme
        if val isa Computed
            theme[key] = ComputePipeline.get_observable!(val)
        end
    end
    return
end

isclosed(scene::Scene) = scene.isclosed

# `on(f, scene, obs)`, `onany`, `map!` and `map` with a scene or plot as owner register
# their listeners with its lifetime, released by `empty!(scene)` and `free(plot)`
Observables.lifetime(x::Union{Scene, Plot}) = x.lifetime
Observables.@lifetime_owner Scene
Observables.@lifetime_owner Plot

get_scene(scene::Scene) = scene
get_scene(plot::AbstractPlot) = parent_scene(plot)

_plural_s(x) = length(x) != 1 ? "s" : ""

function Base.show(io::IO, scene::Scene)
    return print(io, "Scene(", length(scene.children), " children, ", length(scene.plots), " plots)")
end
function Base.show(io::IO, ::MIME"text/plain", scene::Scene)
    println(io, "Scene ($(size(scene, 1))px, $(size(scene, 2))px):")
    print(io, "  $(length(scene.plots)) Plot$(_plural_s(scene.plots))")

    if length(scene.plots) > 0
        print(io, ":")
        for (i, plot) in enumerate(scene.plots)
            print(io, "\n")
            print(io, "    $(i == length(scene.plots) ? '└' : '├') ", plot)
        end
    end

    print(io, "\n  $(length(scene.children)) Child Scene$(_plural_s(scene.children))")

    return if length(scene.children) > 0
        print(io, ":")
        for (i, subscene) in enumerate(scene.children)
            print(io, "\n")
            print(io, "    $(i == length(scene.children) ? '└' : '├') Scene ($(size(subscene, 1))px, $(size(subscene, 2))px)")
        end
    end
end

function Scene(;
        viewport::Union{Observable{Rect2i}, Nothing} = nothing,
        events::Events = Events(),
        clear::Union{Automatic, Observable{Bool}, Bool} = automatic,
        zindex::Int64 = 0,
        transform_func = identity,
        camera::Union{Function, Camera, Nothing} = nothing,
        camera_controls::AbstractCamera = EmptyCamera(),
        transformation::Transformation = Transformation(transform_func),
        plots::Vector{AbstractPlot} = AbstractPlot[],
        children::Vector{Scene} = Scene[],
        current_screens::Vector{MakieScreen} = MakieScreen[],
        parent = nothing,
        visible = Observable(true),
        lights = automatic,
        theme = Theme(),
        lifetime = Observables.ObservableLifetime(),
        frame_transform = Mat3f(I),
        clip = automatic,
        alpha = 1.0f0,
        theme_kw...
    )

    m_theme = modified_default_theme!(Theme(), theme = theme, kwargs = theme_kw)

    bg = let
        # get from kwargs first in case backgroundcolor is given as an observable
        init = get(theme_kw, :backgroundcolor, m_theme[:backgroundcolor])
        map(to_color, convert(Observable{Any}, init), ignore_equal_values = true)
    end

    wasnothing = isnothing(viewport)
    scene_viewport = if wasnothing
        sz = if haskey(m_theme, :resolution)
            @warn "Found `resolution` in the theme when creating a `Scene`. The `resolution` keyword for `Scene`s and `Figure`s has been deprecated. Use `Figure(; size = ...` or `Scene(; size = ...)` instead, which better reflects that this is a unitless size and not a pixel resolution. The key could also come from `set_theme!` calls or related theming functions."
            to_value(m_theme.resolution)
        else
            to_value(m_theme.size)
        end
        Observable(Recti(0, 0, sz); ignore_equal_values = true)
    else
        viewport
    end

    cam = camera isa Camera ? camera : Camera(scene_viewport)
    _lights = lights isa Automatic ? AbstractLight[] : lights

    if lights isa Automatic
        haskey(m_theme, :lightposition) && @warn("`lightposition` is deprecated. Set `light_direction` instead.")

        if haskey(m_theme, :lights)
            copyto!(_lights, to_value(m_theme.lights))
        else
            haskey(m_theme, :light_direction) || error("Theme must contain `light_direction::Vec3f` or an explicit `lights::Vector`!")
            haskey(m_theme, :light_color) || error("Theme must contain `light_color::RGBf` or an explicit `lights::Vector`!")
            haskey(m_theme, :camera_relative_light) || @warn("Theme should contain `camera_relative_light::Bool`.")

            if haskey(m_theme, :ambient)
                push!(_lights, AmbientLight(to_value(m_theme[:ambient])))
            end

            push!(
                _lights, DirectionalLight(
                    to_value(m_theme[:light_color]),
                    to_value(m_theme[:light_direction]),
                    to_value(get(m_theme, :camera_relative_light, false))
                )
            )
        end
    end


    # if we have an opaque background, automatically set clear to true!
    if clear isa Automatic
        clear = Observable(ColorTypes.alpha(bg[]) == 1 ? true : false)
    else
        clear = convert(Observable{Bool}, clear)
    end

    render_graph = let
        x = to_value(m_theme[:render_graph])
        if x isa RenderGraph
            x
        else
            default_render_graph(;
                ssao = to_value(m_theme[:ssao]), oit = to_value(m_theme[:oit]),
                ssao_attributes = to_value(m_theme[:ssao_attributes]),
                oit_attributes = to_value(m_theme[:oit_attributes]),
            )
        end
    end

    scene = Scene(
        parent, events, scene_viewport, clear,
        zindex, cam, camera_controls,
        transformation, plots, m_theme,
        children, current_screens, render_graph, bg, visible, _lights;
        lifetime = lifetime
    )
    camera isa Function && camera(scene)

    connect_frame_attribute!(scene, scene.frame_transform, frame_transform)
    connect_frame_attribute!(scene, scene.clip, clip)
    connect_frame_attribute!(scene, scene.alpha, alpha)

    if wasnothing
        on(events.window_area, priority = typemax(Int)) do w_area
            if !any(x -> x ≈ 0.0, widths(w_area)) && scene_viewport[] != w_area
                scene_viewport[] = w_area
            end
            return Consume(false)
        end
    end

    # track ObserverFunctions that we are not tracking with on/map(f, scene, inputs...)
    # TODO: Do we need to track more?
    append!(scene.lifetime, bg.inputs)

    return scene
end

function Scene(
        parent::Scene;
        events = parent.events,
        viewport = nothing,
        clear = false,
        camera = nothing,
        visible = true,
        camera_controls = parent.camera_controls,
        transformation = Transformation(parent),
        kw...
    )

    if camera !== parent.camera
        camera_controls = EmptyCamera()
    end
    child_px_area = if viewport isa Observable
        viewport
    elseif viewport isa ComputePipeline.Computed
        ComputePipeline.get_observable!(viewport)
    else
        Observable(Rect2i(0, 0, 0, 0); ignore_equal_values = true)
    end
    lifetime = Observables.ObservableLifetime()
    _visible = Observable(true)
    if visible isa Union{Computed, Observable}
        on(lifetime, visible; update = true) do v
            _visible[] = v
        end
    elseif visible isa Bool
        _visible[] = visible
    else
        error("Unsupported type visible: $(typeof(visible))")
    end
    child = Scene(;
        events = events,
        viewport = child_px_area,
        clear = convert(Observable{Bool}, clear),
        camera = camera,
        visible = _visible,
        camera_controls = camera_controls,
        parent = parent,
        transformation = transformation,
        current_screens = copy(parent.current_screens),
        theme = theme(parent),
        lifetime = lifetime,
        kw...
    )
    if isnothing(viewport)
        map!(identity, child, child_px_area, parent.viewport)
    elseif viewport isa Rect2
        child_px_area[] = Rect2i(viewport)
    elseif !(viewport isa Union{Observable, ComputePipeline.Computed})
        error("viewport must be an Observable{Rect2}, Computed or Rect2 but is $(typeof(viewport)).")
    end
    return child
end

# legacy constructor
function Scene(parent::Scene, area; kw...)
    return Scene(parent; viewport = area, kw...)
end

# Base overloads for Scene
Base.parent(scene::Scene) = scene.parent
isroot(scene::Scene) = parent(scene) === nothing
rootparent(x) = rootparent(parent(x))
rootparent(x::Scene) = x

function root(scene::Scene)
    while !isroot(scene)
        scene = parent(scene)
    end
    return scene
end
parent_or_self(scene::Scene) = isroot(scene) ? scene : parent(scene)

"""
    scene_visible(scene::Scene)

Effective visibility of `scene`: `true` only if `scene` and all of its ancestors
are visible. Unlike `scene.visible[]`, this cascades down the scene tree, so a
scene nested under an invisible ancestor counts as hidden even when its own
`visible[]` is `true`.
"""
function scene_visible(scene::Scene)
    while true
        scene.visible[] || return false
        isroot(scene) && return true
        scene = parent(scene)
    end
    return
end

"""
    effective_clip(scene::Scene)::Rect2i

Intersection of `scene`'s own viewport with every ancestor's viewport. For scenes
with a `clip` other than `automatic` or a `frame_transform`, the bounding box of
the transformed clip region takes the place of the viewport.
Backends use this as the scissor rectangle, so a scene is rendered only within
the bounds shared by itself and all of its parents. Including the scene's own
viewport keeps the scissor a subset of it (some drivers require `scissor ⊆
viewport`), while intersecting the ancestors is what clips content that has
scrolled or been positioned outside an enclosing region (e.g. a `ScrollArea`).

For the root scene this is just its own viewport, so the scissor matches the
window.
"""
function effective_clip(scene::Scene)
    rect = clip_bounds_in_figure_px(scene)
    s = scene
    while !isroot(s)
        s = parent(s)
        rect = intersect(rect, clip_bounds_in_figure_px(s))
    end
    # For disjoint rects `intersect` returns the empty-`Rect` sentinel: origin
    # `typemax(Int64)`, negative widths. Those widths turn `glScissor` into
    # `GL_INVALID_VALUE` (and Cairo's clip into a no-op), and the origin
    # overflows the `round(Int, px_per_unit * origin)` the backends do — which
    # happens for real on the first frame of a window that hasn't been resized
    # yet, where the layout still produces negative-width viewports. Return an
    # empty rect at the window origin instead: an empty scissor draws nothing
    # wherever it sits, and the coordinates stay in range.
    w = widths(rect)
    if w[1] < 0 || w[2] < 0
        return Rect2i(minimum(viewport(root(scene))[]), Vec2i(0, 0))
    end
    return rect
end

GeometryBasics.widths(scene::Scene) = widths(to_value(viewport(scene)))

Base.size(scene::Scene) = Tuple(widths(scene))
Base.size(x::Scene, i) = size(x)[i]

function Base.resize!(scene::Scene, xy::Tuple{Number, Number})
    return resize!(scene, Recti(0, 0, xy))
end
Base.resize!(scene::Scene, x::Number, y::Number) = resize!(scene, (x, y))
function Base.resize!(scene::Scene, rect::Rect2)
    viewport(scene)[] = rect
    return if isroot(scene)
        for screen in scene.current_screens
            resize!(screen, widths(rect)...)
        end
    end
end

# Just indexing into a scene gets you plot 1, plot 2 etc
Base.iterate(scene::Scene, idx = 1) = idx <= length(scene) ? (scene[idx], idx + 1) : nothing
Base.length(scene::Scene) = length(scene.plots)
Base.lastindex(scene::Scene) = length(scene.plots)
getindex(scene::Scene, idx::Integer) = scene.plots[idx]
struct OldAxis end

zero_origin(area) = Recti(0, 0, widths(area))

function child(scene::Scene; camera, attributes...)
    return Scene(scene; camera = camera, attributes...)
end

"""
Creates a subscene with a pixel camera
"""
function cam2d(scene::Scene)
    return child(scene, clear = false, camera = cam2d!)
end

function campixel(scene::Scene)
    return child(scene, clear = false, camera = campixel!)
end

function camrelative(scene::Scene)
    return child(scene, clear = false, camera = cam_relative!)
end

function getindex(scene::Scene, ::Type{OldAxis})
    for plot in scene
        isaxis(plot) && return plot
    end
    return nothing
end

function free(scene::Scene)
    # Errors should be handled at a lower level because otherwise
    # some of the cleanup will be incomplete.
    empty!(scene; reset_theme = false)
    for field in [:backgroundcolor, :viewport, :visible, :frame_transform, :clip, :alpha]
        Observables.clear(getfield(scene, field))
    end
    for screen in copy(scene.current_screens)
        delete!(screen, scene)
    end
    empty!(scene.current_screens)
    scene.parent = nothing
    return
end

function Base.delete!(scene::Scene)
    empty!(scene)
    # empty! only removes child scenes from screens, the scene itself must go as well
    for screen in reverse(scene.current_screens)
        delete!(screen, scene)
    end
    empty!(scene.current_screens)
    return
end

# TODO: Shouldn't empty just remove content from the given scene, rather than
# resetting everything and removing the scene from its parent?
function Base.empty!(scene::Scene; reset_theme = true)
    foreach(delete!, reverse(scene.children))

    empty!(scene.onplot[])
    notify(scene.onplot)

    # clear plots of this scene, newest first so that removing their compute
    # edges from the scene graph finds them at the end of the dependents
    for plot in reverse(scene.plots)
        delete!(scene, plot)
    end

    # remove this scene from parent
    if !isnothing(scene.parent)
        filter!(x -> x !== scene, scene.parent.children)
    end

    empty!(scene.children)
    empty!(scene.plots)
    empty!(scene.theme)

    # conditional, since in free we don't want this!
    if reset_theme
        merge_theme!(scene.theme, CURRENT_DEFAULT_THEME)
    end

    disconnect!(scene.camera)
    scene.camera_controls = EmptyCamera()

    disconnect!(scene.transformation)
    for fieldname in (:rotation, :translation, :scale, :transform_func, :model)
        Observables.clear(getfield(scene.transformation, fieldname))
    end
    empty!(scene.lifetime)
    empty!(scene.mouse_handles)

    return nothing
end

function Base.push!(plot::Plot, subplot)
    validate_attribute_keys(subplot)
    subplot.parent = plot
    return push!(plot.plots, subplot)
end

function Base.push!(scene::Scene, @nospecialize(plot::Plot))
    validate_attribute_keys(plot)
    push!(scene.plots, plot)
    for screen in scene.current_screens
        Base.invokelatest(insert!, screen, scene, plot)
    end
    return
end

# Note: can be called from scene finalizer - @debug may cause segfaults when active
function Base.delete!(screen::MakieScreen, ::Scene, ::AbstractPlot)
    return @debug "Deleting plots not implemented for backend: $(typeof(screen))"
end

# Note: can be called from scene finalizer - @debug may cause segfaults when active
function Base.delete!(screen::MakieScreen, ::Scene)
    # This may not be necessary for every backed
    return @debug "Deleting scenes not implemented for backend: $(typeof(screen))"
end

# Note: can be called from scene finalizer
function free(plot::AbstractPlot)
    close(plot.lifetime)
    foreach(free, plot.plots)
    empty!(plot.attributes)
    # empty!(plot.plots)
    free(plot.transformation)
    return
end

function disconnect!(plot::AbstractPlot)
    foreach(disconnect!, Iterators.reverse(plot.plots))
    ComputePipeline.disconnect!(plot.attributes)
    return
end

# Note: can be called from scene finalizer
function Base.delete!(scene::Scene, plot::AbstractPlot)
    filter!(x -> x !== plot, scene.plots)

    if plot in scene.onplot[] # don't retrigger if `empty!` cleared the set
        delete!(scene.onplot[], plot)
        notify(scene.onplot)
    end

    # Disconnect the ComputeGraphs of the plot and all of its children (recursive)
    # from any other ComputeGraph so that they can be garbage collected. The other
    # ComputeGraphs could just be this scene (e.g. camera matrices) but could also
    # include other plots, scenes, blocks, or any other ComputeGraph.
    # (Not disconnecting children may lead to them not being GC-able.)
    disconnect!(plot)

    # TODO, if we want to delete a subplot of a plot,
    # It won't be in scene.plots directly, but will still be deleted
    # by delete!(screen, scene, plot)
    # Should we check here if the plot is in the scene as a subplot?
    # on the other hand, delete!(Dict(:a=>1), :b) also doesn't error...

    # if length(scene.plots) == len
    #     error("$(typeof(plot)) not in scene!")
    # end
    for screen in scene.current_screens
        delete!(screen, scene, plot)
    end
    return free(plot)
end

#=
supports_move_to(::MakieScreen) = false

function supports_move_to(plot::Plot)
    scene = get_scene(plot)
    return all(scene.current_screens) do screen
        return supports_move_to(screen)
    end
end

function move_to!(screen::MakieScreen, plot::Plot, scene::Scene)
    # TODO, move without deleting!
    # Will be easier with Observable refactor
    delete!(screen, scene, plot)
    insert!(screen, scene, plot)
    return
end

function move_to!(plot::Plot, scene::Scene)
    if plot.parent === scene
        return
    end

    # TODO: This requires surgery, disconnecting the plot from the old scene
    # compute graph and connecting it to the new scene compute graph.
    # disoconnect!() + register_computation!() is not enough

    if is_space_compatible(plot, scene)
        connect!(transformation(scene), transformation(plot))
    end
    for screen in root(scene).current_screens
        if supports_move_to(screen)
            move_to!(screen, plot, scene)
        end
    end
    current_parent = parent_scene(plot)
    filter!(x -> x !== plot, current_parent.plots)
    push!(scene.plots, plot)
    plot.parent = scene
    return
end
=#

events(x) = events(get_scene(x))
events(scene::Scene) = scene.events
events(scene::SceneLike) = events(scene.parent)

camera(x) = camera(get_scene(x))
camera(scene::Scene) = scene.camera
camera(scene::SceneLike) = camera(scene.parent)

cameracontrols(x) = cameracontrols(get_scene(x))
cameracontrols(scene::Scene) = scene.camera_controls
cameracontrols(scene::SceneLike) = cameracontrols(scene.parent)

function cameracontrols!(scene::Scene, cam)
    scene.camera_controls = cam
    scene.compute.is3D = is3D(cam)
    return cam
end
cameracontrols!(scene::SceneLike, cam) = cameracontrols!(parent(scene), cam)
cameracontrols!(x, cam) = cameracontrols!(get_scene(x), cam)

viewport(x) = viewport(get_scene(x))
"""
    viewport(scene::Scene)

Gets the viewport of the scene in device independent units as an `Observable{Rect2{Int}}`.
"""
viewport(scene::Scene) = scene.viewport
viewport(scene::SceneLike) = viewport(scene.parent)

plots(x) = plots(get_scene(x))
plots(scene::SceneLike) = scene.plots

"""
Fetches all plots sharing the same camera
"""
plots_from_camera(scene::Scene) = plots_from_camera(scene, scene.camera)
function plots_from_camera(scene::Scene, camera::Camera, list = AbstractPlot[])
    append!(list, scene.plots)
    for child in scene.children
        child.camera == camera && plots_from_camera(child, camera, list)
    end
    return list
end


function insertplots!(@nospecialize(screen::AbstractDisplay), scene::Scene)
    for elem in scene.plots
        insert!(screen, scene, elem)
    end
    return foreach(child -> insertplots!(screen, child), scene.children)
end

update_cam!(x, bb::AbstractCamera, rect) = update_cam!(get_scene(x), bb, rect)
update_cam!(scene::Scene, bb::AbstractCamera, rect) = nothing

not_in_data_space(p) = !is_data_space(p)

function center!(scene::Scene, padding = 0.01, exclude = not_in_data_space)
    bb = boundingbox(scene, exclude)
    w = widths(bb)
    # An empty scene (or one whose data hasn't laid out yet) has an undefined
    # bounding box - boundingbox falls back to a zero-width / Inf-width Rect.
    # Re-centering off that produces an Inf near/far plane and crashes
    # perspectiveprojection. Skip silently; once the scene has data a later
    # camera/limit update will recenter properly.
    (any(!isfinite, w) || any(!isfinite, minimum(bb)) || iszero(w)) && return scene
    pad = w .* padding
    bb = Rect3d(minimum(bb) .- pad, w .+ 2pad)
    update_cam!(scene, bb)
    return scene
end

parent_scene(x) = parent_scene(get_scene(x))
parent_scene(x::Plot) = parent_scene(parent(x))::Scene
parent_scene(x::Block) = parent_scene(x.blockscene)::Scene
parent_scene(x::Scene) = x
parent_scene(::Nothing) = nothing

Base.isopen(x::SceneLike) = events(x).window_open[]

function is2d(scene::SceneLike)
    lims = boundingbox(scene)
    lims === nothing && return nothing
    return is2d(lims)
end
is2d(lims::Rect2) = true
is2d(lims::Rect3) = widths(lims)[3] == 0.0

#####
##### Figure type
#####

"""
    GUIState

Stores the configuration and state of GUI elements for a Figure.
Created during Figure construction with normalized options from figure attributes and theme.

## Fields
Options (nothing = disabled, Dict = enabled with options):
- `hovermenu_options::Union{Nothing, Dict{Symbol,Any}}`: Options for the hover menu bar
- `legend_options::Union{Nothing, Dict{Symbol,Any}}`: Options for the legend overlay
- `colorbar_options::Union{Nothing, Dict{Symbol,Any}}`: Options for the colorbar overlay

Created elements (nothing until added):
- `hovermenu::Union{Nothing, Any}`: Reference to the hover menu elements if created
- `legend::Union{Nothing, Block}`: Reference to the legend if created
- `colorbar::Union{Nothing, Block}`: Reference to the colorbar if created
- `legend_listener::Union{Nothing, ObserverFunction}`: Waits for the first labeled plot
  when the axis had none as the GUI was added
"""
mutable struct GUIState
    # Options (nothing = disabled)
    hovermenu_options::Union{Nothing, Dict{Symbol, Any}}
    legend_options::Union{Nothing, Dict{Symbol, Any}}
    colorbar_options::Union{Nothing, Dict{Symbol, Any}}
    # Created elements
    hovermenu::Union{Nothing, Any}
    legend::Union{Nothing, Block}
    colorbar::Union{Nothing, Block}
    legend_listener::Union{Nothing, ObserverFunction}
end

function GUIState(; hovermenu_options = nothing, legend_options = nothing, colorbar_options = nothing)
    return GUIState(hovermenu_options, legend_options, colorbar_options, nothing, nothing, nothing, nothing)
end

struct Figure
    scene::Scene
    layout::GridLayoutBase.GridLayout
    content::Vector
    attributes::Attributes
    current_axis::Ref{Any}
    gui_state::GUIState
end

struct FigureAxisPlot
    figure::Figure
    axis
    plot::AbstractPlot
end

struct FigureBlock
    figure::Figure
    block::Block
end

const FigureAxis = FigureBlock
function Base.getproperty(fb::FigureBlock, name::Symbol)
    if name === :axis
        return getfield(fb, :block)
    else
        return getfield(fb, name)
    end
end

const FigureLike = Union{Scene, Figure, FigureAxisPlot, FigureBlock}

"""
    is_atomic_plot(plot::Plot)

Defines what Makie considers an atomic plot, used in `collect_atomic_plots`.
Backends may have a different definition of what is considered an atomic plot,
but instead of overloading this function, they should create their own definition and pass it to `collect_atomic_plots`
"""
is_atomic_plot(plot::Plot) = isempty(plot.plots)

"""
    collect_atomic_plots(scene::Scene, plots = AbstractPlot[]; is_atomic_plot = is_atomic_plot)
    collect_atomic_plots(x::Plot, plots = AbstractPlot[]; is_atomic_plot = is_atomic_plot)

Collects all plots in the provided `<: ScenePlot` and returns a vector of all plots
which satisfy `is_atomic_plot`, which defaults to Makie's definition of `Makie.is_atomic_plot`.
"""
function collect_atomic_plots(xplot::Plot, plots = AbstractPlot[]; is_atomic_plot = is_atomic_plot)
    if is_atomic_plot(xplot)
        # Atomic plot!
        push!(plots, xplot)
    else
        for elem in xplot.plots
            collect_atomic_plots(elem, plots; is_atomic_plot = is_atomic_plot)
        end
    end
    return plots
end

function collect_atomic_plots(array, plots = AbstractPlot[]; is_atomic_plot = is_atomic_plot)
    for elem in array
        collect_atomic_plots(elem, plots; is_atomic_plot = is_atomic_plot)
    end
    return plots
end

function collect_atomic_plots(scene::Scene, plots = AbstractPlot[]; is_atomic_plot = is_atomic_plot)
    collect_atomic_plots(scene.plots, plots; is_atomic_plot = is_atomic_plot)
    collect_atomic_plots(scene.children, plots; is_atomic_plot = is_atomic_plot)
    return plots
end

"""
    collect_scenes(scene)

Collects `scene` and all its child scenes in a Vector following back to front
order.
"""
function collect_scenes(scene; skip_invisible = false)
    return collect_scenes!(push!, Scene[], scene; skip_invisible)
end

"""
    collect_scenes!([push_callback = push!], buffer, scene)

Successively calls `push_callback(buffer, s::Scene)` to add `scene` and all
its child scenes to `buffer` in back to front order.
"""
function collect_scenes!(buffer, scene; skip_invisible = false)
    return collect_scenes!(push!, buffer, scene; skip_invisible)
end

function collect_scenes!(push_scene_cb!, buffer, scene; skip_invisible = false)
    # collect scenes in back to front order
    skip_invisible && !scene.visible[] && return buffer
    push_scene_cb!(buffer, scene)
    for child in scene.children
        collect_scenes!(push_scene_cb!, buffer, child; skip_invisible)
    end
    return buffer
end

"""
    find_previous_scene(scene)

Returns the scene that should render immediately before `scene` assuming depth
first ordering.
"""
function find_previous_scene(scene::Scene)
    _parent = parent(scene)
    idx = findfirst(x -> x === scene, _parent.children)
    if idx === 1
        # No sibling that render after the parent and before this scene, so
        # the parent scene is immediately behind this
        return _parent
    else
        # There exists a sibling that renders before `scene` and after
        # `scene.parent`. We need to find the last scene that renders in the
        # sibling tree, i.e.:
        previous = _parent.children[idx - 1]
        while !isempty(previous.children)
            previous = last(previous.children)
        end
        return previous
    end
end
