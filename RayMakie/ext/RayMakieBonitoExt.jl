"""
RayMakie in a Bonito page: a figure wrapped in `RayMakie.WithConfig` is an element of
the page, and what draws it is the page's own GPU, through a WebGPU device of Mantle
that the figures of a page share.
"""
module RayMakieBonitoExt

using Bonito, RayMakie
using Bonito: Session, DOM, @js_str
import Makie, Mantle
using Makie: Observable, on

"The device of a page, which the first figure to ask for it opens."
mutable struct PageDevice
    const opening::ReentrantLock
    device::Union{Nothing, Mantle.Device}
end

function RayMakie.page_device(session::Session; memory::Integer = 576 * 2^20, max_heap_size::Integer = 128 * 2^20,
                              portable_compute::Bool = true, options...)
    root = Bonito.root_session(session)
    page = lock(root.deletion_lock) do
        page = Bonito.get_metadata(root, :raymakie_device, nothing)
        if !(page isa PageDevice)
            page = PageDevice(ReentrantLock(), nothing)
            Bonito.set_metadata!(root, :raymakie_device, page)
        end
        page
    end
    return lock(page.opening) do
        if page.device === nothing
            page.device = Mantle.webgpudevice(root; memory, max_heap_size, portable_compute, options...)
            on(root.on_close) do _
                Mantle.retire!(page.device)
            end
        end
        page.device
    end
end

"""
What a viewport in a page is unless the figure says otherwise: one sample per frame,
kept for as long as nothing moves, and traced in software, which is all WebGPU has.
"""
viewport_config(config::Dict{Symbol, Any}) =
    merge(Dict{Symbol, Any}(:samples => 1, :accumulate => true, :hw_accel => false), config)

# Mantle puts the canvas of a window at the end of the page. This takes it, once it is
# there, into the element the figure has in the page.
const ADOPT_CANVAS = js"""(container, title, shown) => {
    const adopt = () => {
        const canvas = Array.from(document.querySelectorAll('canvas')).find((c) => c.getAttribute('aria-label') === title);
        if (!canvas) return false;
        const owner = canvas.parentElement;
        owner.style.width = '100%';
        owner.style.height = '100%';
        container.replaceChildren(owner);
        return true;
    };
    if (!adopt()) {
        const watching = new MutationObserver(() => { if (adopt()) watching.disconnect(); });
        watching.observe(document.body, { childList: true });
    }
    shown.notify(true);
}"""

function Bonito.jsrender(session::Session, wconfig::RayMakie.WithConfig)
    figure = wconfig.fig
    Makie.update_state_before_display!(figure)
    scene = Makie.get_scene(figure)
    width, height = size(scene)
    # what the canvas of this figure is found by in the page
    title = "RayMakie " * string(objectid(wconfig); base = 62)
    container = DOM.div("Starting RayMakie…"; class = "raymakie-figure",
                        style = "width: min($(width)px, 100%); aspect-ratio: $(width) / $(height); " *
                                "display: flex; align-items: center; justify-content: center;")
    # the page says when it has the element: before that there is no page to ask for a device
    shown = Observable(false)
    Bonito.onload(session, container, js"(container) => ($(ADOPT_CANVAS))(container, $(title), $(shown))")
    on(session, shown) do _
        Base.errormonitor(@async begin
            # (the element's script runs while the page is still loading what came with it)
            Bonito.wait_for_ready(Bonito.root_session(session)) === :success || return
            device = get(() -> RayMakie.page_device(session), wconfig.config, :device)
            config = viewport_config(wconfig.config)
            screen = RayMakie.Screen(scene; config..., device, visible = true, title)
            on(session.on_close) do _
                close(screen)
            end
            display(screen, scene)
        end)
    end
    return Bonito.jsrender(session, container)
end

end # module RayMakieBonitoExt
