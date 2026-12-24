@testset "Reusing ScrollArea and Modal content" begin
    fig = Figure(size = (500, 300))
    modal = Modal(fig; min_size = (300, 160))
    source = Observable(0)
    calls = Int[]
    buttons = Dict{Symbol, Button}()

    function build!(names, value)
        replace_content!(modal; reuse = true) do content
            for (row, name) in enumerate(names)
                button = Button(content[row, 1]; key = name, label = String(name))
                buttons[name] = button
                on(_ -> push!(calls, value), content, button.clicks)
            end
            on(_ -> push!(calls, value), content, source)
        end
    end

    build!([:a, :b], 1)
    a, b = buttons[:a], buttons[:b]
    source[] = 1
    @test calls == [1]
    build!([:b, :a], 2)
    @test buttons[:a] === a
    @test buttons[:b] === b
    @test content(modal[1, 1]) === b
    @test content(modal[2, 1]) === a
    @test length(source.listeners) == 1
    a.clicks[] += 1
    @test calls == [1, 2]

    build!([:b], 3)
    @test b.parent !== nothing
    @test a.parent === nothing
    @test length(source.listeners) == 1
    delete!(modal)
    @test isempty(source.listeners)
end

@testset "A failed rebuild releases subscriptions and can be retried" begin
    fig = Figure(size = (500, 300))
    container = Container(fig[1, 1])
    source = Observable(0)
    calls = Ref(0)
    function build!(fail)
        replace_content!(container) do content
            button = Button(content[1, 1]; key = :button, label = "Retry")
            on(_ -> calls[] += 1, content, source)
            on(_ -> calls[] += 1, content, button.clicks)
            fail && error("interrupted rebuild")
        end
    end

    @test_throws ErrorException build!(true)
    @test isempty(source.listeners)
    build!(false)
    @test length(source.listeners) == 1
    source[] += 1
    content(container[1, 1]).clicks[] += 1
    @test calls[] == 2
    delete!(container)
    @test isempty(source.listeners)
end

@testset "Editable content state and reactive inputs" begin
    fig = Figure(size = (500, 300))
    container = Container(fig[1, 1])
    old_label = Observable("old")
    new_label = Observable("new")
    replace_content!(container) do content
        Textbox(content[1, 1]; key = :text, multiline = true)
        Button(content[2, 1]; key = :button, label = old_label)
    end
    textbox, button = content(container[1, 1]), content(container[2, 1])
    Makie.set!(textbox, "first line\nsecond line")
    replace_content!(container) do content
        Textbox(content[2, 1]; key = :text, multiline = true)
        Button(content[1, 1]; key = :button, label = new_label)
    end
    @test content(container[2, 1]) === textbox
    @test textbox.stored_string[] == "first line\nsecond line"
    @test textbox.editor.multiline[]
    changed = content(container[1, 1])
    @test changed !== button
    @test changed.label[] == "new"
    old_label[] = "stale"
    @test changed.label[] == "new"
    new_label[] = "current"
    @test changed.label[] == "current"
end

@testset "ScrollArea follows the size of a rebuilt Container" begin
    fig = Figure(size = (400, 400))
    area = ScrollArea(fig.scene; bbox = Observable(Rect2f(25, 100, 160, 110)))
    container = Container(area[1, 1])
    build!(n) = replace_content!(container) do content
        for i in 1:n
            Button(content[i, 1]; label = "Row $i", height = 30, width = 60)
        end
    end

    build!(8)
    @test area.contentsize[][2] >= 240
    area.scroll[] = Vec2f(0, area.contentsize[][2])
    @test area.scroll[][2] > 0

    build!(1)
    @test area.contentsize[][2] < 110
    @test area.scroll[] == Vec2f(0, 0)
end
