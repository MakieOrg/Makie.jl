using ImageClipboard

include("file-dialogue.jl")
include("hovermenu.jl")

function create_gui_legend!(fig::Figure, ax; position = :rt, title = nothing, unique = false, merge = false, kwargs...)
    plots, _ = get_labeled_plots(ax; unique, merge)
    isempty(plots) && return nothing
    if position isa Symbol
        return Legend(ax; position, title, unique, merge, kwargs...)
    else
        return Legend(gui_grid_position(fig, position, kwargs), ax, title; unique, merge, kwargs...)
    end
end

# Creates the legend once `ax` has a labeled plot. Until then a listener waits for
# one, so labeled plots added after display still get a legend, while an axis
# without labels doesn't get an empty one.
function add_gui_legend!(fig::Figure, ax)
    gui_state = fig.gui_state
    isnothing(gui_state.legend_options) && return
    isnothing(gui_state.legend) || return
    isnothing(gui_state.legend_listener) || return
    gui_state.legend = create_gui_legend!(fig, ax; gui_state.legend_options...)
    isnothing(gui_state.legend) || return
    # Stays registered until `remove_gui!` or until the axis is deleted. Removing
    # it from inside the callback would skip the next listener of the running notify.
    gui_state.legend_listener = on(ax.scene, ax.scene.onplot) do _
        isnothing(gui_state.legend) || return
        gui_state.legend = create_gui_legend!(fig, ax; gui_state.legend_options...)
        return
    end
    return
end

function gui_grid_position(fig::Figure, position, kwargs)
    haskey(kwargs, :margin) && error(
        "`margin` is only valid for overlay positioning (Symbol like :rt). For grid positions, use padding on the layout instead."
    )
    return fig[position...]
end

function create_gui_colorbar!(fig::Figure, ax, plot::AbstractPlot; position = (1, 2), kwargs...)
    cmap = try
        extract_colormap(plot)
    catch err
        err isa MissingColormapError || rethrow()
        return nothing
    end
    colorbar_attributes_complete(cmap) || return nothing
    colors = to_value(get(cmap, :dim_converted, get(cmap, :color, nothing)))
    colors isa Union{AbstractArray{<:Colorant}, Colorant, ShaderAbstractions.Sampler, AbstractPattern} && return nothing

    if position isa Symbol
        return Colorbar(ax, plot; position, kwargs...)
    else
        return Colorbar(gui_grid_position(fig, position, kwargs), plot; kwargs...)
    end
end

"""
    add_gui!(faxpl::FigureAxisPlot) -> FigureAxisPlot
    add_gui!(fig::Figure, ax, plot::Union{AbstractPlot, Nothing}) -> nothing

Add GUI elements (hover bar, legend, colorbar) to a figure.
The legend appears once the axis has a labeled plot, including plots added later.
When `plot` is `nothing`, no colorbar is added.
The GUI is only added once per figure - subsequent calls are ignored.

Options are read from:
1. Figure attributes: `Figure(; gui=true, legend=(...), colorbar=(...))`
2. Plot call: `scatter(...; figure=(; gui=true, legend=(...)))`
3. Theme: `set_theme!(Figure=(; gui=true, legend=(...)))`

## Arguments
- `faxpl`: A `FigureAxisPlot` returned from a plotting function
- Or: `fig::Figure`, `ax` (axis), `plot::AbstractPlot`

## Figure/Theme Options
- `gui`: Enable hover menu. Can be `true`, `false`, or a NamedTuple with:
  - `style`: NamedTuple with hover bar styling options
- `legend`: Legend configuration passed to `Legend`. Common options:
  - `position`: Position symbol (`:rt`, `:lt`, etc.) or grid position `[row, col]`
  - `margin`, `title`, `unique`, `merge`
  - Set to `false` to disable
- `colorbar`: Colorbar configuration passed to `Colorbar`. Common options:
  - `position`: Position symbol (`:rt`, `:lt`, etc.) or grid position `[row, col]`
  - `label`, `vertical`, `margin`
  - Set to `false` to disable

## Returns
- For `FigureAxisPlot`: Returns the same `FigureAxisPlot`
- For other inputs: Returns `nothing`

## Examples

```julia
# Via figure keyword
f, ax, pl = scatter(rand(10), color=1:10, label="Points";
    figure=(; gui=true, legend=(position=:lt,)))

# Via Figure constructor
f = Figure(; gui=true, legend=(position=:rt,))
ax = Axis(f[1,1])
scatter!(ax, rand(10), label="Data")

# Via theme (GUI added automatically on display)
set_theme!(Figure=(; gui=true))
scatter(rand(10), label="Auto GUI")

# Theme with legend/colorbar options
set_theme!(Figure=(; legend=(position=:lt,), colorbar=(position=:rt,)))
```
"""
function add_gui!(faxpl::FigureAxisPlot)
    f, ax, plot = faxpl
    add_gui!(f, ax, plot)
    return faxpl
end

"Whether `state` asks for a hover menu, legend or colorbar."
has_gui_options(state::GUIState) =
    !isnothing(state.hovermenu_options) || !isnothing(state.legend_options) || !isnothing(state.colorbar_options)

function add_gui!(fig::Figure)
    # Runs on every display. Without options there is nothing to add, and the
    # axis lookup below dispatches at runtime, which costs compile time on the
    # first display.
    has_gui_options(fig.gui_state) || return fig
    ax = current_axis(fig)
    plot = (isnothing(ax) || isempty(ax.scene.plots)) ? nothing : first(ax.scene.plots)
    add_gui!(fig, ax, plot)
    return fig
end

function add_gui!(fig::Figure, ax::Union{AbstractAxis, Nothing}, plot::Union{AbstractPlot, Nothing})
    gui_state = fig.gui_state

    if !isnothing(gui_state.hovermenu_options) && isnothing(gui_state.hovermenu)
        gui_state.hovermenu = HoverMenu(fig[:, :]; gui_state.hovermenu_options..., target_axis = ax)
    end

    isnothing(ax) && return
    add_gui_legend!(fig, ax)
    isnothing(plot) && return
    if !isnothing(gui_state.colorbar_options) && isnothing(gui_state.colorbar)
        gui_state.colorbar = create_gui_colorbar!(fig, ax, plot; gui_state.colorbar_options...)
    end

    return nothing
end

# Convenience method for tuple input
function add_gui!(fig_ax_plot::Tuple{Figure, Any, AbstractPlot})
    f, ax, plot = fig_ax_plot
    add_gui!(f, ax, plot)
    return fig_ax_plot
end

"""
    remove_gui!(fig::Figure)

Remove all GUI elements from a figure.
"""
function remove_gui!(fig::Figure)
    gui_state = fig.gui_state

    # Delete HoverMenu block if it exists
    if !isnothing(gui_state.hovermenu)
        delete!(gui_state.hovermenu)
        gui_state.hovermenu = nothing
    end

    # Stop waiting for a labeled plot, then delete the legend if it exists
    if !isnothing(gui_state.legend_listener)
        off(gui_state.legend_listener)
        gui_state.legend_listener = nothing
    end
    if !isnothing(gui_state.legend)
        delete!(gui_state.legend)
        gui_state.legend = nothing
    end

    # Delete colorbar if it exists
    if !isnothing(gui_state.colorbar)
        delete!(gui_state.colorbar)
        gui_state.colorbar = nothing
    end

    return nothing
end
