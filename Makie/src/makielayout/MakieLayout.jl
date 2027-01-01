import Format
import Animations
using GridLayoutBase
using GridLayoutBase: GridSubposition

include("blocks.jl")
include("geometrybasics_extension.jl")
include("mousestatemachine.jl")
include("types.jl")
include("helpers.jl")
include("defaultattributes.jl")
include("lineaxis.jl")
include("interactions.jl")
include("scrollbar.jl")

include("blocks/axis.jl")
include("blocks/axis3d.jl")
include("blocks/polaraxis.jl")
include("blocks/colorbar.jl")
include("blocks/label.jl")
include("blocks/spinner.jl")
include("blocks/slider.jl")
include("blocks/slidergrid.jl")
include("blocks/intervalslider.jl")
include("blocks/button.jl")
include("blocks/checkbox.jl")
include("blocks/box.jl")
include("blocks/toggle.jl")
include("blocks/legend.jl")
include("blocks/scene.jl")
include("blocks/menu.jl")
include("blocks/table.jl")
include("blocks/textbox.jl")
include("blocks/container.jl")
include("blocks/scrollarea.jl")
include("blocks/card.jl")
include("blocks/tabs.jl")
include("blocks/modal.jl")
include("blocks/paramform.jl")
# HoverMenu type is defined in types.jl; its implementation is in GUI/hovermenu.jl

include("docs/axis.jl")
include("docs/axis3.jl")
include("docs/box.jl")
include("docs/colorbar.jl")
include("docs/legend.jl")
include("docs/polaraxis.jl")

export @Block, Block
export axislegend, axiscolorbar
export open!, close!, replace_content!, refresh_contentsize!, scroll_to!
export card_accessory, filter_cards!
export Between, OneOf, FilePath, convert_form_input
export LegendEntry, MarkerElement, PolyElement, LineElement, LegendElement
export linkxaxes!, linkyaxes!, linkaxes!
export AxisAspect, DataAspect
export autolimits!, limits!, reset_limits!, rlims!, thetalims!
export LinearTicks, WilkinsonTicks, MultiplesTicks, IntervalsBetween, LogTicks, AngularTicks, PseudologTicks, SymlogTicks
export hidexdecorations!, hideydecorations!, hidezdecorations!, hidedecorations!, hidespines!
export hiderdecorations!, hidethetadecorations!
export tight_xticklabel_spacing!, tight_yticklabel_spacing!, tight_ticklabel_spacing!, tightlimits!
export set_close_to!
export labelslider!, labelslidergrid!
export addmouseevents!
export interactions, register_interaction!, deregister_interaction!, activate_interaction!, deactivate_interaction!
export MouseEventTypes, MouseEvent, ScrollEvent, KeysEvent
export hlines!, vlines!, abline!, hspan!, vspan!
export Cycle
export Cycled

# from GridLayoutBase
export GridLayout, GridPosition, GridSubposition
export BBox
export LayoutObservables
export Inside, Outside, Mixed, Protrusion
export Fixed, Auto, Relative, Aspect
export width, height, top, bottom, left, right
export with_updates_suspended
export trim!
# these might conflict with other packages and are not used that often
# insertcols! does already conflict with DataFrames
# export appendcols!, appendrows!, prependcols!, prependrows!, deletecol!, deleterow!, insertrows!, insertcols!
export gridnest!
export AxisAspect, DataAspect
export colsize!, rowsize!, colgap!, rowgap!
export Left, Right, Top, Bottom, TopLeft, BottomLeft, TopRight, BottomRight

# hbox and vbox shadow Makie functions
const hgrid! = GridLayoutBase.hbox!
const vgrid! = GridLayoutBase.vbox!

export grid!, hgrid!, vgrid!

export swap!
export ncols, nrows
export contents, content

@static if VERSION >= v"1.11"
    eval(Expr(:public, :FromData, :TableCell, :TableCellStyle, :TableColors, :TableColumns, :TableContent, :TableHeaderCell, :TableSelection))
end
