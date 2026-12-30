# Runs the script ARGS[1] in native Julia and writes down every call and every picture as the recording ARGS[2].
ENV["MAKIE_APP"] = abspath(ARGS[1])
const APP = first(splitext(basename(ARGS[1])))
include(joinpath(@__DIR__, "..", "src", "main.jl"))
const FILES = mkpath(joinpath(@__DIR__, "out", "replay"))
const CALLS = open(joinpath(FILES, "$APP-$(ARGS[2]).jsonl"), "w"); const PICTURES = open(joinpath(FILES, "$APP-$(ARGS[2]).bin"), "w")

json(x::Int) = "\"$x\""; json(x::Float64) = string(x)
shown_error() = unsafe_string(Ptr{UInt8}(app_error()), app_error_length())
function call(f, arguments...)
    Base.invokelatest(f, arguments...)
    return println(CALLS, "[\"$(nameof(f))\"", map(a -> "," * json(a), arguments)..., "]")
end
const NOTED = Dict{String, String}()
function draw(note)
    problem = shown_error(); app_draw(); problem *= shown_error()
    bytes = Backend.frame(); write(PICTURES, UInt32(length(bytes)), bytes)
    println(CALLS, "[\"draw\",", isempty(problem) ? "false" : "true", ",", repr(note), "]")
    return isempty(problem) || (NOTED[problem] = note)
end

height() = Float64(size(FIG[].scene)[2])
bounds(block) = block.layoutobservables.computedbbox[]
place(r, fx, fy) = (minimum(r)[1] + fx * widths(r)[1], height() - minimum(r)[2] - fy * widths(r)[2])
mouse(kind, p, note) = (call(app_mouse, kind, Float64(p[1]), Float64(p[2])); draw(note))
tick(dt, note) = (call(app_tick, dt); draw(note))
const BUTTONS = ((1, 2), (4, 5), (6, 7))
function drag(from, to, note, (down, up) = BUTTONS[1])
    mouse(0, from, note); mouse(down, from, note)
    for t in (0.3, 1.0)
        mouse(0, from .+ t .* (to .- from), note); tick(0.016, note)
    end
    return mouse(up, to, note)
end
click(p, note, buttons = BUTTONS[1]) = (mouse(0, p, note); mouse(buttons[1], p, note); mouse(buttons[2], p, note))
key(code, note) = (call(app_key, code, 1); call(app_key, code, 0); draw(note))
write_text(text, note) = for c in text
    call(app_text, 0, Int(c)); draw(note)
end


function finish_recording()
    close(CALLS); close(PICTURES)
    for (problem, note) in NOTED
        println("NATIVE ERROR ($note): ", first(problem, 200))
    end
    return println("recorded ", APP, " ", ARGS[2], ": ", countlines(joinpath(FILES, "$APP-$(ARGS[2]).jsonl")), " calls, ", round(filesize(joinpath(FILES, "$APP-$(ARGS[2]).bin")) / 2^20; digits = 1), " MB")
end
