# The program that is compiled: the script, Makie, and the functions the page calls.
include("trimfix.jl")
using WhiskHost
"The user's script, in a module of its own: its names cannot meet those of the program."
module Script
    import ..WhiskHost
    include(ENV["MAKIE_APP"])
end
using Makie, Observables, ComputePipeline
include("page.jl")
include("fonts.jl")
include("backend.jl")
const FIG = Ref{Figure}()
const ERR = Ref{String}("")                # the errors since the page last asked

# Makie's own error display is a lot of code. The runtime's C printer needs none. It prints types only: a value in
# an error can lead to the whole figure.
printed_type(@nospecialize(x)) = ccall(:jl_, Cvoid, (Any,), typeof(x))
innermost(@nospecialize(e)) = e
innermost(e::Makie.ComputePipeline.ResolveException) = innermost(e.error)
innermost(e::TaskFailedException) = innermost(e.task.result)
place_of(@nospecialize(e)) = ""
place_of(e::Makie.ComputePipeline.ResolveException) = string("updating ", e.start.name, ": ")
summary_of(e::ErrorException) = e.msg
summary_of(::MethodError) = "no method, or not compiled into this app"
summary_of(::Core.MissingCodeError) = "not compiled into this app"
place_of_lookup(scope::Module) = string("in ", nameof(scope))
place_of_lookup(::Any) = "in a local scope"
summary_of(e::UndefVarError) = string("the name ", e.var, " is not part of this app, looked up ", isdefined(e, :scope) ? place_of_lookup(e.scope) : "somewhere")
summary_of(e::KeyError) = e.key isa Union{Symbol, String} ? "there is no key $(e.key)" : "KeyError"
summary_of(e::ArgumentError) = e.msg isa String ? e.msg : "ArgumentError"
summary_of(@nospecialize(e)) = String(nameof(typeof(e)))
details(e::MethodError) = (print_callee(getfield(e, :f)); printed_type(getfield(e, :args)))
print_callee(@nospecialize(f)) = printed_type(f)
print_callee(f::Type) = ccall(:jl_, Cvoid, (Any,), f)
details(e::Core.MissingCodeError) = ccall(:jl_, Cvoid, (Any,), e.mi)
function details(@nospecialize(e))
    printed_type(e)
    for i in 1:nfields(e)
        isdefined(e, i) && printed_type(getfield(e, i))
    end
    return
end
function report(@nospecialize(error))
    e = innermost(error)
    text = string(place_of(error)::String, summary_of(e)::String)
    occursin(text, ERR[]) || (ERR[] = isempty(ERR[]) ? text : ERR[] * "\n" * text)
    details(e)
    return
end
# An error while reporting one must not end the program.
function guard(f)
    try
        f()
        return Cint(0)
    catch error
        try
            report(error)
        catch
            ERR[] = "an error that could not be shown"
        end
        return Cint(1)
    end
end

# what the script defined, as opposed to Makie or this program
script_function(f) = f
script_function(f::Union{Observables.OnAny, Observables.MapCallback}) = f.f
script_function(f::ComputePipeline.MapFunctionWrapper) = f.user_func
is_from_script(f) = is_inside(parentmodule(typeof(script_function(f))), Script)
is_inside(part::Module, whole::Module) = part === whole || (parentmodule(part) !== part && is_inside(parentmodule(part), whole))

function start(fig::Figure)
    FIG[] = Page.start!(fig)
    Backend.open_screen!(fig)
    return
end
Base.@ccallable app_init()::Cint = guard(() -> (TrimFix.repair!(); Fonts.load!(); Backend.setup!(); start(Script.make_app())))
Base.@ccallable app_mouse(kind::Int64, x::Float64, y::Float64)::Cint = guard(() -> Page.mouse!(FIG[], Int(kind), x, y))
Base.@ccallable app_key(code::Int64, action::Int64)::Cint = guard(() -> Page.key!(FIG[], Int(code), Int(action)))
Base.@ccallable app_text(kind::Int64, character::Int64)::Cint = guard(() -> Page.text!(FIG[], Int(kind), Char(character)))
Base.@ccallable app_resize(width::Int64, height::Int64)::Cint = guard(() -> resize!(FIG[], Int(width), Int(height)))
Base.@ccallable app_tick(dt::Float64)::Cint = guard(() -> (Page.tick!(FIG[], dt); Page.run_tasks!()))
"Does the script listen to `events(fig).tick`? Then it gets one for every frame, as in a window."
Base.@ccallable app_ticks()::Cint = any(listener -> is_from_script(last(listener)), events(FIG[]).tick.listeners)
Base.@ccallable app_next_wake()::Int64 = Page.next_wake()
Base.@ccallable app_draw()::Ptr{Cvoid} = (guard(() -> Backend.render!(report, FIG[])); pointer(Backend.frame()))
Base.@ccallable app_length()::Int64 = Int64(length(Backend.frame()))
Base.@ccallable app_width()::Int64 = Int64(size(FIG[].scene)[1])
Base.@ccallable app_height()::Int64 = Int64(size(FIG[].scene)[2])
const SHOWN = Ref{String}("")
Base.@ccallable app_error()::Ptr{Cvoid} = (SHOWN[] = ERR[]; ERR[] = ""; pointer(SHOWN[]))
Base.@ccallable app_error_length()::Int64 = Int64(ncodeunits(SHOWN[]))
