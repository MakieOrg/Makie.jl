"""
    find_topmost_cover(scene::Scene, mp) -> Union{Nothing, Scene}

Find the visible scene that has `captures_mouse = true`, covers `mp` and renders
last. Scenes render in tree order: a parent before its children, and siblings in
the order of `scene.children` (sorted by `zindex`).
"""
find_topmost_cover(scene::Scene, mp) = find_topmost_cover(scene, Vec(mp))

function find_topmost_cover(scene::Scene, mp::Vec)
    scene.visible[] || return nothing
    figure_px_to_scene_px(scene, mp) in scene.viewport[] || return nothing
    for child in Iterators.reverse(scene.children)
        cover = find_topmost_cover(child, mp)
        isnothing(cover) || return cover
    end
    return scene.captures_mouse ? scene : nothing
end

function is_ancestor_or_equal(ancestor::Scene, scene::Scene)
    s::Union{Nothing, Scene} = scene
    while s !== nothing
        s === ancestor && return true
        s = parent(s)
    end
    return false
end

"""
    receives_events(scene::Scene) -> Bool

Return whether input handlers for `scene` may act. The scene and its ancestors
must be visible. If a visible scene with `captures_mouse = true` covers the mouse,
only that scene, its ancestors, and its descendants receive input.

Scenes that share events keep their normal listener priorities. Use
[`is_mouse_target`](@ref) to also test the pointer position against the scene's
clipped viewport.
"""
function receives_events(scene::Scene)
    scene_visible(scene) || return false
    active = find_topmost_cover(root(scene), events(scene).mouseposition[])
    active === nothing && return true
    return is_ancestor_or_equal(active, scene) ||
        is_ancestor_or_equal(scene, active)
end

"""
    is_mouseinside(scene; clip = true) -> Bool

Return whether the mouse is inside the scene's viewport after clipping it to its
ancestors. The viewport doesn't limit scenes with `clip = nothing`, only the clips
of their ancestors do. Pass `clip = false` to check the scene's full viewport. Use
[`is_mouse_target`](@ref) to also test whether the scene can handle mouse input.
"""
is_mouseinside(x; clip::Bool = true) = is_mouseinside(get_scene(x); clip)
function is_mouseinside(scene::Scene; clip::Bool = true)
    position = Vec(events(scene).mouseposition[])
    in_viewport = figure_px_to_scene_px(scene, position) in viewport(scene)[]
    clip || return in_viewport
    in_viewport || isnothing(scene.clip[]) || return false
    rect = effective_clip(scene)
    return all(>(0), widths(rect)) && position in rect && is_inside_clip_regions(scene, position)
end

"""
    is_mouse_target(scene) -> Bool

Return whether the scene can handle mouse input at the current pointer position.
The pointer must be inside the scene's clipped viewport, the scene and its
ancestors must be visible, and any scene capturing the mouse must allow input to
reach it. Multiple scenes can be eligible, including a parent and its child.
"""
is_mouse_target(x) = is_mouse_target(get_scene(x))
is_mouse_target(scene::Scene) = is_mouseinside(scene; clip = true) && receives_events(scene)

"""
    route_events!(root::Scene)

Pass mouse events to `root` and its descendants that share its `events`. The topmost and innermost scene under
the mouse comes first, followed by the scenes below it until one of them consumes the
event. Listeners of `events(root)` with a positive priority run before all scenes,
others run after them if no scene consumed the event.
"""
function route_events!(root::Scene)
    e = events(root)
    on(event -> Consume(route_scroll!(root, event)), e.scroll)
    on(event -> Consume(route_mousebutton!(root, event)), e.mousebutton)
    on(_ -> Consume(route_mouseposition!(root)), e.mouseposition)
    return
end

"The scenes of the tree in the order in which they receive input, which is the reverse of the render order."
scenes_in_input_order(root::Scene) = append_in_input_order!(Scene[], root)

function append_in_input_order!(scenes, scene::Scene)
    for child in Iterators.reverse(scene.children)
        child.events === scene.events && append_in_input_order!(scenes, child)
    end
    return push!(scenes, scene)
end

function route_scroll!(root::Scene, event)
    return any(scenes_in_input_order(root)) do scene
        !isempty(scene.scroll.listeners) && is_mouse_target(scene) && setindex!(scene.scroll, event)
    end
end
