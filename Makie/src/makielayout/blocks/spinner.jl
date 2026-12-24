function initialize_block!(sp::Spinner)
    topscene = sp.blockscene
    layoutobservables = sp.layoutobservables

    add_input!(sp, :tick, events(topscene).tick)

    accum = Ref(0.0)
    register_computation!(
        sp, [:tick, :running, :frame_interval], [:frame_idx]
    ) do (tick, running, frame_interval), changed, cached
        frame_idx = isnothing(cached) ? 0.0 : cached[1]
        if running[]
            accum[] += tick.delta_time
            if accum[] >= frame_interval
                accum[] = 0.0
                return (frame_idx + 1,)
            end
        else
            accum[] = 0.0
            return skip_update
        end
    end
    ComputePipeline.unsafe_init!(sp.attributes, :frame_idx, 1)

    map!(
        sp, [:frame_idx, :message, :frames, :running], :displayed
    ) do i, msg, frames, running
        (running && !isempty(frames)) || return ""
        return "$(frames[mod1(i, length(frames))])  $msg"
    end

    add_input!(sp, :computedbbox, layoutobservables.computedbbox)
    map!(sp, :computedbbox, :textpos) do bbox
        tx = bbox.origin[1] + 0.5 * width(bbox)
        ty = bbox.origin[2] + 0.5 * height(bbox)
        if all(isfinite, (tx, ty))
            return Point3f(tx, ty, 0)
        end
        return skip_update
    end
    ComputePipeline.unsafe_init!(sp.attributes, :textpos, Point3f(0))

    t = text!(
        topscene, sp.textpos; text = sp.displayed, fontsize = sp.fontsize,
        color = sp.color, visible = sp.visible,
        align = (:center, :center), markerspace = :data
    )

    on(topscene, raw_string_boundingboxes_obs(t)) do _bb
        bb = only(_bb)
        layoutobservables.autosize[] = (width(bb), height(bb))
        return
    end

    return sp
end
