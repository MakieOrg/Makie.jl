# Makie scripts as WebAssembly pages (experimental)

Compiles a script and Makie into one trimmed WebAssembly module with [Whisk.jl](https://github.com/SimonDanisch/Whisk.jl). The page needs no server and draws with WGLMakie's shaders. This folder is not a registered package, and anything in it can change.

The script defines `make_app()`, which returns a `Figure`. It uses Makie as usual:

```julia
using Makie

function make_app()
    fig = Figure()
    slider = Slider(fig[2, 1]; range = 1:10)
    lines(fig[1, 1], lift(f -> sin.(f .* (0:0.01:6)), slider.value))
    return fig
end
```

Build it with Julia 1.13.5, then pack it into one HTML file:

```sh
julia +1.13.5 --project=wasm -e 'import Pkg; Pkg.instantiate()'
julia +1.13.5 --project=wasm/build -e 'import Pkg; Pkg.instantiate()'
julia +1.13.5 --project=wasm/build wasm/build.jl wasm/apps/explorer.jl
julia +1.13.5 wasm/single.jl wasm/dist/explorer explorer.html
```

## What gets compiled

Trimming keeps only code the build knows about. It learns that in three steps:

1. The script runs once in normal Julia, and Makie draws and updates every part of the figure. All calls whose target is only known at run time are recorded. Nothing clicks or types.
2. All callbacks registered on observables are compiled for the types of their observables, but not called. The same goes for the nodes of the compute graphs.
3. Julia's inference finds everything else from there.

Two rules help the build where it cannot see enough:

- Plots a callback creates later need an example. Define `examples()`, which returns figures with such plots.
- The build names lines of the script whose types it cannot work out. An annotation such as `slider.value[]::Int` fixes that.

Labels can be a `String` or `rich` text. Any other kind of text has to be in the figure from the start.

## Tests

`test/replay.jl` operates an app at random in normal Julia and records every picture. `test/replay.mjs` makes the same calls in the module and compares the pictures. `test/browser.mjs` checks an app in a real page.
