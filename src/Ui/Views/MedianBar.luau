--!strict
--!optimize 2

--[=[
	MedianBar: one case's row in the chart: its bar on the chart's scale with its name inside, cut short when the bar
	is, its time and verdict just after the bar, and its flame graph under the bar. The hover card has the full
	name. Chart picks the scale so every label after a bar fits. Labels show only while the row sits in its place,
	so they never pile up as rows swap. A bar grows in and leaves by fading where it was, under the rest

	Return type: the MedianBar module table
	Example usage:
		MedianBar.new({ listing = item, isDimmed = isDimmed, onPick = state.showCase, onTogglePick = state.toggleCase,
			onGone = forget })
--]=]

local Flux = require("../../Packages/Flux")
local CaseRows = require("../CaseRows")
local Components = require("../Components")
local Flame = require("./Flame")
local Format = require("../../Util/Format")
local Layout = require("../Layout")
local Motion = require("../Motion")
local Results = require("../../Core/Results")
local Style = require("../Style")
local TextBounds = require("../TextBounds")
local Tooltip = require("../Tooltip")

local new = Flux.new
local Text = Components.Text

type Row = CaseRows.Row

export type Listing = {
	key: string,
	path: string?,
	row: Row,
	y: number,
	scale: number,
	isLeaving: boolean,
	delay: number,
}

local BAR_HEIGHT = 26
local BAR_GAP = 6
local ROW_LEVEL = 1
local LABEL_GAP = 10
local SHORTEST_REACH = 0.004
local DIMMED_OPACITY = 0.35
local GONE_BELOW = 0.002
local LEAVING_LAYER = 1
local STAYING_LAYER = 2
local IN_ROW_WITHIN = 4

local TONE: { [Results.Verdict]: Components.Tone } = {
	baseline = "Accent",
	faster = "Good",
	slower = "Bad",
	tie = "Neutral",
}

local MedianBar = {}

local function heightOf(case: Results.CaseRecord): number
	return BAR_HEIGHT + Flame.height(case)
end

function MedianBar.slotHeight(case: Results.CaseRecord): number
	return heightOf(case) + BAR_GAP
end

local function timeText(case: Results.CaseRecord): string
	return Format.Time(case.Stats.Median)
end

local function verdictText(case: Results.CaseRecord): string
	return Format.ShortVerdict(case.Verdict, case.Ratio)
end

function MedianBar.labelWidth(case: Results.CaseRecord): number?
	local time = TextBounds.width(timeText(case), Style.STRONG)
	local verdict = TextBounds.width(verdictText(case), Style.SMALL_STRONG)
	if not time or not verdict then
		return nil
	end
	return Layout.GapSmall * 2 + time + LABEL_GAP + Components.badgeWidth(verdict)
end

function MedianBar.new(props: {
	listing: Flux.Node<Listing>,
	isDimmed: () -> boolean,
	onPick: (name: string) -> (),
	onTogglePick: (name: string) -> (),
	onGone: (key: string) -> (),
}): TextButton
	local listing = props.listing
	local isDark = Style.dark:get()

	local function row(): Row
		return listing().row
	end

	local function goalReach(): number
		local item = listing()
		local share = item.row.case.Stats.Median / item.scale
		return math.clamp(share, SHORTEST_REACH, 1)
	end

	local growth = Motion.enter(function(): number
		return 1
	end, Motion.DATA, listing:peek().delay)

	local presence = Motion.follow(function(): number
		return if listing().isLeaving then 0 else 1
	end, Motion.FADE)

	local reach = Motion.follow(goalReach, Motion.DATA)

	local shownY = Motion.follow(function(): number
		return listing().y
	end, Motion.CHROME)

	local function isInRow(): boolean
		return math.abs(shownY() - listing().y) <= IN_ROW_WITHIN
	end

	local dim = Motion.follow(function(): number
		return if props.isDimmed() then DIMMED_OPACITY else 1
	end, Motion.CHROME)

	local labelShown = Motion.follow(function(): number
		return if isInRow() and not listing().isLeaving then 1 else 0
	end, Motion.FADE)

	Flux.effect(function()
		if not isInRow() then
			labelShown:snap(0)
		end
	end)

	local function opacity(): number
		return growth() * presence() * dim()
	end

	local function labelOpacity(): number
		return dim() * labelShown()
	end

	local function length(): number
		return reach() * growth()
	end

	local isGone = false
	Flux.effect(function()
		if not listing().isLeaving then
			isGone = false
			return
		end
		if not isGone and presence() <= GONE_BELOW then
			isGone = true
			task.defer(props.onGone, listing:peek().key)
		end
	end)

	local track = new "Frame" {
		Name = "Track",
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, BAR_HEIGHT),
	}
	local trackSize = Flux.property(track, "AbsoluteSize")

	local function barWidth(): number
		return length() * trackSize().X
	end

	local function goalBarWidth(): number
		return goalReach() * trackSize().X
	end

	local bar = new "TextButton" {
		Name = "MedianBar",
		Size = function()
			return UDim2.new(1, 0, 0, heightOf(row().case))
		end,
		Position = function()
			return UDim2.fromOffset(0, shownY())
		end,
		ZIndex = function()
			return if listing().isLeaving then LEAVING_LAYER else STAYING_LAYER
		end,

		Activated = function(input: InputObject)
			if listing:peek().isLeaving then
				return
			end
			if input:IsModifierKeyDown(Enum.ModifierKey.Shift) then
				props.onTogglePick(row().case.Name)
			else
				props.onPick(row().case.Name)
			end
		end,

		Flux.list(),

		Flux.edit(track) {
			Flux.list({ direction = "x" }),

			new "Frame" {
				Name = "Bar",
				LayoutOrder = 1,
				ClipsDescendants = true,
				Size = function()
					return UDim2.fromScale(length(), 1)
				end,
				BackgroundColor3 = function()
					return Style.spanColor(row().colorIndex, 1, Flux.read(isDark))
				end,
				BackgroundTransparency = function()
					return 1 - opacity()
				end,
				__TAG = { "Ink" },

				Flux.padding({ x = Layout.GapSmall }),

				Text({
					text = function()
						return row().case.Name
					end,
					tags = {
						"TextStrong",
						function(): string?
							return Style.spanTextTag(1, Flux.read(isDark))
						end,
					},
					AutomaticSize = Enum.AutomaticSize.None,
					Size = UDim2.fromScale(1, 1),
					TextTruncate = Enum.TextTruncate.AtEnd,
					TextTransparency = function()
						return 1 - labelOpacity()
					end,
				}),
			},

			new "Frame" {
				Name = "After",
				LayoutOrder = 2,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromScale(0, 1),

				Flux.padding({ x = Layout.GapSmall }),
				Flux.list({ direction = "x", gap = LABEL_GAP, align = "center" }),

				Text({
					text = function()
						return timeText(row().case)
					end,
					tags = { "TextStrong" },
					LayoutOrder = 1,
					TextTransparency = function()
						return 1 - labelOpacity()
					end,
				}),

				Flux.edit(Components.Badge({
					text = function()
						return verdictText(row().case)
					end,
					tone = function(): Components.Tone
						return TONE[row().case.Verdict]
					end,
				})) {
					LayoutOrder = 2,
					BackgroundTransparency = function()
						return 1 - labelOpacity()
					end,
					TextTransparency = function()
						return 1 - labelOpacity()
					end,
				},
			},
		},

		Flux.edit(Flame.new({
			row = row,
			length = length,
			barWidth = barWidth,
			finalWidth = goalBarWidth,
			opacity = opacity,
			textOpacity = labelOpacity,
		})) {
			LayoutOrder = 2,
		},
	}

	Tooltip.attach(bar, ROW_LEVEL, function()
		return CaseRows.describe(listing:peek().row)
	end)

	return bar
end

return MedianBar
