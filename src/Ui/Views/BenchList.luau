--!strict
--!optimize 2

--[=[
	BenchList: the bench list: a filter, a create button, and the benches grouped under collapsible folders, each
	with a run button. A typed filter flattens the list

	Return type: the BenchList component
	Example usage:
		BenchList({ state = state, size = UDim2.new(0, 240, 1, 0) })
--]=]

local Flux = require("../../Packages/Flux")
local Components = require("../Components")
local FuzzySearch = require("../../Util/FuzzySearch")
local BenchFolder = require("../../Studio/BenchFolder")
local Layout = require("../Layout")
local State = require("../State")

local new = Flux.new
local Text = Components.Text
local Button = Components.Button

type Line =
	{
		read Shape: "Folder",
		read key: string,
		read path: string,
		read name: string,
		read depth: number,
	}
	| {
		read Shape: "Bench",
		read key: string,
		read entry: BenchFolder.Entry,
		read name: string,
		read depth: number,
	}

local ROW_HEIGHT = 40
local FOLDER_HEIGHT = 28
local ROW_GAP = 2
local ROW_BUTTON = UDim2.fromOffset(32, 32)
local ROW_BUTTON_INSET = 4
local INDENT = 14
local OPEN_GLYPH = "▾"
local SHUT_GLYPH = "▸"

local function isInside(path: string, folder: string): boolean
	return string.sub(path, 1, #folder + 1) == `{folder}.`
end

local function isCollapsed(path: string, collapsed: { [string]: boolean }): boolean
	for folder in collapsed do
		if isInside(path, folder) then
			return true
		end
	end
	return false
end

local function grouped(entries: { BenchFolder.Entry }, collapsed: { [string]: boolean }): { Line }
	local lines: { Line } = {}
	local opened: { string } = {}

	for _, entry in entries do
		local parts = string.split(entry.Path, ".")
		local depth = #parts - 1

		local shared = 0
		while shared < depth and opened[shared + 1] == table.concat(parts, ".", 1, shared + 1) do
			shared += 1
		end
		for level = #opened, shared + 1, -1 do
			opened[level] = nil
		end

		for level = shared + 1, depth do
			local folder = table.concat(parts, ".", 1, level)
			opened[level] = folder
			if not isCollapsed(folder, collapsed) then
				local header: Line = {
					Shape = "Folder",
					key = `folder\0{folder}`,
					path = folder,
					name = parts[level],
					depth = level - 1,
				}
				table.insert(lines, header)
			end
		end

		if not isCollapsed(entry.Path, collapsed) then
			local bench: Line = {
				Shape = "Bench",
				key = `bench\0{entry.Path}`,
				entry = entry,
				name = parts[#parts],
				depth = depth,
			}
			table.insert(lines, bench)
		end
	end
	return lines
end

local function flat(entries: { BenchFolder.Entry }, wanted: string): { Line }
	local paths = table.create(#entries, "")
	for index, entry in entries do
		paths[index] = entry.Path
	end

	local lines: { Line } = {}
	for _, index in FuzzySearch.Search(wanted, paths) do
		local entry = entries[index]
		local line: Line = {
			Shape = "Bench",
			key = `bench\0{entry.Path}`,
			entry = entry,
			name = entry.Path,
			depth = 0,
		}
		table.insert(lines, line)
	end
	return lines
end

local function BenchList(props: { state: State.State, size: Flux.Reactive<UDim2> }): Frame
	local state = props.state
	local filter = Flux.signal("")
	local collapsed = Flux.signal({} :: { [string]: boolean })

	local shown = Flux.computed(function(): { Line }
		local wanted = filter()
		if wanted ~= "" then
			return flat(state.entries(), wanted)
		end
		return grouped(state.entries(), collapsed())
	end)

	local function toggle(folder: string)
		local next = table.clone(collapsed:peek())
		next[folder] = if next[folder] then nil else true
		collapsed(next)
	end

	local function indentOf(line: Flux.Node<Line>): number
		return Layout.ControlInset + line().depth * INDENT
	end

	local function FolderRow(line: Flux.Node<Line>, path: string): TextButton
		return new "TextButton" {
			Size = UDim2.new(1, 0, 0, FOLDER_HEIGHT),
			__TAG = { "Row" },

			Activated = function()
				toggle(path)
			end,

			Flux.padding(function(): Flux.Insets
				return { left = indentOf(line), right = ROW_BUTTON_INSET }
			end),
			Flux.list({ direction = "x", gap = Layout.GapSmall, align = "center" }),

			Text({
				text = function()
					return if collapsed()[path] then SHUT_GLYPH else OPEN_GLYPH
				end,
				tags = { "TextDim" },
				LayoutOrder = 1,
			}),
			Text({
				text = function()
					return line().name
				end,
				tags = { "TextDim", "TextSmall" },
				LayoutOrder = 2,
			}),
		}
	end

	local function BenchRow(line: Flux.Node<Line>, path: string): TextButton
		local function selected(): boolean
			return state.selectedPath() == path
		end

		local function runThis()
			if state.can("run") then
				state.select(path)
				state.run()
			end
		end

		return new "TextButton" {
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			__TAG = {
				"Row",
				function(): string?
					return if selected() then "Selected" else nil
				end,
			},

			Activated = function()
				state.select(path)
			end,

			Flux.padding(function(): Flux.Insets
				return { left = indentOf(line) }
			end),
			Flux.list({ direction = "x", gap = Layout.GapSmall - ROW_BUTTON_INSET, align = "center" }),

			Text({
				text = function()
					return line().name
				end,
				tags = { "TextStrong" },
				LayoutOrder = 1,
				AutomaticSize = Enum.AutomaticSize.None,
				Size = UDim2.fromScale(0, 1),
				TextTruncate = Enum.TextTruncate.AtEnd,
				Flux.flex(),
			}),

			new "TextButton" {
				Name = "RunHit",
				LayoutOrder = 2,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromScale(0, 1),
				__TAG = { "RunHit" },

				Activated = runThis,

				Flux.padding({ x = ROW_BUTTON_INSET }),
				Flux.list({ align = "center", justify = "center" }),

				Button({
					text = "Run",
					Size = ROW_BUTTON,
					enabled = function()
						return state.can("run")
					end,
					onClick = runThis,
				}),
			},
		}
	end

	return Components.Card({
		Name = "BenchList",
		Size = props.size,

		Flux.list({ gap = Layout.Gap }),

		new "Frame" {
			Name = "Header",
			Size = UDim2.new(1, 0, 0, Layout.ControlHeight),

			Flux.list({ direction = "x", gap = Layout.GapSmall, align = "center" }),

			new "TextBox" {
				Name = "Filter",
				Size = UDim2.fromScale(0, 1),
				PlaceholderText = "Filter benches",
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = Flux.model(filter),
				__TAG = { "Field" },

				Flux.flex(),
				Flux.padding({ x = Layout.ControlInset }),
			},

			Button({ text = "+", accent = true, glyph = true, onClick = state.create }),
		},

		Components.Scroller({
			Name = "Entries",
			Size = UDim2.new(1, Layout.ScrollBar + Layout.ScrollGap, 0, 0),
			VerticalScrollBarInset = Enum.ScrollBarInset.Always,

			Flux.flex(),
			Flux.padding({ right = Layout.ScrollGap }),
			Flux.list({ gap = ROW_GAP }),

			Flux.forKey(shown, function(line: Line)
				return line.key
			end, function(index, line: Flux.Node<Line>)
				local first = line:peek()
				local row = if first.Shape == "Folder"
					then FolderRow(line, first.path)
					else BenchRow(line, first.entry.Path)
				return Flux.edit(row) {
					LayoutOrder = index,
				}
			end, function()
				return Text({
					text = function()
						return if #state.entries() == 0
							then "No benches yet. Press + to create one."
							else "No bench matches the filter."
					end,
					tags = { "TextDim" },
					AutomaticSize = Enum.AutomaticSize.Y,
					Size = UDim2.fromScale(1, 0),
					TextWrapped = true,
				})
			end),
		}),
	})
end

return BenchList
