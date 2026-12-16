# Spinner

A busy indicator driven by render ticks. Set `running = true` while work is in progress.

```@example spinner
using GLMakie
GLMakie.activate!() # hide

fig = Figure(size = (100, 50))
spinner = Spinner(fig[1, 1]; message = "Loading…", running = true)
fig
nothing # hide
```

```@setup spinner
record(
    Returns(nothing), fig, "spinner_example.gif",
    1 : length(spinner.frames[]),
    framerate = 1.0 / spinner.frame_interval[]
)
```

```@raw html
<video autoplay loop muted playsinline src="./spinner_example.gif" width="100"/>
```

## Attributes

```@attrdocs
Spinner
```
