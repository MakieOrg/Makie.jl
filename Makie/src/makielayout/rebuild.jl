struct RebuildLayout
    area::ScrollArea
    available::IdDict{Block, Nothing}
    keyed::Dict{Any, Block}
    cells::Dict{Tuple{Any, Any, Any, DataType}, Vector{Block}}
    usedkeys::Set{Any}
end

struct RebuildPosition
    layout::RebuildLayout
    rows::Any
    cols::Any
    side::Any
end

struct RebuildContent
    layout::RebuildLayout
    lifetime::ObservableLifetime
end

Observables.lifetime(content::RebuildContent) = content.lifetime
Observables.@lifetime_owner RebuildContent

Base.getindex(content::RebuildContent, args...) = getindex(content.layout, args...)
Base.getindex(layout::RebuildLayout, rows, cols, side = GridLayoutBase.Inner()) =
    RebuildPosition(layout, rows, cols, side)

gridposition(pos::RebuildPosition) = pos.layout.area.layout[pos.rows, pos.cols, pos.side]
GridLayoutBase.GridLayout(pos::RebuildPosition; kwargs...) = GridLayout(gridposition(pos); kwargs...)

rebuild_span(i::Integer) = Int(i):Int(i)
rebuild_span(span) = span
rebuild_cell(pos::RebuildPosition, type) =
    (rebuild_span(pos.rows), rebuild_span(pos.cols), pos.side, type)
function rebuild_cell(block::Block)
    gc = block.layoutobservables.gridcontent[]
    isnothing(gc) && return nothing
    return (gc.span.rows, gc.span.cols, gc.side, typeof(block))
end

reuse_arguments!(::Block, args...) = false
function reuse_arguments!(block::Label, text::AbstractString)
    block.text[] == text || (block.text = text)
    return true
end
function reuse_arguments!(block::Button, text::AbstractString)
    block.label[] == text || (block.label = text)
    return true
end

function reuse_block!(block::T, pos, args, kwargs) where {T <: Block}
    isempty(args) || reuse_arguments!(block, args...) || return false
    for (name, value) in kwargs
        isequal(to_value(getproperty(block, name)), value) || setproperty!(block, name, value)
    end
    if rebuild_cell(block) != rebuild_cell(pos, T)
        pos.layout.area.layout[pos.rows, pos.cols, pos.side] = block
    end
    return true
end

function (::Type{T})(pos::RebuildPosition, args...; key = nothing, kwargs...) where {T <: Block}
    layout = pos.layout
    state = layout.area.rebuild
    # Constructor options and reactive inputs may create their own wiring.
    # Recreate the widget when either is involved.
    params = block_kwargs(T)
    reusable = !any(name -> name in params, keys(kwargs)) &&
        !any(value -> value isa Union{Observables.AbstractObservable, Computed}, args) &&
        !any(value -> value isa Union{Observables.AbstractObservable, Computed}, values(kwargs))
    block = if isnothing(key)
        candidates = get(layout.cells, rebuild_cell(pos, T), nothing)
        isnothing(candidates) || isempty(candidates) ? nothing : pop!(candidates)
    else
        key in layout.usedkeys && throw(ArgumentError("duplicate rebuild key $(repr(key))"))
        push!(layout.usedkeys, key)
        get(layout.keyed, key, nothing)
    end
    if block !== nothing
        delete!(layout.available, block)
        reusable && block in state.reusable && block isa T &&
            reuse_block!(block, pos, args, kwargs) && return block
        delete!(state.keys, block)
        delete!(state.reusable, block)
        delete!(block)
    end
    block = T(gridposition(pos), args...; kwargs...)
    reusable && push!(state.reusable, block)
    isnothing(key) || (state.keys[block] = key)
    return block
end

"""
    replace_content!(f, area::ScrollArea)

Run `f(content)` in a single layout update, reusing widgets from earlier builds.
Pass `key` to preserve a widget when it moves. Without a key, a widget is reused
in its previous cell. Omitted attributes retain their current values. Controls
with reactive constructor inputs or constructor-specific options are recreated.

Use `on(content, observable)` for subscriptions belonging to one rebuild.
Makie releases them before applying the next rebuild and when deleting the area.
Widgets omitted from the new content are deleted.

```julia
replace_content!(area) do content
    for (row, name) in enumerate(names)
        button = Button(content[row, 1]; key = name, label = name)
        on(content, button.clicks) do _
            select(name)
        end
    end
end
```
"""
function replace_content!(f, area::ScrollArea)
    layout = area.layout
    state = if isnothing(area.rebuild)
        area.rebuild = ContentRebuild()
    else
        area.rebuild
    end
    state.running && throw(ArgumentError("content is already being rebuilt"))
    available = IdDict{Block, Nothing}()
    keyed = Dict{Any, Block}()
    cells = Dict{Tuple{Any, Any, Any, DataType}, Vector{Block}}()
    children = contents(layout)
    for block in children
        block isa Block || continue
        available[block] = nothing
        if haskey(state.keys, block)
            keyed[state.keys[block]] = block
        elseif block in state.reusable
            cell = rebuild_cell(block)
            isnothing(cell) || push!(get!(() -> Block[], cells, cell), block)
        end
    end
    filter!(entry -> haskey(available, first(entry)), state.keys)
    filter!(block -> haskey(available, block), state.reusable)
    close(state.lifetime)
    state.lifetime = ObservableLifetime()
    content = RebuildContent(RebuildLayout(area, available, keyed, cells, Set{Any}()), state.lifetime)
    previous = layout.block_updates
    layout.block_updates = true
    state.running = true
    try
        f(content)
        for block in keys(available)
            delete!(state.keys, block)
            delete!(state.reusable, block)
            delete!(block)
        end
        for child in children
            child isa Block || delete_content!(child)
        end
        trim!(layout)
    catch
        close(state.lifetime)
        rethrow()
    finally
        state.running = false
        layout.block_updates = previous
        GridLayoutBase.update!(layout)
    end
    refresh_contentsize!(area)
    clip_content!(area)
    return area
end
