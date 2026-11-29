--!strict
--!optimize 2

--[=[
	BenchFolder: the `rbx-bench` folder in ServerStorage, its bench files, and the copy a run uses. Every run requires
	fresh code from an unparented copy, which Release destroys. A module is found in a copy by one QueryDescendants
	path of names, so same-named siblings cannot be told apart and names holding `"` or `\` cannot be matched.
	Names ending in `.disabled` are left out. A failed require's real error, which FailingLine reads, reaches
	ScriptContext a frame later, so Load waits for it. Watch listens to the folder alone, and to names only outside
	every ModuleScript, since nothing inside one changes the list. A made bench writes `.Name` in an import path only
	for capitalised names, which no Luau keyword is, and `["name"]` for the rest

	Return type: the BenchFolder module table
	Example usage:
		local Entries = BenchFolder.List()
		local StopWatching = BenchFolder.Watch(Refresh)
--]=]

local Bench = require("../Bench")
local CreateInstance = require("./CreateInstance")

local ScriptContext = game:GetService("ScriptContext")
local ServerStorage = game:GetService("ServerStorage")

export type Entry = {
	Path: string,
	Module: ModuleScript,
}

export type Loaded = {
	Suite: Bench.Suite<any>,
	Copy: Instance,
}

type Watch = {
	OnChange: () -> (),
	Folder: Instance?,
	StorageConnections: { RBXScriptConnection },
	FolderConnections: { RBXScriptConnection },
	NameConnections: { [Instance]: RBXScriptConnection },
	Pending: thread?,
}

local FOLDER_NAME = "rbx-bench"
local BENCHES_NAME = "Benches"
local MODULE_NAME = "Bench"
local IMPORTS_NAME = "Imports"
local DISABLED_PART = ".disabled."
local DEFAULT_BENCH_NAME = "bench"

local BENCH_FILES = `> #{FOLDER_NAME} > #{BENCHES_NAME} >> ModuleScript:not(ModuleScript >> ModuleScript)`
local CHILD_MODULES = "> ModuleScript"
local OUTSIDE_MODULES = "Instance:not(ModuleScript >> Instance)"
local UNMATCHABLE_NAME = '["\\]'
local FIELD_NAME = "^[%u_][%w_]*$"
local PATH_START = #`{ServerStorage.Name}.{FOLDER_NAME}.{BENCHES_NAME}.` + 1

local BLANK_TEMPLATE = [[
--!strict
local Bench = require("../Bench")

local Suite = Bench.Suite(%q, function(Size: number)
	return Size
end)

Suite:Case("first", function(Input)
	return Input
end)

return Suite
]]

local IMPORTING_TEMPLATE = [[
--!strict
local Bench = require("../Bench")

%s
local Suite = Bench.Suite(%q, function(Size: number)
	return Size
end)

%sreturn Suite
]]

local IMPORT_TEMPLATE = [[
local %s = Bench.Import(%s)
]]

local CASE_TEMPLATE = [[
Suite:Case(%q, function(Input)
	return %s(Input)
end)%s

]]

local Create = CreateInstance.Create

local BenchFolder = {}

local function IsDisabled(Path: string): boolean
	return string.find(`{Path}.`, DISABLED_PART, 1, true) ~= nil
end

local function UniqueName(Base: string, Taken: { [string]: boolean }, Separator: string): string
	local Name = Base
	local Suffix = 1
	while Taken[Name] do
		Suffix += 1
		Name = `{Base}{Separator}{Suffix}`
	end
	Taken[Name] = true
	return Name
end

local function NamesBelow(Root: Instance, Item: Instance): { string }
	local Upward: { string } = {}
	local Current = Item
	while Current ~= Root do
		table.insert(Upward, Current.Name)
		Current = Current.Parent :: Instance
	end

	local Names: { string } = {}
	for Index = #Upward, 1, -1 do
		table.insert(Names, Upward[Index])
	end
	return Names
end

local function FindInCopy(Module: Instance, Root: Instance, RootCopy: Instance): (Instance?, string?)
	local Steps: { string } = {}
	for _, Name in NamesBelow(Root, Module) do
		if string.find(Name, UNMATCHABLE_NAME) then
			return nil, `"{Name}" holds a quote or backslash, which a selector cannot match`
		end
		table.insert(Steps, `> [Name = "{Name}"]`)
	end
	if #Steps == 0 then
		return RootCopy, nil
	end

	local Matches = RootCopy:QueryDescendants(table.concat(Steps, " "))
	if #Matches == 0 then
		return nil, "it or a parent is not Archivable"
	end
	if #Matches > 1 then
		return nil, "it or a parent shares its name with a sibling"
	end
	return Matches[1], nil
end

local function PackageOf(Module: Instance): Instance
	local Parent = Module.Parent
	return if Parent and Parent ~= game and Parent.Parent ~= game then PackageOf(Parent) else Module
end

local function NewHost(Copy: Instance, Problems: { string }): Bench.Host
	local Imports = Create("Folder", { Name = IMPORTS_NAME, Parent = Copy })
	local Copies: { [Instance]: Instance } = {}

	local function Refuse(Problem: string): never
		table.insert(Problems, Problem)
		error(Problem, 0)
	end

	local function Import(Module: unknown): any
		if typeof(Module) ~= "Instance" or not Module:IsA("ModuleScript") then
			return Refuse(`Bench.Import needs a ModuleScript, but was given {typeof(Module)}`)
		end
		if Module:IsDescendantOf(Copy) then
			return (require :: any)(Module)
		end

		local Package = PackageOf(Module)
		local PackageCopy = Copies[Package]
		if not PackageCopy then
			PackageCopy = Package:Clone()
			if not PackageCopy then
				return Refuse(`Bench.Import cannot copy {Package:GetFullName()} because it is not Archivable`)
			end
			PackageCopy.Parent = Imports
			Copies[Package] = PackageCopy
		end

		local InCopy, Problem = FindInCopy(Module, Package, PackageCopy)
		if not InCopy then
			return Refuse(`Bench.Import cannot find {Module:GetFullName()} in its copy: {Problem}`)
		end
		return (require :: any)(InCopy)
	end

	local function Modules(Parent: unknown): { Bench.Module }
		if typeof(Parent) ~= "Instance" then
			return Refuse(`Bench.Modules needs an Instance to look inside, but was given {typeof(Parent)}`)
		end

		local Found: { Bench.Module } = {}
		for _, Child in Parent:QueryDescendants(CHILD_MODULES) do
			if IsDisabled(Child.Name) then
				continue
			end

			local IsRequired, Value = pcall(Import, Child)
			if not IsRequired then
				return Refuse(`the module "{Child.Name}" could not be required; the Output window has its error`)
			end
			table.insert(Found, { Name = Child.Name, Value = Value })
		end
		table.sort(Found, function(First: Bench.Module, Second: Bench.Module): boolean
			return First.Name < Second.Name
		end)
		return Found
	end

	return { Import = Import, Modules = Modules }
end

function BenchFolder.Ensure(Source: ModuleScript): Instance
	local Folder = ServerStorage:FindFirstChild(FOLDER_NAME)
		or Create("Folder", { Name = FOLDER_NAME, Parent = ServerStorage })

	local Installed = Folder:FindFirstChild(MODULE_NAME)
	if not Installed then
		local Copy = Source:Clone()
		Copy.Name = MODULE_NAME
		Copy.Parent = Folder
	elseif Installed:IsA("ModuleScript") and Installed.Source ~= Source.Source then
		Installed.Source = Source.Source
	end

	return Folder:FindFirstChild(BENCHES_NAME) or Create("Folder", { Name = BENCHES_NAME, Parent = Folder })
end

function BenchFolder.List(): { Entry }
	local Entries: { Entry } = {}
	for _, Module in ServerStorage:QueryDescendants(BENCH_FILES) do
		local Path = string.sub(Module:GetFullName(), PATH_START)
		if Module:IsA("ModuleScript") and not IsDisabled(Path) then
			table.insert(Entries, { Path = Path, Module = Module })
		end
	end

	table.sort(Entries, function(First: Entry, Second: Entry): boolean
		return First.Path < Second.Path
	end)
	return Entries
end

local function Queue(Watch: Watch)
	if Watch.Pending then
		return
	end
	Watch.Pending = task.defer(function()
		Watch.Pending = nil
		Watch.OnChange()
	end)
end

local function CanChangeList(Folder: Instance, Item: Instance): boolean
	return Item:IsDescendantOf(Folder) and Item:FindFirstAncestorWhichIsA("ModuleScript") == nil
end

local function WatchName(Watch: Watch, Item: Instance)
	if Watch.NameConnections[Item] then
		return
	end
	Watch.NameConnections[Item] = Item:GetPropertyChangedSignal("Name"):Connect(function()
		Queue(Watch)
	end)
end

local function Unbind(Watch: Watch)
	for _, Connection in Watch.FolderConnections do
		Connection:Disconnect()
	end
	for _, Connection in Watch.NameConnections do
		Connection:Disconnect()
	end
	table.clear(Watch.FolderConnections)
	table.clear(Watch.NameConnections)
	Watch.Folder = nil
end

local function Bind(Watch: Watch)
	Unbind(Watch)
	local Folder = ServerStorage:FindFirstChild(FOLDER_NAME)
	if not Folder then
		return
	end
	Watch.Folder = Folder

	table.insert(
		Watch.FolderConnections,
		Folder.DescendantAdded:Connect(function(Item: Instance)
			if CanChangeList(Folder, Item) then
				WatchName(Watch, Item)
				Queue(Watch)
			end
		end)
	)
	table.insert(
		Watch.FolderConnections,
		Folder.DescendantRemoving:Connect(function(Item: Instance)
			local Connection = Watch.NameConnections[Item]
			if Connection then
				Connection:Disconnect()
				Watch.NameConnections[Item] = nil
				Queue(Watch)
			end
		end)
	)
	table.insert(
		Watch.FolderConnections,
		Folder:GetPropertyChangedSignal("Name"):Connect(function()
			Bind(Watch)
			Queue(Watch)
		end)
	)

	for _, Item in Folder:QueryDescendants(OUTSIDE_MODULES) do
		WatchName(Watch, Item)
	end
end

function BenchFolder.Watch(OnChange: () -> ()): () -> ()
	local Watch: Watch = {
		OnChange = OnChange,
		Folder = nil,
		StorageConnections = {},
		FolderConnections = {},
		NameConnections = {},
		Pending = nil,
	}

	local function Rebind()
		Bind(Watch)
		Queue(Watch)
	end

	table.insert(
		Watch.StorageConnections,
		ServerStorage.ChildAdded:Connect(function(Child: Instance)
			if Child.Name == FOLDER_NAME and Child ~= Watch.Folder then
				Rebind()
			end
		end)
	)
	table.insert(
		Watch.StorageConnections,
		ServerStorage.ChildRemoved:Connect(function(Child: Instance)
			if Child == Watch.Folder then
				Rebind()
			end
		end)
	)
	Bind(Watch)

	return function()
		for _, Connection in Watch.StorageConnections do
			Connection:Disconnect()
		end
		Unbind(Watch)
		if Watch.Pending then
			task.cancel(Watch.Pending)
			Watch.Pending = nil
		end
	end
end

local function IdentifierOf(Name: string, Taken: { [string]: boolean }): string
	local Capitalised = string.gsub(Name, "%w+", function(Word: string): string
		return string.upper(string.sub(Word, 1, 1)) .. string.sub(Word, 2)
	end)
	local Base = string.gsub(Capitalised, "%W", "")
	if Base == "" or string.find(Base, "^%d") then
		Base = `Module{Base}`
	end
	return UniqueName(Base, Taken, "")
end

local function PathTo(Module: ModuleScript): string
	local Service: Instance = Module
	while Service.Parent ~= game do
		Service = Service.Parent :: Instance
	end

	local Parts: { string } = { `game:GetService({string.format("%q", Service.ClassName)})` }
	for _, Name in NamesBelow(Service, Module) do
		local IsField = string.find(Name, FIELD_NAME) ~= nil
		table.insert(Parts, if IsField then `.{Name}` else `[{string.format("%q", Name)}]`)
	end
	return table.concat(Parts)
end

local function ImportingSource(Name: string, Modules: { ModuleScript }): string
	local Identifiers: { [string]: boolean } = { Bench = true, Suite = true, Input = true }
	local CaseNames: { [string]: boolean } = {}
	local Imports: { string } = {}
	local Cases: { string } = {}

	for Index, Module in Modules do
		local Identifier = IdentifierOf(Module.Name, Identifiers)
		local CaseName = UniqueName(Module.Name, CaseNames, " ")
		local Baseline = if Index == 1 then ":Baseline()" else ""
		table.insert(Imports, string.format(IMPORT_TEMPLATE, Identifier, PathTo(Module)))
		table.insert(Cases, string.format(CASE_TEMPLATE, CaseName, Identifier, Baseline))
	end

	return string.format(IMPORTING_TEMPLATE, table.concat(Imports), Name, table.concat(Cases))
end

function BenchFolder.Create(Source: ModuleScript, Modules: { ModuleScript }): Entry
	local Benches = BenchFolder.Ensure(Source)
	local Folder = Benches.Parent :: Instance

	local Imported: { ModuleScript } = {}
	for _, Module in Modules do
		if not Module:IsDescendantOf(Folder) then
			table.insert(Imported, Module)
		end
	end

	local Taken: { [string]: boolean } = {}
	for _, Child in Benches:GetChildren() do
		Taken[Child.Name] = true
	end

	local First = Imported[1]
	local Name = UniqueName(if First then First.Name else DEFAULT_BENCH_NAME, Taken, "")
	local Code = if First then ImportingSource(Name, Imported) else string.format(BLANK_TEMPLATE, Name)

	local Module = Create("ModuleScript", { Name = Name, Source = Code, Parent = Benches })
	return { Path = Name, Module = Module }
end

function BenchFolder.Load(Entry: Entry): (Loaded?, string?)
	local Folder = ServerStorage:FindFirstChild(FOLDER_NAME)
	if not Folder or not Entry.Module:IsDescendantOf(Folder) then
		return nil, `{Entry.Path} is no longer inside ServerStorage.{FOLDER_NAME}; refresh the list and pick it again`
	end

	local Copy = Folder:Clone()
	local Module, Missing = FindInCopy(Entry.Module, Folder, Copy)
	if not Module then
		Copy:Destroy()
		return nil, `{Entry.Path} cannot be found in the copy a run uses: {Missing}`
	end

	local Problems: { string } = {}
	local Installed = Copy:FindFirstChild(MODULE_NAME)
	if Installed and Installed:IsA("ModuleScript") then
		local IsRequired, Installation = pcall(require, Installed)
		if IsRequired and type(Installation) == "table" then
			Installation.Host = NewHost(Copy, Problems)
		end
	end

	local Raised: { string } = {}
	local Listening = ScriptContext.Error:Connect(function(Message: string, _Trace: string, Source: Instance?)
		if Source and Source:IsDescendantOf(Copy) then
			table.insert(Raised, Message)
		end
	end)
	local Succeeded, Result = pcall(require, Module)
	if not Succeeded then
		task.wait()
	end
	Listening:Disconnect()

	if not Succeeded then
		Copy:Destroy()
		local Reason = if #Problems > 0 then table.concat(Problems, "\n") else Raised[1] or tostring(Result)
		return nil, `{Entry.Path} could not be required: {Reason}`
	end

	if type(Result) ~= "table" or Result.Kind ~= "BenchSuite" then
		Copy:Destroy()
		return nil, `{Entry.Path} must return the suite made by Bench.Suite, but returned {typeof(Result)}`
	end

	if Result.FormatVersion > Bench.FormatVersion then
		Copy:Destroy()
		return nil,
			`{Entry.Path} was written for a newer Bench module ({Result.FormatVersion}); update the plugin to run it`
	end

	return { Suite = Result, Copy = Copy }, nil
end

function BenchFolder.FailingLine(Problem: string, Path: string): number?
	local Prefix = string.gsub(`{FOLDER_NAME}.{BENCHES_NAME}.{Path}:`, "%p", "%%%0")
	local Line = string.match(Problem, `{Prefix}(%d+):`)
	return if Line then tonumber(Line) else nil
end

function BenchFolder.Release(Loaded: Loaded): ()
	Loaded.Copy:Destroy()
end

return BenchFolder
