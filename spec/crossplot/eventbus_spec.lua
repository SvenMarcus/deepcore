describe("Eventbus", function()
    local require_utilities
    local eaw_env

    local busid
    local eventbus

    local slots
    local peer

    before_each(function()
        local make_fake_slots = require("spec.crossplot.fake_slot_store")

        require_utilities = require("spec.require_utilities")
        require_utilities.replace_require()
        
        eaw_env = require("spec.eaw_env")
        eaw_env.setup_environment()
        
        busid = "busid:".._G.Script
        
        require("deepcore/crossplot/KeyValueStoreBasedEventBus")
        require("deepcore/crossplot/Mailbox")
        require("deepcore/crossplot/serializer")
        slots = make_fake_slots()
        peer = Mailbox(slots)
        eventbus = KeyValueStoreBasedEventBus(_G.Script, Mailbox(slots))
    end)

    after_each(function()
        require_utilities.reset_require()
        eaw_env.teardown_environment()
        slots:clear()
    end)

    local function deliver(key, value)
        assert.is_true(peer:send(key, value))
        peer:process()
    end

    local function peek(key)
        local text = slots:read(key)
        if text == nil or text == "" then
            return nil
        end
        return serializer:deserialize(text)
    end

    describe("When subscribing to an event", function()
        it("should set the GlobalValue for the master event bus", function()
            local function func() end
            eventbus:subscribe("MY_EVENT", func)
            
            eventbus:update()

            local subscriber = peer:receive("busid:main:subscribe")
            assert.are.equal(subscriber.name, Script)
            assert.are.equal(subscriber.event, "MY_EVENT")
        end)

        it("should only register the endpoint for the first listener", function()
            eventbus:subscribe("MY_EVENT", function() end)
            eventbus:update()
            peer:receive("busid:main:subscribe")

            eventbus:subscribe("MY_EVENT", function() end)
            eventbus:update()

            assert.is_nil(peer:receive("busid:main:subscribe"))
        end)
    end)

    describe("Given a named initial route source", function()
        before_each(function()
            eventbus = KeyValueStoreBasedEventBus(_G.Script, Mailbox(slots), "galactic-core")
        end)

        it("should submit all routes atomically", function()
            local debug_message = spy.on(_G, "DebugMessage")
            eventbus:subscribe("SECOND_EVENT", function() end)
            eventbus:subscribe("FIRST_EVENT", function() end)

            eventbus:update()
            assert.is_nil(peer:receive("busid:main:subscribe"))
            assert.is_nil(peer:receive("busid:main:routes"))

            eventbus:submit_initial_routes({"galactic-core"})
            eventbus:update()

            assert.are.same({
                name = Script,
                events = {"FIRST_EVENT", "SECOND_EVENT"},
                initial_route_source = "galactic-core",
                required_initial_route_sources = {"galactic-core"}
            }, peer:receive("busid:main:routes"))
            assert.spy(debug_message).was.called_with(
                "Crossplot initial routes queued: source=%s endpoint=%s routes=%s",
                "galactic-core", Script, "2")
        end)

        it("should send later subscription changes normally", function()
            eventbus:submit_initial_routes()
            eventbus:update()
            peer:receive("busid:main:routes")

            eventbus:subscribe("LATE_EVENT", function() end)
            eventbus:update()

            assert.are.same({
                name = Script,
                event = "LATE_EVENT"
            }, peer:receive("busid:main:subscribe"))
        end)
    end)

    describe("Given subscribed to an event", function()
        describe("when publishing event", function()
            it("should call the callback function", function()
                local func = spy.new(function() end)
                eventbus:subscribe("MY_EVENT", func)
                deliver(busid..":notify", { event_name = 'MY_EVENT', args = {4, 2} })

                eventbus:update()

                assert.spy(func).was.called_with(4, 2)
            end)

            it("should reset the GlobalValue", function()
                local func = function() end
                eventbus:subscribe("MY_EVENT", func)
                deliver(busid..":notify", { event_name = 'MY_EVENT', args = {4, 2} })

                eventbus:update()

                assert.is_true(slots:is_empty(busid..":notify"))
            end)

            it("should free the notification before invoking its listener", function()
                local mailbox = busid..":notify"
                local received = {}
                local sender = Mailbox(slots)
                eventbus:subscribe("MY_EVENT", function(value)
                    assert.is_true(slots:is_empty(mailbox))
                    table.insert(received, value)
                    if value == "first" then
                        assert.is_true(sender:send(mailbox, {
                            event_name = "MY_EVENT",
                            args = {"second"}
                        }))
                        sender:process()
                    end
                end)
                deliver(mailbox, {
                    event_name = "MY_EVENT",
                    args = {"first"}
                })

                eventbus:update()

                assert.are.same({"first"}, received)
                assert.are.same({
                    event_name = "MY_EVENT",
                    args = {"second"}
                }, peek(mailbox))

                eventbus:update()

                assert.are.same({"first", "second"}, received)
                assert.is_true(slots:is_empty(mailbox))
            end)

            it("should clear notifications for unknown events", function()
                deliver(busid..":notify", {
                    event_name = "UNKNOWN_EVENT",
                    args = {}
                })

                eventbus:update()

                assert.is_true(slots:is_empty(busid..":notify"))
            end)

            it("should clear malformed notifications without invoking listeners", function()
                local listener = spy.new(function() end)
                eventbus:subscribe("MY_EVENT", listener)
                local malformed_messages = {
                    "not a message",
                    {},
                    {event_name = 42, args = {}},
                    {event_name = "MY_EVENT"},
                    {event_name = "MY_EVENT", args = "not an argument list"}
                }

                for _, message in ipairs(malformed_messages) do
                    deliver(busid..":notify", message)
                    assert.has_no.errors(function()
                        eventbus:update()
                    end)
                    assert.is_true(slots:is_empty(busid..":notify"))
                end

                assert.spy(listener).was.not_called()
            end)

            it("should clear falsey notifications", function()
                slots:write(busid..":notify", "return false")

                assert.has_no.errors(function()
                    eventbus:update()
                end)

                assert.is_true(slots:is_empty(busid..":notify"))
            end)
        end)

        describe("when unsubscribing", function()
            it("should set the GlobalValue for the master event bus", function()
                local function func() end
                eventbus:subscribe("MY_EVENT", func)
                eventbus:update()
                peer:receive("busid:main:subscribe")

                eventbus:unsubscribe("MY_EVENT", func)
                eventbus:update()

                local unsubscriber = peer:receive("busid:main:unsubscribe")
                assert.are.equal(unsubscriber.name, _G.Script)
                assert.are.equal(unsubscriber.event, "MY_EVENT")
            end)

            it("should unregister the endpoint only after the last listener", function()
                local function first() end
                local function second() end
                eventbus:subscribe("MY_EVENT", first)
                eventbus:subscribe("MY_EVENT", second)
                eventbus:update()
                peer:receive("busid:main:subscribe")

                eventbus:unsubscribe("MY_EVENT", first)
                eventbus:update()
                assert.is_nil(peer:receive("busid:main:unsubscribe"))

                eventbus:unsubscribe("MY_EVENT", second)
                eventbus:update()

                local unsubscriber = peer:receive("busid:main:unsubscribe")
                assert.are.equal(unsubscriber.name, _G.Script)
                assert.are.equal(unsubscriber.event, "MY_EVENT")
            end)
        end)
    end)
end)
