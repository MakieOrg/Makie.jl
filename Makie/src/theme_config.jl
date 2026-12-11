# A TOML config file that sets the default theme when Makie loads, like matplotlib's `matplotlibrc`.

const THEME_CONFIG_NAME = "makie.toml"

"""
    Makie.theme_config_path()

Return the path of the config file that Makie applies when it is loaded, or `nothing` if there is
none. As matplotlib does for `matplotlibrc`, Makie uses the first file it finds:

1. `makie.toml` in the current directory
2. `ENV["MAKIE_CONFIG"]`: a file, or a directory that holds `makie.toml`
3. `makie/makie.toml` in `ENV["XDG_CONFIG_HOME"]`, or else in `~/.config`

The file holds theme attributes. A table such as `[Axis]` or `[Lines]` sets the attributes of a
block or plot type, and the other keys are top-level theme attributes:

```toml
fontsize = 18
size = [600, 450]

[Axis]
xgridvisible = false

[Lines]
linestyle = ":dash"
```

Arrays become tuples, and a string that starts with a colon becomes a `Symbol`, so `":dash"` is
`:dash`. A misspelled section or attribute gives a warning and is ignored. The file only sets the
starting theme: `update_theme!` changes it, and `set_theme!` replaces it.
"""
function theme_config_path()
    candidates = [THEME_CONFIG_NAME]
    env = get(ENV, "MAKIE_CONFIG", "")
    isempty(env) || push!(candidates, env, joinpath(env, THEME_CONFIG_NAME))
    xdg = get(ENV, "XDG_CONFIG_HOME", "")
    config_home = isempty(xdg) ? joinpath(homedir(), ".config") : xdg
    push!(candidates, joinpath(config_home, "makie", THEME_CONFIG_NAME))
    i = findfirst(isfile, candidates)
    return isnothing(i) ? nothing : abspath(candidates[i])
end

# TOML has no symbols or tuples, so `":dash"` becomes `:dash` and arrays become tuples.
theme_config_value(x::AbstractString) = startswith(x, ':') && length(x) > 1 ? Symbol(x[2:end]) : x
theme_config_value(x::AbstractVector) = Tuple(map(theme_config_value, x))
theme_config_value(x::AbstractDict) = (; (Symbol(k) => theme_config_value(v) for (k, v) in x)...)
theme_config_value(x) = x

# The attributes a config section may set: a `Set`, `:any`, or `nothing` if the section is unknown.
function theme_config_attributes(name::Symbol)
    T = isdefined(Makie, name) ? getfield(Makie, name) : nothing
    if T isa Type && (T <: Block || T <: Plot)
        names = attribute_names(T)
        return isnothing(names) ? :any : Set{Symbol}(names)
    end
    return haskey(MAKIE_DEFAULT_THEME, name) ? :any : nothing
end

"""
    Makie.read_theme_config(path)

Read the config file at `path` and return its theme attributes as a `Dict{Symbol, Any}`. See
[`Makie.theme_config_path`](@ref) for the format.
"""
function read_theme_config(path::AbstractString)
    theme = Dict{Symbol, Any}()
    bad(what, why) = @warn "Ignoring $what in the Makie config file $path: $why."
    for (key, value) in TOML.parsefile(path)
        name = Symbol(key)
        if value isa AbstractDict
            allowed = theme_config_attributes(name)
            if isnothing(allowed)
                bad("the section `[$key]`", "it is not a Makie block or plot type")
                continue
            end
            attributes = Dict{Symbol, Any}()
            for (k, v) in value
                if allowed isa Set && !(Symbol(k) in allowed)
                    bad("the attribute `$k` of `[$key]`", "`$key` has no such attribute")
                    continue
                end
                attributes[Symbol(k)] = theme_config_value(v)
            end
            theme[name] = (; attributes...)
        elseif haskey(MAKIE_DEFAULT_THEME, name)
            theme[name] = theme_config_value(value)
        else
            bad("the key `$key`", "it is not a Makie theme attribute")
        end
    end
    return theme
end

# Called from `__init__`.
function apply_theme_config()
    # Packages that use Makie must not depend on a config file when they precompile.
    ccall(:jl_generating_output, Cint, ()) == 1 && return
    path = theme_config_path()
    isnothing(path) && return
    try
        update_theme!(; read_theme_config(path)...)
    catch err
        @warn "Makie could not apply the config file $path." exception = err
    end
    return
end
