describe("crossplot publish_local", function()
    local eaw_env = require("spec.eaw_env")
    local require_utilities = require("spec.require_utilities")

    local main_event_bus

    before_each(function()
        eaw_env.setup_environment()
        require_utilities.replace_require()

        require("deepcore/crossplot/KeyValueStoreBasedEventBus")
        require("deepcore/crossplot/GlobalValueKeyValueStore")
        require("deepcore/crossplot/Mailbox")
        require("deepcore/crossplot/crossplot")

        main_event_bus = MainKeyValueStoreBasedEventBus(Mailbox(GlobalValueKeyValueStore()))
        crossplot:galactic()
    end)

    after_each(function()
        eaw_env.teardown_environment()
        require_utilities.reset_require()
    end)

    local function run_update_cycle()
        crossplot:update()
        main_event_bus:update()
        crossplot:update()
    end

    it("should notify subscribers on update", function()
        local listener = spy.new(function() end)
        crossplot:subscribe("my-event", listener)

        crossplot:publish_local("my-event", "arg1", "arg2")
        crossplot:update()

        assert.spy(listener).was.called_with("arg1", "arg2")
    end)

    it("should not notify subscribers before update", function()
        local listener = spy.new(function() end)
        crossplot:subscribe("my-event", listener)

        crossplot:publish_local("my-event")

        assert.spy(listener).was_not.called()
    end)

    it("should notify subscribers only once", function()
        local listener = spy.new(function() end)
        crossplot:subscribe("my-event", listener)

        crossplot:publish_local("my-event")
        run_update_cycle()
        run_update_cycle()

        assert.spy(listener).was.called(1)
    end)

    it("should not notify unsubscribed listeners", function()
        local listener = spy.new(function() end)
        crossplot:subscribe("my-event", listener)
        crossplot:unsubscribe("my-event", listener)

        crossplot:publish_local("my-event")
        crossplot:update()

        assert.spy(listener).was_not.called()
    end)

    it("should notify listeners with their self argument", function()
        local receiver = {}
        local received_self
        function receiver:on_event()
            received_self = self
        end
        crossplot:subscribe("my-event", receiver.on_event, receiver)

        crossplot:publish_local("my-event")
        crossplot:update()

        assert.are.equal(receiver, received_self)
    end)

    it("should not fail when crossplot is not initialized", function()
        crossplot.__instance = nil

        assert.has_no.errors(function()
            crossplot:publish_local("my-event")
            crossplot:update()
        end)
    end)

    it("should not notify subscribers in other environments", function()
        local other_listener = spy.new(function() end)
        local other_environment = KeyValueStoreBasedEventBus("other", Mailbox(GlobalValueKeyValueStore()))
        other_environment:subscribe("my-event", other_listener)
        other_environment:update()
        main_event_bus:update()

        crossplot:publish_local("my-event")
        run_update_cycle()
        other_environment:update()

        assert.spy(other_listener).was_not.called()
    end)

    it("should notify subscribers when crossplot is the main instance", function()
        crossplot.__instance = nil
        crossplot:main()
        local listener = spy.new(function() end)
        crossplot:subscribe("my-event", listener)

        crossplot:publish_local("my-event", "arg")
        crossplot:update()

        assert.spy(listener).was.called_with("arg")
    end)

    it("should deliver local and global events to the same subscriber", function()
        local received = {}
        crossplot:subscribe("my-event", function(value)
            table.insert(received, value)
        end)

        crossplot:publish_local("my-event", "local")
        crossplot:publish("my-event", "global")
        run_update_cycle()
        run_update_cycle()

        assert.are.same({"local", "global"}, received)
    end)

    it("should deliver local and global events to the same subscriber on the main bus", function()
        crossplot.__instance = nil
        crossplot:main()
        local received = {}
        crossplot:subscribe("my-event", function(value)
            table.insert(received, value)
        end)

        crossplot:publish_local("my-event", "local")
        crossplot:update()
        crossplot:publish("my-event", "global")
        crossplot:update()

        assert.are.same({"local", "global"}, received)
    end)
end)
