# SSAO

GLMakie implements [_screen-space ambient occlusion_](https://learnopengl.com/Advanced-Lighting/SSAO) to darken corners and creases. The postprocessor is off by default. Call `set_theme!(ssao = true)` before creating scenes, then pass `ssao = true` to the plots that should participate.

To customize the effect, set `ssao_attributes` in the theme. The default scene render graph uses these values when it is created.

- `radius` sets the sampling range in world units. The default is `0.5f0`.
- `bias` sets the minimum depth difference for occlusion. Lower values strengthen the effect. The default is `0.025f0`.
- `blur` sets the blur radius in pixels. The default is `2`.

To adjust an existing graph, set `radius` and `bias` on `graph[:SSAO1]` and `blur` on `graph[:SSAO2]`. The stages read these attributes on each rendered frame.

## Example

```@figure backend=GLMakie
with_theme(ssao = true, ssao_attributes = (; radius = 5.0f0, blur = 3)) do
    fig = Figure()
    ax = LScene(fig[1, 1])
    box = Rect3(Point3f(-0.5), Vec3f(1))
    positions = [Point3f(x, y, rand()) for x in -5:5 for y in -5:5]
    meshscatter!(ax, positions, marker = box, markersize = 1, color = :lightblue, ssao = true)
    fig
end
```
