# A plot created EMPTY and filled later has to draw when the data arrives.
#
# It did not, and the failure was permanent for the life of the graph.
# `draw_atomic` for `lines` and `text` answers `(nothing,)` while there is
# nothing to draw, `nothing` is ComputePipeline's word for "this output did not
# CHANGE", and on the FIRST resolve there is no old value to keep — so the
# output slot was created as a `RefValue{Nothing}` and the next resolve, the one
# with real points, died on `convert(Nothing, ::RenderObject)`. Every frame
# after that logged "an overlay render object failed to resolve" and drew
# nothing. Fixed in `ComputePipeline.slotfor`.
#
# A GUI is where this bites: the video editor's crop rectangle and its size
# label exist from the moment the tool is built and get their data on the first
# drag. A figure that plots data it already has resolves to a `RenderObject`
# first and types the slot correctly, which is why nothing else here saw it.

using Test
using RayMakie, Makie, Colors
using Makie.GeometryBasics: GeometryBasics, coordinates, faces, normal_mesh, normals

@testset "a plot created empty draws once it has data" begin
    f = Figure(size = (200, 200), backgroundcolor = :white)
    ax = Axis(f[1, 1])
    Makie.limits!(ax, 0, 10, 0, 10)

    pts = Observable(Point2f[])                      # EMPTY at creation
    lines!(ax, pts; color = :red, linewidth = 6)
    txt = Observable("")
    text!(ax, Point2f(5, 8); text = txt, color = :red, fontsize = 30)

    screen = RayMakie.Screen(f.scene; visible = false)
    blank = Makie.colorbuffer(screen)

    isred(c) = red(c) > 0.6 && green(c) < 0.35 && blue(c) < 0.35
    @test count(isred, blank) == 0                   # nothing to draw yet, and no error

    pts[] = Point2f[(1, 1), (9, 9)]
    txt[] = "hi"
    drawn = Makie.colorbuffer(screen)

    # The whole point: the render objects resolve NOW, having answered
    # `nothing` first. Before the fix this count stayed at 0 for ever.
    @test count(isred, drawn) > 50

    # …and emptying it again is not an error either — that is the `nothing`
    # path on a slot that now holds a value, which always worked and has to keep
    # working.
    pts[] = Point2f[]
    txt[] = ""
    @test Makie.colorbuffer(screen) !== nothing

    close(screen)
end

# The traced side of the same thing: a mesh that grows from nothing. Raycore
# refuses geometry without triangles, so an empty mesh failed the whole frame.
@testset "a traced mesh may be empty, before and after it has faces" begin
    grown = normal_mesh(Sphere(Point3f(0), 1.0f0))
    grown = GeometryBasics.Mesh(coordinates(grown), faces(grown); normal = normals(grown))
    none = GeometryBasics.Mesh(empty(coordinates(grown)), empty(faces(grown)); normal = empty(normals(grown)))
    scene = Scene(; size = (64, 64), lights = [EnvironmentLight(1.0, fill(RGBf(1, 1, 1), 4, 8))], backgroundcolor = :black)
    cam3d!(scene)
    plot = mesh!(scene, none; material = RayMakie.Hikari.Diffuse(color = (1.0, 0.2, 0.2)))
    mesh!(scene, Rect3f(Point3f(-3, -3, -1.2), Vec3f(6, 6, 0.1)); material = RayMakie.Hikari.Diffuse(color = (0.2, 0.2, 1.0)))
    update_cam!(scene, Vec3f(4, 0, 2), Vec3f(0), Vec3f(0, 0, 1))
    screen = RayMakie.Screen(scene; samples = 4, denoise = false, visible = false)
    reds() = count(c -> red(c) > 1.5 * blue(c), Makie.colorbuffer(screen))
    @test reds() == 0
    for _ in 1:2
        plot.arg1 = grown
        @test reds() > 200
        plot.arg1 = none
        @test reds() == 0
    end
    close(screen)
end
