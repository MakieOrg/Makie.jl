using Pkg

# WGLMakie needs Bonito's session lifetime API until it is released.
function install_ci_lifetime_dependencies(; bonito = false)
    bonito || return nothing
    withenv("JULIA_PKG_PRECOMPILE_AUTO" => "0") do
        Pkg.add(
            PackageSpec(
                url = "https://github.com/SimonDanisch/Bonito.jl",
                rev = "5d0290c6ee96b4286b8a656e9259080a513d920a",
            )
        )
    end
    return nothing
end
