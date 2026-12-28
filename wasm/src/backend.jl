# Draws with WGLMakie's shaders: loads its files that prepare plots for the browser, without the package and Bonito.
# Every frame is a list of messages for site/renderer.mjs with what changed since the last one.
module Backend
using Makie, LinearAlgebra
using Observables, Colors, ShaderAbstractions, GeometryBasics, FreeTypeAbstraction, ComputePipeline
using Makie: Plot
using ShaderAbstractions: VertexArray, Buffer, Sampler, AbstractSampler

const BUFFER = IOBuffer()
const FRAME = Ref(UInt8[])
const LISTENERS = Dict{String, Any}()
send(message...) = encode(BUFFER, Any[message...])

# The few names of Bonito that WGLMakie's plot code uses.
module Bonito
    import Observables
    struct LargeUpdate
        data::Any
    end
    struct Lifetime
        listeners::Vector{Observables.ObserverFunction}
    end
    struct Session
        deletion_lock::ReentrantLock
        metadata::Dict{Symbol, Any}
        lifetime::Lifetime
    end
    Session() = Session(ReentrantLock(), Dict{Symbol, Any}(), Lifetime(Observables.ObserverFunction[]))
    root_session(session::Session) = session
    deletion_lock(session::Session) = session.deletion_lock
    isclosed(::Session) = false
    get_metadata(session::Session, key::Symbol, default) = get(session.metadata, key, default)
    set_metadata!(session::Session, key::Symbol, value) = (session.metadata[key] = value)
    evaljs(::Session, code) = error("there is no Bonito here")
    Observables.on(f, ::Session, observable::Observables.AbstractObservable; priority = 0) = Observables.on(f, observable; priority)
end
using .Bonito: Session
macro js_str(code)
    return nothing
end
macro path(path)
    return esc(path)
end

struct WebGL <: ShaderAbstractions.AbstractContext end
js_uuid(object) = string(objectid(object))

const WGLMakie = @__MODULE__       # its files name the package they normally are in
const WGLMAKIE = joinpath(pkgdir(Makie), "..", "WGLMakie")
for file in ("shader-abstractions.jl", "serialization.jl", "plot-primitives.jl", "voxel.jl")
    include(joinpath(WGLMAKIE, "src", file))
end
foreach(lasset, readdir(joinpath(WGLMAKIE, "assets")))      # the shaders become part of the module

function send_glyph_batch!(::Session, batch::Dict{UInt32, Any})
    isempty(batch) || send("glyphs", Dict{String, Any}(string(hash) => glyph for (hash, glyph) in batch))
    return
end

@enum Tag::UInt8 NULL FALSE TRUE NUMBER STRING LIST DICT FLOAT32S INT32S UINT32S UINT8S NDARRAY OBSERVABLE
put(io::IO, tag::Tag) = write(io, UInt8(tag))
put(io::IO, tag::Tag, n::Integer) = (put(io, tag); write(io, UInt32(n)))

encode(io::IO, ::Nothing) = put(io, NULL)
encode(io::IO, x::Bool) = put(io, x ? TRUE : FALSE)
encode(io::IO, x::Real) = (put(io, NUMBER); write(io, Float64(x)))
encode(io::IO, x::Symbol) = encode(io, String(x))
encode(io::IO, x::AbstractString) = (put(io, STRING, ncodeunits(x)); write(io, String(x)))
encode(io::IO, xs::AbstractVector{<:AbstractFloat}) = (put(io, FLOAT32S, length(xs)); write(io, collect(Float32, xs)))
encode(io::IO, xs::AbstractVector{<:Signed}) = (put(io, INT32S, length(xs)); write(io, collect(Int32, xs)))
encode(io::IO, xs::AbstractVector{<:Unsigned}) = (put(io, UINT32S, length(xs)); write(io, collect(UInt32, xs)))
encode(io::IO, xs::AbstractVector{UInt8}) = (put(io, UINT8S, length(xs)); write(io, collect(UInt8, xs)))
encode(io::IO, xs::AbstractMatrix{<:Real}) = (put(io, NDARRAY); encode(io, collect(size(xs))); encode(io, vec(xs)))
encode(io::IO, xs::Tuple) = encode(io, Any[xs...])
encode(io::IO, x::Bonito.LargeUpdate) = encode(io, x.data)
function encode(io::IO, xs::AbstractVector)
    put(io, LIST, length(xs))
    for x in xs
        encode(io, x)
    end
    return
end
function encode(io::IO, dict::AbstractDict)
    put(io, DICT, length(dict))
    for (key, value) in dict
        encode(io, string(key)); encode(io, value)
    end
    return
end
struct Forward <: Function
    id::String
end
(forward::Forward)(value) = (send("update", forward.id, value); nothing)
function encode(io::IO, observable::Observable)              # its later values follow as "update"
    id = js_uuid(observable)
    haskey(LISTENERS, id) || (LISTENERS[id] = on(Forward(id), observable))
    put(io, OBSERVABLE); encode(io, id); encode(io, observable[])
    return
end

const SESSION = Session()
const SCENES = Set{String}()
const PLOTS = Dict{String, Plot}()

function atoms!(out::Vector{Plot}, plots::Vector{Plot})
    for plot in plots
        Makie.is_atomic_plot(plot) && push!(out, plot)
        atoms!(out, plot.plots)
    end
    return out
end
parent_id(::Nothing) = nothing
parent_id(scene::Scene) = js_uuid(scene)
function insert_scene!(scene::Scene)                 # without plots and children, which follow one by one
    send("insert_scene", parent_id(scene.parent), merge!(serialize_scene_properties(scene), Dict{Symbol, Any}(:plots => [], :children => [])))
    push!(SCENES, js_uuid(scene))
    return
end
function insert_atom!(scene::Scene, plot::Plot)
    data = serialize_three(scene, plot)
    sync_glyphs!(SESSION, plot); watch_glyphs!(SESSION, plot)
    data[:uuid] = js_uuid(plot)
    send("insert", js_uuid(scene), Any[data])
    PLOTS[data[:uuid]] = plot
    return
end
function delete_atom!(id::String, plot::Plot)
    listener = pop!(LISTENERS, js_uuid(plot.attributes[:wgl_update_obs][]), nothing)
    isnothing(listener) || off(listener)
    delete!(PLOTS, id)
    send("delete", Any[id])
    return
end
function refresh!(plot::Plot)
    computed = plot.attributes[:wgl_renderobject]
    (plot.visible[] || computed.value[][:visible]) && computed[]
    return
end

# An error in one plot is reported once and must not take the others with it. It is tried again with every
# frame, since the next change of its data may repair it.
const FAILED = Set{String}()
function guarded(f, report, id::String)
    try
        f(); delete!(FAILED, id)
    catch e
        id in FAILED || report(e)
        push!(FAILED, id)
    end
    return
end

function synchronize!(report, present::Set{String}, scene::Scene)
    id = js_uuid(scene); push!(present, id)
    id in SCENES || guarded(() -> insert_scene!(scene), report, id)
    id in SCENES || return
    for plot in atoms!(Plot[], scene.plots)
        id = js_uuid(plot); push!(present, id)
        if !haskey(PLOTS, id)
            guarded(() -> insert_atom!(scene, plot), report, id)
        elseif scene.visible[]
            guarded(() -> refresh!(plot), report, id)
        end
    end
    for child in scene.children
        synchronize!(report, present, child)
    end
    return
end

function render!(report, fig::Figure)
    present = Set{String}()
    synchronize!(report, present, fig.scene)
    for id in setdiff(keys(PLOTS), present)
        delete_atom!(id, PLOTS[id])
    end
    for id in setdiff(SCENES, present)
        delete!(SCENES, id); send("delete_scene", id)
    end
    FRAME[] = take!(BUFFER)
    return
end
frame() = FRAME[]

include("screen.jl")

# Makie's glyph atlas with its usual fonts and markers becomes part of the module: rendering a glyph is slow in the page.
const ATLAS = Makie.get_texture_atlas()
setup!() = (Makie.TEXTURE_ATLASES[(2048, 64)] = ATLAS; nothing)
end
