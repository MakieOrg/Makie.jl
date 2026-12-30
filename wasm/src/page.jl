# What a page needs besides the picture: input, the clock and tasks.
module Page
using Makie

function mouse!(fig::Figure, kind::Int, x::Float64, y::Float64)
    e = events(fig); H = Float64(widths(viewport(fig.scene)[])[2])
    # 0 move, 3 scroll, press / release: 1 / 2 left, 4 / 5 middle, 6 / 7 right
    if kind == 3
        e.scroll[] = (x, y)
        return
    end
    e.mouseposition[] = (x, H - y)
    kind == 0 && return
    button = kind <= 2 ? Makie.Mouse.left : kind <= 5 ? Makie.Mouse.middle : Makie.Mouse.right
    action = kind in (1, 4, 6) ? Makie.Mouse.press : Makie.Mouse.release
    e.mousebutton[] = Makie.MouseButtonEvent(button, action)
    return
end
const TICKS = Ref(0); const CLOCK = Ref(0.0)
function tick!(fig::Figure, dt::Float64)          # Makie finishes some interactions a moment after the last event
    TICKS[] += 1; CLOCK[] += dt
    events(fig).tick[] = Makie.Tick(Makie.RegularRenderTick, TICKS[], CLOCK[], dt)
    return
end
# The script's tasks (`@async`, `Timer`) run here: the first round wakes those whose time has come, the second runs them.
run_tasks!() = (yield(); yield(); nothing)
const NEXT_WAKE = Ref(-1)
function consider_timer(handle::Ptr{Cvoid}, ::Ptr{Cvoid})
    ccall(:uv_handle_get_type, Cint, (Ptr{Cvoid},), handle) == Base.UV_TIMER || return
    ccall(:uv_is_active, Cint, (Ptr{Cvoid},), handle) == 0 && return
    due = Int(ccall(:uv_timer_get_due_in, UInt64, (Ptr{Cvoid},), handle))
    NEXT_WAKE[] = NEXT_WAKE[] < 0 ? due : min(NEXT_WAKE[], due)
    return
end
# milliseconds until a task or timer has to run again, -1 for never
function next_wake()
    isempty(Base.workqueue_for(Threads.threadid())) || return 0
    ccall(:uv_update_time, Cvoid, (Ptr{Cvoid},), Base.eventloop())
    NEXT_WAKE[] = -1
    ccall(:uv_walk, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), Base.eventloop(), @cfunction(consider_timer, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid})), C_NULL)
    return NEXT_WAKE[]
end
# `code`: a value of Makie.Keyboard.Button (GLFW's key codes); the page only sends valid ones
function key!(fig::Figure, code::Int, action::Int)
    events(fig).keyboardbutton[] = Makie.KeyEvent(Makie.Keyboard.Button(code), Makie.Keyboard.Action(action))
    return
end
# 0: a typed character, 1: the next one of a pasted text, 2: that text is complete
const PASTED = IOBuffer()
function text!(fig::Figure, kind::Int, character::Char)
    kind == 0 && (events(fig).unicode_input[] = character)
    kind == 1 && print(PASTED, character)
    kind == 2 && (events(fig).paste[] = String(take!(PASTED)))
    return
end
start!(fig::Figure) = (Makie.update_state_before_display!(fig); events(fig).window_open[] = true; events(fig).entered_window[] = true; fig)
end
