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
