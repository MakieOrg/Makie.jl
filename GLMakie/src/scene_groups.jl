struct Backdrop
    color::Texture{RGBA{N0f8}, 2}
    objectid::Texture{Vec{2, GLuint}, 2}
end

struct SceneGroup
    scene::Scene
    alpha::Float32
    clips::Bool
    area::NTuple{4, Int}
    px_per_unit::Float32
end

"""
    SceneGroupCompositor(screen)

Applies `scene.alpha` and non-rectangular or transformed `scene.clip` regions to a
scene and its descendants.

The part of the image covered by a group is copied before the group renders. The
group then renders normally, on top of what is already there. Afterwards the copy
is blended back with weight `1 - alpha * clip_coverage`, which is equivalent to
rendering the group into a transparent layer and blending that once. The render
graphs of the scenes don't need to know about groups because of this, and scenes
that don't need a group have no extra cost.

Groups nest, with one backdrop per nesting depth.
"""
struct SceneGroupCompositor
    context::GLAbstraction.GLContext
    shader_cache::GLAbstraction.ShaderCache
    robjs::Vector{RenderObject} # created with the first group
    masks::Vector{GLFramebuffer} # created with the first group
    backdrops::Vector{Backdrop}
    open_groups::Vector{SceneGroup}
end

function SceneGroupCompositor(screen)
    return SceneGroupCompositor(
        screen.glscreen, screen.shader_cache, RenderObject[], GLFramebuffer[], Backdrop[], SceneGroup[]
    )
end

function destroy!(compositor::SceneGroupCompositor)
    foreach(robj -> destroy!(robj, texture_ids(compositor)), compositor.robjs)
    for framebuffer in compositor.masks
        foreach(GLAbstraction.free, framebuffer.buffers)
        GLAbstraction.free(framebuffer)
    end
    for backdrop in compositor.backdrops
        GLAbstraction.free(backdrop.color)
        GLAbstraction.free(backdrop.objectid)
    end
    empty!(compositor.robjs)
    empty!(compositor.masks)
    empty!(compositor.backdrops)
    empty!(compositor.open_groups)
    return
end

function texture_ids(compositor)
    backdrop_ids = [tex.id for b in compositor.backdrops for tex in (b.color, b.objectid)]
    mask_ids = [tex.id for framebuffer in compositor.masks for tex in framebuffer.buffers]
    return [backdrop_ids; mask_ids]
end

function Base.resize!(compositor::SceneGroupCompositor, w, h)
    (w > 0 && h > 0) || return
    for backdrop in compositor.backdrops
        size(backdrop.color) == (w, h) && continue
        GLAbstraction.resize_nocopy!(backdrop.color, (w, h))
        GLAbstraction.resize_nocopy!(backdrop.objectid, (w, h))
    end
    return
end

function backdrop!(compositor::SceneGroupCompositor, depth, framebuffer_size)
    while length(compositor.backdrops) < depth
        settings = (minfilter = :nearest, x_repeat = :clamp_to_edge)
        color = Texture(compositor.context, RGBA{N0f8}, framebuffer_size; settings...)
        objectid = Texture(compositor.context, Vec{2, GLuint}, framebuffer_size; settings...)
        push!(compositor.backdrops, Backdrop(color, objectid))
    end
    return compositor.backdrops[depth]
end

function multisampled_mask(context)
    framebuffer = GLFramebuffer(context, (1, 1))
    GLAbstraction.attach_colorbuffer(framebuffer, :coverage, Texture(context, N0f8, (1, 1); samples = MASK_SAMPLES))
    return framebuffer
end

function composite_robjs!(compositor::SceneGroupCompositor)
    isempty(compositor.robjs) || return compositor.robjs
    push!(compositor.masks, multisampled_mask(compositor.context))
    restore = LazyShader(
        compositor.shader_cache,
        loadshader("postprocessing/fullscreen.vert"),
        loadshader("scene_groups/restore_backdrop.frag");
        view = Dict("MASK_SAMPLES" => "$MASK_SAMPLES")
    )
    mask = LazyShader(
        compositor.shader_cache,
        loadshader("scene_groups/mask.vert"),
        loadshader("scene_groups/mask.frag")
    )
    restore_data = Dict{Symbol, Any}(
        :backdrop_color => nothing, :backdrop_objectid => nothing,
        :clip_mask => only(only(compositor.masks).buffers),
        :alpha => 1.0f0, :restore_objectid => false, :clip_kind => CLIP_NONE,
        :clip_frame => Mat3f(I), :clip_shape => Vec4f(0), :clip_params => Vec4f(0),
        :indices => 3, :gl_primitive => GL_TRIANGLES,
    )
    mask_data = Dict{Symbol, Any}(
        :position => GLBuffer(compositor.context, fill(Point2f(0), 3)),
        :scene_frame => Mat4f(I), :indices => 3, :gl_primitive => GL_TRIANGLES,
    )
    for (shader, data) in ((restore, restore_data), (mask, mask_data))
        robj = RenderObject(compositor.context, data)
        add_instructions!(robj, :main, shader, pre = () -> nothing)
        push!(compositor.robjs, robj)
    end
    return compositor.robjs
end

################################################################################
### Clip regions as uniforms
################################################################################

# These match restore_backdrop.frag
const CLIP_NONE = Int32(0)
const CLIP_RECT = Int32(1)
const CLIP_SECTOR = Int32(2)
const CLIP_MASK = Int32(3)

const MASK_SAMPLES = 4

const FULL_CIRCLE_HALF_ANGLE = Float32(pi) + 1.0f0

is_analytic_clip(::Union{Rect2, Makie.AnnularSector}) = true
is_analytic_clip(_) = false

function clip_uniforms(r::Rect2)
    half_widths = widths(r) ./ 2
    center = minimum(r) .+ half_widths
    return CLIP_RECT, Vec4f(center..., half_widths...), 0.0f0, 0.0f0
end

function clip_uniforms(s::Makie.AnnularSector)
    θmin, θmax = extrema(s.angles)
    half_angle = (θmax - θmin) / 2
    half_angle = half_angle >= pi - 1.0e-4 ? FULL_CIRCLE_HALF_ANGLE : Float32(half_angle)
    return CLIP_SECTOR, Vec4f(s.center..., s.radii...), Float32((θmin + θmax) / 2), half_angle
end

function set_clip_uniforms!(robj::RenderObject, group::SceneGroup, region)
    M = Makie.cumulative_frame_transform(group.scene)
    origin = Vec2f(minimum(viewport(group.scene)[]))
    kind, shape, center_angle, half_angle = clip_uniforms(region)
    device_px_per_local_px = group.px_per_unit * sqrt(abs(M[1, 1] * M[2, 2] - M[1, 2] * M[2, 1]))
    robj[:clip_kind] = kind
    robj[:clip_frame] = Mat3f(Makie.frame_translation(-origin) * inv(M) * Makie.frame_scaling(1 / group.px_per_unit))
    robj[:clip_shape] = shape
    robj[:clip_params] = Vec4f(center_angle, half_angle, device_px_per_local_px, 0)
    return
end

################################################################################
### Opening and closing groups
################################################################################

function group_area(scene, px_per_unit, framebuffer_size)
    x, y, w, h = pixel_rect(Makie.effective_clip(scene), px_per_unit)
    x0, y0 = clamp.((x, y), 0, framebuffer_size)
    x1, y1 = clamp.((x + w, y + h), 0, framebuffer_size)
    return (x0, y0, x1 - x0, y1 - y0)
end

function copy_area!(target::Texture, framebuffer, name::Symbol, area)
    x, y, w, h = area
    glReadBuffer(GLAbstraction.get_attachment(framebuffer, name))
    glActiveTexture(GL_TEXTURE0)
    GLAbstraction.bind(target)
    glCopyTexSubImage2D(GL_TEXTURE_2D, 0, x, y, x, y, w, h)
    GLAbstraction.bind(target, 0)
    return
end

function open_group!(compositor::SceneGroupCompositor, framebuffer, scene, px_per_unit; alpha = scene.alpha[], clips = !Makie.clips_to_bounds(scene))
    area = group_area(scene, px_per_unit, size(framebuffer))
    (area[3] > 0 && area[4] > 0) || return
    push!(compositor.open_groups, SceneGroup(scene, alpha, clips, area, px_per_unit))
    backdrop = backdrop!(compositor, length(compositor.open_groups), size(framebuffer))
    GLAbstraction.bind(framebuffer)
    copy_area!(backdrop.color, framebuffer, :color, area)
    copy_area!(backdrop.objectid, framebuffer, :objectid, area)
    return
end

function close_finished_groups!(compositor::SceneGroupCompositor, framebuffer, next_scene)
    groups = compositor.open_groups
    while !isempty(groups) && !Makie.is_ancestor_or_equal(last(groups).scene, next_scene)
        close_group!(compositor, framebuffer)
    end
    return
end

function close_all_groups!(compositor::SceneGroupCompositor, framebuffer)
    while !isempty(compositor.open_groups)
        close_group!(compositor, framebuffer)
    end
    return
end

function close_group!(compositor::SceneGroupCompositor, framebuffer)
    group = last(compositor.open_groups)
    backdrop = compositor.backdrops[length(compositor.open_groups)]
    restore, mask = composite_robjs!(compositor)
    restore[:backdrop_color] = backdrop.color
    restore[:backdrop_objectid] = backdrop.objectid
    restore[:alpha] = group.alpha

    glViewport(0, 0, size(framebuffer)...)
    glScissor(group.area...)
    glDisable(GL_DEPTH_TEST)
    glDisable(GL_CULL_FACE)
    glDepthMask(GL_FALSE)

    region = Makie.clip_region(group.scene)
    if !group.clips
        restore[:clip_kind] = CLIP_NONE
    elseif is_analytic_clip(region)
        set_clip_uniforms!(restore, group, region)
    else
        restore[:clip_kind] = CLIP_MASK
        render_mask!(only(compositor.masks), mask, group, region, size(framebuffer))
    end
    set_draw_buffers(framebuffer, 2)
    restore_backdrop!(restore)

    glDepthMask(GL_TRUE)
    pop!(compositor.open_groups)
    return
end

function restore_backdrop!(robj::RenderObject)
    robj[:restore_objectid] = false
    glColorMaski(1, GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE)
    glEnablei(GL_BLEND, 0)
    glBlendEquation(GL_FUNC_ADD)
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ZERO, GL_ONE)
    render(robj)
    glColorMaski(1, GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE)

    robj[:clip_kind] == CLIP_NONE && return
    robj[:restore_objectid] = true
    glColorMaski(0, GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE)
    glDisablei(GL_BLEND, 1)
    render(robj)
    glColorMaski(0, GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE)
    return
end

function render_mask!(framebuffer, robj, group::SceneGroup, region, framebuffer_size)
    corners = Makie.clip_triangles(region)
    area_widths = widths(viewport(group.scene)[])

    resize!(framebuffer, framebuffer_size)
    set_draw_buffers(framebuffer)
    glClearBufferfv(GL_COLOR, 0, Ref((0.0f0, 0.0f0, 0.0f0, 0.0f0)))
    isempty(corners) && return

    GLAbstraction.update!(robj.buffers[:position], map(p -> Point2f(2 .* p ./ area_widths .- 1), corners))
    robj.indices = length(corners)
    robj[:scene_frame] = Makie.scene_frame_matrix(group.scene)
    glDisablei(GL_BLEND, 0)
    render(robj)
    return
end

"""
    draw_faded(f, compositor, framebuffer, scene, viewport, px_per_unit, alpha)

Calls `f`, which draws plots of `scene`, and fades the result as a group.
"""
function draw_faded(f, compositor::SceneGroupCompositor, framebuffer, scene, viewport, px_per_unit, alpha)
    alpha < 1 || return f()
    n_groups = length(compositor.open_groups)
    open_group!(compositor, framebuffer, scene, px_per_unit; alpha, clips = false)
    f()
    length(compositor.open_groups) > n_groups && close_group!(compositor, framebuffer)
    set_draw_buffers(framebuffer)
    glViewport(viewport...)
    return
end
