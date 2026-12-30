# Fonts are files, found by their paths on this computer. The page gets the ones the script used, at the same paths.
module Fonts
using Makie
using Makie: FreeTypeAbstraction, MathTeXEngine

const STYLES = [
    "TeX Gyre Heros Makie" => "Regular", "TeX Gyre Heros Makie Bold" => "Bold",
    "TeX Gyre Heros Makie Italic" => "Italic", "TeX Gyre Heros Makie Bold Italic" => "BoldItalic",
]
# For characters the other fonts do not have, as in Makie.
const FALLBACK = "DejaVu Sans"
default_fonts() = [
    [name => Makie.assetpath("fonts", "TeXGyreHerosMakie-$style.otf") for (name, style) in STYLES];
    FALLBACK => Makie.assetpath("fonts", "DejaVuSans.ttf")
]

same_font(a, b) = a !== nothing && a.family_name == b.family_name && a.style_name == b.style_name
function font_file(name, font)
    isfile(name) && return name
    for folder in FreeTypeAbstraction.fontpaths(), file in readdir(folder; join = true)
        isfile(file) && same_font(FreeTypeAbstraction.try_load(file), font) && return file
    end
    return nothing
end

"The fonts Makie loaded in this process by a name or path of the script's own."
function own_fonts()
    known = ["default"; first.(STYLES); FALLBACK]
    found = [name => font_file(name, font) for (name, font) in Makie.FONT_CACHE if name ∉ known]
    return [name => file for (name, file) in found if file !== nothing]
end

"The files of all LaTeX font families of which this process loaded a font."
function latex_fonts()
    files(family) = unique(joinpath.(MathTeXEngine.FONTS.path, values(family.fonts)))
    loaded = normpath.(keys(MathTeXEngine._cached_fonts))
    used = filter(family -> !isdisjoint(normpath.(files(family)), loaded), collect(values(MathTeXEngine.default_font_families)))
    return unique(reduce(vcat, files.(used); init = String[]))
end

# The recording process writes the list, the compiling process and the build read it.
const LIST = get(ENV, "APP_FONTS", "")
write_list(file) = open(io -> foreach(((name, path),) -> println(io, name, '\t', path), [default_fonts(); own_fonts(); [("" => path) for path in latex_fonts()]]), file, "w")
read_list(file) = [(; name, path) for (name, path) in split.(readlines(file), '\t')]

const MAKIE_FONTS = isfile(LIST) ? [String(name) => String(path) for (name, path) in read_list(LIST) if !isempty(name)] : default_fonts()
function load!()
    for (name, path) in MAKIE_FONTS
        Makie.FONT_CACHE[name] = Makie.load_font(path)
    end
    regular = Makie.FONT_CACHE["default"] = Makie.FONT_CACHE["TeX Gyre Heros Makie"]
    isempty(Makie.ALTERNATIVE_FONTS) && push!(Makie.ALTERNATIVE_FONTS, regular, Makie.FONT_CACHE[FALLBACK])
    return
end

"MathTeXEngine carries the content of all its fonts, for computers without the files. The page has the files."
drop_embedded!(files) = foreach(name -> files[name] = UInt8[], collect(keys(files)))
Base.JLOptions().trim != 0 && drop_embedded!(MathTeXEngine.FONTS.files)
end
