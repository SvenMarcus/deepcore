return {
    subscriptions = {{event = "MY_EVENT", handler = "on_event"}},
    init = function(self, ctx)
        return {
            on_event = function()
                ctx.received = (ctx.received or 0) + 1
            end
        }
    end
}
