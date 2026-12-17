require("deepcore/std/class")

---@class StoryFlagSubscription
---@field flag string
---@field handler string Method name on the plugin or listener instance
---@field player? PlayerObject Defaults to the local player

---@class StoryFlagHandler
---@field instance table
---@field handler fun(instance: table, flag: string)

---@class StoryFlagEntry
---@field player PlayerObject
---@field flag string
---@field active boolean
---@field handlers StoryFlagHandler[]

---@class DeepCoreServices
---@field story_flags StoryFlagRouter

---@class StoryFlagRouter
---@field flags StoryFlagEntry[]
StoryFlagRouter = class()

function StoryFlagRouter:new()
    self.flags = {}
end

---@param player? PlayerObject
---@param flag string
---@return StoryFlagEntry
function StoryFlagRouter:watch(player, flag)
    if not player then
        error("Story flag player could not be resolved")
    end
    if type(flag) ~= "string" or flag == "" then
        error("Story flag name must be a non-empty string")
    end

    for _, entry in ipairs(self.flags) do
        if entry.player == player and entry.flag == flag then
            return entry
        end
    end

    ---@type StoryFlagEntry
    local entry = {player = player, flag = flag, active = false, handlers = {}}
    table.insert(self.flags, entry)
    return entry
end

---@param player? PlayerObject
---@param flag string
---@param instance table
---@param handler fun(instance: table, flag: string)
function StoryFlagRouter:subscribe(player, flag, instance, handler)
    local entry = self:watch(player, flag)
    table.insert(entry.handlers, {instance = instance, handler = handler})
end

function StoryFlagRouter:update()
    for _, entry in ipairs(self.flags) do
        entry.active = Check_Story_Flag(entry.player, entry.flag, nil, true)
    end

    for _, entry in ipairs(self.flags) do
        if entry.active then
            for _, subscription in ipairs(entry.handlers) do
                subscription.handler(subscription.instance, entry.flag)
            end
        end
    end
end
