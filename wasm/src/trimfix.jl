# Works around a bug of `julia --trim` (seen in 1.13.5: staticdata.c jl_prune_idset, gf.c jl_specializations_get_linfo_).
#
# A method keeps its compiled instances in a vector. Those whose signature has no hash (it has a `Union` in it, as
# `@nospecialize(x::Union{A, B})` makes them) are stored from the back, never at index 0, and the lookup does not
# look at index 0. Trimming packs all instances to the front, so one can end up exactly there: the lookup misses
# it and Julia reports a method without code. Append such an instance once more at the end.
module TrimFix
in_module() = ccall(:jl_get_JIT, Ref{String}, ()) == "none"
const COUNT = Ref(0)
function repair!(m::Method)
    s = m.specializations
    s isa Core.SimpleVector || return
    v = s::Core.SimpleVector
    length(v) > 0 || return
    first = Core._svec_ref(v, 1)
    first isa Core.MethodInstance || return
    t = (first::Core.MethodInstance).specTypes
    while t isa UnionAll
        t = (t::UnionAll).body
    end
    t isa DataType || return
    (t::DataType).hash == 0 || return
    m.specializations = Core.svec(v..., first)
    COUNT[] += 1
    return
end
# one method that tells the nodes of the method table apart itself: dispatching on them would be dynamic
function walk(@nospecialize(node))
    if node isa Core.TypeMapEntry
        entry = node
        while true
            f = entry.func
            f isa Method && repair!(f)
            next = @atomic entry.next
            next isa Core.TypeMapEntry || break
            entry = next
        end
    elseif node isa Core.TypeMapLevel
        walk(@atomic node.arg1); walk(@atomic node.targ); walk(@atomic node.name1); walk(@atomic node.tname)
        walk(@atomic node.list); walk(@atomic node.any)
    elseif node isa Memory{Any}
        for i in 1:length(node)
            isassigned(node, i) && walk(@inbounds node[i])
        end
    end
    return
end
function repair!()
    in_module() && walk(@atomic Core.methodtable.defs)
    return COUNT[]
end
end
