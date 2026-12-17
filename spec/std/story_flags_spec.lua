describe("DeepCore story flags", function()
    local env = require("spec.eaw_env")
    local require_utilities = require("spec.require_utilities")
    local definitions
    local flags
    local checks
    local local_player
    local other_player

    local function define(name, definition)
        local path = "spec/test-plugins/" .. name .. "/init"
        definitions[#definitions + 1] = path
        package.loaded[path] = definition
    end

    local function set_flag(player, flag)
        flags[player] = flags[player] or {}
        flags[player][flag] = true
    end

    before_each(function()
        env.setup_environment()
        require_utilities.replace_require()
        require("std/deepcore")
        require("deepcore/std/plugintargets")
        definitions, flags, checks = {}, {}, {}
        local_player, other_player = {}, {}
        _G.Find_Player = function(name)
            if name == "local" then return local_player end
            if name == "Empire" then return other_player end
        end
        _G.Check_Story_Flag = function(player, flag, unused, clear)
            assert.is_true(clear)
            checks[player] = checks[player] or {}
            checks[player][flag] = (checks[player][flag] or 0) + 1
            local active = flags[player] and flags[player][flag] or false
            if flags[player] then flags[player][flag] = nil end
            return active
        end
    end)

    after_each(function()
        for _, path in ipairs(definitions) do package.loaded[path] = nil end
        require_utilities.reset_require()
        env.teardown_environment()
        _G.Find_Player, _G.Check_Story_Flag = nil, nil
        _G.deepcore, _G.crossplot = nil, nil
        package.loaded["std/deepcore"] = nil
    end)

    local function create_game_object(plugins, listeners)
        return deepcore:game_object {
            plugin_folder = "spec/test-plugins",
            plugins = plugins,
            listeners = listeners
        }
    end

    it("fans out a consumed flag to all targets and listeners in the same cycle", function()
        local calls = {}
        for _, name in ipairs({"first", "second"}) do
            define(name, {
                target = PluginTargets.story_flag("WON"),
                init = function()
                    return {update = function() table.insert(calls, name) end}
                end
            })
        end
        define("listener", {
            story_flags = {{flag = "WON", handler = "on_win"}},
            init = function()
                return {on_win = function() table.insert(calls, "listener") end}
            end
        })

        local runtime = create_game_object({"first", "second"}, {"listener"})
        set_flag(local_player, "WON")
        runtime:update()
        assert.are.same({"listener", "first", "second"}, calls)
        assert.are.equal(1, checks[local_player].WON)

        runtime:update()
        assert.are.same({"listener", "first", "second"}, calls)
        assert.are.equal(2, checks[local_player].WON)
    end)

    it("dispatches each configured flag and player independently to listeners and plugins", function()
        local calls = {}
        define("plugin", {
            target = PluginTargets.story_flag("WON", other_player),
            story_flags = {{flag = "LOST", player = other_player, handler = "on_loss"}},
            init = function()
                return {
                    update = function() table.insert(calls, "plugin update") end,
                    on_loss = function() table.insert(calls, "plugin loss") end
                }
            end
        })
        define("listener", {
            story_flags = {
                {flag = "WON", handler = "on_local"},
                {flag = "WON", player = other_player, handler = "on_empire"},
                {flag = "LOST", player = other_player, handler = "on_loss"}
            },
            init = function()
                return {
                    on_local = function() table.insert(calls, "local") end,
                    on_empire = function() table.insert(calls, "empire") end,
                    on_loss = function() table.insert(calls, "loss") end
                }
            end
        })
        local runtime = create_game_object({"plugin"}, {"listener"})
        set_flag(other_player, "WON")
        set_flag(other_player, "LOST")
        runtime:update()

        assert.are.equal("plugin update", calls[4])
        table.sort(calls)
        assert.are.same({"empire", "loss", "plugin loss", "plugin update"}, calls)
        assert.are.equal(1, checks[other_player].WON)
        assert.are.equal(1, checks[other_player].LOST)
        assert.are.equal(1, checks[local_player].WON)
    end)

    it("takes a snapshot before dispatching and detects flags set by handlers next cycle", function()
        local calls = {}
        define("listener", {
            story_flags = {
                {flag = "FIRST", handler = "first"},
                {flag = "SECOND", handler = "second"}
            },
            init = function()
                return {
                    first = function() table.insert(calls, "first"); set_flag(local_player, "SECOND") end,
                    second = function() table.insert(calls, "second") end
                }
            end
        })
        local runtime = create_game_object({}, {"listener"})
        set_flag(local_player, "FIRST")
        runtime:update()
        assert.are.same({"first"}, calls)
        runtime:update()
        assert.are.same({"first", "second"}, calls)
    end)

    it("fails during loading for a missing story flag handler", function()
        define("listener", {
            story_flags = {{flag = "WON", handler = "missing"}},
            init = function() return {} end
        })
        assert.has_error(function() create_game_object({}, {"listener"}) end)
    end)

    it("rejects a story flag subscription with no flag name", function()
        define("listener", {
            story_flags = {{handler = "on_event"}},
            init = function() return {on_event = function() end} end
        })
        assert.has_error(function() create_game_object({}, {"listener"}) end)
    end)

    it("rejects an unresolved player rather than checking a nil player", function()
        _G.Find_Player = function() return nil end
        define("listener", {
            story_flags = {{flag = "WON", handler = "on_event"}},
            init = function() return {on_event = function() end} end
        })
        assert.has_error(function() create_game_object({}, {"listener"}) end)
    end)

    it("initializes a custom callable target before its first update", function()
        local initialized = false
        local target = setmetatable({
            initialize = function(self, services)
                initialized = services ~= nil
            end
        }, {__call = function() return initialized end})
        local updates = 0
        define("plugin", {
            target = target,
            init = function() return {update = function() updates = updates + 1 end} end
        })
        local runtime = create_game_object({"plugin"}, {})
        runtime:update()
        assert.are.equal(1, updates)
    end)

    it("initializes a target shared by multiple plugins only once", function()
        local initialized, updates = 0, 0
        local target = setmetatable({
            initialize = function() initialized = initialized + 1 end
        }, {__call = function() return true end})
        for _, name in ipairs({"first", "second"}) do
            define(name, {
                target = target,
                init = function() return {update = function() updates = updates + 1 end} end
            })
        end
        local runtime = create_game_object({"first", "second"}, {})
        runtime:update()
        assert.are.equal(1, initialized)
        assert.are.equal(2, updates)
    end)

    it("rejects binding the same story target to a different DeepCore instance", function()
        define("plugin", {
            target = PluginTargets.story_flag("WON"),
            init = function() return {update = function() end} end
        })
        create_game_object({"plugin"}, {})
        assert.has_error(function() create_game_object({"plugin"}, {}) end,
            "Story flag target already belongs to another DeepCore instance")
    end)

    it("passes the listener instance to its handler", function()
        local received
        define("listener", {
            story_flags = {{flag = "WON", handler = "on_win"}},
            init = function()
                return {name = "listener", on_win = function(self) received = self.name end}
            end
        })
        local runtime = create_game_object({}, {"listener"})
        set_flag(local_player, "WON")
        runtime:update()
        assert.are.equal("listener", received)
    end)

    it("passes each active flag name to a shared listener handler", function()
        local received = {}
        define("listener", {
            story_flags = {
                {flag = "FILTER_SHIPS", handler = "on_filter"},
                {flag = "FILTER_HEROES", handler = "on_filter"}
            },
            init = function()
                return {
                    on_filter = function(self, flag)
                        received[#received + 1] = flag
                    end
                }
            end
        })
        local runtime = create_game_object({}, {"listener"})
        set_flag(local_player, "FILTER_SHIPS")
        set_flag(local_player, "FILTER_HEROES")

        runtime:update()
        assert.are.equal(2, #received)
        table.sort(received)
        assert.are.same({"FILTER_HEROES", "FILTER_SHIPS"}, received)

        runtime:update()
        assert.are.equal(2, #received)
    end)

    it("runs story-flag listeners in gamescoring", function()
        local calls = 0
        define("listener", {
            story_flags = {{flag = "WON", handler = "on_win"}},
            init = function() return {on_win = function() calls = calls + 1 end} end
        })
        local runtime = deepcore:gamescoring {
            plugin_folder = "spec/test-plugins", plugins = {}, listeners = {"listener"}
        }
        set_flag(local_player, "WON")
        runtime:update()
        assert.are.equal(1, calls)
    end)

    it("runs the router before galactic planet-dependent plugins", function()
        local findplanet = require("spec.fake_findplanet")
        local make_planet = require("spec.fake_planetobject")
        findplanet.setup_findplanet {PlanetA = make_planet("PlanetA", "Owner")}
        local updates = 0
        define("planet", {
            target = PluginTargets.story_flag("WON"),
            requires_planets = true,
            init = function() return {update = function() updates = updates + 1 end} end
        })
        local runtime = deepcore:galactic {
            plugin_folder = "spec/test-plugins", plugins = {"planet"}, listeners = {}
        }
        set_flag(local_player, "WON")
        runtime:update()
        findplanet.teardown_findplanet()
        assert.are.equal(1, updates)
    end)
end)
