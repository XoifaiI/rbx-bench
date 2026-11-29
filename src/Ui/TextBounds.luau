--!strict
--!optimize 2

--[=[
	TextBounds: how much room text takes, measured by TextService:GetTextBoundsAsync: the width of one line, or the
	height of text wrapped to a width. A measurement is nil until it returns. Measuring starts after the read that
	asked for it, and what returned is announced once a frame, so readers run again once a frame, not once a text.
	Results are kept per style, wrap width and text, all dropped once MOST_KEPT are held. Text that cannot be
	measured counts as too big for any room

	Return type: the TextBounds module table
	Example usage:
		local Width = TextBounds.width("Signet Lazy", Style.STRONG)
		local Height = TextBounds.height(Message, Style.BODY, 480)
--]=]

local TextService = game:GetService("TextService")

local Flux = require("../Packages/Flux")
local Style = require("./Style")

type Cache = {
	bounds: { [Style.TextStyle]: { [string]: Vector2 } },
	pending: { [Style.TextStyle]: { [string]: boolean } },
	kept: number,
	isAnnouncing: boolean,
	measured: Flux.Node<number>,
}

local MOST_KEPT = 2048
local UNMEASURABLE = Vector2.new(math.huge, math.huge)

local cache: Cache = {
	bounds = {},
	pending = {},
	kept = 0,
	isAnnouncing = false,
	measured = Flux.signal(0),
}

local TextBounds = {}

local function announce()
	cache.isAnnouncing = false
	cache.measured(cache.measured:peek() + 1)
end

local function measure(key: string, text: string, style: Style.TextStyle, wrapWidth: number)
	local params = Instance.new("GetTextBoundsParams")
	params.Text = text
	params.Font = style.font
	params.Size = style.size
	params.Width = wrapWidth
	local isMeasured, bounds = pcall(TextService.GetTextBoundsAsync, TextService, params)
	params:Destroy()

	if not isMeasured then
		warn(`rbx-bench could not measure "{text}" ({bounds}), so it is treated as too big where room is tight`)
	end
	if cache.kept >= MOST_KEPT then
		table.clear(cache.bounds)
		cache.kept = 0
	end

	cache.pending[style][key] = nil
	cache.bounds[style] = cache.bounds[style] or {}
	cache.bounds[style][key] = if isMeasured then bounds else UNMEASURABLE
	cache.kept += 1
	if not cache.isAnnouncing then
		cache.isAnnouncing = true
		task.defer(announce)
	end
end

local function boundsOf(text: string, style: Style.TextStyle, wrapWidth: number): Vector2?
	cache.measured()

	local key = `{wrapWidth}\0{text}`
	local known = cache.bounds[style]
	if known and known[key] then
		return known[key]
	end

	local pending = cache.pending[style] or {}
	cache.pending[style] = pending
	if not pending[key] then
		pending[key] = true
		task.defer(measure, key, text, style, wrapWidth)
	end
	return nil
end

function TextBounds.width(text: string, style: Style.TextStyle): number?
	local bounds = boundsOf(text, style, 0)
	return if bounds then bounds.X else nil
end

function TextBounds.height(text: string, style: Style.TextStyle, wrapWidth: number): number?
	if wrapWidth < 1 then
		return nil
	end
	local bounds = boundsOf(text, style, math.floor(wrapWidth))
	return if bounds then bounds.Y else nil
end

return TextBounds
