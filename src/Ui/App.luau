--!strict
--!optimize 2

--[=[
	App: the panel: toolbar, bench list, chart, failure message and hover card. `mount` puts it into a
	ScreenGui or dock widget and returns the unmount. A dock widget's top inset is one less, for Studio's 1 px line.
	The left and right arrow keys step through runs while the pointer is over the panel

	Return type: the App module table
	Example usage:
		local unmount = App.mount(widget, state, isDark)
--]=]

local Flux = require("../Packages/Flux")
local BenchList = require("./Views/BenchList")
local Chart = require("./Views/Chart")
local Failure = require("./Views/Failure")
local Components = require("./Components")
local Layout = require("./Layout")
local Motion = require("./Motion")
local RunDialog = require("./Views/RunDialog")
local CaseRows = require("./CaseRows")
local State = require("./State")
local Style = require("./Style")
local Toolbar = require("./Views/Toolbar")
local Tooltip = require("./Tooltip")

local new = Flux.new
local Text = Components.Text

local WIDE_FROM = 760
local ROOMY_FROM = 1040
local LIST_WIDTH = 240
local LIST_HEIGHT_WHEN_NARROW = 190
local SHORTEST_WIDE = 280
local NARROWEST = 480
local SHORTEST_STACKED = 600
local PROGRESS_HEIGHT = 3
local STUDIO_TOP_LINE = 1

local RUN_STEP: { [Enum.KeyCode]: number } = {
	[Enum.KeyCode.Left] = -1,
	[Enum.KeyCode.Right] = 1,
}

local App = {}

local function Panel(state: State.State, tooltip: Tooltip.Tooltip, topLine: number): Frame
	return Tooltip.context:provide(tooltip, function()
		local root = new "Frame" {
			Name = "Bench",
			Size = UDim2.fromScale(1, 1),
			__TAG = { "Panel" },
		}

		local size = Flux.property(root, "AbsoluteSize")
		local wide = Flux.computed(function(): boolean
			return size().X >= WIDE_FROM
		end)

		local tooSmall = Flux.computed(function(): boolean
			if wide() then
				return size().Y < SHORTEST_WIDE
			end
			return size().X < NARROWEST or size().Y < SHORTEST_STACKED
		end)

		local rows = CaseRows.ranked(state)

		local progressWidth = Motion.followWithin(function(): unknown
			return state.running()
		end, function(): number
			return state.progress()
		end, Motion.CHROME)

		local progressShown = Motion.follow(function(): number
			return if state.running() then 1 else 0
		end, Motion.CHROME)

		local function isTyping(): boolean
			for _, box in root:QueryDescendants("TextBox") do
				if (box :: TextBox):IsFocused() then
					return true
				end
			end
			return false
		end

		return Flux.edit(root) {
			InputBegan = function(input: InputObject)
				local step = RUN_STEP[input.KeyCode]
				if step and not isTyping() then
					state.showRun(state.runIndex:peek() + step)
				end
			end,

			new "Frame" {
				Name = "Content",
				Size = UDim2.fromScale(1, 1),
				Visible = function()
					return not tooSmall()
				end,

				Flux.padding({ x = Layout.Inset, bottom = Layout.Inset, top = Layout.Inset - topLine }),
				Flux.list(),

				Toolbar({
					state = state,
					isCompact = function()
						return size().X < ROOMY_FROM
					end,
				}),

				new "Frame" {
					Name = "Body",
					Size = UDim2.fromScale(1, 0),

					Flux.flex(),
					Flux.padding({ top = Layout.Gap }),
					Flux.list({
						direction = function()
							return if wide() then "x" else "y"
						end,
						gap = Layout.Gap,
					}),

					BenchList({
						state = state,
						size = Flux.pick(
							wide,
							UDim2.new(0, LIST_WIDTH, 1, 0),
							UDim2.new(1, 0, 0, LIST_HEIGHT_WHEN_NARROW)
						),
					}),

					Flux.edit(Chart({
						state = state,
						rows = rows,
						size = Flux.pick(wide, UDim2.fromScale(0, 1), UDim2.fromScale(1, 0)),
					})) {
						Flux.flex(),
					},
				},

				Failure({ state = state }),
			},

			new "Frame" {
				Name = "Progress",
				__TAG = { "Progress" },
				Size = function()
					return UDim2.new(progressWidth(), 0, 0, PROGRESS_HEIGHT)
				end,
				BackgroundTransparency = function()
					return 1 - progressShown()
				end,
			},

			Text({
				text = `Panel too small. Make it at least {WIDE_FROM} by {SHORTEST_WIDE}, or {NARROWEST} by {SHORTEST_STACKED}.`,
				tags = { "TextDim" },
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Visible = tooSmall,
			}),

			RunDialog({ state = state }),
			Tooltip.Layer({
				tooltip = tooltip,
				root = root,
				isCovered = function(): boolean
					return state.question() ~= nil
				end,
			}),
		}
	end)
end

function App.mount(
	layer: Instance,
	state: State.State,
	isDark: Flux.Reactive<boolean>,
	tooltip: Tooltip.Tooltip?
): () -> ()
	return Flux.mount(function()
		Style.mount(layer, isDark)
		return Style.dark:provide(isDark, function()
			local topLine = if layer:IsA("DockWidgetPluginGui") then STUDIO_TOP_LINE else 0
			return Panel(state, tooltip or Tooltip.new(), topLine)
		end)
	end, layer)
end

return App
