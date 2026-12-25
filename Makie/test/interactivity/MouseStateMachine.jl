using Makie: Mouse, MouseButtonEvent
using Random: MersenneTwister

@testset "mouse state machine" begin
    scene = Scene(size = (800, 600))
    e = events(scene)
    bbox = Observable(Rect2(200, 200, 400, 300))
    msm = addmouseevents!(scene, bbox, priority = typemax(Int))
    eventlog = MouseEvent[]
    on(
        x -> begin
            push!(eventlog, x); false
        end, msm.obs
    )

    e.mouseposition[] = (0, 200)
    @test isempty(eventlog)

    # move inside
    e.mouseposition[] = (300, 200)
    @test length(eventlog) == 1
    @test eventlog[1].type == MouseEventTypes.enter
    @test eventlog[1].px == Point2f(300, 200)
    @test eventlog[1].prev_px == Point2f(0, 200)
    empty!(eventlog)

    # over
    e.mouseposition[] = (300, 300)
    @test length(eventlog) == 1
    @test eventlog[1].type == MouseEventTypes.over
    @test eventlog[1].px == Point2f(300, 300)
    @test eventlog[1].prev_px == Point2f(300, 200)
    empty!(eventlog)

    for button in (:left, :middle, :right)
        # click
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.press)
        e.mouseposition[] = (301, 301) # small mouse deviations with pressed button shouldn't register as a drag and prohibit a click
        e.mouseposition[] = (300, 300)
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.release)
        @test length(eventlog) == 3
        for (i, t) in enumerate(
                (
                    getfield(MouseEventTypes, Symbol(button, :down)),
                    getfield(MouseEventTypes, Symbol(button, :click)),
                    getfield(MouseEventTypes, Symbol(button, :up)),
                )
            )
            @test eventlog[i].type == t
            @test eventlog[i].px == Point2f(300, 300)
            @test eventlog[i].prev_px == Point2f(300, 300)
        end
        empty!(eventlog)

        # doubleclick
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.press)
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.release)
        @test length(eventlog) == 3
        for (i, t) in enumerate(
                (
                    getfield(MouseEventTypes, Symbol(button, :down)),
                    getfield(MouseEventTypes, Symbol(button, :doubleclick)),
                    getfield(MouseEventTypes, Symbol(button, :up)),
                )
            )
            @test eventlog[i].type == t
            @test eventlog[i].px == Point2f(300, 300)
            @test eventlog[i].prev_px == Point2f(300, 300)
        end
        empty!(eventlog)

        # triple click = click
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.press)
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.release)
        @test length(eventlog) == 3
        for (i, t) in enumerate(
                (
                    getfield(MouseEventTypes, Symbol(button, :down)),
                    getfield(MouseEventTypes, Symbol(button, :click)),
                    getfield(MouseEventTypes, Symbol(button, :up)),
                )
            )
            @test eventlog[i].type == t
            @test eventlog[i].px == Point2f(300, 300)
            @test eventlog[i].prev_px == Point2f(300, 300)
        end
        empty!(eventlog)

        # drag
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.press)
        e.mouseposition[] = (500, 300)
        e.mouseposition[] = (700, 200)
        e.mousebutton[] = MouseButtonEvent(getfield(Mouse, button), Mouse.release)
        @test length(eventlog) == 6
        prev_px = Point2f[(300, 300), (300, 300), (300, 300), (500, 300), (700, 200), (700, 200)]
        px = Point2f[(300, 300), (500, 300), (500, 300), (700, 200), (700, 200), (700, 200)]
        for (i, t) in enumerate(
                (
                    getfield(MouseEventTypes, Symbol(button, :down)),
                    getfield(MouseEventTypes, Symbol(button, :dragstart)),
                    getfield(MouseEventTypes, Symbol(button, :drag)),
                    getfield(MouseEventTypes, Symbol(button, :drag)),
                    getfield(MouseEventTypes, Symbol(button, :dragstop)),
                    getfield(MouseEventTypes, :out),
                    # TODO this is kinda missing an "up outside"
                )
            )
            @test eventlog[i].type == t
            @test eventlog[i].px == px[i]
            @test eventlog[i].prev_px == prev_px[i]
        end
        e.mouseposition[] = (300, 300)
        empty!(eventlog)
    end

    # Releasing another button leaves the current gesture active.
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.release)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test length(eventlog) == 3
    @test eventlog[1].type == MouseEventTypes.leftdown
    @test eventlog[2].type == MouseEventTypes.leftclick
    @test eventlog[3].type == MouseEventTypes.leftup
    empty!(eventlog)

    # Releasing another button after the gesture ended does not emit another up.
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.release)
    @test getproperty.(eventlog, :type) == [
        MouseEventTypes.leftdown, MouseEventTypes.leftdoubleclick, MouseEventTypes.leftup,
    ]
    empty!(eventlog)

    # An unrelated press and release do not interrupt a drag.
    e.mouseposition[] = (300, 300)
    empty!(eventlog)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (350, 350)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.press)
    e.mouseposition[] = (350, 400)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.release)
    e.mouseposition[] = (400, 400)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test length(eventlog) == 7
    @test eventlog[1].type == MouseEventTypes.leftdown
    @test eventlog[2].type == MouseEventTypes.leftdragstart
    @test eventlog[3].type == MouseEventTypes.leftdrag
    @test eventlog[4].type == MouseEventTypes.leftdrag
    @test eventlog[5].type == MouseEventTypes.leftdrag
    @test eventlog[6].type == MouseEventTypes.leftdragstop
    @test eventlog[7].type == MouseEventTypes.leftup
    @test eventlog[1].px == Point2f(300, 300)
    @test eventlog[2].px == Point2f(350, 350)
    @test eventlog[3].px == Point2f(350, 350)
    @test eventlog[4].px == Point2f(350, 400)
    @test eventlog[5].px == Point2f(400, 400)
    @test eventlog[6].px == Point2f(400, 400)
    @test eventlog[7].px == Point2f(400, 400)
    empty!(eventlog)
end

@testset "Raw listeners and mouse targets share priority and registration order" begin
    root = Scene(size = (100, 100))
    child = Scene(root)
    e = events(root)
    trace = Symbol[]
    on(root, e.mousebutton; priority = 1) do _
        push!(trace, :raw_first)
        return Consume(false)
    end
    target = addmouseevents!(child; priority = 1)
    onmouseleftdown(target) do _
        push!(trace, :target_down)
        return Consume(true)
    end
    onmouseleftup(target) do _
        push!(trace, :target_up)
        return Consume(false)
    end
    on(root, e.mousebutton; priority = 1) do _
        push!(trace, :raw_last)
        return Consume(false)
    end

    e.mouseposition[] = (50.0, 50.0)
    @test setindex!(e.mousebutton, MouseButtonEvent(Mouse.left, Mouse.press))
    @test trace == [:raw_first, :target_down]
    empty!(trace)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test trace == [:raw_first, :target_up, :raw_last]
end

@testset "A consumed release ends the gesture" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    consume_release = Ref(true)
    on(scene, e.mousebutton; priority = 2) do event
        return Consume(consume_release[] && event.action == Mouse.release)
    end
    target = addmouseevents!(scene; priority = 1)
    trace = MouseEventTypes.MouseEventType[]
    on(target.obs) do event
        push!(trace, event.type)
        return Consume(false)
    end

    e.mouseposition[] = (25.0, 25.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (40.0, 40.0)
    @test last(trace) == MouseEventTypes.leftdrag
    empty!(trace)

    @test setindex!(e.mousebutton, MouseButtonEvent(Mouse.left, Mouse.release))
    e.mouseposition[] = (45.0, 45.0)
    @test !any(in((MouseEventTypes.leftdrag, MouseEventTypes.leftdragstop, MouseEventTypes.leftclick, MouseEventTypes.leftup)), trace)

    consume_release[] = false
    empty!(trace)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test trace == [MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup]
end

@testset "Press and release hit-test the current target geometry" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    outside = Rect2f(60, 60, 30, 30)
    inside = Rect2f(10, 10, 30, 30)
    bbox = Observable(outside)
    target = addmouseevents!(scene, bbox)
    clicks = Ref(0)
    downs = Ref(0)
    onmouseleftclick(_ -> (clicks[] += 1), target)
    onmouseleftdown(_ -> (downs[] += 1), target)

    e.mouseposition[] = (25.0, 25.0)
    bbox[] = inside
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test downs[] == 1
    @test clicks[] == 1

    e.tick[] = Makie.Tick(Makie.OneTimeRenderTick, 1, 1.0, 0.0)
    e.mouseposition[] = (26.0, 26.0)
    previous_downs = downs[]
    previous_clicks = clicks[]
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    @test downs[] == previous_downs + 1
    bbox[] = outside
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test clicks[] == previous_clicks
end

@testset "Hiding a target in a drag-start callback cancels that drag" begin
    root = Scene(size = (100, 100))
    ancestor = Scene(root)
    scene = Scene(ancestor)
    e = events(root)
    target = addmouseevents!(scene)
    starts = Ref(0)
    moves = Ref(0)
    stops = Ref(0)
    onmouseleftdragstart(target) do _
        starts[] += 1
        ancestor.visible[] = false
        ancestor.visible[] = true
        return Consume(false)
    end
    onmouseleftdrag(_ -> (moves[] += 1), target)
    onmouseleftdragstop(_ -> (stops[] += 1), target)

    e.mouseposition[] = (25.0, 25.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (35.0, 35.0)
    @test starts[] == 1
    @test moves[] == 0
    e.mouseposition[] = (45.0, 45.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test (starts[], moves[], stops[]) == (1, 0, 0)
end

@testset "Independent event streams in the same scene tree" begin
    root = Scene(size = (100, 100))
    child = Scene(root; events = Makie.Events())
    clicks = [0, 0]
    for (i, scene) in enumerate((root, child))
        target = addmouseevents!(scene)
        onmouseleftclick(_ -> (clicks[i] += 1), target)
        events(scene).mouseposition[] = (25.0, 25.0)
        events(scene).mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    end

    events(child).mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test clicks == [0, 1]
    events(root).mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test clicks == [1, 1]
end

@testset "A drag continues outside its scene's clipped viewport" begin
    root = Scene(size = (100, 100))
    parent = Scene(root; viewport = Rect2i(10, 10, 40, 40))
    child = Scene(parent; viewport = Rect2i(20, 20, 60, 60))
    e = events(root)
    target = addmouseevents!(child)
    e.mouseposition[] = (30.0, 30.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)

    e.mouseposition[] = (60.0, 60.0)
    @test !is_mouseinside(child)
    @test target.obs[].type == MouseEventTypes.leftdrag
    drag_stops = Ref(0)
    onmouseleftdragstop(_ -> (drag_stops[] += 1), target)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test drag_stops[] == 1
end

@testset "Events track the gesture that owns the pointer" begin
    e = Makie.Events()
    @test !Makie.mousegesture_active(e)
    active_at_start = Bool[]
    on(_ -> push!(active_at_start, Makie.mousegesture_active(e)), e.mousegesture)
    e.mouseposition[] = (10.0, 10.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    gesture = e.mousegesture[]
    @test Makie.mousegesture_active(e)
    @test active_at_start == [true]
    @test (gesture.button, gesture.origin, gesture.dragged) == (Mouse.left, Point2f(10), false)

    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.press)
    @test e.mousegesture[] === gesture
    e.mouseposition[] = (11.0, 11.0)
    @test !gesture.dragged
    e.mouseposition[] = (12.0, 12.0)
    @test gesture.dragged
    e.mouseposition[] = (10.0, 10.0)
    @test gesture.dragged

    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test !Makie.mousegesture_active(e)
    e.mouseposition[] = (50.0, 50.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.right, Mouse.release)
    @test e.mousegesture[] === gesture

    e.mousebutton[] = MouseButtonEvent(Mouse.button_4, Mouse.press)
    @test e.mousegesture[] === gesture
    e.mousebutton[] = MouseButtonEvent(Mouse.middle, Mouse.press)
    @test e.mousegesture[] !== gesture
    @test (e.mousegesture[].button, e.mousegesture[].origin) == (Mouse.middle, Point2f(50))
end

# Events of a target on `scene`, as a list of their types
function traced_target(scene, area...; kwargs...)
    target = addmouseevents!(scene, area...; kwargs...)
    trace = MouseEventTypes.MouseEventType[]
    on(target.obs) do event
        push!(trace, event.type)
        return Consume(false)
    end
    return target, trace
end

@testset "A drag that another listener consumed does not end in a click" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    on(_ -> Consume(true), scene, e.mouseposition; priority = 2)
    _, trace = traced_target(scene; priority = 1)

    e.mouseposition[] = (25.0, 25.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (60.0, 60.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test trace == [MouseEventTypes.leftdown, MouseEventTypes.leftup]

    empty!(trace)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test trace == [MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup]
end

@testset "A release does not complete a press from an earlier gesture" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    consume = Ref(false)
    on(_ -> Consume(consume[]), scene, e.mousebutton; priority = 2)
    _, trace = traced_target(scene; priority = 1)

    e.mouseposition[] = (25.0, 25.0)
    empty!(trace)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    consume[] = true
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    @test trace == [MouseEventTypes.leftdown, MouseEventTypes.cancel]
    consume[] = false
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test trace == [MouseEventTypes.leftdown, MouseEventTypes.cancel, MouseEventTypes.over, MouseEventTypes.leftup]
end

@testset "A repeated press of the gesture's button does not restart it" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    _, trace = traced_target(scene)
    e.mouseposition[] = (25.0, 25.0)
    empty!(trace)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test trace == [MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup]
end

@testset "Buttons beyond the first three leave targets hovering" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    _, trace = traced_target(scene)
    e.mouseposition[] = (25.0, 25.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.button_4, Mouse.press)
    e.mouseposition[] = (26.0, 26.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.button_4, Mouse.release)
    @test trace == [MouseEventTypes.enter, MouseEventTypes.over]
end

@testset "Hover pauses during a gesture and resumes with its release" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    _, pressed = traced_target(scene, Observable(Rect2f(0, 0, 40, 40)))
    _, crossed = traced_target(scene, Observable(Rect2f(50, 0, 40, 40)))
    _, ended_on = traced_target(scene, Observable(Rect2f(0, 50, 40, 40)))

    e.mouseposition[] = (20.0, 20.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (70.0, 20.0)
    e.mouseposition[] = (20.0, 70.0)
    @test crossed == [MouseEventTypes.downoutside]
    @test ended_on == [MouseEventTypes.downoutside]
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test pressed == [
        MouseEventTypes.enter, MouseEventTypes.leftdown, MouseEventTypes.leftdragstart,
        MouseEventTypes.leftdrag, MouseEventTypes.leftdrag, MouseEventTypes.leftdragstop, MouseEventTypes.out,
    ]
    @test crossed == [MouseEventTypes.downoutside]
    @test ended_on == [MouseEventTypes.downoutside, MouseEventTypes.enter, MouseEventTypes.leftup]
    e.mouseposition[] = (21.0, 71.0)
    @test last(ended_on) == MouseEventTypes.over
end

@testset "An up for a press that started elsewhere leaves the release to the press" begin
    scene = Scene(size = (100, 100))
    e = events(scene)
    # Runs first and consumes its `up`, like a Button.
    ended_on = addmouseevents!(scene, Observable(Rect2f(50, 0, 40, 40)); priority = 2)
    onmouseleftup(_ -> Consume(true), ended_on)
    _, pressed = traced_target(scene, Observable(Rect2f(0, 0, 40, 40)))

    e.mouseposition[] = (20.0, 20.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (70.0, 20.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test pressed[(end - 1):end] == [MouseEventTypes.leftdragstop, MouseEventTypes.out]
end

@testset "A scene that captures the mouse cancels gestures outside it" begin
    root = Scene(size = (100, 100))
    e = events(root)
    cover = Scene(root; visible = false)
    cover.captures_mouse = true
    unrelated = Scene(root; viewport = Rect2i(80, 80, 10, 10))
    _, covered = traced_target(Scene(root))
    _, inside = traced_target(Scene(cover))

    e.mouseposition[] = (25.0, 25.0)
    empty!(covered)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    unrelated.visible[] = false
    @test covered == [MouseEventTypes.leftdown]
    cover.visible[] = true
    cover.visible[] = false
    @test covered == [MouseEventTypes.leftdown, MouseEventTypes.cancel]
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test covered == [MouseEventTypes.leftdown, MouseEventTypes.cancel, MouseEventTypes.over, MouseEventTypes.leftup]
    @test inside == [MouseEventTypes.downoutside]

    cover.visible[] = true
    empty!(inside)
    e.tick[] = Makie.Tick(Makie.OneTimeRenderTick, 1, 1.0, 0.0)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    unrelated.visible[] = true
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test inside == [MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup]
    @test last(covered) == MouseEventTypes.out
end

@testset "Hiding scenes in a click callback only cancels the targets on them" begin
    root = Scene(size = (100, 100))
    e = events(root)
    hidden_scene = Scene(root)
    unrelated = Scene(root)
    first_target = addmouseevents!(Scene(root))
    _, hidden = traced_target(hidden_scene)
    _, kept = traced_target(Scene(root))
    onmouseleftclick(first_target) do _
        hidden_scene.visible[] = false
        unrelated.visible[] = false
        return Consume(false)
    end

    e.mouseposition[] = (25.0, 25.0)
    empty!(hidden)
    empty!(kept)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test hidden == [MouseEventTypes.leftdown, MouseEventTypes.cancel, MouseEventTypes.out]
    @test kept == [MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup]
end

# What a target has reported so far: `:idle`, `:pressed`, `:dragging`, and after a
# click or drag stop `:clicked` or `:stopped` until `up` or `out` follows.
mutable struct TargetProtocol
    stage::Symbol
    button::Mouse.Button
    inside::Bool
end

function split_event(type::MouseEventTypes.MouseEventType)
    name = string(type)
    for button in (Mouse.left, Mouse.right, Mouse.middle)
        startswith(name, string(button)) && return Symbol(chopprefix(name, string(button))), button
    end
    return Symbol(name), Mouse.none
end

# Whether `type` may follow what the target reported before, while `input` is
# dispatched for a gesture of `gesture_button` that has `dragged` or not.
function follows_protocol!(p::TargetProtocol, type, input, gesture_button, dragged, target)
    kind, button = split_event(type)
    scene = target.scene
    over = Makie.pointer_over(target)
    active = Makie.mousegesture_active(events(scene))
    releases = input == (:release, p.button)
    hovers = p.stage === :idle && first(input) in (:move, :release) && !active
    drags = input == (:move, Mouse.none) && active && Makie.receives_events(scene)
    allowed, stage, inside = if kind === :enter
        hovers && !p.inside && over, :idle, true
    elseif kind === :over
        hovers && p.inside && over, :idle, true
    elseif kind === :out
        !over && ((hovers && p.inside) || (releases && p.stage in (:pressed, :stopped))), :idle, false
    elseif kind === :downoutside
        p.stage === :idle && input == (:press, gesture_button) && !over, :idle, p.inside
    elseif kind === :down
        p.stage === :idle && input == (:press, button) && button == gesture_button && over, :pressed, true
    elseif kind === :dragstart
        p.stage === :pressed && drags && dragged, :dragging, true
    elseif kind === :drag
        p.stage === :dragging && drags, :dragging, true
    elseif kind === :dragstop
        p.stage === :dragging && releases, :stopped, p.inside
    elseif kind in (:click, :doubleclick)
        p.stage === :pressed && releases && !dragged && over, :clicked, true
    elseif kind === :up
        own = releases && (p.stage in (:stopped, :clicked) || (p.stage === :pressed && dragged))
        # A release over the target also reports `up` if the press started elsewhere.
        elsewhere = p.stage === :idle && input == (:release, gesture_button)
        (own || elsewhere) && button == last(input) && over, :idle, true
    else
        kind === :cancel && p.stage in (:pressed, :dragging), :idle, p.inside
    end
    allowed &= button in (Mouse.none, p.button) || kind in (:down, :up)
    kind === :down && (p.button = button)
    p.stage, p.inside = stage, inside
    return allowed
end

@testset "Random input keeps the events of every target consistent" begin
    # Input from seed 1 happens to contain no right double click
    rng = MersenneTwister(2)
    # Separate from `rng`, so that the input does not depend on how many events the targets report
    consume_rng = MersenneTwister(1)
    root = Scene(size = (100, 100))
    e = events(root)
    hidden = Scene(root)
    cover = Scene(root; visible = false)
    cover.captures_mouse = true
    consume = Ref(false)
    on(_ -> Consume(consume[]), root, e.mousebutton; priority = 2)
    on(_ -> Consume(consume[]), root, e.mouseposition; priority = 2)
    target_consumes = Ref(true)
    targets = [
        addmouseevents!(Scene(root)),
        addmouseevents!(hidden, Observable(Rect2f(20, 20, 40, 40))),
        addmouseevents!(Scene(cover)),
    ]

    # The input that is dispatched, and the gesture it belongs to
    input = Ref((:move, Mouse.none))
    pressed = Set{Mouse.Button}()
    gesture_button = Ref(Mouse.none)
    origin = Ref(Point2f(0))
    dragged = Ref(false)
    violations = Any[]
    seen = Set{MouseEventTypes.MouseEventType}()
    traces = [MouseEventTypes.MouseEventType[] for _ in targets]
    protocols = [TargetProtocol(:idle, Mouse.none, false) for _ in targets]
    for (i, target) in enumerate(targets)
        protocol = protocols[i]
        on(target.obs) do event
            push!(seen, event.type)
            push!(traces[i], event.type)
            stage = protocol.stage
            follows_protocol!(protocol, event.type, input[], gesture_button[], dragged[], target) ||
                push!(violations, (target = i, stage, event = event.type, input = input[]))
            # The first target sometimes keeps an event from the others
            return Consume(i == 1 && target_consumes[] && rand(consume_rng) < 0.1)
        end
    end

    time = 0.0
    for step in 1:50_000
        consume[] = rand(rng) < 0.1
        choice = rand(rng, 1:10)
        if choice <= 4
            input[] = (:move, Mouse.none)
            position = rand(rng, ((30.0, 30.0), (31.0, 30.0), (50.0, 50.0), (90.0, 90.0)))
            dragged[] |= gesture_button[] in pressed && norm(Point2f(position) - origin[]) >= 2
            e.mouseposition[] = position
        elseif choice <= 8
            button = rand(rng, (Mouse.left, Mouse.left, Mouse.right, Mouse.middle, Mouse.button_4))
            if button in pressed
                input[] = (:release, button)
                delete!(pressed, button)
                e.tick[] = Makie.Tick(Makie.OneTimeRenderTick, step, time += 0.3 * rand(rng), 0.0)
                e.mousebutton[] = MouseButtonEvent(button, Mouse.release)
            else
                input[] = (:press, button)
                if button != Mouse.button_4 && !(gesture_button[] in pressed)
                    gesture_button[], origin[], dragged[] = button, Point2f(e.mouseposition[]), false
                end
                push!(pressed, button)
                e.mousebutton[] = MouseButtonEvent(button, Mouse.press)
            end
        else
            input[] = (:scene, Mouse.none)
            scene = choice == 9 ? hidden : cover
            scene.visible[] = !scene.visible[]
        end
        gesture = e.mousegesture[]
        (gesture.button, gesture.dragged, e.mousebuttonstate) == (gesture_button[], dragged[], pressed) ||
            push!(violations, (; step, gesture, pressed = copy(pressed)))
        # Every target finished what the input started, and none keeps the active
        # gesture on a scene that stopped receiving events.
        for (i, target) in enumerate(targets)
            stage = protocols[i].stage
            can_hold = !Makie.mousegesture_active(e) || Makie.receives_events(target.scene)
            stage === :idle || (stage in (:pressed, :dragging) && can_hold) ||
                push!(violations, (; step, target = i, stage, input = input[]))
        end
    end
    @test isempty(violations)
    @test isempty(setdiff(instances(MouseEventTypes.MouseEventType), seen))

    # Every target still completes a click afterwards
    consume[] = false
    target_consumes[] = false
    for button in collect(pressed)
        e.mousebutton[] = MouseButtonEvent(button, Mouse.release)
    end
    hidden.visible[] = true
    for (visible, clicked) in ((false, 1:2), (true, 3:3))
        cover.visible[] = visible
        e.tick[] = Makie.Tick(Makie.OneTimeRenderTick, 0, time += 1.0, 0.0)
        e.mouseposition[] = (30.0, 30.0)
        foreach(empty!, traces)
        e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
        e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
        expected = [MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup]
        @test all(trace -> length(trace) >= 3 && trace[(end - 2):end] == expected, traces[clicked])
    end
end

@testset "double click interval is measured in tick time" begin
    scene = Scene(size = (800, 600))
    e = events(scene)
    msm = addmouseevents!(scene, Observable(Rect2(200, 200, 400, 300)), priority = typemax(Int))
    e.mouseposition[] = (300, 300)
    eventtypes = MouseEventTypes.MouseEventType[]
    on(msm.obs) do event
        push!(eventtypes, event.type)
        return false
    end

    function click_at_tick_time(t)
        e.tick[] = Makie.Tick(Makie.OneTimeRenderTick, 0, t, 0.0)
        e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
        return e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    end

    click_at_tick_time(1.0)
    click_at_tick_time(1.5)
    click_at_tick_time(1.6)
    click_at_tick_time(0.0)
    @test eventtypes == [
        MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup,
        MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup,
        MouseEventTypes.leftdown, MouseEventTypes.leftdoubleclick, MouseEventTypes.leftup,
        MouseEventTypes.leftdown, MouseEventTypes.leftclick, MouseEventTypes.leftup,
    ]
end

@testset "double clicks between two frames of a window" begin
    scene = Scene(size = (800, 600))
    e = events(scene)
    msm = addmouseevents!(scene, Observable(Rect2(200, 200, 400, 300)))
    e.mouseposition[] = (300, 300)
    double_clicks = Ref(0)
    onmouseleftdoubleclick(_ -> double_clicks[] += 1, msm)
    function click_twice(tick_time, delay)
        e.tick[] = Makie.Tick(Makie.RegularRenderTick, 1, tick_time, 1.0)
        for _ in 1:2
            e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
            e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
            sleep(delay)
        end
        return
    end

    click_twice(1.0, 0.3)
    @test double_clicks[] == 0
    click_twice(3.0, 0.01)
    @test double_clicks[] == 1
end

@testset "Mouse positions in an offset viewport" begin
    root = Scene(size = (800, 600))
    viewport = Rect2i(100, 50, 400, 300)
    # A bounding box is relative to the viewport of its scene, or in window
    # pixels for a window-absolute pixel camera as block scenes use.
    scene = Scene(root; viewport)
    pixelscene = Scene(root; viewport, camera = campixel!)
    blockscene = Scene(root; viewport)
    campixel!(blockscene; absolute = true)
    box = addmouseevents!(scene, Observable(Rect2(50, 50, 20, 20)))
    pixelbox = addmouseevents!(pixelscene, Observable(Rect2(50, 50, 20, 20)))
    blockbox = addmouseevents!(blockscene, Observable(Rect2(150, 100, 20, 20)))
    # The pointer is inside this box in window pixels, but not relative to the scene.
    windowbox = addmouseevents!(scene, Observable(Rect2(150, 100, 20, 20)))
    whole = addmouseevents!(scene)
    handles = (box, pixelbox, blockbox, whole)
    e = events(root)

    e.mouseposition[] = (160, 110)
    @test all(h -> h.obs[].type == MouseEventTypes.enter, handles)
    @test all(h -> h.obs[].px == Point2f(60, 60), handles)
    @test box.obs[].data == whole.obs[].data
    @test pixelbox.obs[].data ≈ Point2d(60, 60)
    @test blockbox.obs[].data ≈ Point2d(160, 110)
    @test windowbox.obs[].type == MouseEventTypes.out
    @test windowbox.obs[].t == 0

    e.mouseposition[] = (165, 115)
    @test all(h -> h.obs[].type == MouseEventTypes.over, handles)
    @test all(h -> h.obs[].px == Point2f(65, 65), handles)
    @test all(h -> h.obs[].prev_px == Point2f(60, 60), handles)
end

@testset "A handle follows its bounding box and the viewport of its scene" begin
    root = Scene(size = (800, 600))
    scene = Scene(root; viewport = Rect2i(0, 0, 100, 100))
    bbox = Observable(Rect2f(0, 0, 50, 50))
    box = addmouseevents!(scene, bbox)
    whole = addmouseevents!(scene)
    e = events(root)
    entered = Symbol[]
    onmouseenter(_ -> (push!(entered, :box); Consume(false)), box)
    onmouseenter(_ -> (push!(entered, :whole); Consume(false)), whole)

    e.mouseposition[] = (300, 300)
    @test isempty(entered)

    scene.viewport[] = Rect2i(250, 250, 100, 100)
    e.mouseposition[] = (301, 301)
    @test entered == [:whole]

    bbox[] = Rect2f(30, 30, 50, 50)
    e.mouseposition[] = (302, 302)
    @test entered == [:whole, :box]
end
