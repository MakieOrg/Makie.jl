# A mesh with a material per submesh. Makie splits it into one plot per submesh for the
# backends that draw one material at a time; the tracer takes the parent whole.
using Test, RayMakie, Makie, Hikari, GeometryBasics
using GeometryBasics: vertex_attributes
const C = Makie.Colors

function two_material_mesh(left, right)
    quad(x) = GeometryBasics.normal_mesh(Rect3f(x, -1, 0, 1, 2, 0.01))
    a, b = quad(-1), quad(0)
    n = length(faces(a))
    merged = merge([a, b])
    mesh = GeometryBasics.Mesh(vertex_attributes(merged), faces(merged), [1:n, (n + 1):(2n)])
    return MetaMesh(mesh; material_names = ["left", "right"], materials = Dict{String, Any}("left" => left, "right" => right))
end

@testset "a MetaMesh is traced once, with its material per submesh" begin
    glow(color) = Hikari.Emission(; color, strength = 1, two_sided = true)
    sc = Scene(; size = (64, 64), backgroundcolor = RGBf(0, 0, 0), lights = [AmbientLight(RGBf(0, 0, 0))])
    cam3d!(sc)
    p = mesh!(sc, two_material_mesh(glow((1, 0, 0)), glow((0, 0, 1))))
    update_cam!(sc, Vec3f(0, -0.01, 3), Vec3f(0, 0, 0), Vec3f(0, 1, 0))
    screen = RayMakie.Screen(sc; visible = false, rasterize = false, samples = 4, max_depth = 2)
    img = Makie.colorbuffer(screen)
    @test haskey(p, :trace_renderobject)
    @test !any(child -> haskey(child, :trace_renderobject), p.plots)
    left, right = img[32, 24], img[32, 40]
    @test C.red(left) > 0.5 && C.blue(left) < 0.2
    @test C.blue(right) > 0.5 && C.red(right) < 0.2

    delete!(sc, p)
    @test all(c -> C.red(c) + C.blue(c) == 0, Makie.colorbuffer(screen))
    close(screen)
end
