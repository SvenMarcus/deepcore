--*****************************************************************************
--*    _______ __
--*   |_     _|  |--.----.---.-.--.--.--.-----.-----.
--*     |   | |     |   _|  _  |  |  |  |     |__ --|
--*     |___| |__|__|__| |___._|________|__|__|_____|
--*    ______
--*   |   __ \.-----.--.--.-----.-----.-----.-----.
--*   |      <|  -__|  |  |  -__|     |  _  |  -__|
--*   |___|__||_____|\___/|_____|__|__|___  |_____|
--*                                   |_____|
--*
--*   @Author:              [EaWX]Pox
--*   @Date:                2020-12-23
--*   @Project:             Empire at War Expanded
--*   @Filename:            PluginLoader.lua
--*   @License:             MIT
--*****************************************************************************

require("deepcore/std/class")
require("deepcore/crossplot/crossplot")

---@class DeepCoreEventSubscription
---@field event string
---@field handler string Method name on the plugin or listener instance

---@class DeepCoreListenerDefinition
---@field dependencies? string[]
---@field subscriptions? DeepCoreEventSubscription[]
---@field story_flags? StoryFlagSubscription[]
---@field init fun(self: DeepCoreListenerDefinition, context: table, ...: any): table

---@alias DeepCoreTarget (fun(): boolean) | DeepCoreCallableTarget

---@class DeepCoreTargetHandler
---@field target DeepCoreTarget
---@field handler string Method name on the plugin instance

---@class DeepCorePluginDefinition: DeepCoreListenerDefinition
---@field target? DeepCoreTarget Legacy single target, calls update
---@field targets? DeepCoreTarget | DeepCoreTargetHandler[] Single target calls update
---@field requires_planets? boolean

---@class PluginLoader
PluginLoader = class()

---@param ctx table?
---@param plugin_folder string
---@param services? DeepCoreServices
function PluginLoader:new(ctx, plugin_folder, services)
    self.plugin_folder = plugin_folder
    self.loaded_plugins = {}
    self.plugin_containers = {}
    self.planet_dependent_plugin_containers = {}
    self.context = ctx or {}
    self.services = services or {}
    self.initialized_targets = {}
end

---@param plugin_list string[] @(Optional) A table with plugin folder names
---@param listener_list string[] @(Optional) A table with listener folder names. Defaults to the optional InstalledListeners file. Listeners are loaded after all plugins
function PluginLoader:load(plugin_list, listener_list)
    if not plugin_list then
        plugin_list = require(self.plugin_folder .. "/InstalledPlugins")
    end
    local unresolved_plugins = {}

    -- Plugin lists are ordered, so keep the order chosen by the author.
    for _, plugin_name in ipairs(plugin_list) do
        self:load_plugin(plugin_name, unresolved_plugins)
    end

    listener_list = listener_list or self:load_installed_listeners()
    for _, listener_name in ipairs(listener_list) do
        self:load_plugin(listener_name, unresolved_plugins, true)
    end

    DebugMessage("Loaded %s plugins", tostring(table.getn(self.plugin_containers)))
end

---Unlike InstalledPlugins, InstalledListeners is optional.
---@private
---@return string[]
function PluginLoader:load_installed_listeners()
    local module_path = self.plugin_folder .. "/InstalledListeners"
    local success, result = pcall(require, module_path)
    if success then
        return result
    end

    if string.find(tostring(result), "module '" .. module_path .. "' not found", 1, true) then
        return {}
    end

    error(result, 0)
end

function PluginLoader:get_plugin_containers()
    return self.plugin_containers
end

function PluginLoader:get_planet_dependent_plugin_containers()
    return self.planet_dependent_plugin_containers
end

---@private
---@param is_listener? boolean Listeners only subscribe to events and are never updated
function PluginLoader:load_plugin(plugin_name, unresolved_plugins, is_listener)
    if unresolved_plugins[plugin_name] then
        error("Cyclic Dependency!")
        return
    end

    if self.loaded_plugins[plugin_name] then
        return
    end

    unresolved_plugins[plugin_name] = true
    local plugin_def = require(self.plugin_folder .. "/" .. plugin_name .. "/init")

    if is_listener and (plugin_def.target ~= nil or plugin_def.targets ~= nil) then
        error("Listener " .. plugin_name .. " must not define a target")
    end

    if plugin_def.target ~= nil and plugin_def.targets ~= nil then
        error("Plugin " .. plugin_name .. " must not define both target and targets")
    end

    local loaded_dependencies = {}
    if plugin_def.dependencies and table.getn(plugin_def.dependencies) > 0 then
        -- This order also decides which dependency fills each argument.
        for _, dependency in ipairs(plugin_def.dependencies) do
            if not self.loaded_plugins[dependency] then
                self:load_plugin(dependency, unresolved_plugins)
            end

            table.insert(loaded_dependencies, self.loaded_plugins[dependency])
        end
    end

    self.loaded_plugins[plugin_name] = plugin_def:init(self.context, unpack(loaded_dependencies))
    self:subscribe_handlers(plugin_name, plugin_def.subscriptions, self.loaded_plugins[plugin_name])
    self:subscribe_story_flags(plugin_name, plugin_def.story_flags, self.loaded_plugins[plugin_name])

    -- Listeners are not part of the update cycle
    if not is_listener then
        if plugin_def.targets == nil then
            self:add_target(plugin_name, plugin_def.target, nil, plugin_def.requires_planets)
        elseif type(plugin_def.targets) == "function"
            or (type(plugin_def.targets) == "table"
                and type(getmetatable(plugin_def.targets)) == "table"
                and type(getmetatable(plugin_def.targets).__call) == "function") then
            self:add_target(plugin_name, plugin_def.targets, "update", plugin_def.requires_planets)
        else
            if type(plugin_def.targets) ~= "table" or #plugin_def.targets == 0 then
                error("Plugin " .. plugin_name .. " must define at least one target")
            end
            for _, item in ipairs(plugin_def.targets) do
                if type(item) ~= "table" or type(item.handler) ~= "string" then
                    error("Plugin " .. plugin_name .. " has an invalid target handler")
                end
                self:add_target(plugin_name, item.target, item.handler, plugin_def.requires_planets)
            end
        end
    end

    unresolved_plugins[plugin_name] = nil
end

---@private
function PluginLoader:add_target(plugin_name, target, handler_name, requires_planets)
    if handler_name then
        local metatable = type(target) == "table" and getmetatable(target)
        if type(target) ~= "function" and not (type(metatable) == "table"
            and type(metatable.__call) == "function") then
            error("Plugin " .. plugin_name .. " has an invalid target for " .. handler_name)
        end
    end

    local instance = self.loaded_plugins[plugin_name]
    local handler = handler_name and instance and instance[handler_name]
    if handler_name and type(handler) ~= "function" then
        error("Plugin " .. plugin_name .. " has no handler " .. handler_name)
    end

    if type(target) == "table" and target.initialize and not self.initialized_targets[target] then
        target:initialize(self.services)
        self.initialized_targets[target] = true
    end

    local container = {target = target, plugin = instance, handler = handler}
    if requires_planets then
        table.insert(self.planet_dependent_plugin_containers, container)
    else
        table.insert(self.plugin_containers, container)
    end
end

---@private
---@param plugin_name string
---@param subscriptions? StoryFlagSubscription[]
---@param instance table
function PluginLoader:subscribe_story_flags(plugin_name, subscriptions, instance)
    for _, subscription in ipairs(subscriptions or {}) do
        local handler = instance[subscription.handler]
        if type(handler) ~= "function" then
            error(plugin_name .. " has no handler " .. tostring(subscription.handler)
                .. " for story flag " .. tostring(subscription.flag))
        end
        self.services.story_flags:subscribe(
            subscription.player or Find_Player("local"),
            subscription.flag,
            instance,
            handler
        )
    end
end

---@private
function PluginLoader:subscribe_handlers(plugin_name, subscriptions, instance)
    for _, subscription in ipairs(subscriptions or {}) do
        local handler = instance[subscription.handler]
        if handler == nil then
            error(plugin_name .. " has no handler " .. tostring(subscription.handler)
                .. " for event " .. tostring(subscription.event))
        end

        crossplot:subscribe(subscription.event, handler, instance)
    end
end
