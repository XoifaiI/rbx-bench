--!strict
--!optimize 2

--[=[
	Failure: the red message under the chart when a run fails or is rejected. Its slot holds the gap above it, so
	it grows from nothing without the panel jumping. A long message scrolls inside TALLEST, and clicking it opens
	the bench at the line it names. Wrapped text with AutomaticSize stops at a ScrollingFrame's window, so the text's
	height is measured by TextBounds, and the last height measured is kept while a new one is on its way

	Return type: the Failure component
	Example usage:
		Failure({ state = state })
--]=]

local Flux = require("../../Packages/Flux")
local Components = require("../Components")
local Layout = require("../Layout")
local Motion = require("../Motion")
local State = require("../State")
local Style = require("../Style")
local TextBounds = require("../TextBounds")
local Tooltip = require("../Tooltip")

local new = Flux.new

local TALLEST = 80
local GUTTER = 8
local HOVER_LEVEL = 1

local function Failure(props: { state: State.State }): Frame
	local state = props.state

	local failure = Motion.fade(function(): string?
		local text = state.message()
		return if text ~= "" then text else nil
	end)

	local function text(): string
		return failure.last() or ""
	end

	local scroller = Components.Scroller({
		Name = "Text",
		AutomaticCanvasSize = Enum.AutomaticSize.None,
	})
	local scrollerSize = Flux.property(scroller, "AbsoluteSize")

	local textHeight = Flux.signal(0)
	Flux.effect(function()
		local measured = TextBounds.height(text(), Style.BODY, scrollerSize().X - GUTTER)
		if measured then
			textHeight(measured)
		end
	end)

	local message = Components.Card({
		Name = "Message",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromScale(1, 0),
		__TAG = { "Message" },
		BackgroundTransparency = function()
			return 1 - failure.shown()
		end,

		Flux.edit(scroller) {
			Size = function()
				return UDim2.new(1, 0, 0, math.min(textHeight(), TALLEST))
			end,
			CanvasSize = function()
				return UDim2.fromOffset(0, textHeight())
			end,

			new "TextButton" {
				Name = "Failure",
				Text = text,
				Size = UDim2.new(1, -GUTTER, 1, 0),
				TextWrapped = true,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextTransparency = function()
					return 1 - failure.shown()
				end,
				__TAG = { "Text", "TextOnBad" },

				Activated = function()
					state.openFailure()
				end,
			},
		},
	})
	local messageSize = Flux.property(message, "AbsoluteSize")

	Tooltip.attach(message, HOVER_LEVEL, function(): Tooltip.Content
		local line = state.failureLine:peek()
		local lines: { Tooltip.Line } = if line then { { label = "At line", value = tostring(line) } } else {}
		return { title = "Click to open the bench", lines = lines }
	end)

	return new "Frame" {
		Name = "MessageSlot",
		ClipsDescendants = true,
		Size = function()
			return UDim2.new(1, 0, 0, failure.shown() * (messageSize().Y + Layout.Gap))
		end,
		Visible = function()
			return Motion.isVisible(failure.shown)
		end,

		Flux.padding({ top = Layout.Gap }),
		message,
	}
end

return Failure
