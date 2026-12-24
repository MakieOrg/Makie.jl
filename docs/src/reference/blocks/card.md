# Card

A titled, foldable panel. The header bar holds a fold arrow, the title and a cell for header widgets.
The body works like a `GridLayout`: place blocks in it with `card[i, j]`.

```@figure
fig = Figure(size = (400, 300))
card = Card(fig[1, 1]; title = "Color")
Label(card[1, 1], "Hue"); Slider(card[1, 2]; range = 0:360, startvalue = 200)
Label(card[2, 1], "Saturation"); Slider(card[2, 2]; range = 0:0.01:1, startvalue = 0.6)
fig
```

## Folding and hiding

`open` folds the body away and keeps the header, so the card can be clicked open again.
Clicking the header toggles `open` unless `foldable = false`.

`visible = false` removes the whole card. Unlike `hide!`, which stops a block from drawing but keeps its space, a hidden card reports zero height, so the cards below it move up.

The space below a card is part of the card (the `spacing` attribute), so a hidden card takes its gap with it.
Build a stack of cards in a `GridLayout` with `default_rowgap = 0`.

```@figure
fig = Figure(size = (400, 300))
stack = GridLayout(fig[1, 1]; valign = :top, default_rowgap = 0)
cards = [Card(stack[i, 1]; title = "Effect $i") for i in 1:4]
for card in cards
    Slider(card[1, 1]; range = 0:0.01:1)
end
cards[2].open = false    # the header stays, the body folds away
cards[3].visible = false # card 4 moves up
fig
```

`filter_cards!` sets `visible` on many cards and updates the layout once:

```julia
filter_cards!(stack, cards) do card
    occursin(lowercase(query[]), lowercase(card.title[]))
end
```

## Header widgets

`card_accessory(card)` is a cell on the right side of the header bar.
Several widgets in it line up from right to left, clear of the title.

```@figure
fig = Figure(size = (400, 200))
card = Card(fig[1, 1]; title = "Layer", valign = :top)
Button(card_accessory(card); label = "×", height = 20, width = 20, padding = (0, 0, 0, 0))
Slider(card[1, 1]; range = 0:0.01:1)
fig
```

## Selection

`selected = true` tints the header and draws an outline around the card.

```@figure
fig = Figure(size = (400, 250))
stack = GridLayout(fig[1, 1]; valign = :top, default_rowgap = 0)
cards = [Card(stack[i, 1]; title = "Layer $i", open = false) for i in 1:3]
cards[2].selected = true
fig
```

`headerclicks` counts left clicks on the header bar (outside the header widgets), so a list of cards can select on it:

```julia
for card in cards
    on(card, card.headerclicks) do _
        foreach(c -> c.selected = c === card, cards)
    end
end
```

## Attributes

```@attrdocs
Card
```
