require("deepcore/crossplot/crossplot")
require("deepcore/std/PluginLoader")
require("deepcore/std/callable")
require("deepcore/std/plugintargets")
require("deepcore/std/StoryFlagRouter")
require("deepcore/galaxy/GalacticConquest")

deepcore = {}

---@class DeepCoreConfig
---@field plugin_folder string
---@field plugins? string[] Defaults to InstalledPlugins
---@field listeners? string[] Defaults to InstalledListeners when available
---@field context? table
---@field planet_factory? function
---@field required_initial_route_sources? string[] Galactic startup listener groups

---@param config DeepCoreConfig
function deepcore:galactic(config)
    if not config.plugin_folder then
        error("Missing mandatory setting plugin_folder")
    end

    local context = config.context or {}
    local services = {story_flags = StoryFlagRouter()}
    local plugin_loader = PluginLoader(context, config.plugin_folder, services)
    crossplot:galactic("galactic-core")
    context.galactic_conquest = GalacticConquest(config.planet_factory)
    plugin_loader:load(config.plugins, config.listeners)
    table.insert(plugin_loader:get_plugin_containers(), 1, {
        target = PluginTargets.always(), plugin = services.story_flags
    })
    -- Announce the complete listener list only after every plugin is loaded.
    crossplot:submit_initial_routes(config.required_initial_route_sources or {"galactic-core"})

    return {
        planets = context.galactic_conquest.Planets,
        plugin_containers = plugin_loader:get_plugin_containers(),
        planet_dependent_plugin_containers = plugin_loader:get_planet_dependent_plugin_containers(),
        plugin_updatecycle = require("deepcore/std/plugin_updatecycle").galactic_plugin_update_cycle,
        update = function(self)
            crossplot:update()
            self:plugin_updatecycle()
        end
    }
end

---@param config DeepCoreConfig
function deepcore:game_object(config)
    if not config.plugin_folder then
        error("Missing mandatory setting plugin_folder")
    end

    local services = {story_flags = StoryFlagRouter()}
    local plugin_loader = PluginLoader(config.context, config.plugin_folder, services)
    crossplot:game_object()
    plugin_loader:load(config.plugins, config.listeners)
    table.insert(plugin_loader:get_plugin_containers(), 1, {
        target = PluginTargets.always(), plugin = services.story_flags
    })

    return {
        plugin_containers = plugin_loader:get_plugin_containers(),
        plugin_updatecycle = require("deepcore/std/plugin_updatecycle").generic_plugin_update_cycle,
        update = function(self)
            crossplot:update()
            self:plugin_updatecycle()
        end
    }
end

---@param config DeepCoreConfig
function deepcore:gamescoring(config)
    if not config.plugin_folder then
        error("Missing mandatory setting plugin_folder")
    end

    local services = {story_flags = StoryFlagRouter()}
    local plugin_loader = PluginLoader(config.context, config.plugin_folder, services)
    crossplot:main()
    plugin_loader:load(config.plugins, config.listeners)
    table.insert(plugin_loader:get_plugin_containers(), 1, {
        target = PluginTargets.always(), plugin = services.story_flags
    })

    return {
        plugin_containers = plugin_loader:get_plugin_containers(),
        plugin_updatecycle = require("deepcore/std/plugin_updatecycle").generic_plugin_update_cycle,
        update = function(self)
            crossplot:update()
            self:plugin_updatecycle()
        end
    }
end

return deepcore
