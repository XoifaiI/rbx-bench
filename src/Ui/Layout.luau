--!strict
--!optimize 2

--[=[
	Layout: the spacing and control sizes that more than one view uses, in pixels, and the plot's grid: a zoomed
	plot has PlotColumns time lines and every plot PlotLevels share lines, each with its label

	Return type: frozen table of numbers
	Example usage:
		Flux.padding(Layout.Inset)
--]=]

local Layout = table.freeze({
	Inset = 12,
	Gap = 12,
	GapSmall = 8,
	ControlHeight = 34,
	ControlInset = 14,
	ScrollBar = 6,
	PlotColumns = 6,
	PlotLevels = 5,
})

return Layout
