# julia --project=wasm wasm/test/replay.jl <script.jl> <seed> [actions]
# Operates the app at random in native Julia and writes down every call and every picture. replay.mjs makes the same
# calls in the wasm module: a picture that differs, or an error Julia does not have, is a fault of the wasm app.
include("record.jl")
using Random, InteractiveUtils
const RNG = Xoshiro(parse(Int, ARGS[2])); const ACTIONS = length(ARGS) > 2 ? parse(Int, ARGS[3]) : 150
within(r) = place(r, rand(RNG), rand(RNG))

act(block::Union{Button, Toggle, Checkbox}) = click(within(bounds(block)), string(nameof(typeof(block))))
function act(block)
    note = string(nameof(typeof(block))); p = within(bounds(block))
    kind = rand(RNG, 1:4)
    kind <= 2 && return click(p, note)
    kind == 3 && return drag(p, within(bounds(block)), note)
    mouse(0, p, note)
    return mouse(3, (0.0, rand(RNG, (-1.0, 1.0))), "scroll in $note")
end
act(slider::Union{Slider, IntervalSlider}) = drag(within(bounds(slider)), within(bounds(slider)), string(nameof(typeof(slider))))
function act(menu::Menu)
    click(within(bounds(menu)), "open Menu"); tick(0.1, "Menu")
    r = bounds(menu); option = rand(RNG, 1:length(menu.options[]))
    if rand(RNG, Bool)
        write_text(first(Makie.optionlabel(menu.options[][option]), rand(RNG, 1:4)) * rand(RNG, ("", "", "ß")), "search in Menu")
        rand(RNG, Bool) && foreach(_ -> key(259, "erase in Menu"), 1:rand(RNG, 1:5))
        rand(RNG, Bool) && return key(rand(RNG, (257, 256)), "finish search in Menu")
        option = 1
    end
    click(place(r, 0.5, 0.5 + rand(RNG, (-1, 1)) * option), "choose in Menu")
    return rand(RNG, Bool) && click((1, 1), "leave Menu")
end
const TEXTS = ("12", "3.5", "body mass > 4000", "bill depth < 17", "x", "äß∂", "-1", "body mass > 99999", "")
function act(textbox::Textbox)
    click(within(bounds(textbox)), "Textbox"); rand(RNG, Bool) && foreach(_ -> key(259, "erase in Textbox"), 1:rand(RNG, 1:20))
    rand(RNG, Bool) && (call(app_key, 341, 1); key(Int('A'), "select all in Textbox"); call(app_key, 341, 0))
    write_text(rand(RNG, TEXTS), "type in Textbox")
    return key(rand(RNG, (257, 257, 256, 263, 268)), "finish Textbox")
end
function act(axis::Union{Axis, Axis3, LScene, PolarAxis})
    r = bounds(axis); note = string(nameof(typeof(axis))); buttons = rand(RNG, BUTTONS); kind = rand(RNG, 1:8)
    kind <= 3 && return drag(within(r), within(r), "drag in $note, button $(buttons[1])", buttons)
    kind == 4 && return (p = within(r); click(p, "click in $note", buttons); rand(RNG, Bool) && click(p, "double click in $note", buttons))
    if kind == 5 || kind == 6
        mouse(0, within(r), note); y = rand(RNG, (-1.0, 1.0))
        return foreach(_ -> mouse(3, (0.0, y), "scroll in $note"), 1:rand(RNG, 1:12))
    end
    code = rand(RNG, (Int('X'), Int('Y'), 340, 341))
    call(app_key, code, 1); drag(within(r), within(r), "drag in $note with key $code", buttons); click(within(r), "click in $note with key $code")
    return call(app_key, code, 0)
end

find_blocks!(found, ::Any) = found
find_blocks!(found, blocks::AbstractArray{<:Makie.Block}) = foldl(find_blocks!, blocks; init = found)
function find_blocks!(found, block::Makie.Block)
    any(known -> known === block, found) && return found
    push!(found, block)
    return foldl(find_blocks!, Any[getfield(block, name) for name in fieldnames(typeof(block)) if isdefined(block, name)]; init = found)
end
every_block(fig) = filter(block -> !(block isa Union{Label, Colorbar, Box}), foldl(find_blocks!, copy(fig.content); init = Makie.Block[]))

call(app_init); draw("start")
for i in 1:ACTIONS
    blocks = every_block(FIG[])
    kind = rand(RNG)
    if kind < 0.8
        act(rand(RNG, blocks))
    elseif kind < 0.88
        key(rand(RNG, (32, 262, 263, 264, 265, 257, 256)), "a key")
    elseif kind < 0.9
        w, h = rand(RNG, 700:1200), rand(RNG, 500:900); call(app_resize, w, h); draw("resize")
    else
        click((rand(RNG) * size(FIG[].scene)[1], rand(RNG) * height()), "click anywhere")
    end
    for _ in 1:rand(RNG, 1:3)
        tick(rand(RNG, (0.016, 0.1, 0.5)), "tick")
    end
end
finish_recording()
