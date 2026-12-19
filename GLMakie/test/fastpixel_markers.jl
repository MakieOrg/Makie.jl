@testset "FastPixel marker type" begin
    scene = Scene(size = (128, 128), camera = campixel!, backgroundcolor = :black)
    plot = scatter!(
        scene, [Point2f(64, 64)]; marker = Makie.FastPixel(), markersize = 48,
        color = :red, markerspace = :pixel, transparency = true, fxaa = false,
    )

    square = colorbuffer(scene; backend = GLMakie, px_per_unit = 1)
    @test square[64, 64].r > 0.8
    @test square[82, 82].r > 0.8

    plot.marker[] = Makie.FastPixel(2)
    round = colorbuffer(scene; backend = GLMakie, px_per_unit = 1)
    @test round[64, 64].r > 0.8
    @test round[82, 82].r < 0.2
end
