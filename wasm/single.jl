# julia wasm/single.jl <dist folder> <file.html>   the app as one HTML file that needs no server
using Base64
const DIST, TARGET = ARGS
content(name) = read(joinpath(DIST, name))
const MODULES = filter(endswith(".mjs"), readdir(DIST))
const FILES = filter(name -> !endswith(name, r"\.mjs|\.html"), [relpath(joinpath(dir, file), DIST) for (dir, _, files) in walkdir(DIST) for file in files])

# a module in a `data:` URL cannot import relative to the page, but an import map also takes plain names
plain_imports(code) = replace(code, r"(from\s*|import\s*\(?\s*)(['\"])\./([\w.-]+\.mjs)\2" => s"\1\2\3\2")
module_url(name) = "data:text/javascript;base64," * base64encode(plain_imports(String(content(name))))
import_map() = "<script type=\"importmap\">{\"imports\": {" * join(("$(repr(name)): $(repr(module_url(name)))" for name in MODULES), ", ") * "}}</script>\n"
embedded(name) = "<script type=\"application/octet-stream\" id=\"$name\">" * base64encode(content(name)) * "</script>\n"

page = String(content("index.html"))
entry = "<script type=\"module\" src=\"app.mjs\"></script>"
occursin(entry, page) || error("the page does not load app.mjs")
write(TARGET, replace(page, entry => import_map() * join(embedded(name) for name in FILES) * "<script type=\"module\">import 'app.mjs';</script>"))
println("WROTE ", TARGET, "  ", round(filesize(TARGET) / 2^20; digits = 1), " MB")
