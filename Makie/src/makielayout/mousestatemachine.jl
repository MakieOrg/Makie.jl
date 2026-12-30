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
    # Order among the handles of the same scene
    const priority::Int
    const observerfuncs::Vector{Observables.ObserverFunction}
    gesture::Union{Nothing, MouseGesture}
    dragging::Bool
    # Whether the pointer was over the target the last time the handle checked
    inside::Bool
    # Whether a listener consumed the last hover or press, which keeps it from the targets below
    covers::Bool
    # Time and button of the last click that a second click turns into a double click
    last_click::Tuple{Float64, Mouse.Button}
    # Time, data position and pixel position of the pointer when the handle last ran
    previous::Tuple{Float64, Point2d, Point2f}
end

function MouseEventHandle(scene::Scene, area::Union{Nothing, Rect2f}, plots; priority)
    idle = MouseEvent(MouseEventTypes.out, 0.0, Point2d(0), Point2f(0), 0.0, Point2d(0), Point2f(0))
    handle = MouseEventHandle(
        scene, area, collect(AbstractPlot, plots), Observable(idle), priority, Observables.ObserverFunction[],
        nothing, false, false, false, (-Inf, Mouse.none), (0.0, Point2d(0), Point2f(0))
    )
    handle.previous = pointer_sample(handle)
    lower = findfirst(other -> other.priority < priority, scene.mouse_handles)
    insert!(scene.mouse_handles, something(lower, length(scene.mouse_handles) + 1), handle)
    push!(handle.observerfuncs, on(_ -> (holds_gesture!(handle); nothing), scene, events(scene).mousegesture))
    return handle
end

"""
    clear!(handle::MouseEventHandle)

Cut observable connections to the scene and remove any listeners to the mouse events.
"""
function clear!(handle::MouseEventHandle)
    filter!(other -> other !== handle, handle.scene.mouse_handles)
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

Overlapping targets receive presses and hovering from the topmost and innermost one
outwards, until a listener returns `Consume(true)`. The targets that received the press
also receive its drag and release, wherever the pointer is. `priority` orders the
targets of the same `scene`. Listeners of `events(scene).mouseposition` and
`events(scene).mousebutton` with a positive priority run before all targets.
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

"""
    update_hover!(handle, covered)

Report whether the pointer is over the target, which it can't be if a target above
this one has `covered` it. Returns whether this target covers the ones below.
"""
function update_hover!(handle::MouseEventHandle, covered::Bool)
    sample = pointer_sample(handle)
    was_inside = handle.inside
    handle.inside = !covered && pointer_over(handle)
    if handle.inside
        handle.covers = emit!(handle, was_inside ? MouseEventTypes.over : MouseEventTypes.enter, sample)
    elseif was_inside
        emit!(handle, MouseEventTypes.out, sample)
    end
    handle.previous = sample
    return handle.inside && handle.covers
end

function press!(handle::MouseEventHandle, gesture::MouseGesture)
    sample = pointer_sample(handle)
    handle.gesture = gesture
    handle.inside = true
    handle.covers = emit!(handle, buttonevent(MouseEventTypes.leftdown, gesture.button), sample)
    handle.previous = sample
    return handle.covers
end

function press_outside!(handle::MouseEventHandle)
    sample = pointer_sample(handle)
    emit!(handle, MouseEventTypes.downoutside, sample)
    handle.previous = sample
    return
end

function drag!(handle::MouseEventHandle, gesture::MouseGesture)
    sample = pointer_sample(handle)
    consumed = false
    if gesture.dragged && !handle.dragging
        handle.dragging = true
        consumed |= emit!(handle, buttonevent(MouseEventTypes.leftdragstart, gesture.button), sample)
    end
    # A listener of the drag start can cancel the gesture.
    if handle.dragging
        consumed |= emit!(handle, to_drag_event(gesture.button), sample)
    end
    handle.previous = sample
    return consumed
end

function release!(handle::MouseEventHandle, gesture::MouseGesture; doubleclick_interval = 0.2)
    sample = pointer_sample(handle)
    consumed = false
    was_dragging = handle.dragging
    handle.gesture = nothing
    handle.dragging = false
    handle.inside = pointer_over(handle)
    if was_dragging
        consumed |= emit!(handle, buttonevent(MouseEventTypes.leftdragstop, gesture.button), sample)
    elseif handle.inside && !gesture.dragged
        # Tick time makes replayed and recorded events time double clicks consistently.
        t = events(handle.scene).tick[].time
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
    handle.previous = sample
    return consumed
end

############################################################################
#                                 Routing                                  #
############################################################################

function mouse_handles(root::Scene)
    return MouseEventHandle[handle for scene in scenes_in_input_order(root) for handle in scene.mouse_handles]
end

# Hovering doesn't consume the event, so that listeners of `events(root).mouseposition`
# can follow the pointer over all targets.
function route_mouseposition!(root::Scene)
    handles = mouse_handles(root)
    e = events(root)
    if mousegesture_active(e)
        return any(handle -> holds_gesture!(handle) && drag!(handle, e.mousegesture[]), handles)
    end
    foreach(holds_gesture!, handles)
    update_hovers!(handles)
    return false
end

function update_hovers!(handles)
    covered = false
    for handle in handles
        covered |= update_hover!(handle, covered)
    end
    return
end

function route_mousebutton!(root::Scene, event::MouseButtonEvent)
    gesture = events(root).mousegesture[]
    # Other buttons do not affect the gesture or the handles that hold it.
    event.button == gesture.button || return false
    handles = mouse_handles(root)
    return event.action == Mouse.press ? route_press!(handles, gesture) : route_release!(handles, gesture)
end

# Targets that don't get the press are told that it happened outside of them, even
# if it was consumed.
function route_press!(handles, gesture::MouseGesture)
    consumed = false
    for handle in handles
        if handle.gesture === gesture
            # The button was pressed again without a release, and the handle already holds its gesture.
            consumed |= handle.covers
        elseif !consumed && pointer_over(handle)
            consumed = press!(handle, gesture)
        else
            press_outside!(handle)
        end
    end
    return consumed
end

function route_release!(handles, gesture::MouseGesture)
    consumed = false
    held = map(handles) do handle
        # Without `active`, a handle that the release doesn't reach is cancelled.
        holds = holds_gesture!(handle; active = !consumed)
        holds && (consumed = release!(handle, gesture))
        return holds
    end

    # The pointer is free again, so hover resumes for handles outside the gesture.
    covered = false
    for (handle, was_held) in zip(handles, held)
        if was_held
            covered |= handle.inside && handle.covers
        else
            covered |= update_hover!(handle, covered)
            # A release over the target reports `up` even if the press started elsewhere.
            handle.inside && emit!(handle, buttonevent(MouseEventTypes.leftup, gesture.button), pointer_sample(handle))
        end
    end
    return consumed
end
