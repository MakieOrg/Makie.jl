# SSAO

GLMakie implements [_screen-space ambient occlusion_](https://learnopengl.com/Advanced-Lighting/SSAO) to darken corners and creases. The postprocessor is off by default. Call `set_theme!(ssao = true)` before creating scenes, then pass `ssao = true` to the plots that should participate.

To customize the effect, create a graph with `Makie.RenderGraph(; ssao = true)` and set `render_graph` in the theme or on a scene. The stages read their attributes on each rendered frame.

- `graph[:SSAO1].attributes[:radius]` sets the sampling range in world units. The default is `0.5f0`.
- `graph[:SSAO1].attributes[:bias]` sets the minimum depth difference for occlusion. Lower values strengthen the effect. The default is `0.025f0`.
- `graph[:SSAO2].attributes[:blur]` sets the blur radius in pixels. The default is `2`.

## Example

```@figure backend=GLMakie
graph = Makie.default_render_graph(ssao = true, oit = true)
graph[:SSAO1].attributes[:radius] = 5.0f0
graph[:SSAO2].attributes[:blur] = 3

with_theme(render_graph = graph) do
    fig = Figure()
    ax = LScene(fig[1, 1])
    box = Rect3(Point3f(-0.5), Vec3f(1))
    positions = [Point3f(x, y, rand()) for x in -5:5 for y in -5:5]
    meshscatter!(ax, positions, marker = box, markersize = 1, color = :lightblue, ssao = true)
    fig
end
```
