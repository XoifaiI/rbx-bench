--!strict
--!optimize 2

--[=[
	Chart: the chart card: the distribution plot, its axes and a MedianBar per case. Bars start at zero and leave
	room after them for their labels. While the plot's samples would fill SHARED_FROM of its width from zero, the
	plot takes the bars' scale and one set of round grid lines runs unbroken through both; otherwise it zooms to its
	samples. A round axis ends on a whole step, so its lines fall on the equal fractions PlotPixels draws. The bar
	area keeps the height of the tallest run of the size on show, and the handle above it trades plot height for
	bar room; a drag's height is saved, and a double click hands it back

	Return type: the Chart component
	Example usage:
		Chart({ state = state, rows = rows, size = UDim2.fromScale(1, 1) })
--]=]

local Flux = require("../../Packages/Flux")
local CaseRows = require("../CaseRows")
local Components = require("../Components")
local Format = require("../../Util/Format")
local Layout = require("../Layout")
local MedianBar = require("./MedianBar")
local Motion = require("../Motion")
local Plot = require("./Plot")
local Results = require("../../Core/Results")
local State = require("../State")

local new = Flux.new
local Text = Components.Text

type Row = CaseRows.Row
type Listing = MedianBar.Listing

type Axis = {
	length: number,
	step: number,
	steps: number,
}

type Tick = {
	place: number,
	text: string,
}

local TICKS_HEIGHT = 20
local Y_STEP = 0.16
local STACK_GAP = 6
local MEDIANS_TALLEST = 250
local MEDIANS_SHORTEST = 56
local PLOT_SHORTEST = 96
local REST_BELOW = 44
local SPLITTER_HEIGHT = 10
local GRIP_WIDTH = 36
local GRIP_HEIGHT = 4
local SPLITTER_LAYER = 5
local DOUBLE_CLICK_SECONDS = 0.35
local FEWEST_BAR_STEPS = 4
local SHARED_FROM = 0.5
local LONGEST_REACH = 0.9
local SHORTEST_LONGEST_REACH = 0.4
local NARROWEST_SCALE = 1e-9
local EDGE_LABEL_FROM = 0.95
local NICE_STEPS = { 10, 5, 2, 1 }
local PLOT_PRECISION = 10

local function stackHeight(cases: { Results.CaseRecord }): number
	local total = 0
	for _, case in cases do
		total += MedianBar.slotHeight(case)
	end
	return total
end

local function niceStep(widest: number): number
	local magnitude = 10 ^ math.floor(math.log10(widest))
	for _, multiple in NICE_STEPS do
		if multiple * magnitude <= widest then
			return multiple * magnitude
		end
	end
	return magnitude
end

local function axisFor(top: number): Axis
	local step = niceStep(math.max(top, NARROWEST_SCALE) / FEWEST_BAR_STEPS)
	local steps = math.max(math.ceil(top / step), 1)
	return { length = steps * step, step = step, steps = steps }
end

local function roundTicks(axis: Axis): { Tick }
	local ticks: { Tick } = {}
	for index = 0, axis.steps do
		local time = index * axis.step
		table.insert(ticks, { place = index / axis.steps, text = Format.AxisTime(time, axis.length, axis.step) })
	end
	return ticks
end

local function rangeTicks(range: NumberRange): { Tick }
	local ticks: { Tick } = {}
	local last = Layout.PlotColumns - 1
	local width = range.Max - range.Min
	for line = 0, last do
		local time = range.Min + width * line / last
		table.insert(ticks, {
			place = line / last,
			text = Format.AxisTime(time, range.Max, width / last / PLOT_PRECISION),
		})
	end
	return ticks
end

local function TimeLabels(
	name: string,
	ticks: Flux.Node<{ Tick }>,
	isShown: Flux.Reactive<boolean>,
	beside: () -> Flux.Insets
): Frame
	return new "Frame" {
		Name = name,
		Size = UDim2.new(1, 0, 0, TICKS_HEIGHT),
		Visible = isShown,

		Flux.padding(beside),

		Flux.forIndex(ticks, function(_index, tick: Flux.Node<Tick>)
			return Text({
				text = function()
					return tick().text
				end,
				tags = { "TextDim", "TextSmall" },
				AnchorPoint = function()
					local place = tick().place
					local anchor = if place == 0 then 0 elseif place >= EDGE_LABEL_FROM then 1 else 0.5
					return Vector2.new(anchor, 0)
				end,
				Position = function()
					return UDim2.fromScale(tick().place, 0)
				end,
			})
		end),
	}
end

local function Shares(peak: Flux.Spring<number>): Frame
	local labels: { TextLabel } = {}
	local last = Layout.PlotLevels - 1
	for level = last, 0, -1 do
		local fraction = level / last
		table.insert(
			labels,
			Text({
				text = function()
					return string.format("%d%%", math.round(peak() * fraction * fraction * 100))
				end,
				tags = { "TextDim", "TextSmall" },
				LayoutOrder = last - level,
			})
		)
	end

	return new "Frame" {
		Name = "Shares",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),

		Flux.padding({ right = Layout.GapSmall }),
		Flux.list({ justify = "between", align = "end" }),
		labels,
	}
end

local function GridLines(ticks: Flux.Node<{ Tick }>, isShown: Flux.Reactive<boolean>, beside: () -> Flux.Insets): Frame
	return new "Frame" {
		Name = "Grid",
		Size = UDim2.fromScale(1, 1),
		Visible = isShown,

		Flux.padding(beside),

		Flux.forIndex(ticks, function(_index, tick: Flux.Node<Tick>)
			return new "Frame" {
				Name = "Line",
				AnchorPoint = function()
					return Vector2.new(tick().place, 0)
				end,
				Position = function()
					return UDim2.fromScale(tick().place, 0)
				end,
				Size = UDim2.new(0, 1, 1, 0),
				__TAG = { "GridLine" },
			}
		end),
	}
end

local function Splitter(props: {
	isShown: Flux.Node<boolean>,
	lines: Frame,
	onStart: () -> (),
	onDrag: (moved: number) -> (),
	onRelease: () -> (),
	onReset: () -> (),
}): TextButton
	local isDragging = Flux.signal(false)
	local startY = 0
	local lastPressAt: number? = nil

	return new "TextButton" {
		Name = "Splitter",
		Size = UDim2.new(1, 0, 0, SPLITTER_HEIGHT),
		ZIndex = SPLITTER_LAYER,
		Visible = props.isShown,
		__TAG = { "Splitter" },

		new "UIDragDetector" {
			ResponseStyle = Enum.UIDragDetectorResponseStyle.CustomOffset,

			DragStart = function(at: Vector2)
				local now = os.clock()
				if lastPressAt and now - lastPressAt < DOUBLE_CLICK_SECONDS then
					lastPressAt = nil
					props.onReset()
					return
				end

				lastPressAt = now
				startY = at.Y
				props.onStart()
				isDragging(true)
			end,
			DragContinue = function(at: Vector2)
				if isDragging:peek() then
					props.onDrag(at.Y - startY)
				end
			end,
			DragEnd = function()
				if isDragging:peek() then
					isDragging(false)
					props.onRelease()
				end
			end,
		},

		props.lines,

		new "Frame" {
			Name = "Grip",
			ZIndex = 2,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(GRIP_WIDTH, GRIP_HEIGHT),
			__TAG = {
				"Grip",
				function(): string?
					return if isDragging() then "GripDragging" else nil
				end,
			},
		},
	}
end

local function Chart(props: { state: State.State, rows: Flux.Node<{ Row }>, size: Flux.Reactive<UDim2> }): Frame
	local state = props.state
	local rows = props.rows

	local function bench(): string?
		return state.selectedPath()
	end

	local listing = Flux.signal({} :: { Listing })

	local bars = new "Frame" {
		Name = "Bars",
	}
	local barsSize = Flux.property(bars, "AbsoluteSize")

	local peakShare = Flux.computed(function(): number
		local peak = 0
		for _, row in rows() do
			for _, share in row.case.Histogram.Bins do
				peak = math.max(peak, share)
			end
		end
		return math.clamp(math.ceil(peak / Y_STEP) * Y_STEP, Y_STEP, 1)
	end)

	local shownPeak = Motion.followWithin(bench, function(): number
		return peakShare()
	end, Motion.DATA)

	local shares = Shares(shownPeak)
	local axisSize = Flux.property(shares, "AbsoluteSize")

	local function gutter(): number
		return axisSize().X
	end

	local function besideAxis(): Flux.Insets
		return { left = gutter() }
	end

	local barsLength = Flux.computed(function(): number
		local track = math.max(barsSize().X - gutter(), 1)
		local length = 0
		for _, row in rows() do
			local label = (MedianBar.labelWidth(row.case) or 0) + Layout.ScrollBar
			local reach = math.clamp((track - label) / track, SHORTEST_LONGEST_REACH, LONGEST_REACH)
			length = math.max(length, row.case.Stats.Median / reach)
		end
		return length
	end)

	local samples = Flux.computed(function(): NumberRange
		local first = rows()[1]
		if not first then
			return NumberRange.new(0)
		end
		return NumberRange.new(first.case.Histogram.Low, first.case.Histogram.High)
	end)

	local sharedAxis = Flux.computed(function(): Axis
		return axisFor(math.max(barsLength(), samples().Max))
	end)

	local isShared = Flux.computed(function(): boolean
		local range = samples()
		return range.Max > 0 and (range.Max - range.Min) / sharedAxis().length >= SHARED_FROM
	end)

	local barAxis = Flux.computed(function(): Axis
		return if isShared() then sharedAxis() else axisFor(barsLength())
	end)

	local plotTicks = Flux.computed(function(): { Tick }
		return rangeTicks(samples())
	end)

	local barTicks = Flux.computed(function(): { Tick }
		return roundTicks(barAxis())
	end)

	local function plotSpan(): NumberRange
		if not isShared() then
			return NumberRange.new(0, 1)
		end
		local range = samples()
		local length = sharedAxis().length
		return NumberRange.new(range.Min / length, range.Max / length)
	end

	local function plotColumns(): number
		return if isShared() then sharedAxis().steps + 1 else Layout.PlotColumns
	end

	Flux.effect(function()
		local current = rows()
		local path = state.selectedPath()
		local previous = listing:peek()

		local isFresh = true
		for _, item in previous do
			if item.path == path and not item.isLeaving then
				isFresh = false
				break
			end
		end

		local barScale = barAxis().length

		local listed: { Listing } = {}
		local isPresent: { [string]: boolean } = {}
		local y = 0
		for rank, row in current do
			local key = CaseRows.keyOf(path, row)
			isPresent[key] = true
			table.insert(listed, {
				key = key,
				path = path,
				row = row,
				y = y,
				scale = barScale,
				isLeaving = false,
				delay = if isFresh then math.min((rank - 1) * Motion.STAGGER, Motion.LONGEST_STAGGER) else 0,
			})
			y += MedianBar.slotHeight(row.case)
		end

		for _, item in previous do
			if not isPresent[item.key] then
				table.insert(listed, {
					key = item.key,
					path = item.path,
					row = item.row,
					y = item.y,
					scale = item.scale,
					isLeaving = true,
					delay = 0,
				})
			end
		end
		listing(listed)
	end)

	local function forget(key: string)
		local kept: { Listing } = {}
		for _, item in listing:peek() do
			if item.key ~= key or not item.isLeaving then
				table.insert(kept, item)
			end
		end
		listing(kept)
	end

	local hasContent = Flux.computed(function(): boolean
		return #listing() > 0
	end)

	local shownRows = Flux.computed(function(): { Row }
		local shown: { Row } = {}
		for _, row in rows() do
			if state.isCaseShown(row.case.Name) then
				table.insert(shown, row)
			end
		end
		return shown
	end)

	local reservedHeight = Flux.computed(function(): number
		local sizeIndex = state.sizeIndex()
		local tallest = 0
		for _, run in state.runs() do
			tallest = math.max(tallest, stackHeight(State.sizeOf(run, sizeIndex).Cases))
		end

		local cases: { Results.CaseRecord } = {}
		for index, row in rows() do
			cases[index] = row.case
		end
		return REST_BELOW + math.max(tallest, stackHeight(cases))
	end)

	local shownReserved = Motion.followWithin(bench, function(): number
		return reservedHeight()
	end, Motion.CHROME)

	local stack = new "Frame" {
		Name = "Stack",
		Size = UDim2.fromScale(1, 1),
	}
	local stackSize = Flux.property(stack, "AbsoluteSize")
	local draggedHeight = Flux.signal(nil :: number?)
	local dragStartHeight = 0

	local function stackGap(): number
		return if isShared() then 0 else STACK_GAP
	end

	local function mostRoom(): number
		local plotTimes = if isShared() then 0 else TICKS_HEIGHT + STACK_GAP
		local beside = TICKS_HEIGHT + SPLITTER_HEIGHT + stackGap() * 3 + PLOT_SHORTEST + plotTimes
		return math.max(stackSize().Y - beside, MEDIANS_SHORTEST)
	end

	local function barsRoom(): number
		local chosen = draggedHeight() or state.barsHeight()
		if chosen then
			return math.clamp(chosen, MEDIANS_SHORTEST, mostRoom())
		end
		return math.min(mostRoom(), MEDIANS_TALLEST)
	end

	local function barsHeight(): number
		return math.min(shownReserved(), barsRoom())
	end

	local hint = Motion.follow(function(): number
		return if hasContent() then 0 else 1
	end, Motion.CHROME)

	local function showsPlotTimes(): boolean
		return hasContent() and not isShared()
	end

	local function showsSharedLines(): boolean
		return hasContent() and isShared()
	end

	return Components.Card({
		Name = "Chart",
		Size = props.size,

		Flux.edit(stack) {
			Flux.list({ gap = stackGap }),

			Text({
				text = function()
					return if state.selectedPath()
						then "Press Run to measure this bench."
						else "Create a bench with + to begin."
				end,
				tags = { "TextDim" },
				Visible = function()
					return not hasContent()
				end,
				TextTransparency = function()
					return 1 - hint()
				end,
			}),

			new "Frame" {
				Name = "Graph",
				Size = UDim2.fromScale(1, 0),
				Visible = hasContent,

				Flux.flex(),
				Flux.list({ direction = "x" }),

				shares,
				Plot({ rows = shownRows, peakShare = peakShare, bench = bench, span = plotSpan, columns = plotColumns }),
			},

			TimeLabels("Times", plotTicks, showsPlotTimes, besideAxis),

			Splitter({
				isShown = hasContent,
				lines = GridLines(barTicks, showsSharedLines, besideAxis),
				onStart = function()
					dragStartHeight = barsHeight()
				end,
				onDrag = function(moved: number)
					draggedHeight(dragStartHeight - moved)
				end,
				onRelease = function()
					local dragged = draggedHeight:peek()
					draggedHeight:set(nil)
					if dragged then
						state.setBarsHeight(math.clamp(dragged, MEDIANS_SHORTEST, mostRoom()))
					end
				end,
				onReset = function()
					state.setBarsHeight(nil)
				end,
			}),

			Flux.edit(bars) {
				Size = function()
					return UDim2.new(1, 0, 0, barsHeight())
				end,

				Flux.edit(GridLines(barTicks, true, besideAxis)) {
					ZIndex = 1,
				},

				Components.Scroller({
					Name = "Medians",
					Size = UDim2.fromScale(1, 1),
					ZIndex = 2,
					AutomaticCanvasSize = Enum.AutomaticSize.None,
					CanvasSize = function()
						return UDim2.fromOffset(0, reservedHeight())
					end,

					Flux.padding(besideAxis),

					Flux.forKey(listing, function(item: Listing)
						return item.key
					end, function(_index, item: Flux.Node<Listing>)
						return MedianBar.new({
							listing = item,
							isDimmed = function(): boolean
								return not state.isCaseShown(item().row.case.Name)
							end,
							onPick = state.showCase,
							onTogglePick = state.toggleCase,
							onGone = forget,
						})
					end),
				}),
			},

			TimeLabels("BarTimes", barTicks, hasContent, besideAxis),
		},
	})
end

return Chart
