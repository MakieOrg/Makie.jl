# Standalone Vulkan viewer for RayMakie.
# Opens a GLFW window, starts an async render loop on the Screen.
# Returns the Screen — supports close(screen), colorbuffer(screen), wait(screen).

import GLFW

# Connect GLFW events to Makie's event system.
# Mirrors GLMakie's event.jl — mouse Y is flipped (GLFW top-down → Makie bottom-up),
# window_open is tracked, entered_window/unicode_input/dropped_files are forwarded.
"""
    unitsize(window, ppu) -> (w, h)

The window in Makie UNITS: its DRAWABLE in pixels, divided by `px_per_unit`.

One unit is one drawable pixel over `px_per_unit` — that is the definition every
viewport in `collect_overlay_robjs` is sized by, so it is the one the event
system has to report in. A GLFW POINT is not a unit and the two only coincide by
accident: on a Retina panel the drawable is the content scale times the window in
points, and on X11 with a scaled desktop `GetFramebufferSize == GetWindowSize`
while the content scale is still 1.45. Taking the window in points for units was
right on the first and wrong on the second, where it laid a 800x600 figure out at
1158x869 units and then the renderer multiplied every viewport by 1.45 again —
the whole GUI drawn 1.45x too large, anchored at a scaled origin.
"""
function unitsize(window::GLFW.Window, ppu::Real)
    fbw, fbh = GLFW.GetFramebufferSize(window)
    return (round(Int, fbw / ppu), round(Int, fbh / ppu))
end

"""
    unitscale(window, ppu) -> Float64

Makie units per GLFW point, for the one thing GLFW reports in points and Makie
wants in units: the cursor. Drawable pixels per point, over `px_per_unit`.
"""
function unitscale(window::GLFW.Window, ppu::Real)
    fbw, _ = GLFW.GetFramebufferSize(window)
    winw, _ = GLFW.GetWindowSize(window)
    return winw > 0 ? (Float64(fbw) / winw) / ppu : 1.0 / ppu
end

function connect_glfw_events!(screen, scene::Makie.Scene, window::GLFW.Window,
                              stop_ref::Threads.Atomic{Bool})
    events = scene.events

    # Mouse buttons
    GLFW.SetMouseButtonCallback(window, (_, button, action, _mods) -> begin
        events.mousebutton[] = Makie.MouseButtonEvent(
            Makie.Mouse.Button(Int(button)), Makie.Mouse.Action(Int(action)))
    end)

    # Keyboard
    GLFW.SetKeyCallback(window, (_, key, _scancode, action, _mods) -> begin
        key == GLFW.KEY_ESCAPE && action == GLFW.PRESS && (stop_ref[] = true)
        events.keyboardbutton[] = Makie.KeyEvent(
            Makie.Keyboard.Button(Int(key)), Makie.Keyboard.Action(Int(action)))
    end)

    # Unicode text input
    GLFW.SetCharCallback(window, (_, c) -> begin
        events.unicode_input[] = c
    end)

    # Scroll
    GLFW.SetScrollCallback(window, (_, xoff, yoff) -> begin
        events.scroll[] = (Float64(xoff), Float64(yoff))
    end)

    # Focus
    GLFW.SetWindowFocusCallback(window, (_, focused) -> begin
        events.hasfocus[] = focused
    end)
    events.hasfocus[] = GLFW.GetWindowAttrib(window, GLFW.FOCUSED)

    # Mouse enter/leave
    GLFW.SetCursorEnterCallback(window, (_, entered) -> begin
        events.entered_window[] = entered
    end)

    # Window close
    GLFW.SetWindowCloseCallback(window, (_) -> begin
        stop_ref[] = true
        events.window_open[] = false
    end)
    events.window_open[] = true

    # Drag & drop
    GLFW.SetDropCallback(window, (_, files) -> begin
        events.dropped_files[] = String.(files)
    end)

    # Window resize. UNITS, like the poll — see `unitsize`. The callback's own
    # `w, h` are points and are deliberately not used.
    GLFW.SetWindowSizeCallback(window, (_, _w, _h) -> begin
        uw, uh = unitsize(window, screen.px_per_unit)
        area = Makie.Recti(0, 0, uw, uh)
        area != events.window_area[] && (events.window_area[] = area)
    end)
end

function configure_window_inputs!(screen, scene, win::Mantle.Window, w, h, ppu)
    let (sx, _sy) = GLFW.GetWindowContentScale(win.handle)
        if sx > 0 && !isapprox(sx, ppu)
            GLFW.SetWindowSize(win.handle, w, h)       # the figure, in points
            GLFW.PollEvents()
        end
    end

    resize!(screen, size(win)...)
    sx, _ = GLFW.GetWindowContentScale(win.handle)
    sx > 0 && (screen.px_per_unit = Float32(sx))
    connect_glfw_events!(screen, scene, win.handle, screen.stop_renderloop)
    return nothing
end

function configure_window_inputs!(screen, scene, win, w, h, ppu)
    Mantle.pollwindow!(win)
    screen.px_per_unit = Mantle.canvasdensity(win)
    resize!(screen, size(win)...)
    scene.events.window_open[] = true
    # Kept for the render loop, which hands them to the scene (`poll_canvas_events!`).
    # Not here: this runs in the task that receives the page's messages, one after
    # the other. A handler of the scene can wait for what a frame holds while that
    # frame waits for an answer of the page, which is the next message.
    on(scene, Mantle.canvasevents(win); update = true) do event
        event === nothing || put!(screen.canvas_events, event)
    end
    return nothing
end

"""
Hand the scene what the page's canvas reported since the last frame, in the order it
arrived: the events of a window are polled by the loop that draws it.
"""
function poll_canvas_events!(screen, scene)
    while isready(screen.canvas_events)
        canvas_event!(screen, scene.events, take!(screen.canvas_events))
    end
    return nothing
end

const CANVAS_KEYS = Dict(
    "Escape" => GLFW.KEY_ESCAPE, "Enter" => GLFW.KEY_ENTER, "Backspace" => GLFW.KEY_BACKSPACE,
    "Delete" => GLFW.KEY_DELETE, "Space" => GLFW.KEY_SPACE, "Tab" => GLFW.KEY_TAB,
    "ArrowLeft" => GLFW.KEY_LEFT, "ArrowRight" => GLFW.KEY_RIGHT,
    "ArrowUp" => GLFW.KEY_UP, "ArrowDown" => GLFW.KEY_DOWN, "Home" => GLFW.KEY_HOME,
    "End" => GLFW.KEY_END, "PageUp" => GLFW.KEY_PAGE_UP, "PageDown" => GLFW.KEY_PAGE_DOWN,
    "ShiftLeft" => GLFW.KEY_LEFT_SHIFT, "ShiftRight" => GLFW.KEY_RIGHT_SHIFT,
    "ControlLeft" => GLFW.KEY_LEFT_CONTROL, "ControlRight" => GLFW.KEY_RIGHT_CONTROL,
    "AltLeft" => GLFW.KEY_LEFT_ALT, "AltRight" => GLFW.KEY_RIGHT_ALT,
    "MetaLeft" => GLFW.KEY_LEFT_SUPER, "MetaRight" => GLFW.KEY_RIGHT_SUPER)

function canvas_key(code::AbstractString)
    startswith(code, "Key") && ncodeunits(code) == 4 && return Int(code[end])
    startswith(code, "Digit") && ncodeunits(code) == 6 && return Int(code[end])
    return Int(get(CANVAS_KEYS, code, GLFW.KEY_UNKNOWN))
end

function canvas_event!(screen, events, event)
    kind = event[1]
    if kind == "resize"
        screen.px_per_unit = Float32(event[4])
        area = Makie.Recti(0, 0, Int(event[2]), Int(event[3]))
        events.window_area[] == area || (events.window_area[] = area)
    elseif kind == "pointer"
        events.mouseposition[] = (Float64(event[2]), Float64(event[3]))
    elseif kind == "button"
        button = event[2] == 1 ? 2 : event[2] == 2 ? 1 : Int(event[2])
        events.mousebutton[] = Makie.MouseButtonEvent(Makie.Mouse.Button(button),
                                                       Makie.Mouse.Action(Int(event[3])))
    elseif kind == "scroll"
        events.scroll[] = (Float64(event[2]), Float64(event[3]))
    elseif kind == "entered"
        events.entered_window[] = Bool(event[2])
    elseif kind == "focus"
        events.hasfocus[] = Bool(event[2])
    elseif kind == "key"
        key, text, action, modified = canvas_key(event[2]), event[3], Int(event[4]), Bool(event[5])
        key == Int(GLFW.KEY_ESCAPE) && action == 1 && (screen.stop_renderloop[] = true)
        key == Int(GLFW.KEY_UNKNOWN) || (events.keyboardbutton[] =
            Makie.KeyEvent(Makie.Keyboard.Button(key), Makie.Keyboard.Action(action)))
        action != 0 && !modified && length(text) == 1 && (events.unicode_input[] = only(text))
    end
    return nothing
end

function poll_glfw_events!(screen, scene::Makie.Scene, window::GLFW.Window)
    events = scene.events

    # Both in UNITS, which is what Makie lays a figure out in. GLFW reports the
    # window in points and the cursor in points; [`unitsize`](@ref) and
    # [`unitscale`](@ref) are the two conversions, and they go through the
    # DRAWABLE rather than assuming a point is a unit.
    #
    # This used to mix three spaces: `window_area` came from `GetFramebufferSize`
    # (PIXELS) while the cursor was flipped with `GetWindowSize` (POINTS), so on
    # a Retina panel every position Makie saw was half of where the pointer was;
    # then both were made points, which is right only where the drawable is the
    # content scale times the window.
    ppu = screen.px_per_unit
    uw, uh = unitsize(window, ppu)
    area = Makie.Recti(0, 0, uw, uh)
    area != events.window_area[] && (events.window_area[] = area)

    # Y flips from GLFW (top-down) to Makie (bottom-up), in units.
    s = unitscale(window, ppu)
    x, y = GLFW.GetCursorPos(window)
    mp = (Float64(x) * s, uh - Float64(y) * s)
    mp != events.mouseposition[] && (events.mouseposition[] = mp)
    return nothing
end

"""
    vulkan_viewer(scene; kwargs...) -> Screen

Deprecated. Use `display(scene; backend=RayMakie)` instead (opens a window automatically
when `visible=true`, which is the default).
"""
function vulkan_viewer(fig::Makie.FigureLike; kwargs...)
    return vulkan_viewer(Makie.get_scene(fig); kwargs...)
end

function vulkan_viewer(root_scene::Makie.Scene; kwargs...)
    @warn "vulkan_viewer is deprecated. Use `display(scene; backend=RayMakie)` instead." maxlog=1
    return Base.display(RayMakie.Screen(root_scene; kwargs...), root_scene)
end

"""
    wait_viewer(screen::Screen)

Block until the viewer window is closed, for a script, which has no idle REPL to run the
render and input loops in. Use this instead of `wait(screen)` for interactive windows.
"""
function wait_viewer(screen::Screen)
    task = screen.rendertask
    (screen.window === nothing || task === nothing) && return
    wait(task)
end

"""
    start_input_loop!(screen, root_scene, win) -> Task

Window events at 120 Hz, on a task of their own beside the render loop, which yields to it
whenever it waits for the GPU. Input does not wait for frames: a key or a click reaches
its listeners while a frame renders, not after it.

The tick is the render loop's, once a frame: a tick is a frame Makie can draw into, so
whatever an animation computes on it is drawn. Ticked from here, at the input rate, it
was 120 frames a second that were never drawn.
"""
start_input_loop!(screen::Screen, root_scene, win) = nothing

function start_input_loop!(screen::Screen, root_scene, win::Mantle.Window)
    return @async begin
        try
            while !screen.stop_renderloop[]
                GLFW.PollEvents()
                isopen(win) || break
                poll_glfw_events!(screen, root_scene, win.handle)
                sleep(1 / 120)
            end
        catch e
            @error "RayMakie: input loop" exception = (e, catch_backtrace())
            screen.stop_renderloop[] = true
        end
    end
end
