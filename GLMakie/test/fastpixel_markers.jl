@testset "FastPixel uses the square shader path" begin
    scene = Scene(size = (128, 128), camera = campixel!, backgroundcolor = :black)
    plot = scatter!(
        scene, [Point2f(64, 64)]; marker = Makie.FastPixel(), markersize = 48,
        color = :red, markerspace = :pixel, transparency = true, fxaa = false,
    )

    for marker in (Makie.FastPixel(), Makie.FastPixel(2))
        plot.marker[] = marker
        image = colorbuffer(scene; backend = GLMakie, px_per_unit = 1)
        renderobject = plot[:gl_renderobject][]
        # A filled square alone would also pass on the depth-shifting fallback.
        @test Makie.to_value(get(renderobject.uniforms, :marker_shape, nothing)) == Cint(1)
        @test image[64, 64].r > 0.8
        @test image[82, 82].r > 0.8
    end
end
