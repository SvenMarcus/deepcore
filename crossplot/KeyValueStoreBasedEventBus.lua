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
--*   @Filename:            GlobalValueEventBus.lua
--*   @License:             MIT
--*****************************************************************************

require("deepcore/std/class")
require("deepcore/std/Observable")
require("deepcore/crossplot/Mailbox")

---@class KeyValueStoreBasedEventBus
KeyValueStoreBasedEventBus = class()

---@private
function KeyValueStoreBasedEventBus.notify_subscribers(subscribers, event_name, args)
	local observable = subscribers[event_name]
	if observable then
		observable:notify(unpack(args))
	end
end

---@param name string
---@param mailbox Mailbox
---@param initial_route_source? string Startup listener group represented by this endpoint; omit to register routes immediately
function KeyValueStoreBasedEventBus:new(name, mailbox, initial_route_source)
	self.name = (name or tostring(Script))
	self.initial_route_source = initial_route_source
	self.initial_routes_submitted = initial_route_source == nil

	self.mailbox = mailbox
	self.subscribers = {}

	---@type table<string, boolean>
	self.reported_events = {}

	---@type {event_name: string, args: table}[]
	self.pending_local_events = {}
end

---@param event_name string
---@param listener_function fun(...): any
---@param optional_self? table
function KeyValueStoreBasedEventBus:subscribe(event_name, listener_function, optional_self)
	if not self.subscribers[event_name] then
		self.subscribers[event_name] = Observable()
	end

	self.subscribers[event_name]:attach_listener(listener_function, optional_self)
	DebugMessage("Registered listener for %s", event_name)
end

---Sends the complete startup listener list after setup finishes.
---@param required_initial_route_sources? string[] Listener groups that must finish before startup messages are delivered
---@return boolean queued Whether the listener list was queued
function KeyValueStoreBasedEventBus:submit_initial_routes(required_initial_route_sources)
	if self.initial_routes_submitted then
		return false
	end

	-- Send the complete startup listener list in one message.
	local events = {}
	for event_name, subscribers in pairs(self.subscribers) do
		if subscribers:has_listeners() then
			table.insert(events, event_name)
		end
	end
	table.sort(events)

	self.initial_routes_submitted = true
	local queued = self.mailbox:send("busid:main:routes", {
		name = self.name,
		events = events,
		initial_route_source = self.initial_route_source,
		required_initial_route_sources = required_initial_route_sources,
	})
	if queued then
		for _, event_name in ipairs(events) do
			self.reported_events[event_name] = true
		end
		DebugMessage("Crossplot initial routes queued: source=%s endpoint=%s routes=%s",
			tostring(self.initial_route_source), tostring(self.name), tostring(table.getn(events)))
	end
	return queued
end

---@param event_name string
---@param listener_function function
---@param optional_self table
function KeyValueStoreBasedEventBus:unsubscribe(event_name, listener_function, optional_self)
	local subscribers = self.subscribers[event_name]

	if not subscribers then
		return
	end

	subscribers:detach_listener(listener_function, optional_self)
end

---Sends endpoint-level subscribe/unsubscribe messages for changed events.
---@private
function KeyValueStoreBasedEventBus:process_route_changes()
	for event_name, subscribers in pairs(self.subscribers) do
		local has_listeners = subscribers:has_listeners()
		local was_reported = self.reported_events[event_name] == true

		if self.initial_routes_submitted and has_listeners ~= was_reported then
			local key = "busid:main:unsubscribe"
			local message = {
				name = self.name,
				event = event_name,
			}
			if has_listeners then
				key = "busid:main:subscribe"
			end

			if self.mailbox:send(key, message) then
				self.reported_events[event_name] = has_listeners
				DebugMessage("Sent route change for %s to master", event_name)
			end
		end
	end
end

---@param event_name string
---@param ... any
function KeyValueStoreBasedEventBus:publish(event_name, ...)
	self.mailbox:send("busid:main:publish", {
		event_name = event_name,
		args = arg,
	})
end

---Queues an event for the subscribers of this environment only. It is delivered on the next update.
---@param event_name string
---@param ... any
function KeyValueStoreBasedEventBus:publish_local(event_name, ...)
	table.insert(self.pending_local_events, { event_name = event_name, args = arg })
end

---@private
function KeyValueStoreBasedEventBus:process_local_events()
	-- Events published by listeners during delivery wait for the next update.
	local events = self.pending_local_events
	self.pending_local_events = {}

	for _, event in ipairs(events) do
		KeyValueStoreBasedEventBus.notify_subscribers(self.subscribers, event.event_name, event.args)
	end
end

---@private
function KeyValueStoreBasedEventBus:process_notifications()
	local notification = self.mailbox:receive("busid:" .. self.name .. ":notify")

	if type(notification) ~= "table"
		or type(notification.event_name) ~= "string"
		or type(notification.args) ~= "table" then
		return
	end

	KeyValueStoreBasedEventBus.notify_subscribers(self.subscribers, notification.event_name, notification.args)
end

function KeyValueStoreBasedEventBus:update()
	self:process_local_events()
	self:process_notifications()
	self:process_route_changes()
	self.mailbox:process()
end

---@class MainKeyValueStoreBasedEventBus
MainKeyValueStoreBasedEventBus = class()

---@param mailbox Mailbox
---@param wait_for_routes? boolean Whether to hold publications until every required startup listener group has reported its routes
function MainKeyValueStoreBasedEventBus:new(mailbox, wait_for_routes)
	self.name = "busid:main"

	---@type table<string, string[]>
	self.subscribers = {}

	---@type table<string, Observable>
	self.local_subscribers = {}

	---@type {event_name: string, args: table}[]
	self.pending_local_events = {}

	self.mailbox = mailbox
	self.installed_initial_route_sources = {}
	self.required_initial_route_sources = { ["galactic-core"] = true }
	self.routes_ready = not wait_for_routes

	if wait_for_routes then
		self.mailbox:clear("busid:main:ready")
	end
end

---@private
---@param event_name string
---@param subscriber_name string
---@return integer? index
function MainKeyValueStoreBasedEventBus:get_subscriber_index(event_name, subscriber_name)
	local subscribers = self.subscribers[event_name]
	if not subscribers then
		return nil
	end

	for index, name in ipairs(subscribers) do
		if name == subscriber_name then
			return index
		end
	end

	return nil
end

---@private
---@param event_name string
---@param subscriber_name string
function MainKeyValueStoreBasedEventBus:add_subscriber(event_name, subscriber_name)
	if not self.subscribers[event_name] then
		self.subscribers[event_name] = {}
	end

	if not self:get_subscriber_index(event_name, subscriber_name) then
		table.insert(self.subscribers[event_name], subscriber_name)
	end
end

---@private
---@param event_name string
---@param subscriber_name string
function MainKeyValueStoreBasedEventBus:remove_subscriber(event_name, subscriber_name)
	local index = self:get_subscriber_index(event_name, subscriber_name)
	if index then
		table.remove(self.subscribers[event_name], index)
	end
end

---@private
function MainKeyValueStoreBasedEventBus:process_subscriptions()
	local subscriber = self.mailbox:receive("busid:main:subscribe")

	if type(subscriber) ~= "table"
		or type(subscriber.name) ~= "string"
		or type(subscriber.event) ~= "string" then
		return
	end

	DebugMessage("Registering subscriber in MainKeyValueStoreBasedEventBus")
	self:add_subscriber(subscriber.event, subscriber.name)
end

---@private
function MainKeyValueStoreBasedEventBus:process_unsubscriptions()
	local unsubscriber = self.mailbox:receive("busid:main:unsubscribe")

	if type(unsubscriber) ~= "table"
		or type(unsubscriber.name) ~= "string"
		or type(unsubscriber.event) ~= "string" then
		return
	end

	DebugMessage("Trying to unsubscribe in MainKeyValueStoreBasedEventBus")
	if not self.subscribers[unsubscriber.event] then
		DebugMessage("Tried unsubscribing from %s, but no subscribers registered for this event", unsubscriber.event)
		return
	end

	self:remove_subscriber(unsubscriber.event, unsubscriber.name)
end

---Installs one script's complete startup listener list.
---@private
---@param initial_routes table Startup listener information
function MainKeyValueStoreBasedEventBus:process_initial_routes(initial_routes)
	if type(initial_routes) ~= "table"
		or type(initial_routes.name) ~= "string"
		or type(initial_routes.events) ~= "table"
		or type(initial_routes.initial_route_source) ~= "string" then
		return
	end

	for _, event_name in ipairs(initial_routes.events) do
		if type(event_name) ~= "string" then
			return
		end
	end
	if initial_routes.required_initial_route_sources ~= nil then
		if type(initial_routes.required_initial_route_sources) ~= "table" then
			return
		end
		for _, source in ipairs(initial_routes.required_initial_route_sources) do
			if type(source) ~= "string" then
				return
			end
		end
	end

	-- Replace this script's old listener list with its complete startup list.
	for event_name in pairs(self.subscribers) do
		self:remove_subscriber(event_name, initial_routes.name)
	end
	for _, event_name in ipairs(initial_routes.events) do
		self:add_subscriber(event_name, initial_routes.name)
	end
	DebugMessage("Crossplot initial routes installed: source=%s endpoint=%s routes=%s",
		tostring(initial_routes.initial_route_source), tostring(initial_routes.name), tostring(table.getn(initial_routes.events)))

	self.installed_initial_route_sources[initial_routes.initial_route_source] = true
	if initial_routes.required_initial_route_sources then
		self.required_initial_route_sources = {}
		for _, source in ipairs(initial_routes.required_initial_route_sources) do
			self.required_initial_route_sources[source] = true
		end
	end

	local missing_sources = {}
	local required_sources = {}
	for source in pairs(self.required_initial_route_sources) do
		table.insert(required_sources, source)
		if not self.installed_initial_route_sources[source] then
			table.insert(missing_sources, source)
		end
	end
	if table.getn(missing_sources) > 0 then
		table.sort(missing_sources)
		DebugMessage("Crossplot routes waiting: missing sources=%s", table.concat(missing_sources, ","))
		return
	end

	table.sort(required_sources)
	self.routes_ready = true
	self.log_next_publish_after_routes = true
	-- Record that startup listeners are ready.
	self.mailbox:send("busid:main:ready", true)
	DebugMessage("Crossplot routes ready: sources=%s", table.concat(required_sources, ","))
end

---@private
function MainKeyValueStoreBasedEventBus:process_route_sets()
	local initial_routes = self.mailbox:receive("busid:main:routes")

	if initial_routes ~= nil then
		self:process_initial_routes(initial_routes)
	end
end

---@private
function MainKeyValueStoreBasedEventBus:process_publish_messages()
	if not self.routes_ready then
		-- Hold early messages until every startup listener is known.
		return
	end

	local publish_data = self.mailbox:receive("busid:main:publish")

	if type(publish_data) ~= "table"
		or type(publish_data.event_name) ~= "string"
		or type(publish_data.args) ~= "table" then
		return
	end

	if self.log_next_publish_after_routes then
		self.log_next_publish_after_routes = false
		DebugMessage("Crossplot first publication after routes ready: event=%s", publish_data.event_name)
	end
	self:publish(publish_data.event_name, unpack(publish_data.args))
end

---@param event_name string
---@param listener_function function
---@param optional_self table
function MainKeyValueStoreBasedEventBus:subscribe(event_name, listener_function, optional_self)
	if not self.local_subscribers[event_name] then
		self.local_subscribers[event_name] = Observable()
	end

	self.local_subscribers[event_name]:attach_listener(listener_function, optional_self)

	DebugMessage("Registered local listener on master for %s", event_name)
end

---@param event_name string
---@param listener_function function
---@param optional_self table
function MainKeyValueStoreBasedEventBus:unsubscribe(event_name, listener_function, optional_self)
	self.local_subscribers[event_name]:detach_listener(listener_function, optional_self)
end

---@param event_name string
function MainKeyValueStoreBasedEventBus:publish(event_name, ...)
	self:publish_to_local_subscribers(event_name, arg)
	local subscribers = self.subscribers[event_name]

	if not subscribers then
		return
	end

	for _, subscriber_name in ipairs(subscribers) do
		self.mailbox:send("busid:" .. subscriber_name .. ":notify", {
			event_name = event_name,
			args = arg,
		})
	end
end

---Queues an event for the subscribers of this environment only. It is delivered on the next update.
---@param event_name string
---@param ... any
function MainKeyValueStoreBasedEventBus:publish_local(event_name, ...)
	table.insert(self.pending_local_events, { event_name = event_name, args = arg })
end

---@private
function MainKeyValueStoreBasedEventBus:process_local_events()
	-- Events published by listeners during delivery wait for the next update.
	local events = self.pending_local_events
	self.pending_local_events = {}

	for _, event in ipairs(events) do
		self:publish_to_local_subscribers(event.event_name, event.args)
	end
end

---@private
function MainKeyValueStoreBasedEventBus:publish_to_local_subscribers(event_name, arg_table)
	local subscribers = self.local_subscribers[event_name]

	if not subscribers then
		return
	end

	DebugMessage("Publishing %s to local subscribers", tostring(event_name))
	KeyValueStoreBasedEventBus.notify_subscribers(self.local_subscribers, event_name, arg_table)
end

function MainKeyValueStoreBasedEventBus:update()
	self:process_local_events()
	self:process_subscriptions()
	self:process_unsubscriptions()
	self:process_route_sets()
	self:process_publish_messages()
	self.mailbox:process()
end
