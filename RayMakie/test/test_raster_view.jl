# An editor's second view: the objects of a raster screen through another camera, at a size
# of its own, without touching the screen's picture.
using Test, RayMakie, Makie, GeometryBasics
import Mantle
const C = Makie.Colors

@testset "raster_view covers its own size, not the screen's" begin
    sc = Scene(; size = (80, 60), backgroundcolor = :black, lights = [AmbientLight(RGBf(1, 1, 1))])
    cam3d!(sc)
    mesh!(sc, Rect3f(Vec3f(-1), Vec3f(2)); color = :orange)
    update_cam!(sc, Vec3f(0, -6, 0), Vec3f(0), Vec3f(0, 0, 1))
    screen = RayMakie.Screen(sc; visible = false, rasterize = true)
    picture = Makie.colorbuffer(screen)

    w, h = 320, 240
    camera = Scene(; size = (w, h))
    cam3d!(camera)
    update_cam!(camera, Vec3f(0, -6, 0), Vec3f(0), Vec3f(0, 0, 1))
    buffer = Mantle.Buffer(Mantle.todevice(screen.config.device), fill(RGBAf(0, 0, 1, 1), h * w))
    view = RayMakie.raster_view(screen, camera, reshape(Mantle.storage(buffer), h, w))
    @test size(view.image) == (h, w)
    # The cube is in the middle of the view, which lies outside the screen's 80×60 pixels.
    @test C.red(view.image[h ÷ 2, w ÷ 2]) > 0.5
    @test C.blue(view.image[5, 5]) == 1
    # The same camera shows the cube over the same share of both pictures.
    share(img, test) = count(test, img) / length(img)
    @test share(view.image, c -> C.red(c) > 0.5) ≈ share(picture, c -> C.red(c) > 0.5) atol = 0.02

    @test Makie.colorbuffer(screen) == picture
    RayMakie.close_raster_view!(screen)
    Mantle.free!(buffer)
    close(screen)
end
