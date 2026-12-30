# julia --project=wasm/build wasm/build.jl <script.jl>   the script's `make_app()` -> wasm/dist/<script>, a folder for any static file server
using Whisk
const HERE = @__DIR__
const SCRIPT = abspath(only(ARGS))
const APP = first(splitext(basename(SCRIPT)))
const OUT = joinpath(HERE, "out", APP)
const DIST = joinpath(HERE, "dist", APP)
ENV["MAKIE_APP"] = SCRIPT               # main.jl includes it, in the processes that record and compile
ENV["WHISK_ONLY_TARGETS"] = "1"
ENV["APP_FONTS"] = joinpath(mkpath(OUT), "fonts.txt")
rm(ENV["APP_FONTS"]; force = true)
@time wasm = Whisk.build(
    joinpath(HERE, "src", "main.jl"), OUT; project = HERE, optlevel = 2,
    exports = ["app_init", "app_width", "app_height", "app_mouse", "app_key", "app_text", "app_resize", "app_tick", "app_ticks", "app_next_wake", "app_draw", "app_length", "app_error", "app_error_length"],
    warmup = "include($(repr(joinpath(HERE, "src", "rehearsal.jl"))))", lookup = r"^(FT_|u32_triangulate)"
)
mkpath(DIST)
Whisk.gzip(wasm, joinpath(DIST, "main.wasm.gz"))
for f in readdir(joinpath(HERE, "site"))
    cp(joinpath(HERE, "site", f), joinpath(DIST, f); force = true)
end
cp(joinpath(dirname(HERE), "WGLMakie", "src", "javascript", "WGLMakie.bundled.js"), joinpath(DIST, "wglmakie.mjs"); force = true)
cp(joinpath(OUT, "whisk.mjs"), joinpath(DIST, "whisk.mjs"); force = true)
rm(joinpath(DIST, "fonts"); force = true, recursive = true); mkpath(joinpath(DIST, "fonts"))
const FONTS = unique(last.(split.(readlines(ENV["APP_FONTS"]), '\t')))      # where the app expects them, fixed when it is built
const NAMES = ["fonts/$i-$(basename(path))" for (i, path) in enumerate(FONTS)]
for (name, path) in zip(NAMES, FONTS)
    cp(path, joinpath(DIST, name); force = true)
end
write(joinpath(DIST, "build.json"), "{\"fonts\": {", join(("$(repr(name)): $(repr(String(path)))" for (name, path) in zip(NAMES, FONTS)), ", "), "}}\n")
for (name, path) in split.(readlines(ENV["APP_FONTS"]), '\t')
    isempty(name) || startswith(name, "TeX Gyre Heros Makie") || name == "DejaVu Sans" || println("[fonts] the app contains a copy of ", path, " (\"", name, "\"); its license has to allow that")
end
megabytes(bytes) = round(bytes / 2^20; digits = 1)
println("BUILT ", DIST, "  wasm ", megabytes(filesize(wasm)), " MB, gzip ", megabytes(filesize(joinpath(DIST, "main.wasm.gz"))), " MB, fonts ", megabytes(sum(filesize, joinpath.(DIST, NAMES))), " MB")
