describe("DeepCore multiple update targets", function()
    local env = require("spec.eaw_env")
    local require_utilities = require("spec.require_utilities")
    local paths

    local function define(name, definition)
        local path = "spec/test-plugins/" .. name .. "/init"
        paths[#paths + 1] = path
        package.loaded[path] = definition
    end

    local function runtime(plugins, listeners)
        return deepcore:game_object {
            plugin_folder = "spec/test-plugins",
            plugins = plugins,
            listeners = listeners or {}
        }
    end

    before_each(function()
        env.setup_environment()
        require_utilities.replace_require()
        require("std/deepcore")
        paths = {}
    end)

    after_each(function()
        for _, path in ipairs(paths) do package.loaded[path] = nil end
        require_utilities.reset_require()
        env.teardown_environment()
        _G.deepcore, _G.crossplot = nil, nil
        package.loaded["std/deepcore"] = nil
    end)

    it("dispatches each matching target to its method on the same instance", function()
        local calls = {}
        define("multiple", {
            targets = {
                {target = function() return true end, handler = "first"},
                {target = function() return false end, handler = "skipped"},
                {target = function() return true end, handler = "last"}
            },
            init = function()
                return {
                    name = "instance",
                    first = function(self) table.insert(calls, self.name .. ":first") end,
                    skipped = function() table.insert(calls, "skipped") end,
                    last = function(self) table.insert(calls, self.name .. ":last") end
                }
            end
        })
        runtime({"multiple"}):update()
        assert.are.same({"instance:first", "instance:last"}, calls)
    end)

    it("accepts a single callable table target and calls update", function()
        local calls = 0
        define("single", {
            targets = setmetatable({}, {__call = function() return true end}),
            init = function() return {update = function() calls = calls + 1 end} end
        })
        local instance = runtime({"single"})
        instance:update()
        assert.are.equal(1, calls)
    end)

    it("accepts a single function target and calls update", function()
        local calls = 0
        define("single", {
            targets = function() return true end,
            init = function() return {update = function() calls = calls + 1 end} end
        })
        runtime({"single"}):update()
        assert.are.equal(1, calls)
    end)

    it("initializes and evaluates shared targets once per cycle", function()
        local initialized, evaluated, calls = 0, 0, {}
        local target = setmetatable({
            initialize = function() initialized = initialized + 1 end
        }, {__call = function() evaluated = evaluated + 1; return true end})
        define("multiple", {
            targets = {{target = target, handler = "first"}, {target = target, handler = "second"}},
            init = function()
                return {
                    first = function() calls[#calls + 1] = "first" end,
                    second = function() calls[#calls + 1] = "second" end
                }
            end
        })
        local instance = runtime({"multiple"})
        instance:update()
        instance:update()
        assert.are.equal(1, initialized)
        assert.are.equal(2, evaluated)
        assert.are.same({"first", "second", "first", "second"}, calls)
    end)

    it("rejects conflicting target and targets definitions", function()
        define("invalid", {
            target = PluginTargets.always(), targets = PluginTargets.always(),
            init = function() return {update = function() end} end
        })
        assert.has_error(function() runtime({"invalid"}) end)
    end)

    it("rejects listeners with targets", function()
        define("invalid", {targets = PluginTargets.always(), init = function() return {} end})
        assert.has_error(function() runtime({}, {"invalid"}) end)
    end)

    it("reports missing handlers while loading", function()
        define("invalid", {
            targets = {{target = PluginTargets.always(), handler = "missing"}},
            init = function() return {} end
        })
        assert.has_error(function() runtime({"invalid"}) end)
    end)

    it("rejects a target entry that cannot be called", function()
        define("invalid", {
            targets = {{target = {}, handler = "run"}},
            init = function() return {run = function() end} end
        })
        assert.has_error(function() runtime({"invalid"}) end)
    end)

    it("routes a story flag target in a target list alongside story listeners", function()
        local player, flag, calls = {}, false, {}
        _G.Find_Player = function() return player end
        _G.Check_Story_Flag = function()
            local result = flag
            flag = false
            return result
        end
        define("plugin", {
            targets = {{target = PluginTargets.story_flag("WON"), handler = "on_win"}},
            story_flags = {{flag = "WON", handler = "on_flag"}},
            init = function()
                return {
                    on_win = function() calls[#calls + 1] = "target" end,
                    on_flag = function(self, name) calls[#calls + 1] = name end
                }
            end
        })
        local instance = runtime({"plugin"})
        flag = true
        instance:update()
        instance:update()
        _G.Find_Player, _G.Check_Story_Flag = nil, nil
        assert.are.same({"WON", "target"}, calls)
    end)

    it("passes planets to each matching handler and caches a shared target", function()
        local findplanet = require("spec.fake_findplanet")
        local make_planet = require("spec.fake_planetobject")
        local make_player = require("spec.fake_playerobject")
        local evaluated, calls = 0, {}
        _G.Find_Player = function() return make_player("Owner") end
        findplanet.setup_findplanet {
            PlanetA = make_planet("PlanetA", "Owner"),
            PlanetB = make_planet("PlanetB", "Owner")
        }
        local target = function() evaluated = evaluated + 1; return true end
        define("planet", {
            requires_planets = true,
            targets = {{target = target, handler = "first"}, {target = target, handler = "second"}},
            init = function()
                return {
                    first = function(self, planet) calls[#calls + 1] = {handler = "first", planet = planet} end,
                    second = function(self, planet) calls[#calls + 1] = {handler = "second", planet = planet} end
                }
            end
        })
        local instance = deepcore:galactic {
            plugin_folder = "spec/test-plugins", plugins = {"planet"}, listeners = {}
        }
        instance:update()
        findplanet.teardown_findplanet()
        _G.Find_Player = nil
        assert.are.equal(1, evaluated)
        assert.are.equal(4, #calls)
        assert.are.equal("first", calls[1].handler)
        assert.are.equal("second", calls[2].handler)
        assert.are.equal(calls[1].planet, calls[2].planet)
        assert.are_not.equal(calls[1].planet, calls[3].planet)
    end)
end)
