@testset "theme config file" begin
    function write_config(dir, text)
        mkpath(dir)
        path = joinpath(dir, "makie.toml")
        write(path, text)
        return path
    end

    # Keep a user's own config file out of these tests.
    config_home = mktempdir()
    withenv("MAKIE_CONFIG" => nothing, "XDG_CONFIG_HOME" => config_home) do
        cd(mktempdir()) do
            @testset "lookup order" begin
                @test isnothing(Makie.theme_config_path())

                xdg = write_config(joinpath(config_home, "makie"), "fontsize = 1")
                @test Makie.theme_config_path() == xdg

                env_dir = write_config(joinpath(mktempdir(), "dir"), "fontsize = 2")
                withenv("MAKIE_CONFIG" => dirname(env_dir)) do
                    @test Makie.theme_config_path() == env_dir
                end
                env_file = joinpath(mktempdir(), "my_style.toml")
                write(env_file, "fontsize = 3")
                withenv("MAKIE_CONFIG" => env_file) do
                    @test Makie.theme_config_path() == env_file

                    local_file = write_config(pwd(), "fontsize = 4")
                    @test Makie.theme_config_path() == abspath(local_file)
                    rm(local_file)
                end
                rm(xdg)
            end

            @testset "reading" begin
                path = write_config(
                    mktempdir(), """
                    fontsize = 18
                    size = [600, 450]
                    Legend.framevisible = false

                    [Axis]
                    xgridvisible = false
                    xlabelpadding = 5.5

                    [Lines]
                    linestyle = ":dash"
                    color = "red"

                    [palette]
                    color = ["red", "blue"]
                    """
                )
                theme = Makie.read_theme_config(path)
                @test theme[:fontsize] == 18
                @test theme[:size] == (600, 450)
                @test theme[:Legend] == (; framevisible = false)
                @test theme[:Axis].xgridvisible == false
                @test theme[:Axis].xlabelpadding == 5.5
                @test theme[:Lines].linestyle === :dash
                @test theme[:Lines].color == "red"
                @test theme[:palette].color == ("red", "blue")
            end

            @testset "mistakes are ignored with a warning" begin
                path = write_config(
                    mktempdir(), """
                    fontsiz = 18
                    fontsize = 12

                    [Axis]
                    xgridvisibel = false
                    ygridvisible = false

                    [Axsi]
                    xgridvisible = false
                    """
                )
                theme = @test_logs (:warn, r"`fontsiz`.*makie\.toml") (:warn, r"`xgridvisibel`.*`\[Axis\]`") (
                    :warn, r"`\[Axsi\]`",
                ) match_mode = :any Makie.read_theme_config(path)
                @test theme == Dict{Symbol, Any}(:fontsize => 12, :Axis => (; ygridvisible = false))
            end

            @testset "applying" begin
                path = write_config(
                    mktempdir(), """
                    fontsize = 21
                    [Axis]
                    xgridvisible = false
                    """
                )
                try
                    withenv("MAKIE_CONFIG" => path) do
                        Makie.apply_theme_config()
                    end
                    @test to_value(Makie.theme(:fontsize)) == 21
                    f = Figure()
                    ax = Axis(f[1, 1])
                    @test ax.xgridvisible[] == false
                    @test ax.ygridvisible[] == true

                    # The config file is the starting theme: update_theme! keeps it.
                    update_theme!(fontsize = 10)
                    @test Axis(Figure()[1, 1]).xgridvisible[] == false
                finally
                    set_theme!()
                end
                @test Axis(Figure()[1, 1]).xgridvisible[] == true
            end

            @testset "a broken file gives a warning, not an error" begin
                path = write_config(mktempdir(), "fontsize = ")
                withenv("MAKIE_CONFIG" => path) do
                    @test_logs (:warn, r"could not apply the config file") Makie.apply_theme_config()
                end
                @test to_value(Makie.theme(:fontsize)) == to_value(Makie.MAKIE_DEFAULT_THEME[:fontsize])
            end
        end
    end
end
