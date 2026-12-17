# Story flags

DeepCore polls registered story flags once per update. A flag is checked once per
player, even when several targets and handlers use it, so they all see the same
result. Checking clears the flag. Occurrences that happen before the next poll
may therefore be indistinguishable.

A plugin can use a story flag as its update target:

```lua
---@type DeepCorePluginDefinition
local definition = {
    target = PluginTargets.story_flag("MISSION_WON", Find_Player("Empire")),
    init = function(self, context)
        return MissionPlugin(context)
    end
}
return definition
```

For multiple update targets and methods, see [plugin targets](plugin-targets.md).

The player is optional and defaults to `Find_Player("local")`. Targets are for
use by the DeepCore update cycle, not for calling independently.

Plugins and listeners can also declare handlers for multiple flags:

```lua
---@type DeepCoreListenerDefinition
local definition = {
    story_flags = {
        {flag = "MISSION_WON", handler = "on_win", player = Find_Player("Empire")},
        {flag = "MISSION_LOST", handler = "on_loss"}
    },
    init = function(self, context)
        return MissionListener(context)
    end
}
return definition
```

Handlers are methods on the returned instance and receive the flag name after
`self`. The same handler can be registered for multiple flags; it is called
once for each active flag. Omit `player` to use the local player. A listener
needs no update target.
Flags are polled before handlers and plugin updates run; flags set by handlers or
plugin updates are picked up in a later update. Do not rely on an order between
different flags.

Callable table targets may provide `initialize(services)`. DeepCore calls it
once per target when loading plugins, before updates begin. A target object can
be shared by plugins in one DeepCore instance; story-flag target objects cannot
be reused by another instance.
