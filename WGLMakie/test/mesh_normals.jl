using WGLMakie, Makie, Test
using WGLMakie: GeometryBasics

@testset "WGLMakie mesh normals (#3804)" begin
    for T in (Vec3f, Vec3d)
        @testset "$T" begin
            rect = Rect3d(Point3d(0), Vec3d(1))
            faces = GeometryBasics.decompose(GeometryBasics.TriangleFace{Int}, rect)
            vertices = GeometryBasics.decompose(Point3d, rect)
            normals = GeometryBasics.normals(vertices, faces; normaltype = T)
            m = GeometryBasics.Mesh(vertices, faces; normal = normals)
            scene = Scene()
            p = mesh!(scene, m)
            @test eltype(p.normals[]) === T
            shader = WGLMakie.create_shader(scene, p)
            @test occursin("in vec3 normals;", shader[:vertex_source])
            @test !occursin("dvec3 normals", shader[:vertex_source])
            buffer = shader[:vertexarrays][:normals]
            @test eltype(buffer[:flat]) === Float32
            @test buffer[:type_length] == 3
            @test collect(buffer[:flat]) == collect(reinterpret(Float32, Vec3f.(p.normals[])))
            @test eltype(p.normals[]) === T
            @test p.normals[] == normals
        end
    end
end
