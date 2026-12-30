# Small sets of methods any script may need, whatever is in its figure.
"In the module `stdout` and `stderr` are file streams, in the build whatever its output goes to. Printing has to be compiled for the first."
function with_streams_of_module(f)
    before = (stdout, stderr)
    foreach(fd -> Base._redirect_io_global(Base.fdio(Cint(fd)), fd), 1:2)
    return try
        f(); flush(stdout); flush(stderr)
    finally
        foreach(Base._redirect_io_global, before, 1:2)
    end
end

# Makie wraps errors of its graph; what that needs has to be there for the page to report them
function report_errors()
    for error in Any[ErrorException("x"), MethodError(sin, ()), Core.MissingCodeError(Base.method_instance(sin, (Float64,))), KeyError(:x), KeyError(1), ArgumentError("x"), BoundsError([1], 2), DomainError(1, "x"), InexactError(:Int, Int, 1.5), DivideError(), UndefRefError(), UndefVarError(:x)]
        report(error); report(Makie.ComputePipeline.ResolveException(Makie.ComputePipeline.Computed(:test), error)); page_error()
    end
    task = @task error("x"); schedule(task); yield(); report(TaskFailedException(task)); page_error()
    with_streams_of_module() do
        println("a test of the output"); print("a", 1, 1.5, "\n")
        for err in Any[ErrorException("a test of how the page reports a failed task"), MethodError(sin, ()), ArgumentError("x"), KeyError(:x), BoundsError([1], 2)]
            errormonitor(@async throw(err)); foreach(_ -> yield(), 1:3)
        end
        try
            error("x")
        catch err
            @error "a test of a logged error" exception = (err, catch_backtrace())
        end
        @warn "a test of a warning"
    end
    foreach(scale -> string(Makie.defined_interval(scale)), Any[identity, log10, sqrt, Makie.logit])       # Axis names it when limits do not fit
    graph = Makie.ComputePipeline.ComputeGraph(); Makie.ComputePipeline.add_input!(graph, :a, 1)
    try
        Backend.create_wgl_renderobject(_ -> error("x"), graph, [:a])
    catch
    end
    page_error()
    for err in Any[ErrorException("x"), MethodError(sin, ()), KeyError(:x), BoundsError(), UndefRefError(), ArgumentError("x")]
        Base.invokelatest(Makie.ComputePipeline.ResolveException, Makie.ComputePipeline.Computed(:test), err)
    end
    return
end

# which numbers meet in a script depends on its values; the methods for that are few
function mix_numbers()
    numbers = Any[1, 1.0f0, 1.0]
    for f in Any[+, -, *, /, <, <=, >, >=, ==, isless, isequal, min, max, muladd], x in numbers, y in numbers
        f === muladd ? f(x, y, x) : f(x, y)
    end
    fast = Base.FastMath
    for f in Any[fast.add_fast, fast.sub_fast, fast.mul_fast, fast.div_fast, fast.lt_fast, fast.le_fast, fast.eq_fast, fast.min_fast, fast.max_fast], x in numbers, y in numbers
        f(x, y)
    end
    for f in Any[+, *, min, max], x in numbers, y in numbers, z in numbers
        f(x, y, z); f(x, y, z, x)
    end
    for f in Any[+, -, abs, sign, inv, sqrt, floor, ceil, round, isfinite, isnan, zero, one, float, Int, Float32, Float64], x in numbers
        f(x)
    end
    vectors = Any[Vec2f(1), Vec2d(1), Vec3f(1), Vec3d(1), Point2f(1), Point2d(1), Point3f(1), Point3d(1), Vec4f(1), Vec4d(1), Point4f(1), Point4d(1)]
    foreach(axes, vectors)
    for M in Any[Makie.Mat4f, Makie.Mat4d], v in Any[Vec4f(1), Vec4d(1), Point4f(1), Point4d(1)]
        one(M) * v
    end
    for v in vectors, part in Any[Vec(1, 2), Vec(1, 2, 3)]
        length(v) >= length(part) && v[part]
    end
    foreach(Base.typename, Any[Point, Vec{2}, Vec2f])
    for v in vectors, w in vectors                         # generated functions, which cannot be compiled for any type
        length(w) >= length(v) && typeof(v)(w)
        length(w) == length(v) && convert(typeof(v), w)
    end
    for N in 2:4, T in (Float32, Float64), parts in Iterators.product(ntuple(_ -> numbers, N)...)
        Vec{N, T}(parts...); Point{N, T}(parts...)
    end
    for f in Any[*, /], v in vectors, x in numbers
        f(v, x)
    end
    for v in vectors, w in vectors
        length(v) == length(w) && (v + w; v - w; v .+ w; v .- w; v .* w; v ./ w)
    end
    for v in vectors, x in numbers
        v .+ x; v .- x; v .* x; v ./ x; x .+ v; x .- v; x .* v; x ./ v
    end
    return
end
