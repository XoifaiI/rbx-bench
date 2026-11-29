--!strict
--!optimize 2

--[=[
	rbx-bench: the plugin's entry. It makes the toolbar buttons and the dock widget, then hands the widget to the panel. It
	does nothing while the game is running. A build with the `dev` attribute lets the panel add its `Debug` hook.
	"Bench selection" is only enabled while ModuleScripts are selected in the Explorer

	Return type: none, this is the plugin's script
	Example usage:
		rojo build dev.project.json -o Bench.rbxm
--]=]

local RunService = game:GetService("RunService")
local Selection = game:GetService("Selection")

if RunService:IsRunning() then
	return
end

local Dock = require("@self/Ui/Dock")
local Services = require("@self/Studio/Services")

local WIDGET_INFO = DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Bottom, false, false, 900, 320, 480, 280)

local Toolbar = plugin:CreateToolbar("rbx-bench")
local Toggle = Toolbar:CreateButton("rbx-bench", "Show or hide the benchmark panel", "")
Toggle.ClickableWhenViewportHidden = true

local FromSelection = Toolbar:CreateButton(
	"Bench selection",
	"Make a bench that imports the ModuleScripts selected in the Explorer, one case each",
	""
)
FromSelection.ClickableWhenViewportHidden = true

local Widget = plugin:CreateDockWidgetPluginGuiAsync("BenchPanel", WIDGET_INFO)
Widget.Name = "rbx-bench"
Widget.Title = "rbx-bench"
Widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local BenchSource = script:FindFirstChild("Bench") :: ModuleScript
local PluginServices = Services.New(plugin, BenchSource)
local Undock, CreateBench = Dock(Widget, PluginServices, script:GetAttribute("dev") == true)

local function UpdateFromSelection()
	FromSelection.Enabled = #PluginServices.SelectedModules() > 0
end

local Connections = {
	Toggle.Click:Connect(function()
		Widget.Enabled = not Widget.Enabled
	end),

	Widget:GetPropertyChangedSignal("Enabled"):Connect(function()
		Toggle:SetActive(Widget.Enabled)
	end),

	FromSelection.Click:Connect(function()
		Widget.Enabled = true
		CreateBench()
	end),

	Selection.SelectionChanged:Connect(UpdateFromSelection),
}

Toggle:SetActive(Widget.Enabled)
UpdateFromSelection()

plugin.Unloading:Connect(function()
	for _, Connection in Connections do
		Connection:Disconnect()
	end
	Undock()
end)
