# Functions stored in attributes, compiled for the arguments of calls whose function the compiler does not know
const LAST_FUNCTIONS = Any[]
function_value(x) = x isa Function ? Any[x] : Any[]
function_value(x::Tuple{Function, Function}) = Any[x..., filter(!isnothing, Any[Makie.inverse_transform(f) for f in x])...]
function_value(x::Observable) = isassigned_value(x) ? function_value(x[]) : Any[]
function stored_functions(fig)
    found = Any[]
    for graph in graphs(fig), node in values(graph.outputs)
        attempt(() -> append!(found, function_value(node[])), node.name)
    end
    for block in all_blocks(fig), name in fieldnames(typeof(block))
        isdefined(block, name) && append!(found, function_value(getfield(block, name)))
    end
    for axis in blocks_of(Union{Axis, Axis3}), (_, interaction) in values(Makie.interactions(axis)), name in fieldnames(typeof(interaction))
        isdefined(interaction, name) && append!(found, function_value(getfield(interaction, name)))
    end
    for (_, observable) in REGISTERED
        append!(found, function_value(observable))
    end
    return unique(typeof, filter(f -> !is_from_script(f), found))
end
# Every method read here is inferred on its own, so Julia's limit for recursion that grows a tuple does not apply
const LONGEST_TUPLE = 32
has_long_tuple(T) = false
has_long_tuple(T::DataType) = (T <: Tuple && length(T.parameters) > LONGEST_TUPLE) || any(has_long_tuple, T.parameters)
function open_calls!(found, seen, instance)
    pending = Any[instance]
    while !isempty(pending)
        instance = pop!(pending); (instance in seen || has_long_tuple(instance.specTypes)) && continue; push!(seen, instance)
        for (code, _) in (
                try
                    Base.code_typed_by_type(instance.specTypes; optimize = true)
                catch
                    Any[]
                end
            )
            code isa Core.CodeInfo || continue
            sparams = Compiler.sptypes_from_meth_instance(instance)
            for statement in code.code
                call = call_of(statement)
                if Meta.isexpr(call, :invoke)
                    target = call.args[1] isa Core.CodeInstance ? Compiler.get_ci_mi(call.args[1]) : call.args[1]
                    target.def isa Method && push!(pending, target)
                    registered_inside!(Any[value_type_of(arg, code, sparams) for arg in call.args[2:end]])
                elseif Meta.isexpr(call, :call)
                    types = [value_type_of(arg, code, sparams) for arg in call.args]
                    first(types) in (Any, Function) && length(types) > 1 && all(is_known, types[2:end]) && push!(found, Tuple{types[2:end]...})
                end
            end
        end
    end
    return
end
function match_functions!(fig)
    functions, seen = stored_functions(fig), Set{Any}(); append!(LAST_FUNCTIONS, functions)
    for round in 1:3
        before, calls = length(SIGNATURES), Set{Any}()
        for signature in collect(SIGNATURES)
            method = Base._which(signature; raise = false)
            method === nothing || open_calls!(calls, seen, Compiler.specialize_method(method))
        end
        for f in functions, types in calls
            hasmethod(f, types) && register!(f, types.parameters...)
        end
        println(stdout, "[matching] round $round: $(length(functions)) functions, $(length(calls)) kinds of open calls, $(length(seen)) methods read, $(length(SIGNATURES) - before) signatures added")
        inside = length(SIGNATURES); register_nested!()
        println(stdout, "[matching] callbacks registered by callbacks: ", length(SIGNATURES) - inside, " new of ", length(NESTED), " ", join((first(string(first(n)), 90) for n in NESTED), " ; "))
        length(SIGNATURES) == before && break
    end
    return
end

# Callbacks that reachable code registers: a call of `on(f, observable)` tells what `f` is called with
const NESTED = Set{Any}()
content_type(T) = T isa DataType && T <: Observable ? eltype(T) : T
function registered_inside!(types)
    index = findfirst(in((typeof(Observables.on), typeof(Observables.onany))), types)
    index === nothing && return
    f, arguments... = filter(T -> !(T isa DataType && T <: Union{Scene, Plot}), types[(index + 1):end])
    isconcretetype(f) && f <: Function && !isempty(arguments) || return
    called = map(content_type, types[index] === typeof(Observables.on) ? arguments[1:1] : arguments)
    return push!(NESTED, (f, called...))
end
function register_nested!()
    for (f, called...) in NESTED
        push!(SIGNATURES, Tuple{f, map(T -> isconcretetype(T) ? T : Any, called)...})
    end
    return
end
