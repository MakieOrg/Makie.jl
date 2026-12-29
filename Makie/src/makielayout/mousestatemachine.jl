module MouseEventTypes
    @enum MouseEventType begin
        out
        enter
        over

        leftdown
        rightdown
        middledown

        leftup
        rightup
        middleup

        leftdragstart
        rightdragstart
        middledragstart

        leftdrag
        rightdrag
        middledrag

        leftdragstop
        rightdragstop
        middledragstop

        leftclick
        rightclick
        middleclick

        leftdoubleclick
        rightdoubleclick
        middledoubleclick

        downoutside

        cancel
    end
    export MouseEventType
end

using .MouseEventTypes

"""
    MouseEvent

Describes a mouse state change.
Fields:
- `type`: MouseEventType
- `t`: Time of the event
- `data`: Mouse position in data coordinates of the scene
- `px`: Mouse position in pixels, relative to the scene
- `prev_t`: Time of previous event
- `prev_data`: Previous mouse position in data coordinates of the scene
- `prev_px`: Previous mouse position in pixels, relative to the scene
"""
struct MouseEvent
    type::MouseEventType
    t::Float64
    data::Point2d
    px::Point2f
    prev_t::Float64
    prev_data::Point2d
    prev_px::Point2f
end

is_cancel(event) = false
is_cancel(event::MouseEvent) = event.type === MouseEventTypes.cancel

"""
    MouseEventHandle

Returned by [`addmouseevents!`](@ref). `obs` is set to each [`MouseEvent`](@ref)
of the target, which is `scene`, or the part of it inside `area`.

The handle follows the pointer's [`MouseGesture`](@ref) through three states:

- idle: `gesture` is `nothing`. While no gesture is active, the handle reports
  `enter`, `over` and `out`.
- pressed: the gesture started over the target, and the handle holds it.
- dragging: the gesture became a drag, and the handle reported its start.

Releasing the gesture's button ends a press with a click and a drag with a
drag stop, followed by `up` or `out`. The handle reports `cancel` instead when
its scene stops receiving events or when the release does not reach it.
A release over the target also reports `up` if the press started elsewhere.
"""
mutable struct MouseEventHandle
    const scene::Scene
    # The target's bounding box in the pixel coordinates of `scene` (see
    # `pixel_offset`), or `nothing` if the target is all of `scene`
    area::Union{Nothing, Rect2f}
    # If there are any, the pointer also has to be over one of these plots
    const plots::Vector{AbstractPlot}
    const obs::Observable{MouseEvent}
    const observerfuncs::Vector{Observables.ObserverFunction}
    gesture::Union{Nothing, MouseGesture}
    dragging::Bool
    # Whether the pointer was over the target the last time the handle checked
    inside::Bool
    # Time and button of the last click that a second click turns into a double click
    last_click::Tuple{Float64, Mouse.Button}
    # Time, data position and pixel position of the pointer when the handle last ran
    previous::Tuple{Float64, Point2d, Point2f}
end

function MouseEventHandle(scene::Scene, area::Union{Nothing, Rect2f}, plots; priority)
    idle = MouseEvent(MouseEventTypes.out, 0.0, Point2d(0), Point2f(0), 0.0, Point2d(0), Point2f(0))
    handle = MouseEventHandle(
        scene, area, collect(AbstractPlot, plots), Observable(idle), Observables.ObserverFunction[],
        nothing, false, false, (-Inf, Mouse.none), (0.0, Point2d(0), Point2f(0))
    )
    handle.previous = pointer_sample(handle)
    e = events(scene)
    # The handle takes its turn among the other listeners of the mouse events,
    # in the order given by `priority`.
    push!(
        handle.observerfuncs,
        on(_ -> pointer_moved!(handle), scene, e.mouseposition; priority),
        on(event -> button_changed!(handle, event), scene, e.mousebutton; priority),
        on(_ -> (holds_gesture!(handle); nothing), scene, e.mousegesture),
    )
    return handle
end

"""
    clear!(handle::MouseEventHandle)

Cut observable connections to the scene and remove any listeners to the mouse events.
"""
function clear!(handle::MouseEventHandle)
    foreach(Observables.off, handle.observerfuncs)
    empty!(handle.observerfuncs)
    empty!(handle.obs.listeners)
    return nothing
end


for eventtype in instances(MouseEventType)
    onfunctionname = Symbol("onmouse" * String(Symbol(eventtype)))
    @eval begin

        """
        Executes the function f whenever the `MouseEventHandle`'s observable is set to
        a MouseEvent with `event.type === $($eventtype)`.
        """
        function $onfunctionname(f, mev::MouseEventHandle; priority = 0)
            return on(mev.obs, priority = priority) do event
                if event.type === $eventtype
                    return f(event)
                end
                return Consume(false)
            end
        end
        export $onfunctionname
    end
end


"""
    addmouseevents!(scene, plots::AbstractPlot...; priority = 1)
    addmouseevents!(scene, bbox::Observable{<:Rect2}; priority = 1)

Returns a `MouseEventHandle` with an observable inside which is triggered by all mouse
interactions with the `scene`, optionally restricted to `plots` or to a
bounding box `bbox`.

`bbox` is in the pixel coordinates of `scene`, which are relative to its
viewport. Scenes set up with `campixel!(scene; absolute = true)`, such as the
scenes of blocks, use window pixels instead, so a block can pass its
`layoutobservables.computedbbox` directly.

To react to mouse events, use the onmouse... handlers.

Example:

```julia
mouseevents = addmouseevents!(scene, scatterplot)

onmouseleftclick(mouseevents) do event
    # do something with the mouseevent
end
```

A press that starts over the target begins a gesture with `down`, and the
release of that button ends it with a click or a drag stop. Other buttons are
ignored in between, and a drag continues while the pointer is outside the target.
If the scene is hidden or covered by a scene that captures the mouse, the
gesture ends with `cancel` instead. Use `onmousecancel` to reset state that
`down` or a drag set up, without applying it.

The handle runs with the given `priority` among the listeners of
`events(scene).mouseposition` and `events(scene).mousebutton`. A listener with a
higher priority that consumes one of these events keeps it from the handle.
"""
addmouseevents!(scene, plots::AbstractPlot...; priority = 1) =
    MouseEventHandle(get_scene(scene), nothing, plots; priority)

function addmouseevents!(scene, bbox::Observable{<:Rect2}; priority = 1)
    scene = get_scene(scene)
    handle = MouseEventHandle(scene, Rect2f(bbox[]), (); priority)
    push!(handle.observerfuncs, on(rect -> (handle.area = Rect2f(rect); nothing), scene, bbox))
    return handle
end

pointer_in(::Nothing, scene::Scene) = true
pointer_in(area::Rect2f, scene::Scene) = Point2f(mouseposition_px(scene)) + pixel_offset(scene) in area

function pointer_over(handle::MouseEventHandle)
    scene = handle.scene
    (pointer_in(handle.area, scene) && is_mouse_target(scene)) || return false
    isempty(handle.plots) && return true
    plot, _ = pick(scene)
    return plot in collect_atomic_plots(handle.plots)
end

pointer_sample(handle::MouseEventHandle) =
    (1.0e-9 * time_ns(), Point2d(mouseposition(handle.scene)), Point2f(mouseposition_px(handle.scene)))

# Returns whether a listener consumed the event.
function emit!(handle::MouseEventHandle, type::MouseEventType, sample)
    return setindex!(handle.obs, MouseEvent(type, sample..., handle.previous...))
end

# The left, right and middle variants of a button event are consecutive instances.
function buttonevent(left::MouseEventType, button::Mouse.Button)
    button === Mouse.left && return left
    button === Mouse.right && return MouseEventType(Int(left) + 1)
    button === Mouse.middle && return MouseEventType(Int(left) + 2)
    return error("No recognized mouse button $button")
end

to_drag_event(button::Mouse.Button) = buttonevent(MouseEventTypes.leftdrag, button)

"""
    holds_gesture!(handle; active = mousegesture_active(events(handle.scene)))

Return whether `handle` takes part in the pointer's gesture. A handle that
holds a gesture which ended or was replaced, or whose scene stopped receiving
events, is cancelled. Pass `active = true` while handling the gesture's release.
"""
function holds_gesture!(handle::MouseEventHandle; active = mousegesture_active(events(handle.scene)))
    isnothing(handle.gesture) && return false
    current = handle.gesture === events(handle.scene).mousegesture[]
    current && active && receives_events(handle.scene) && return true
    # The handle is idle before listeners run, since they can hide scenes or
    # start input of their own.
    handle.gesture = nothing
    handle.dragging = false
    emit!(handle, MouseEventTypes.cancel, pointer_sample(handle))
    return false
end

function update_hover!(handle::MouseEventHandle, sample)
    was_inside = handle.inside
    handle.inside = pointer_over(handle)
    handle.inside && return emit!(handle, was_inside ? MouseEventTypes.over : MouseEventTypes.enter, sample)
    return was_inside && emit!(handle, MouseEventTypes.out, sample)
end

function pointer_moved!(handle::MouseEventHandle)
    e = events(handle.scene)
    sample = pointer_sample(handle)
    consumed = false
    if holds_gesture!(handle)
        gesture = e.mousegesture[]
        if gesture.dragged && !handle.dragging
            handle.dragging = true
            consumed |= emit!(handle, buttonevent(MouseEventTypes.leftdragstart, gesture.button), sample)
        end
        # A listener of the drag start can cancel the gesture.
        if handle.dragging
            consumed |= emit!(handle, to_drag_event(gesture.button), sample)
        end
    elseif !mousegesture_active(e)
        consumed = update_hover!(handle, sample)
    end
    handle.previous = sample
    return Consume(consumed)
end

function button_changed!(handle::MouseEventHandle, event::MouseButtonEvent; doubleclick_interval = 0.2)
    e = events(handle.scene)
    gesture = e.mousegesture[]
    # Other buttons do not affect the gesture or the handles that hold it.
    event.button == gesture.button || return Consume(false)
    sample = pointer_sample(handle)
    consumed = false
    if event.action == Mouse.press
        if handle.gesture === gesture
            # The button was pressed again without a release, and the handle already holds its gesture.
        elseif pointer_over(handle)
            handle.gesture = gesture
            handle.inside = true
            consumed = emit!(handle, buttonevent(MouseEventTypes.leftdown, gesture.button), sample)
        else
            consumed = emit!(handle, MouseEventTypes.downoutside, sample)
        end
    elseif holds_gesture!(handle; active = true)
        was_dragging = handle.dragging
        handle.gesture = nothing
        handle.dragging = false
        handle.inside = pointer_over(handle)
        if was_dragging
            consumed |= emit!(handle, buttonevent(MouseEventTypes.leftdragstop, gesture.button), sample)
        elseif handle.inside && !gesture.dragged
            # Tick time makes replayed and recorded events time double clicks consistently.
            t = e.tick[].time
            last_t, last_button = handle.last_click
            if last_button == gesture.button && 0 <= t - last_t < doubleclick_interval
                handle.last_click = (-Inf, gesture.button)
                consumed |= emit!(handle, buttonevent(MouseEventTypes.leftdoubleclick, gesture.button), sample)
            else
                handle.last_click = (t, gesture.button)
                consumed |= emit!(handle, buttonevent(MouseEventTypes.leftclick, gesture.button), sample)
            end
        end
        up_or_out = handle.inside ? buttonevent(MouseEventTypes.leftup, gesture.button) : MouseEventTypes.out
        consumed |= emit!(handle, up_or_out, sample)
    else
        # The pointer is free again, so hover resumes for handles outside the gesture.
        consumed = update_hover!(handle, sample)
        # A release over the target reports `up` even if the press started
        # elsewhere. That `up` does not consume the release, which belongs to
        # the handles that hold the gesture.
        handle.inside && emit!(handle, buttonevent(MouseEventTypes.leftup, gesture.button), sample)
    end
    handle.previous = sample
    return Consume(consumed)
end
