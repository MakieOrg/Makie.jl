# The script's callbacks do not run in the build. Where the compiler does not know the type of a value in them, it cannot
# know which method a call needs, and the call can fail in the app. So the build names these places.
using Base: Compiler

const SCRIPT_FOLDER = dirname(ENV["MAKIE_APP"])
is_known(T) = isconcretetype(T) || T === Union{} || Compiler.isType(T) || (T isa Union && all(is_known, Base.uniontypes(T)))
call_of(statement) = Meta.isexpr(statement, :(=)) ? statement.args[2] : statement
value_type_of(x, code, sparams) = x isa Expr ? Any : Compiler.widenconst(Compiler.argextype(x, code, sparams))
is_builtin(T) = T isa DataType && T <: Core.Builtin && T !== typeof(Core.invokelatest)

function script_line(code, instance, index)
    frames = Compiler.IRShow.buildLineInfoNode(code.debuginfo, instance, index)
    isempty(frames) && return nothing
    frame = last(frames)                             # the innermost: calls inside of library functions are the library's
    return startswith(string(frame.file), SCRIPT_FOLDER) ? (basename(string(frame.file)), Int(frame.line)) : nothing
end

shown(T) = T isa DataType && T <: Function && isdefined(T, :instance) ? string(nameof(T.instance)) : first(string(T), 60)
function unresolved_calls!(found, seen, instance)
    instance in seen && return
    push!(seen, instance)
    inferred = Base.code_typed_by_type(instance.specTypes; optimize = true, debuginfo = :source)
    for (code, _) in inferred
        sparams = Compiler.sptypes_from_meth_instance(instance)
        for (index, statement) in enumerate(code.code)
            call = call_of(statement)
            if Meta.isexpr(call, :invoke)
                target = call.args[1] isa Core.CodeInstance ? Compiler.get_ci_mi(call.args[1]) : call.args[1]
                target.def isa Method && is_inside(target.def.module, Script) && unresolved_calls!(found, seen, target)
            elseif Meta.isexpr(call, :call)
                types = [value_type_of(arg, code, sparams) for arg in call.args]
                (is_builtin(first(types)) || all(is_known, types)) && continue
                line = script_line(code, instance, index)
                line === nothing || push!(get!(found, line, Set{String}()), string(shown(first(types)), "(", join(("::" * shown(T) for T in types[2:end]), ", "), ")"))
            end
        end
    end
    return
end

function report_untyped()
    found, seen = Dict{Tuple{String, Int}, Set{String}}(), Set{Any}()
    for signature in SIGNATURES
        any(T -> T isa DataType && T <: Function && is_inside(parentmodule(T), Script), signature.parameters) || continue
        method = Base._which(signature; raise = false)
        method === nothing || unresolved_calls!(found, seen, Compiler.specialize_method(method))
    end
    for ((file, line), calls) in sort!(collect(found); by = first)
        source = strip(readlines(joinpath(SCRIPT_FOLDER, file))[line])
        println(stdout, "[callbacks] $file:$line may fail in the app, the types here are not known: ", join(sort!(collect(calls)), ", "), "\n    ", first(source, 150))
    end
    return isempty(found) || println(stdout, "[callbacks] a type annotation such as `slider.value[]::Int` or `observable = Observable{Int}(1)` makes them known")
end
