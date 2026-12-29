# SSAO

GLMakie implements [_screen-space ambient occlusion_](https://learnopengl.com/Advanced-Lighting/SSAO) to darken corners and creases. The postprocessor is off by default. Call `set_theme!(ssao = true)` before creating scenes, then pass `ssao = true` to the plots that should participate.

To customize the effect, set `ssao_attributes` in the theme.
The default scene render graph uses these values when it is created.


- `radius` sets the sampling range in world units. The default is `0.5f0`.
- `bias` sets the minimum depth difference for occlusion. Lower values strengthen the effect. The default is `0.025f0`.
- `blur` sets the blur radius in pixels. The default is `2`.
- `N_samples`, `lerp_min` and `lerp_max` are used to generate a set of random vectors which are used as offsets for occlusion sampling. Less `N_samples` may improve performance at the cost of quality.

To change them while rendering, the relevant render stages in the relevant scene render graphs need to be updated.
The relevant stages are `:SSAO1` and `:SSAO2`.
The `radius`, for example, can updated with `ax.scene.render_graph[:SSAO1][:radius] = 0.1f0`.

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
