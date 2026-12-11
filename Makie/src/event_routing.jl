"""
    find_topmost_cover(scene::Scene, mp) -> Union{Nothing, Scene}

Find the visible scene that has `captures_mouse = true`, covers `mp` and renders
last. Scenes render in tree order: a parent before its children, and siblings in
the order of `scene.children` (sorted by `zindex`).
"""
find_topmost_cover(scene::Scene, mp) = find_topmost_cover(scene, Vec(mp))

function find_topmost_cover(scene::Scene, mp::Vec)
    scene.visible[] || return nothing
    mp in scene.viewport[] || return nothing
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
`is_mouseinside(scene; interactive = true)` to also test the pointer position
against the scene's clipped viewport.
"""
function receives_events(scene::Scene)
    scene_visible(scene) || return false
    active = find_topmost_cover(root(scene), scene.events.mouseposition[])
    active === nothing && return true
    return is_ancestor_or_equal(active, scene) ||
        is_ancestor_or_equal(scene, active)
end

# A gesture needs to notice a hide even if the scene is shown again before
# the next pointer event. Own these subscriptions with the gesture's scene.
function on_scene_hide(f, scene::Scene)
    ancestor = scene
    while ancestor !== nothing
        on(scene, ancestor.visible) do visible
            visible || f()
            return
        end
        ancestor = parent(ancestor)
    end
    return
end

"""
    is_mouseinside(scene; interactive = false) -> Bool

Return whether the mouse is inside the scene's viewport. With `interactive = true`,
also apply ancestor clipping and check whether visibility and event routing
allow the scene to receive input.
"""
is_mouseinside(x; interactive::Bool = false) = is_mouseinside(get_scene(x); interactive)
function is_mouseinside(scene::Scene; interactive::Bool = false)
    position = Vec(scene.events.mouseposition[])
    interactive || return position in viewport(scene)[]
    clip = effective_clip(scene)
    return all(>(0), widths(clip)) && position in clip && receives_events(scene)
end
