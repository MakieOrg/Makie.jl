mutable struct ContentRebuild
    lifetime::ObservableLifetime
    keys::IdDict{Block, Any}
    reusable::Base.IdSet{Block}
    running::Bool
end

ContentRebuild() = ContentRebuild(ObservableLifetime(), IdDict{Block, Any}(), Base.IdSet{Block}(), false)
