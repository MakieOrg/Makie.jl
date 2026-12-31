function initialize_block!(block::Container)
    block.rebuild = nothing
    return init_layout!(block)
end

function initialize_specapi_block!(block::Container, kwargs)
    block.rebuild = nothing
    return invoke(initialize_specapi_block!, Tuple{Block, Any}, block, kwargs)
end

function free(container::Container)
    isnothing(container.rebuild) || close(container.rebuild.lifetime)
    container.rebuild = nothing
    return nothing
end

update_state_before_display!(block::Container) = update_state_before_display!(block.layout)

# For SpecApi, to mirror `plot(spec)` with `Block(spec)`
Block(args...; kwargs...) = Container(args...; kwargs...)

struct RebuildContent
    layout::GridLayout
    state::ContentRebuild
    lifetime::ObservableLifetime
    available::Base.IdSet{Block}
    keyed::Dict{Any, Block}
    cells::Dict{Tuple{GridLayoutBase.Span, GridLayoutBase.Side, DataType}, Vector{Block}}
    usedkeys::Set{Any}
end

struct RebuildPosition
    content::RebuildContent
    position::GridPosition
end

Observables.lifetime(content::RebuildContent) = content.lifetime
Observables.@lifetime_owner RebuildContent

Base.getindex(content::RebuildContent, rows, cols, side = GridLayoutBase.Inner()) =
    RebuildPosition(content, content.layout[rows, cols, side])

GridLayoutBase.GridLayout(pos::RebuildPosition; kwargs...) = GridLayout(pos.position; kwargs...)

rebuild_cell(pos::GridPosition, type) = (pos.span, pos.side, type)
function rebuild_cell(block::Block)
    gc = block.layoutobservables.gridcontent[]
    isnothing(gc) && return nothing
    return (gc.span, gc.side, typeof(block))
end

reuse_arguments!(::Block) = true
reuse_arguments!(::Block, arg, args...) = false
function reuse_arguments!(block::Label, text::AbstractString)
    block.text[] == text || (block.text = text)
    return true
end
function reuse_arguments!(block::Button, text::AbstractString)
    block.label[] == text || (block.label = text)
    return true
end

function reuse_block!(block::Block, pos::GridPosition, args, kwargs)
    reuse_arguments!(block, args...) || return false
    for (name, value) in kwargs
        isequal(to_value(getproperty(block, name)), value) || setproperty!(block, name, value)
    end
    if rebuild_cell(block) != rebuild_cell(pos, typeof(block))
        pos[] = block
    end
    return true
end

function (::Type{T})(pos::RebuildPosition, args...; key = nothing, kwargs...) where {T <: Block}
    content, position = pos.content, pos.position
    state = content.state
    # Constructor options and reactive inputs may create their own wiring.
    # Recreate the widget when either is involved.
    params = block_kwargs(T)
    reusable = !any(name -> name in params, keys(kwargs)) &&
        !any(value -> value isa Union{Observables.AbstractObservable, Computed}, args) &&
        !any(value -> value isa Union{Observables.AbstractObservable, Computed}, values(kwargs))
    block = if isnothing(key)
        candidates = get(content.cells, rebuild_cell(position, T), nothing)
        isnothing(candidates) || isempty(candidates) ? nothing : pop!(candidates)
    else
        key in content.usedkeys && throw(ArgumentError("duplicate rebuild key $(repr(key))"))
        push!(content.usedkeys, key)
        get(content.keyed, key, nothing)
    end
    if block !== nothing
        delete!(content.available, block)
        reusable && block in state.reusable && block isa T &&
            reuse_block!(block, position, args, kwargs) && return block
        delete!(state.keys, block)
        delete!(state.reusable, block)
        delete!(block)
    end
    block = T(position, args...; kwargs...)
    reusable && push!(state.reusable, block)
    isnothing(key) || (state.keys[block] = key)
    return block
end

# `delete_layoutable!(::GridLayout)` only detaches the grid from its parent,
# because SpecApi reuses the layoutables inside it. Rebuilding content has to
# delete them, or the blocks of a nested grid keep their scenes and survive
# every rebuild, drawing on top of the new ones.
delete_content!(block::Block) = delete!(block)
function delete_content!(grid::GridLayout)
    for c in copy(contents(grid))
        delete_content!(c)
    end
    return delete_layoutable!(grid)
end

"""
    replace_content!(f, container::Container)

Run `f(content)` in a single layout update, reusing widgets from earlier builds.
Pass `key` to preserve a widget when it moves. Without a key, a widget is reused
in its previous cell. Omitted attributes retain their current values. Controls
with reactive constructor inputs or constructor-specific options are recreated.

Use `on(content, observable)` for subscriptions belonging to one rebuild.
Makie releases them before applying the next rebuild and when deleting the container.
Widgets omitted from the new content are deleted.

```julia
replace_content!(container) do content
    for (row, name) in enumerate(names)
        button = Button(content[row, 1]; key = name, label = name)
        on(content, button.clicks) do _
            select(name)
        end
    end
end
```
"""
function replace_content!(f, container::Container)
    haskey(container.attributes, :spec) && throw(ArgumentError("a SpecApi container is updated by its spec"))
    layout = container.layout
    state = if isnothing(container.rebuild)
        container.rebuild = ContentRebuild()
    else
        container.rebuild
    end
    state.running && throw(ArgumentError("content is already being rebuilt"))
    available = Base.IdSet{Block}()
    keyed = Dict{Any, Block}()
    cells = Dict{Tuple{GridLayoutBase.Span, GridLayoutBase.Side, DataType}, Vector{Block}}()
    children = contents(layout)
    for block in children
        block isa Block || continue
        push!(available, block)
        if haskey(state.keys, block)
            keyed[state.keys[block]] = block
        elseif block in state.reusable
            cell = rebuild_cell(block)
            isnothing(cell) || push!(get!(() -> Block[], cells, cell), block)
        end
    end
    filter!(((block, _),) -> block in available, state.keys)
    filter!(in(available), state.reusable)
    close(state.lifetime)
    state.lifetime = ObservableLifetime()
    content = RebuildContent(layout, state, state.lifetime, available, keyed, cells, Set{Any}())
    previous = layout.block_updates
    layout.block_updates = true
    state.running = true
    try
        f(content)
        for block in available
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
    return container
end
