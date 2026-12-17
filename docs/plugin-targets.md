# Plugin update targets

Existing plugins can use `target` to schedule their `update` method. The
`targets` field also accepts a single target with the same behavior:

```lua
---@type DeepCorePluginDefinition
local plugin = {
    targets = PluginTargets.interval(10),
    init = function(self, context)
        return MyPlugin(context)
    end
}
return plugin
```

To schedule different methods, use an array of target and handler pairs:

```lua
---@type DeepCorePluginDefinition
local plugin = {
    targets = {
        {target = PluginTargets.interval(10), handler = "refresh"},
        {target = PluginTargets.story_flag("MISSION_WON"), handler = "on_win"}
    },
    init = function(self, context)
        return MyPlugin(context)
    end
}
return plugin
```

Handlers are methods on the same plugin instance. Every matching target calls
its handler in declaration order. Planet-dependent plugins receive the current
planet in each handler. A target shared by multiple handlers is evaluated once
per update cycle, including across planets.

Use either `target` or `targets`, not both. Listener definitions cannot declare
update targets. Target objects with an `initialize(services)` method are
initialized once per DeepCore instance before the first update.
