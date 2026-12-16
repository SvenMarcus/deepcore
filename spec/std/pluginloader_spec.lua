describe("PluginLoader", function()
    local eaw_env = require("spec.eaw_env")
    local require_utilities = require("spec.require_utilities")

    local context
    local plugin_loader
    local defined_definitions = {}

    local function define(name, definition)
        table.insert(defined_definitions, name)
        package.loaded["spec/test-plugins/" .. name .. "/init"] = definition
    end

    before_each(function()
        require_utilities.replace_require()
        eaw_env.setup_environment()
        require("std/PluginLoader")

        context = {name = "the_context"}
        plugin_loader = PluginLoader(context, "spec/test-plugins")
    end)

    after_each(function()
        eaw_env.teardown_environment()
        require_utilities.reset_require()
        package.loaded["spec/test-plugins/ordered-dependencies/init"] = nil
        for _, name in ipairs(defined_definitions) do
            package.loaded["spec/test-plugins/" .. name .. "/init"] = nil
        end
        defined_definitions = {}
        _G.crossplot = nil
    end)

    local function assert_loaded_plugin_stub(plugin)
        assert.are.equal("PLUGIN_STUB", plugin.plugin_info)
        assert.are.equal(context, plugin.context)
    end

    describe("When loading single installed plugin", function()
        it("should load list with configured plugin", function()
            plugin_loader:load {"plugin-stub"}

            local plugin_containers = plugin_loader:get_plugin_containers()
            local container = plugin_containers[1]

            assert.are.equal("THE_TARGET", container.target())
            assert_loaded_plugin_stub(container.plugin)
        end)

        describe("without providing plugin list", function()
            it("should load plugins from InstalledPlugins", function()
                plugin_loader:load()

                local plugin_containers = plugin_loader:get_plugin_containers()
                local container = plugin_containers[1]

                assert.are.equal("THE_TARGET", container.target())
                assert_loaded_plugin_stub(container.plugin)
            end)
        end)
    end)

    describe("When loading plugin arrays", function()
        it("should load only array entries in order", function()
            local loaded = {}
            plugin_loader.load_plugin = function(self, plugin_name)
                table.insert(loaded, plugin_name)
            end

            plugin_loader:load {
                "first",
                "second",
                metadata = "not-a-plugin"
            }

            assert.are.same({"first", "second"}, loaded)
        end)

        it("should pass only dependency array entries in order", function()
            local first = {name = "first"}
            local second = {name = "second"}
            plugin_loader.loaded_plugins.first = first
            plugin_loader.loaded_plugins.second = second
            plugin_loader.loaded_plugins["not-a-dependency"] = {name = "ignored"}

            package.loaded["spec/test-plugins/ordered-dependencies/init"] = {
                dependencies = {
                    "first",
                    "second",
                    metadata = "not-a-dependency"
                },
                init = function(self, ctx, ...)
                    return {dependencies = arg}
                end
            }

            plugin_loader:load_plugin("ordered-dependencies", {})

            assert.are.same({first, second, n = 2},
                plugin_loader.loaded_plugins["ordered-dependencies"].dependencies)
        end)
    end)

    describe("When loading plugin with dependency", function()
        it("should pass dependency to dependent plugin", function()
            plugin_loader:load {"plugin-with-dependency"}

            local plugin_containers = plugin_loader:get_plugin_containers()
            local container = plugin_containers[2]
            
            local received = container.plugin.received_dependency
            assert_loaded_plugin_stub(received)
        end)
    end)

    describe("When loading planet dependent plugin", function()
        it("should load list with planet dependent plugins", function()
            plugin_loader:load {"planet-plugin"}

            local plugin_containers = plugin_loader:get_planet_dependent_plugin_containers()
            local container = plugin_containers[1]
            local plugin = container.plugin

            assert.are.equal("PLANET_PLUGIN", plugin.plugin_info)
        end)
    end)

    describe("When loading plugins with cyclic dependencies", function()
        it("should throw an error", function()
            local cyclic_load = function()
                plugin_loader:load {"cyclic-a", "cyclic-b"}
            end

            assert.has_error(cyclic_load)
        end)
    end)

    describe("When loading plugins and listeners with subscriptions", function()
        before_each(function()
            require("deepcore/crossplot/crossplot")
            crossplot:galactic()
        end)

        local function publish_and_update(event_name, ...)
            crossplot:publish_local(event_name, unpack(arg))
            crossplot:update()
        end

        it("should call the named handler of a listener when the event is published", function()
            local received
            define("a-listener", {
                subscriptions = {{event = "MY_EVENT", handler = "on_event"}},
                init = function()
                    return {on_event = function(self, ...) received = {self = self, args = arg} end}
                end
            })

            plugin_loader:load({}, {"a-listener"})
            publish_and_update("MY_EVENT", "arg1", "arg2")

            assert.are.same({"arg1", "arg2", n = 2}, received.args)
            assert.is_function(received.self.on_event)
        end)

        it("should call the named handler of a plugin when the event is published", function()
            local on_event = spy.new(function() end)
            define("a-plugin", {
                target = function() return true end,
                subscriptions = {{event = "MY_EVENT", handler = "on_event"}},
                init = function() return {on_event = on_event} end
            })

            plugin_loader:load({"a-plugin"})
            publish_and_update("MY_EVENT")

            assert.spy(on_event).was.called(1)
        end)

        it("should subscribe each declared event", function()
            local first = spy.new(function() end)
            local second = spy.new(function() end)
            define("a-listener", {
                subscriptions = {
                    {event = "FIRST", handler = "on_first"},
                    {event = "SECOND", handler = "on_second"}
                },
                init = function() return {on_first = first, on_second = second} end
            })

            plugin_loader:load({}, {"a-listener"})
            publish_and_update("SECOND")

            assert.spy(first).was_not.called()
            assert.spy(second).was.called(1)
        end)

        it("should receive events published through crossplot only once", function()
            local on_event = spy.new(function() end)
            define("a-listener", {
                subscriptions = {{event = "MY_EVENT", handler = "on_event"}},
                init = function() return {on_event = on_event} end
            })
            local main_event_bus = MainKeyValueStoreBasedEventBus(Mailbox(GlobalValueKeyValueStore()))

            plugin_loader:load({}, {"a-listener"})
            crossplot:publish("MY_EVENT")
            crossplot:update()
            main_event_bus:update()
            crossplot:update()

            assert.spy(on_event).was.called(1)
        end)

        it("should not add listeners to the plugin containers", function()
            define("a-listener", {
                subscriptions = {{event = "MY_EVENT", handler = "on_event"}},
                init = function() return {on_event = function() end} end
            })

            plugin_loader:load({"plugin-stub"}, {"a-listener"})

            assert.are.equal(1, table.getn(plugin_loader:get_plugin_containers()))
        end)

        it("should pass context and dependencies to listeners", function()
            local received_context, received_dependency
            define("a-listener", {
                dependencies = {"plugin-stub"},
                init = function(self, ctx, dependency)
                    received_context = ctx
                    received_dependency = dependency
                    return {}
                end
            })

            plugin_loader:load({}, {"a-listener"})

            assert.are.equal(context, received_context)
            assert_loaded_plugin_stub(received_dependency)
        end)

        it("should load listeners after plugins", function()
            local order = {}
            define("a-listener", {
                init = function() table.insert(order, "listener") return {} end
            })
            define("a-plugin", {
                target = function() return true end,
                init = function() table.insert(order, "plugin") return {} end
            })

            plugin_loader:load({"a-plugin"}, {"a-listener"})

            assert.are.same({"plugin", "listener"}, order)
        end)

        it("should raise an error when the handler does not exist", function()
            define("a-listener", {
                subscriptions = {{event = "MY_EVENT", handler = "missing"}},
                init = function() return {} end
            })

            assert.has_error(function() plugin_loader:load({}, {"a-listener"}) end)
        end)

        it("should raise an error when a listener declares an update target", function()
            define("a-listener", {
                target = function() return true end,
                init = function() return {} end
            })

            assert.has_error(function() plugin_loader:load({}, {"a-listener"}) end)
        end)
    end)

    describe("When loading listeners without providing a listener list", function()
        before_each(function()
            require("deepcore/crossplot/crossplot")
            crossplot:galactic()
        end)

        after_each(function()
            package.loaded["spec/test-listeners/InstalledListeners"] = nil
            package.loaded["spec/test-listeners/installed-listener/init"] = nil
            package.loaded["spec/test-broken-listeners/InstalledListeners"] = nil
        end)

        it("should load listeners from InstalledListeners", function()
            plugin_loader = PluginLoader(context, "spec/test-listeners")

            plugin_loader:load({})
            crossplot:publish_local("MY_EVENT")
            crossplot:update()

            assert.are.equal(1, context.received)
        end)

        it("should load no listeners when the folder has no InstalledListeners", function()
            assert.has_no.errors(function() plugin_loader:load({"plugin-stub"}) end)
        end)

        it("should not load InstalledListeners when an explicit list is given", function()
            plugin_loader = PluginLoader(context, "spec/test-listeners")

            plugin_loader:load({}, {})
            crossplot:publish_local("MY_EVENT")
            crossplot:update()

            assert.is_nil(context.received)
        end)

        it("should raise errors thrown by InstalledListeners", function()
            plugin_loader = PluginLoader(context, "spec/test-broken-listeners")

            assert.has_error(function() plugin_loader:load({}) end)
        end)
    end)
end)
