argument_dims(::Type{<:Voxels}, x, y, z, chunk) = (1, 2, 3)

# expand_dimensions would require conversion trait
function convert_arguments(::Type{<:Voxels}, chunk::Array{<:Real, 3})
    X, Y, Z = map(x -> EndPoints(Float32(-0.5 * x), Float32(0.5 * x)), size(chunk))
    return (X, Y, Z, chunk)
end

function convert_arguments(::Type{<:Voxels}, xs, ys, zs, chunk::Array{<:Real, 3})
    xi = Float32.(to_endpoints(xs, "x", Voxels))
    yi = Float32.(to_endpoints(ys, "y", Voxels))
    zi = Float32.(to_endpoints(zs, "z", Voxels))
    return (xi, yi, zi, chunk)
end

function convert_arguments(
        ::Type{<:Voxels}, xs::EndPoints, ys::EndPoints,
        zs::EndPoints, chunk::Array{<:Real, 3}
    )
    return (el32convert(xs), el32convert(ys), el32convert(zs), chunk)
end

function register_voxel_conversions!(attr)
    # maybe include UInt16 in the future?
    native_types = UInt8

    # For local updates we can update chunk data without causing an update of
    # the compute graph and instead trigger from updated_indices
    # ^ this must then resolve chunk_u8 immediately so nothing gets lost
    # Any normal update will trigger chunk, which resets indices here
    map!(attr, :chunk, :updated_indices) do chunk
        return (1:size(chunk, 1), 1:size(chunk, 2), 1:size(chunk, 3))
    end

    map!(attr, [:chunk, :updated_indices, :colorrange, :is_air], :value_limits) do chunk, (is, js, ks), colorrange, is_air
        colorrange !== automatic && return colorrange
        eltype(chunk) <: native_types && return (1, 255)
        isempty(chunk) && return (0.0, 1.0)

        mini, maxi = (Inf, -Inf)
        for k in ks, j in js, i in is
            elem = chunk[i, j, k]
            is_air(elem) && continue
            mini = min(mini, elem)
            maxi = max(maxi, elem)
        end
        if !(isfinite(mini) && isfinite(maxi) && isa(mini, Real))
            throw(ArgumentError("Voxel Chunk contains invalid data, resulting in invalid limits ($mini, $maxi)."))
        end
        return (mini, maxi)
    end

    T = typeof(attr.chunk[])
    if T <: Array{UInt8, 3}
        # no need to convert to native type
        ComputePipeline.alias!(attr, :chunk, :chunk_u8)

    elseif T <: ShaderAbstractions.Sampler
        # user managed sampler
        ComputePipeline.alias!(attr, :chunk, :chunk_u8)
        ComputePipeline.alias!(attr, :chunk_u8, :chunk_sampler)
        return

    else
        register_computation!(
            attr, [:value_limits, :is_air, :colorscale, :chunk, :updated_indices],
            [:chunk_u8]
        ) do (lims, is_air, scale, chunk, (is, js, ks)), changed, last

            output = if isnothing(last) || size(last.chunk_u8) != size(chunk)
                Array{UInt8, 3}(undef, size(chunk))
            else
                last.chunk_u8
            end

            mini, maxi = apply_scale(scale, lims)
            maxi = max(mini + 10eps(float(mini)), maxi)
            norm = 252.99998 / (maxi - mini)
            @inbounds for k in ks, j in js, i in is
                _update_voxel_data!(output, chunk, CartesianIndex(i, j, k), is_air, scale, mini, norm)
            end

            return (output,)
        end
    end

    register_computation!(
        attr, [:chunk_u8, :updated_indices], [:chunk_sampler]
    ) do (chunk, (is, js, ks)), changed, last

        if isnothing(last)
            return (ShaderAbstractions.Sampler(chunk, minfilter = :nearest),)
        else
            output = last.chunk_sampler

            if ShaderAbstractions.data(output) !== chunk
                # resize or full replace
                ShaderAbstractions.update!(output, chunk)
            else
                # notify sampler of update in view defined by is, js, ks
                ShaderAbstractions.update!(output, is, js, ks)
            end

            return (output,)
        end
    end

    return
end

# TODO: Does have some overlap with the normal version...
function register_voxel_colormapping!(attr)
    # TODO: Is resolving this immediately fine?
    add_constant!(attr, :fetch_pixel, false) # for CairoMakie
    if isnothing(attr[:color][])
        map!(
            attr,
            [:colormap, :alpha, :lowclip, :highclip],
            [:voxel_colormap, :has_transparent_color]
        ) do cmap, alpha, lowclip, highclip
            N = 253 + (lowclip === automatic) + (highclip === automatic)
            cm = add_alpha.(resample_cmap(cmap, N), alpha)
            if lowclip !== automatic
                cm = [to_color(lowclip); cm]
            end
            if highclip !== automatic
                cm = [cm; to_color(highclip)]
            end
            transparent = any(c -> 0.0 < Colors.alpha(c) < 1.0, cm)
            return cm, transparent
        end
    else
        map!(
            attr, [:color, :alpha], [:voxel_color, :has_transparent_color]
        ) do color, alpha
            if color isa AbstractVector # one color per id
                output = Vector{RGBAf}(undef, 255)
                @inbounds for i in 1:min(255, length(color))
                    output[i] = add_alpha(to_color(color[i]), alpha)
                end
                for i in (min(255, length(color)) + 1):255
                    output[i] = RGBAf(0, 0, 0, 0)
                end
                transparent = any(c -> 0.0 < Colors.alpha(c) < 1.0, output)
                return output, transparent
            elseif color isa AbstractArray # image/texture
                output = add_alpha.(to_color.(color), alpha)
                transparent = any(c -> 0.0 < Colors.alpha(c) < 1.0, output)
                return output, transparent
            elseif color isa Colorant # static
                c = add_alpha(to_color(color), alpha)
                output = [c for _ in 1:255]
                return output, 0.0 < Colors.alpha(c) < 1.0
            else
                error("Invalid color type $(typeof(color))")
            end
        end

    end
    return
end

function calculated_attributes!(::Type{Voxels}, plot::Plot)
    attr = plot.attributes
    register_voxel_conversions!(attr)
    register_voxel_colormapping!(attr)
    ComputePipeline.alias!(attr, :model, :model_f32c) # not handled
    map!(attr, [:x, :y, :z], :data_limits) do x, y, z
        mini, maxi = Vec3.(x, y, z)
        return Rect3d(mini, maxi .- mini)
    end
    return
end

Base.@propagate_inbounds function _update_voxel_data!(
        output::Array{UInt8, 3}, input::Array, i,
        is_air::Function, scale, mini::Real, norm::Real
    )
    @boundscheck checkbounds(Bool, output, i) && checkbounds(Bool, input, i)
    # Rescale data to UInt8 range for voxel ids
    # 0 is reserved for invisible voxels
    # 1, 255 are reserved for lowclip and highclip (any outside mini..maxi should map to those)
    # 2..254 are valid ids for colormapping (mini..maxi should map to those)
    @inbounds begin
        x = input[i]
        if is_air(x)
            output[i] = 0x00
        else
            scaled = apply_scale(scale, x)
            lin = norm * (scaled - mini)
            idf = clamp(lin + 2, 1, 255)
            output[i] = trunc(UInt8, idf)
        end
    end
    return nothing
end

@deprecate local_update local_update! false

"""
    local_update!(p::Voxels, data, is, js, ks)

Updates a section of the voxel chunk to the given `data`. This will result in
localized backend updates, i.e. avoid updating/uploading the full array.

The `data` can be a singular value, an array or view matching the size set by the
indices `is`, `js` and `ks`, or an array of the same size as the initial voxel
plot data. In that case the indices will also index `data`.

The indices can be integers, `OneTo` (i.e. `axes()`), unit ranges (`i:j`), or `Colon()`.

```
f,a,p = voxels(rand(10, 10, 10))
Makie.local_update(p, 1.0, 5:10, 3:8, 5:10)
```
"""
function local_update!(plot::Voxels{Tuple{X, Y, Z, C}}, value, _is, _js, _ks) where {X, Y, Z, C}
    to_range(N, i::Integer) = i:i
    to_range(N, r::UnitRange) = r
    to_range(N, r::Base.OneTo) = 1:last(r)
    to_range(N, ::Colon) = 1:N
    to_range(N, x::Any) = throw(ArgumentError("Indices can't be converted to a range representation ($x)"))


    # This is quite fragile...
    # - plot.chunk must not be marked dirty, so that it does not trigger a
    #   recomputation/reset of updated_indices
    # - updated_indices must be changed and marked dirty, so they get pulled into
    #   limit & chunk_u8 computations
    # - chunk_u8 must be pulled immediately, so the local update resolves and does
    #   not get overwritten by another. It should also be resolved beforehand to
    #   make sure everything is initialized and no update is queued
    plot.chunk_u8[]
    chunk = plot.chunk[]::C
    ranges = to_range.(size(chunk), (_is, _js, _ks))
    if chunk === value
        # already updated, no need to copy
    elseif size(value) == size(chunk) # copy section of external buffer
        chunk[ranges...] .= view(value, ranges)
    else # copy value, view, array
        chunk[ranges...] .= value
    end
    plot.attributes[:updated_indices].value[] = ranges
    ComputePipeline.mark_dirty!(plot.updated_indices)
    plot.chunk_u8[]
    return
end

pack_voxel_uv_transform(uv_transform::Nothing) = nothing

function pack_voxel_uv_transform(uv_transform::Vector{Mat{2, 3, Float32, 6}})
    # first dim is continuous
    output = Matrix{Vec2f}(undef, 3, length(uv_transform))
    for i in eachindex(uv_transform)
        for j in 1:3
            output[j, i] = uv_transform[i][Vec(1, 2), j]
        end
    end
    return output
end

function pack_voxel_uv_transform(uv_transform::Matrix{Mat{2, 3, Float32, 6}})
    # first dim is continuous
    output = Array{Vec2f, 3}(undef, 3, size(uv_transform)...)
    for i in axes(uv_transform, 2)
        for j in axes(uv_transform, 1)
            for k in 1:3
                output[k, j, i] = uv_transform[j, i][Vec(1, 2), k]
            end
        end
    end
    return output
end

# deprecation handling
convert_attribute(::Nothing, ::key"uvmap", ::key"voxels") = nothing
function convert_attribute(uvmap::Array{<:VecTypes{4}}, ::key"uvmap", ::key"voxels")
    uvt = map(uvmap) do (l, r, b, t)
        return (Point2f(l, b), Vec2f(r - l, t - b))
    end
    return convert_attribute(uvt, Key{:uv_transform}())
end

# for CairoMakie

function voxel_size(p::Voxels)
    mini, maxi = extrema(data_limits(p))
    _size = size(p.chunk[])
    return Vec3f((maxi .- mini) ./ _size .- p.gap[])
end

function voxel_positions(p::Voxels)
    voxel_id = p.chunk_u8[]::Array{UInt8, 3}
    _size = size(voxel_id)
    return [
        voxel_position(p, i, j, k)
            for k in 1:_size[3] for j in 1:_size[2] for i in 1:_size[1]
            if voxel_id[i, j, k] !== 0x00
    ]
end

function voxel_position(p::Voxels, i, j, k)
    mini, maxi = extrema(data_limits(p))
    _size = size(p.chunk_u8[]::Array{UInt8, 3})
    step = (maxi .- mini) ./ _size
    return Point3f(mini .+ step .* (i - 0.5, j - 0.5, k - 0.5))
end

function voxel_colors(p::Voxels)
    voxel_id = p.chunk_u8[]::Array{UInt8, 3}
    uv_map = p.uvmap[]
    color = if !isnothing(uv_map)
        @warn "Voxel textures are not implemented in this backend!"
        # for safety and type stability
        p.voxel_color[]
    elseif haskey(p, :voxel_colormap)
        p.voxel_colormap[]
    else
        p.voxel_color[]
    end

    return [color[id] for id in voxel_id if id !== 0x00]
end
