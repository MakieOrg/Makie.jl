using Pkg

# These development revisions supply ObservableLifetime until the releases
# containing it are available and the package compat bounds have been bumped.
function install_ci_lifetime_dependencies(; bonito = false)
    dependencies = [
        PackageSpec(
            url = "https://github.com/JuliaGizmos/Observables.jl",
            rev = "e0642609d8b90e0bda0338a194e9fe30c4eb8567",
        ),
    ]
    if bonito
        push!(
            dependencies, PackageSpec(
                url = "https://github.com/SimonDanisch/Bonito.jl",
                rev = "3dd29440769ea44c4f6711bae54b0d526040ffe7",
            )
        )
    end
    withenv("JULIA_PKG_PRECOMPILE_AUTO" => "0") do
        Pkg.add(dependencies)
    end
    return nothing
end
