--!strict
--!optimize 2

--[=[
	Services: what the panel needs from the plugin: the saved runs, the remembered round count, the Bench module to
	install into a place, ways to open or select a script, and the ModuleScripts selected in the Explorer

	Return type: the Services module table
	Example usage:
		local PluginServices = Services.New(plugin, script.Bench)
--]=]

local Selection = game:GetService("Selection")

local Preferences = require("./Preferences")
local RunHistory = require("./RunHistory")

export type Services = {
	History: RunHistory.RunHistory,
	Preferences: Preferences.Preferences,
	BenchSource: ModuleScript,
	OpenScript: (Module: ModuleScript, Line: number?) -> (),
	SelectModule: (Module: ModuleScript) -> (),
	SelectedModules: () -> { ModuleScript },
}

local Services = {}

function Services.New(Plugin: Plugin, BenchSource: ModuleScript): Services
	return {
		History = RunHistory.New(Plugin),
		Preferences = Preferences.New(Plugin),
		BenchSource = BenchSource,
		OpenScript = function(Module: ModuleScript, Line: number?)
			Plugin:OpenScript(Module, Line or 1)
		end,
		SelectModule = function(Module: ModuleScript)
			Selection:Set({ Module })
		end,
		SelectedModules = function(): { ModuleScript }
			local Modules: { ModuleScript } = {}
			for _, Item in Selection:Get() do
				if Item:IsA("ModuleScript") then
					table.insert(Modules, Item)
				end
			end
			return Modules
		end,
	}
end

return Services
