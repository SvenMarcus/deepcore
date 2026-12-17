require("deepcore/std/class")

StoryFlagRouter = class()

function StoryFlagRouter:new()
    self.flags = {}
end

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

    local entry = {player = player, flag = flag, active = false, handlers = {}}
    table.insert(self.flags, entry)
    return entry
end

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
                subscription.handler(subscription.instance)
            end
        end
    end
end
