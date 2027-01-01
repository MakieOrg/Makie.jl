using Makie: TableSelection, TableCellStyle, to_color

@testset "Table" begin
    black, red, white, green, blue = to_color.((:black, :red, :white, :green, :blue))
    data = (a = [3, 1, 2], b = ["x", "y", "z"])
    make_table(; kw...) = Table(Figure()[1, 1]; data, kw...)
    body(values) = permutedims(reshape(values[3:end], 2, :))
    texts(table) = body(table.plot.text_strings[])
    colors(table) = body(table.plot.rect_colors[])
    textcolors(table) = body(table.plot.text_colors[])
    halign(table) = first.(table.plot.text_aligns[])

    function click_cell(table, row, col, keys...)
        e = events(table.blockscene)
        foreach(key -> e.keyboardbutton[] = Makie.KeyEvent(key, Keyboard.press), keys)
        p = table.plot
        i = length(table.plot.col_names[]) * row + col
        x, y = p.cell_positions[][i] .+ p.cell_sizes[][i] .* (0.5, -0.5)
        e.mouseposition[] = (x, y)
        e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
        e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
        foreach(key -> e.keyboardbutton[] = Makie.KeyEvent(key, Keyboard.release), keys)
        return table.selected[]
    end

    @testset "selected text color" begin
        textcolor = [:green :black; :black :green; :green :green]
        matrix_layer(style, cell) = TableCellStyle(style; textcolor = textcolor[cell.row, cell.column_index])
        table = make_table(colors = (selected_text = :red,), style = [matrix_layer, :selected])
        @test textcolors(table) == [green black; black green; green green]

        table.selected = 2
        @test textcolors(table) == [green black; red red; green green]

        table.sort_column = 1
        @test textcolors(table) == [red red; green green; green black]

        table.selected = (1, 2)
        @test textcolors(table) == [black green; green green; green red]

        for (accent, expected) in ((:navy, white), (:yellow, black))
            table = with_theme(() -> make_table(selected = 1), colors = Makie.derive_colors(; accent))
            @test textcolors(table)[1, :] == [expected, expected]
        end
    end

    @testset "alignment" begin
        table = make_table()
        @test halign(table) == repeat([:right, :left], 4)
        columns = (a = [1, missing], b = [true, false], c = [1.0, 2.0], d = Any[1, "x"])
        @test halign(make_table(data = columns))[1:4] == [:right, :left, :right, :left]

        table.align = [:left, :right]
        @test halign(table) == repeat([:left, :right], 4)

        table.align = values -> eltype(values) <: Number ? :center : :right
        @test halign(table) == repeat([:center, :right], 4)

        table.align = values -> eltype(values) <: Number ? :center : Makie.automatic
        @test halign(table) == repeat([:center, :left], 4)
        table.align = [Makie.automatic, :center]
        @test halign(table) == repeat([:right, :center], 4)
        table.align = [:center, :right]

        table.header.align = :left
        @test halign(table) == [:left; :left; repeat([:center, :right], 3)]
    end

    @testset "a single style function applies below hover and selection" begin
        table = make_table(selected = 1, colors = (cell = :white, stripe = :white, selected = :blue))
        @test colors(table) == [blue blue; white white; white white]

        red_a(style, cell) = cell.column == :a && cell.value > 1 ? TableCellStyle(style; color = :red) : style
        table.style = red_a
        @test colors(table) == [blue blue; white white; red white]

        table.header_style = (style, cell) -> TableCellStyle(style; align = cell.column == :b ? :right : :center)
        @test halign(table)[1:2] == [:center, :right]

        @test_throws "colour" make_table(style = (style, cell) -> TableCellStyle(style; colour = :red)).plot.cell_styles[]
        @test_throws "must return a `TableCellStyle`, not nothing" make_table(style = (style, cell) -> nothing).plot.cell_styles[]
        @test_throws "not :middle" make_table(align = :middle).plot.text_positions[]
    end

    @testset "style layers" begin
        palette = (cell = :white, stripe = :green, selected = :blue, selected_text = :white, cell_text = :black, warning = :red)
        warn_a(style, cell) = cell.column == :a ? TableCellStyle(style; color = cell.colors.warning) : style
        red_text(style, cell) = TableCellStyle(style; textcolor = :red)

        table = make_table(; colors = palette, selected = 1, style = [:stripes, warn_a, red_text, :selected])
        @test colors(table) == [blue blue; red white; red green]
        @test textcolors(table) == [white white; red red; red red]

        table.colors = merge(palette, (warning = :yellow,))
        yellow = to_color(:yellow)
        @test colors(table) == [blue blue; yellow white; yellow green]
        table.colors = palette

        table.style = [:stripes, :selected, warn_a]
        @test colors(table) == [red blue; red white; red green]
        @test textcolors(table) == [white white; black black; black black]

        table.style = [:selected]
        @test colors(table) == [blue blue; white white; white white]

        table.style = nothing
        @test colors(table) == fill(white, 3, 2)

        function swap(style, cell)
            color = style.color == cell.colors.stripe ? cell.colors.cell : cell.colors.stripe
            return TableCellStyle(style; color)
        end
        table.style = (:stripes, swap)
        @test colors(table) == [white white; green green; white white]

        table.header_style = [
            (style, _) -> TableCellStyle(style; color = :red, textcolor = :red),
            (style, _) -> TableCellStyle(style; color = :blue),
        ]
        @test table.plot.rect_colors[][1:2] == [blue, blue]
        @test table.plot.text_colors[][1:2] == [red, red]

        @test_throws "Unknown table style layer :stripe" make_table(style = [:stripe]).plot.cell_styles[]
        @test_throws "The table has no color `missing_text`" make_table(
            style = (style, cell) -> TableCellStyle(style; color = cell.colors.missing_text)
        ).plot.cell_styles[]
    end

    @testset "styles from the whole data" begin
        n_calls = Ref(0)
        mark_maximum = Makie.FromData() do columns
            n_calls[] += 1
            highest = maximum(columns.a)
            return (style, cell) -> cell.value == highest ? TableCellStyle(style; color = :red) : style
        end
        palette = (cell = :white, stripe = :green, selected = :blue)

        table = make_table(; colors = palette, style = mark_maximum)
        @test colors(table) == [red green; white white; green green]
        table.selected = 1
        @test colors(table) == [blue blue; white white; green green]
        @test n_calls[] == 1
        table.data = (a = [3, 1, 4], b = ["x", "y", "z"])
        @test colors(table) == [blue blue; white white; red green]
        @test n_calls[] == 2

        table.style = [:stripes, Makie.FromData(columns -> [mark_maximum, :selected])]
        @test colors(table) == [blue blue; white white; red green]
        table.style = Makie.FromData(Returns(nothing))
        @test colors(table) == [blue blue; white white; green green]
        @test_throws "no column `c`, only a, b" make_table(style = Makie.FromData(columns -> columns.c)).plot.cell_styles[]

        center_numbers(columns) = (style, cell) -> TableCellStyle(
            style; align = eltype(getproperty(columns, cell.column)) <: Number ? :center : :right
        )
        table.header_style = Makie.FromData(center_numbers)
        @test halign(table)[1:2] == [:center, :right]
    end

    @testset "colors default to other colors" begin
        shown(; kw...) = make_table(; colors = (; kw...)).plot.table_colors[]
        default = shown()
        @test default.selected == to_color(Makie.DEFAULT_COLORS.accent)
        @test default.hover == to_color(Makie.DEFAULT_COLORS.accent_subtle)

        from_accent = shown(accent = :yellow)
        derived = Makie.derive_colors(accent = :yellow)
        @test from_accent.selected == to_color(:yellow)
        @test from_accent.selected_text == black
        @test from_accent.hover == to_color(derived.accent_subtle)
        @test from_accent.header == default.header

        dark = shown(background = :black)
        derived = Makie.derive_colors(accent = Makie.DEFAULT_COLORS.accent, background = :black)
        @test (dark.cell, dark.cell_text, dark.header) == (black, white, to_color(derived.surface))

        only_fills = shown(selected = :yellow, header = :navy)
        @test (only_fills.selected_text, only_fills.header_text) == (black, white)
        @test only_fills.hover == default.hover
        @test shown(header = :transparent).header_text == default.header_text

        in_theme = with_theme(make_table; Table = (colors = (stripe = :red,),))
        @test in_theme.plot.table_colors[].stripe == red
        @test in_theme.plot.table_colors[].hover == default.hover
    end

    @testset "styling is type stable" begin
        function gray_missing(style, cell)
            ismissing(cell.value) || return style
            return TableCellStyle(style; textcolor = cell.colors.text_muted, font = :italic)
        end
        table = make_table(data = (a = [1, missing],), style = gray_missing)
        p = table.plot
        cell = Makie.table_cell(p.data[], 2, 2, 1, p.table_colors[])
        @test @inferred(Makie.styled(p.column_styles[][1], p.layers[], cell)) isa TableCellStyle
        @test @inferred(gray_missing(p.column_styles[][1], cell)).textcolor == p.table_colors[].text_muted
        @test textcolors(make_table(style = gray_missing)) == fill(black, 3, 2)
        @test p.text_colors[][3] == p.table_colors[].text_muted
    end

    @testset "sizes follow the font size" begin
        table = make_table()
        sizes() = (table.plot.header_height[], table.plot.row_height_vec[][1], table.plot.text_fontsizes[][[1, end]])
        @test sizes() == (30, 25, [14, 14])
        table.fontsize = 20
        @test sizes() == (38, 32, [20, 20])
        table.padding = (8, 8, 0, 6)
        @test sizes() == (36, 30, [20, 20])
        table.header.fontsize = 10
        table.header.height = 50
        table.row_heights = 40
        @test sizes() == (50, 40, [10, 20])
    end

    @testset "automatic row count uses the mean height" begin
        table = make_table(row_heights = [40, 50, 60], max_visible_rows = Makie.automatic, header = (height = 20,))
        Makie.update!(table.plot; fit_height = 85)
        @test table.plot.visible_rows[] == 1
    end

    @testset "row heights follow their rows" begin
        table = make_table(row_heights = [10, 20, 30], max_visible_rows = 2)
        heights() = table.plot.row_height_vec[]
        @test heights() == [10, 20]
        table.sort_column = 1
        @test heights() == [20, 30]
        table.scroll_offset = 1
        @test heights() == [30, 10]
        table.row_heights = [10]
        @test heights() == [25, 10]
    end

    @testset "scrolling by parts of rows" begin
        numbers = (n = 1:20,)
        make_scrolled(; kw...) = make_table(;
            data = numbers, max_visible_rows = 3, row_heights = 20, header = (height = 20,), kw...
        )
        table = make_scrolled(scroll_offset = 4.25)
        p = table.plot
        y_top = maximum(p.bbox[])[2]
        @test p.data_rows[] == 5:8
        @test p.visible_row_heights[] == [15, 20, 20, 5]
        @test p.table_height[] == 80
        @test last.(p.text_positions[]) == y_top .- [10, 25, 45, 65, 85]
        @test last.(p.cell_sizes[]) == [20, 15, 20, 20, 5]
        rows_area = table.rowscene.viewport[]
        @test (minimum(rows_area)[2], maximum(rows_area)[2]) == (y_top - 80, y_top - 20)

        click_cell(table, 4, 1)
        @test table.selected[] == [TableSelection(8, :)]

        e = events(table.blockscene)
        e.scroll[] = (0.0, -0.5)
        @test table.scroll_offset[] == 5.75
        e.scroll[] = (0.0, -100.0)
        @test table.scroll_offset[] == 17
        @test p.data_rows[] == 18:20

        snapping = make_scrolled(snap_to_rows = true)
        click_cell(snapping, 1, 1)
        e = events(snapping.blockscene)
        offsets = map(1:4) do _
            e.scroll[] = (0.0, -0.25)
            return snapping.scroll_offset[]
        end
        @test offsets == [0, 1, 2, 3]
    end

    @testset "grid encloses the header" begin
        table = make_table()
        @test maximum(last, table.plot.line_points[]) == maximum(table.plot.bbox[])[2]
        @test count(==(maximum(table.plot.bbox[])[2]) ∘ last, table.plot.line_points[]) == 2 + 3
    end

    @testset "data formats" begin
        expected = make_table()
        rows = [(a = a, b = b) for (a, b) in zip(data.a, data.b)]
        for other in (rows, Makie.Tables.dictcolumntable(data))
            table = make_table(data = other)
            @test table.plot.text_strings[] == expected.plot.text_strings[]
            @test table.plot.col_names[] == ["a", "b"]
        end

        expected.data = rows[1:2]
        @test texts(expected) == ["3" "x"; "1" "y"]
        @test_throws "must support the Tables.jl interface" make_table(data = 1)
    end

    @testset "format" begin
        table = make_table(sort_column = 1, format = c -> c.column == :a ? 10c.value : "$(c.value)!")
        @test texts(table) == ["10" "y!"; "20" "z!"; "30" "x!"]
    end

    @testset "floats are rounded" begin
        x = [1 / 3, 1234.567, 2.0, -0.00012345, 0.0, NaN, 1.0f0 / 3, 99.96]
        shown(; kw...) = make_table(; data = (; x), kw...).plot.text_strings[][2:end]
        @test shown() == ["0.333", "1235", "2", "-0.000123", "0", "NaN", "0.333", "100"]
        @test shown(round_digits = 5)[1:2] == ["0.33333", "1234.6"]
        @test shown(round_digits = nothing) == string.(x)
        @test shown(format = c -> 10c.value)[1:2] == ["3.33", "12346"]
        @test shown(format = c -> string(c.value)) == string.(x)
    end

    @testset "long texts end in an ellipsis" begin
        long = "a text that does not fit"
        shown(text; width = 80, kw...) = make_table(; data = (; x = [text]), column_widths = width, kw...).plot.text_strings[]
        shortened = shown(long)[2]
        @test endswith(shortened, "…")
        @test startswith(long, chopsuffix(shortened, "…"))
        @test length(shown(long; width = 60)[2]) < length(shortened) < length(shown(long; width = 100)[2])
        @test shown(long; width = :fit)[2] == long
        @test shown(long; width = 18)[2] == ""

        header = shown(1; column_names = [long], sort_column = 1)[1]
        @test endswith(header, "… ↑")
    end

    @testset "fit widths follow format and style" begin
        width(; kw...) = make_table(; column_widths = :fit, kw...).plot.col_widths[][1]
        plain = width()
        @test width(format = c -> c.value) == plain
        @test width(format = c -> "a long text") > plain
        @test width(style = (style, cell) -> TableCellStyle(style; fontsize = 80)) > plain
        @test width(style = (style, cell) -> cell.selected ? TableCellStyle(style; fontsize = 80) : style, selected = 1) == plain
    end

    @testset "selected has one concrete type" begin
        table = make_table()
        @test table.selected[] isa Vector{TableSelection}
        inputs = [
            2 => [TableSelection(2:2, :)],
            (2, 1) => [TableSelection(2:2, 1:1)],
            (:, 1:2) => [TableSelection(:, 1:2)],
            [1, (3, :)] => [TableSelection(1:1, :), TableSelection(3:3, :)],
            TableSelection(1, 1) => [TableSelection(1:1, 1:1)],
            [] => TableSelection[],
            nothing => TableSelection[],
        ]
        for (input, expected) in inputs
            table.selected = input
            @test table.selected[] isa Vector{TableSelection}
            @test table.selected[] == expected
        end
        @test make_table(selected = 2).selected[] == [TableSelection(2, :)]
    end

    @testset "clicks with selection presets" begin
        rows(indices...) = [TableSelection(i, :) for i in indices]

        table = make_table(sort_column = 1)
        @test click_cell(table, 1, 2) == rows(2)
        @test click_cell(table, 2, 1) == rows(3)
        @test click_cell(table, 2, 2) == rows()

        @test click_cell(make_table(selection = :none), 1, 1) == rows()
        @test click_cell(make_table(selection = :cell), 2, 1) == [TableSelection(2, 1)]

        multicell = make_table(selection = :multicell)
        click_cell(multicell, 1, 1)
        @test click_cell(multicell, 2, 2, Keyboard.left_super) == [TableSelection(1, 1), TableSelection(2, 2)]

        multirow = make_table(selection = :multirow)
        click_cell(multirow, 1, 1)
        @test click_cell(multirow, 3, 1, Keyboard.left_control) == rows(1, 3)
        @test click_cell(multirow, 1, 2, Keyboard.left_control) == rows(3)
        click_cell(multirow, 1, 1, Keyboard.left_control)
        @test click_cell(multirow, 3, 1) == rows(3)

        @test_throws "Unknown table selection :rows" Makie.click_function(:rows)
    end

    @testset "shift adds a range in the displayed order" begin
        table = make_table(data = (a = [3, 1, 2, 4], b = 1:4), selection = :multirow, sort_column = 1)
        selected_rows() = [only(s.rows) for s in table.selected[]]
        click_shift(row) = (click_cell(table, row, 1, Keyboard.left_shift); selected_rows())
        click_cell(table, 3, 1)
        @test table.plot.data_rows[] == [2, 3, 1, 4]
        @test click_shift(1) == [2, 3, 1]
        @test click_shift(4) == [2, 3, 4, 1]
    end

    @testset "shift starts from the last selected row" begin
        table = make_table(data = (a = 1:8, b = 1:8), selection = :multirow)
        selected_rows() = [only(s.rows) for s in table.selected[]]
        click_cell(table, 1, 1)
        click_cell(table, 4, 1, Keyboard.left_super)
        click_cell(table, 6, 1, Keyboard.left_shift)
        @test selected_rows() == [1, 6, 5, 4]
        click_cell(table, 3, 1, Keyboard.left_shift)
        @test selected_rows() == [1, 6, 5, 3, 4]
        click_cell(table, 8, 1, Keyboard.left_super)
        click_cell(table, 7, 1, Keyboard.left_shift)
        @test selected_rows() == [1, 6, 5, 3, 4, 7, 8]
    end

    @testset "clicks with a selection function" begin
        columns = make_table(
            selection = (table, cell) -> (:, cell.column_index), colors = (cell = :white, stripe = :white, selected = :blue)
        )
        @test click_cell(columns, 1, 2) == [TableSelection(:, 2)]
        @test colors(columns) == [white blue; white blue; white blue]

        clicked = []
        table = make_table(selected = 3, selection = (table, cell) -> (push!(clicked, (table, cell.value)); nothing))
        @test click_cell(table, 1, 2) == [TableSelection(3, :)]
        @test clicked == [(table, "x")]
    end

    @testset "hover highlight" begin
        custom = (table, cell) -> error("must not be called for hovering")
        expectations = [:row => [red red], :multirow => [red red], :cell => [white red], :none => [white white], custom => [white red]]
        for (selection, expected) in expectations
            table = make_table(; selection, colors = (cell = :white, stripe = :white, hover = :red))
            table.plot.hovered_cell = (1, 2)
            @test colors(table) == [expected; white white; white white]
        end
    end

    @testset "style can follow the mouse" begin
        table = make_table(sort_column = 1, colors = (cell = :white,), style = nothing)
        @test colors(table) == fill(white, 3, 2)
        function follow_mouse(style, cell)
            (cell.row, cell.column_index) == cell.hover && return TableCellStyle(style; color = :red)
            is_adjacent = cell.hover_position > 0 && abs(cell.position - cell.hover_position) == 1
            return is_adjacent ? TableCellStyle(style; color = :blue) : style
        end
        table.style = [follow_mouse]
        @test colors(table) == fill(white, 3, 2)
        table.plot.hovered_cell = (2, 1)
        @test colors(table) == [blue blue; red white; blue blue]
        table.plot.hovered_cell = (1, 2)
        @test colors(table) == [white red; blue blue; white white]
    end

    @testset "default colors follow the theme" begin
        theme_colors = Makie.derive_colors(; accent = :green, contrast = :white, background = :black)
        table = with_theme(make_table; colors = theme_colors)
        p = table.plot
        rgba(name) = RGBAf(theme_colors[name], 1)
        @test p.rect_colors[][1:2] == fill(rgba(:surface), 2)
        @test p.text_colors[][1:2] == fill(rgba(:text), 2)
        @test p.text_fonts[][1:2] == fill(Makie.to_font("TeX Gyre Heros Makie Bold"), 2)
        @test colors(table)[:, 1] == [rgba(:surface_subtle), rgba(:background), rgba(:surface_subtle)]
        @test textcolors(table) == fill(rgba(:text), 3, 2)
        @test p.grid_color[] == rgba(:border)
        @test p.scrollbar_color[] == RGBAf(1, 1, 1, 0.3)
        p.scrollbar_active = true
        @test p.scrollbar_color[] == RGBAf(1, 1, 1, 0.5)
    end

    @testset "replacing the data" begin
        table = make_table(max_visible_rows = 2, scroll_offset = 1, selected = 3)
        @test texts(table) == ["1" "y"; "2" "z"]
        table.data = (a = [7], b = ["w"])
        @test texts(table) == ["7" "w"]
    end
end
