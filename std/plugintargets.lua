PluginTargets = {}

function PluginTargets.always()
    return function()
        return true
    end
end

function PluginTargets.never()
    return function()
        return false
    end
end

function PluginTargets.interval(seconds)
    return setmetatable(
        {seconds = seconds, next_update = -1, cycle = 0},
        {
            __call = function(t)
                local current_time = GetCurrentTime()
                if t.next_update == -1 or current_time >= t.next_update then
                    t.cycle = t.cycle + 1
                    t.next_update = t.cycle * t.seconds
                    return true
                end

                return false
            end
        }
    )
end

---@class DeepCoreCallableTarget
---@operator call: boolean

---@class DeepCoreInitializableTarget: DeepCoreCallableTarget
---@field initialize fun(self: DeepCoreInitializableTarget, services: DeepCoreServices)

---@class StoryFlagTarget: DeepCoreInitializableTarget
---@field flag_name string
---@field player? PlayerObject
---@field router? StoryFlagRouter
---@field entry? StoryFlagEntry

---@param flag_name string
---@param player? PlayerObject Defaults to the local player
---@return StoryFlagTarget
function PluginTargets.story_flag(flag_name, player)
    return setmetatable(
        {flag_name = flag_name, player = player or Find_Player("local")},
        {
            __index = {
                initialize = function(t, services)
                    if t.router and t.router ~= services.story_flags then
                        error("Story flag target already belongs to another DeepCore instance")
                    end
                    t.router = services.story_flags
                    t.entry = t.router:watch(t.player, t.flag_name)
                end
            },
            __call = function(t)
                return t.entry.active
            end
        }
    )
end
