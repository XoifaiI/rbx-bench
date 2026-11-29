--!strict
--!optimize 2

--[=[
	Toolbar: the top bar: run or cancel, the round count, the selected bench, a button per input size, and the run
	strip. A compact bar drops when the bench last ran and the strip's bars, so it fits a narrow panel. Each run in
	the strip is a full-height column you can click anywhere; its bar is the run's baseline median, slowest run full

	Return type: the Toolbar component
	Example usage:
		Toolbar({ state = state, isCompact = isCompact })
--]=]

local Flux = require("../../Packages/Flux")
local Components = require("../Components")
local Format = require("../../Util/Format")
local RunHistory = require("../../Studio/RunHistory")
local Results = require("../../Core/Results")
local Layout = require("../Layout")
local Motion = require("../Motion")
local State = require("../State")
local Tooltip = require("../Tooltip")

local new = Flux.new
local Text = Components.Text
local Button = Components.Button

local STEP_SIZE = UDim2.fromOffset(26, 26)
local STRIP_GAP = 6
local BARS_HEIGHT = 22
local BAR_WIDTH = 8
local COLUMN_WIDTH = 14
local STRIP_LEVEL = 1
local SHORTEST_BAR = 0.15
local ROUNDS_FIELD_WIDTH = 110
local AGO_STEP = 30

local RUN_BUTTON_TEXT: { [State.RunStatus]: string } = {
	idle = "Run",
	running = "Cancel",
	asking = "Cancel",
	cancelling = "Cancelling",
}

local function describeRun(index: number, run: RunHistory.RunRecord, sizeIndex: number): Tooltip.Content
	local record = State.sizeOf(run, sizeIndex)
	local lines: { Tooltip.Line } = {
		{ label = "Ran", value = Format.Ago(os.time() - run.Finished) },
		{ label = `Baseline ({record.Baseline})`, value = Format.Time(State.baselineMedian(run, sizeIndex)) },
		{ label = "Bar height", value = "baseline median, slowest run full" },
	}
	if Results.IsNoisy(record) then
		table.insert(lines, { label = "Noisy", value = `±{Format.Percent(record.Noise)}` })
	end
	return { title = `Run {index}`, lines = lines }
end

local function RunStrip(props: { state: State.State, isCompact: () -> boolean }): Frame
	local state = props.state

	local tallest = Flux.computed(function(): number
		local sizeIndex = state.sizeIndex()
		local most = 0
		for _, run in state.runs() do
			most = math.max(most, State.baselineMedian(run, sizeIndex))
		end
		return most
	end)

	return new "Frame" {
		Name = "RunStrip",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, Layout.ControlHeight),
		Visible = function()
			return #state.runs() > 0
		end,

		Flux.list({ direction = "x", gap = STRIP_GAP, align = "center" }),

		Button({
			text = "<",
			Size = STEP_SIZE,
			onClick = function()
				state.showRun(state.runIndex:peek() - 1)
			end,
		}),

		new "Frame" {
			Name = "Bars",
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, BARS_HEIGHT),
			Visible = function()
				return not props.isCompact()
			end,

			Flux.list({ direction = "x", align = "end" }),

			Flux.forIndex(state.runs, function(index, run: Flux.Node<RunHistory.RunRecord>)
				local height = Motion.enter(function(): number
					local median = State.baselineMedian(run(), state.sizeIndex())
					local share = if tallest() > 0 then median / tallest() else 0
					return math.clamp(share, SHORTEST_BAR, 1)
				end, Motion.DATA, 0)

				local column = new "TextButton" {
					Name = "Run",
					Size = UDim2.fromOffset(COLUMN_WIDTH, BARS_HEIGHT),
					__TAG = { "StripColumn" },

					Activated = function()
						state.showRun(index)
					end,

					new "Frame" {
						Name = "Bar",
						AnchorPoint = Vector2.new(0.5, 1),
						Position = UDim2.fromScale(0.5, 1),
						Size = function()
							return UDim2.new(0, BAR_WIDTH, height(), 0)
						end,
						__TAG = {
							"Button",
							function(): string?
								return if state.runIndex() == index then "Accent" else nil
							end,
						},
					},
				}

				Tooltip.attach(column, STRIP_LEVEL, function(): Tooltip.Content
					return describeRun(index, run:peek(), state.sizeIndex:peek())
				end)

				return column
			end),
		},

		Button({
			text = ">",
			Size = STEP_SIZE,
			onClick = function()
				state.showRun(state.runIndex:peek() + 1)
			end,
		}),

		Text({
			text = function()
				return if props.isCompact()
					then `{state.runIndex()} / {#state.runs()}`
					else `Run {state.runIndex()} of {#state.runs()}`
			end,
			tags = { "TextDim" },
		}),
	}
end

local function Rounds(props: { state: State.State }): Frame
	local state = props.state
	local editing = state.editingRounds

	local field = new "TextBox" {
		Name = "Field",
		Size = UDim2.fromOffset(ROUNDS_FIELD_WIDTH, Layout.ControlHeight),
		PlaceholderText = "Rounds",
		TextXAlignment = Enum.TextXAlignment.Left,
		Visible = editing,
		__TAG = { "Field" },

		Flux.padding({ x = Layout.ControlInset }),
	}

	Flux.edit(field) {
		FocusLost = function(enterPressed: boolean)
			local wanted = tonumber(field.Text)
			if enterPressed and wanted then
				state.setRounds(wanted)
			end
			editing(false)
		end,
	}

	Flux.effect(function()
		if not editing() then
			return
		end

		field.Text = tostring(state.rounds:peek())
		task.defer(function()
			if editing:peek() then
				field:CaptureFocus()
				field.SelectionStart = 1
				field.CursorPosition = #field.Text + 1
			end
		end)
	end)

	return new "Frame" {
		Name = "Rounds",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, Layout.ControlHeight),

		Button({
			text = function()
				return `{state.rounds()} rounds`
			end,
			Visible = function()
				return not editing()
			end,
			enabled = function()
				return state.can("setRounds")
			end,
			onClick = function()
				editing(true)
			end,
		}),

		field,
	}
end

local function Toolbar(props: { state: State.State, isCompact: () -> boolean }): Frame
	local state = props.state

	local function hasBench(): boolean
		return state.selectedPath() ~= nil
	end

	local now = Flux.signal(os.time())
	local ticking = task.spawn(function()
		while true do
			task.wait(AGO_STEP)
			now(os.time())
		end
	end)
	Flux.cleanup(function()
		task.cancel(ticking)
	end)

	local sizes = Flux.computed(function(): { Results.SizeRecord }
		local run = state.selectedRun()
		return if run and #run.Sizes > 1 then run.Sizes else {}
	end)

	return new "Frame" {
		Name = "Toolbar",
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,

		Flux.list({ direction = "x", gap = Layout.Gap, align = "center", wraps = true }),

		Button({
			text = function()
				return RUN_BUTTON_TEXT[state.runStatus()]
			end,
			accent = true,
			enabled = function()
				return hasBench() and (state.can("run") or state.can("cancel"))
			end,
			onClick = function()
				if state.can("cancel") then
					state.cancel()
				else
					state.run()
				end
			end,
		}),

		Rounds({ state = state }),

		Text({
			text = function()
				return state.selectedPath() or "No bench selected"
			end,
			tags = { "TextTitle" },
		}),

		Text({
			text = function()
				local run = state.selectedRun()
				if not run then
					return "Not run yet"
				end
				local ran = `Ran {Format.Ago(now() - run.Finished)}`
				local record = state.sizeRecord()
				return if record and Results.IsNoisy(record)
					then `{ran} · noisy ±{Format.Percent(record.Noise)}`
					else ran
			end,
			tags = { "TextDim" },
			Visible = function()
				return not props.isCompact()
			end,
		}),

		Button({ text = "Open script", enabled = hasBench, onClick = state.open }),

		new "Frame" {
			Name = "Sizes",
			AutomaticSize = Enum.AutomaticSize.XY,
			Visible = function()
				return #sizes() > 0
			end,

			Flux.list({ direction = "x", gap = Layout.Gap, align = "center" }),

			Flux.forIndex(sizes, function(index, size: Flux.Node<Results.SizeRecord>)
				return Button({
					text = function()
						return size().Label
					end,
					selected = function()
						return state.sizeIndex() == index
					end,
					onClick = function()
						state.showSize(index)
					end,
				})
			end),
		},

		new "Frame" { Name = "Spacer", Flux.flex() },

		RunStrip({ state = state, isCompact = props.isCompact }),

		Button({
			text = "Clear runs",
			enabled = function()
				return #state.runs() > 0 and state.can("clear")
			end,
			onClick = state.clear,
		}),
	}
end

return Toolbar
