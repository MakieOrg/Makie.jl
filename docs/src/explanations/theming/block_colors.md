# Block colors

The interactive `Block` widgets (`Button`, `Checkbox`, `Toggle`, `Slider`,
`IntervalSlider`, `Menu`, `Textbox`) all read their fill, border, and text
colors from a small set of keys in the theme. This means you can
recolor every widget at once by adjusting one nested theme block, instead of
overriding individual attributes on each Block.

## The `colors` theme block

The theme's `colors` entry contains the keys below. Set them through
[`set_theme!`](@ref), [`with_theme`](@ref), or [`update_theme!`](@ref).

| Key | Where it shows up |
|---|---|
| `background` | Canvas background, unchecked Checkbox fill |
| `surface` | Idle interactive fills (Button, Slider track, Toggle frame) |
| `surface_subtle` | Menu dropdown rows |
| `border` | Idle Textbox border |
| `text` | Default text (Labels, Axis titles, Button label) |
| `text_muted` | Placeholder text, dropdown arrow |
| `text_on_accent` | Text rendered over an accent-colored fill |
| `accent` | Active, checked, focused, pressed states |
| `accent_subtle` | Hover states |

State conventions across all interactive Blocks are uniform: idle = `surface`,
hover = `accent_subtle`, active/checked/focused = `accent`.

## Deriving a scheme from a few colors

The helper
[`Makie.derive_colors`](@ref) builds the full scheme from an accent color,
a contrast color, and a background color.

```julia
Makie.derive_colors(; accent, contrast = automatic, background = :white)
```

- `accent` — the primary accent color, used for active/checked/focused states.
- `contrast` — the text color and the color mixed with `background` to produce neutrals.
  `automatic` picks pure black on light backgrounds and pure white on dark
  ones; pass a tinted near-black (or near-white) to bias every neutral towards
  that hue.
- `background` — the canvas background. Its luminance selects the contrast
  color when `contrast = automatic`.

Makie's built-in theme keeps the traditional widget fills and borders. Use
`derive_colors` to generate a custom scheme.

## Applying a scheme

Wrap the derived scheme into `set_theme!` (or `with_theme`). Setting
`backgroundcolor` and `textcolor` at the top level keeps the rest of Makie
(figure background, axis titles, plot text) in sync with the widget scheme.

## A light, warm-brown theme

```@example block_colors
using CairoMakie
CairoMakie.activate!(type = "svg") # hide

function widget_showcase()
    fig = Figure(figure_padding = 70)
    Label(fig[0, 1:3], "Block showcase", fontsize = 18, tellwidth = false)

    btn = Button(fig[1, 1], label = "Idle")
    Button(fig[1, 2], label = "Hover preview", buttoncolor = btn.buttoncolor_hover)
    Button(fig[1, 3], label = "Active preview",
        buttoncolor = btn.buttoncolor_active,
        labelcolor = btn.labelcolor_active)

    Checkbox(fig[2, 1], checked = false)
    Checkbox(fig[2, 2], checked = true)
    Label(fig[2, 3], "Checkboxes", tellwidth = false)

    Toggle(fig[3, 1], active = false)
    Toggle(fig[3, 2], active = true)
    Label(fig[3, 3], "Toggles", tellwidth = false)

    Slider(fig[4, 1:3], range = 0:0.1:10, startvalue = 5)
    IntervalSlider(fig[5, 1:3], range = 0:0.1:10, startvalues = (2, 7))

    Menu(fig[6, 1], options = ["alpha", "beta", "gamma"], width = 100)
    Textbox(fig[6, 2], placeholder = "type here")
    Textbox(fig[6, 3], stored_string = "with text")

    resize_to_layout!(fig)
    fig
end

bg   = RGBf(0.96, 0.92, 0.84)        # cream
warm = RGBf(0.20, 0.13, 0.08)        # warm dark pole
acc  = RGBf(0.70, 0.36, 0.18)        # terracotta

with_theme(
    backgroundcolor = bg,
    textcolor = warm,
    colors = Makie.derive_colors(accent = acc, contrast = warm, background = bg),
) do
    widget_showcase()
end
```

The brown-leaning `contrast` color tints `surface`, `surface_subtle`, `border`,
and `text_muted`.

## A dark, greenish theme

```@example block_colors
bg    = RGBf(0.08, 0.11, 0.09)       # near-black, slight green tint
light = RGBf(0.86, 0.96, 0.87)       # light pole, slightly green
acc   = RGBf(0.40, 0.85, 0.55)       # vibrant green accent

with_theme(
    backgroundcolor = bg,
    textcolor = light,
    colors = Makie.derive_colors(accent = acc, contrast = light, background = bg),
) do
    widget_showcase()
end
```

On a dark background, `contrast = automatic` picks white. This example uses
pale green to give the derived neutrals a green tint.

## Overriding a theme color

You can override any block or plot attribute (not set by kwargs) by adding a nested theme containing the attribute for the respctive plot or block.
This can be used to override the inherited defaults from `colors` to.
For example, this sets the idle fill to white for every `Button`.

```julia
set_theme!(
    colors = Makie.derive_colors(accent = :crimson),
    Button = (buttoncolor = :white,),
)
```
