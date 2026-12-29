# What the build records for any script. Makie's own code runs, but nothing clicks, types or moves the mouse.
# The script's callbacks do not run, they are compiled for the types they are registered with.
# Everything goes through the functions the page calls, so an error in a callback stops the build.
include("basics.jl"); include("registered.jl"); include("untyped.jl"); include("matching.jl")
page_error() = unsafe_string(Ptr{UInt8}(app_error()), app_error_length())
picture() = (app_draw(); app_length(); check("drawing"))
check(what) = (message = page_error(); isempty(message) || error("$what failed: $message"))
checked(status) = (check("a callback"); picture())
# lets the script's tasks and animations run, as the frames of a page do
# (a short tick first: animations then draw a state between their first and last)
settle(frames = 3) = for frame in 1:frames
    sleep(0.02); checked(app_tick(frame == 1 ? 0.03 : 0.15)); app_next_wake()
end

const Explorable = Union{Axis, Axis3, LScene, PolarAxis}
# blocks can hold others: in a field, in a layout of their own, or in a structure such as a tab
find_blocks!(found, seen, ::Any) = found
find_blocks!(found, seen, parts::Union{Tuple, Vector}) = foldl((found, part) -> find_blocks!(found, seen, part), parts; init = found)
find_blocks!(found, seen, layout::GridLayout) = find_blocks!(found, seen, Any[item.content for item in layout.content])
find_blocks!(found, seen, block::Makie.Block) = block in seen ? found : (push!(seen, block); push!(found, block); find_in_fields!(found, seen, block))
@static if isdefined(Makie, :TabData)
    find_blocks!(found, seen, tab::Makie.TabData) = find_in_fields!(found, seen, tab)
end
find_in_fields!(found, seen, x) = find_blocks!(found, seen, Any[getfield(x, name) for name in fieldnames(typeof(x)) if isdefined(x, name)])
all_blocks(fig::Figure) = find_blocks!(Makie.Block[], Base.IdSet{Any}(), Any[fig.content; fig.layout])
blocks_of(T) = filter(block -> block isa T, all_blocks(FIG[]))

function select_each_type(menu)
    options = length(menu.options[])
    chosen = menu.i_selected[]                                   # the script gets values of all these types
    for option in unique(i -> typeof(Makie.optionvalue(menu.options[][i])), 1:options)
        menu.i_selected[] = option; unrecorded(collect_listeners!)
    end
    return menu.i_selected[] = chosen
end

# Makie creates the mesh of the zoom rectangle when it is first used, to make axes cheaper
function create_selection_mesh!(axis)
    for (_, interaction) in values(Makie.interactions(axis))
        interaction isa Makie.RectangleZoom && Makie.initialize_selection_mesh!(interaction, axis)
    end
    return
end

# Tick labels are plain or rich text depending on the range an axis shows, so every app gets both.
# Any other kind of text has to be in the figure.
const LABELS = (["1"], [rich("10", superscript("5"))], Any["1"], Any[rich("10", superscript("5"))])
tick_position(conversion, x) = x
tick_position(conversion::Makie.DateTimeConversion, x) = Makie.number_to_date(conversion.type[], x)
function show_text_types!(axis::Axis)
    limits = axis.finallimits[]
    for (index, ticks) in enumerate((axis.xticks, axis.yticks))
        center = tick_position(axis.scene.conversions[index], minimum(limits)[index] + widths(limits)[index] / 2)
        before = ticks[]
        for labels in LABELS
            attempt(() -> (ticks[] = ([center], labels); picture()), "showing $(typeof(labels))")
        end
        ticks[] = before
    end
    return
end

# which of Makie's date formats an axis uses also depends on its range
has_dates(axis::Axis) = any(index -> axis.scene.conversions[index] isa Makie.DateTimeConversion, 1:2)
function format_dates()
    ticks = Makie.DateTimeTicks()
    for name in fieldnames(Makie.DateTimeTicks)
        format = getfield(ticks, name)
        format isa Makie.Dates.DateFormat && Base.invokelatest(Makie.Dates.format, Makie.Dates.DateTime(2020), format)
    end
    return
end

# The keys and buttons of an interaction are attributes that can hold any of these
const KEYS = Any[true, Keyboard.a, Mouse.left, Keyboard.a & Mouse.left, Keyboard.a | Mouse.left, !Keyboard.a, Makie.Exclusively(Keyboard.a), [Keyboard.a], (Keyboard.a,), Set([Keyboard.a])]
function register_keys!(parent)
    for key in KEYS
        register!(ispressed, typeof(parent), typeof(key))
        foreach(T -> register!(ispressed, typeof(parent), typeof(key), T), (Nothing, Keyboard.Button, Mouse.Button))
    end
    return
end

function waiting_for_page()
    waiting = !isempty(WhiskHost.INBOX.cond_take.waitq)
    waiting && !isdefined(Script, :sample_messages) && error("this script receives data from the page: define `sample_messages()`, a list of examples")
    return waiting
end
receive(messages) = for message in messages
    WhiskHost.deliver(message); settle(1)
end

function remove_everything!(fig)
    for axis in filter(block -> block isa Explorable, fig.content), plot in filter(plot -> plot isa Plot, copy(axis.scene.plots))
        attempt(() -> delete!(axis, plot), "removing a plot")
    end
    picture()
    for block in reverse(fig.content)
        attempt(() -> delete!(block), "removing a $(nameof(typeof(block)))")
    end
    attempt(() -> trim!(fig.layout), "trimming the layout")
    return picture()
end

"Everything Makie does with a figure: draw it, update all its parts, remove them."
function rehearse(fig)
    unrecorded(() -> (collect_figure!(fig); detach_script!(fig)))
    foreach(select_each_type, blocks_of(Menu)); foreach(create_selection_mesh!, blocks_of(Axis)); picture(); settle(5)
    unrecorded(() -> (register_graph_functions!(); foreach(register_keys!, [fig.scene; events(fig); blocks_of(Explorable)])))
    foreach(show_text_types!, blocks_of(Axis)); any(has_dates, blocks_of(Axis)) && format_dates(); picture()
    (w, h) = size(fig.scene); checked(app_resize(w + 10, h + 10)); checked(app_resize(w, h))
    vary_specs!(picture)
    for _ in 1:2
        notify_observables!(); set_inputs!(fig); update_nodes!(fig); picture()
    end
    unrecorded(() -> (collect_figure!(fig); @time match_functions!(fig)))
    return remove_everything!(fig)
end

function rehearse()
    app_init() == 0 || error("the script failed: " * page_error())
    app_width(); app_height(); app_ticks(); picture(); settle()
    messages = waiting_for_page() ? Script.sample_messages() : []
    receive(messages); receive(messages)

    rehearse(FIG[])
    for fig in (isdefined(Script, :examples) ? Script.examples() : ())       # figures with what callbacks create later
        start(fig); picture(); settle()
        rehearse(fig)
    end
    isempty(Fonts.LIST) || Fonts.write_list(Fonts.LIST)
    report_errors(); mix_numbers()
    unrecorded(() -> (print_signatures(); report_untyped()))
    for (failure, times) in FAILURES
        println(stdout, "[rehearsal] not covered, it fails natively ($times times): ", first(failure, 300))
    end
    return
end
rehearse()
