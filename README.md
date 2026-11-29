# rbx-bench

<p align="center">
	<img src="assets/panel.png" width="720" alt="The rbx-bench panel in Roblox Studio: a distribution plot, a bar per case and a flame graph of its spans">
</p>

<p align="center">
	<a href="https://discord.gg/Fg3sM8qKPp"><img src="https://img.shields.io/badge/Discord-Join%20Server-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Discord"></a>
	<img src="https://img.shields.io/badge/Roblox%20Studio-Plugin-00A2FF?style=for-the-badge&logo=robloxstudio&logoColor=white" alt="Roblox Studio plugin">
	<img src="https://img.shields.io/badge/Luau-strict-00d4aa?style=for-the-badge" alt="Luau strict">
	<a href="https://github.com/kohltastrophe/flux"><img src="https://img.shields.io/badge/UI-Flux-orange?style=for-the-badge" alt="Built with Flux"></a>
</p>

<p align="center">
	<b>rbx-bench</b> is a benchmark plugin for Roblox Studio.<br>
	It times functions against each other, shows how their timings are spread, and breaks a case down into the parts you mark.
</p>

## Install

```sh
rojo build default.project.json -o rbx-bench.rbxm
```

Put `rbx-bench.rbxm` in `%LOCALAPPDATA%\Roblox\Plugins` (Windows). Studio loads it straight away.

## Start

1. **Plugins → rbx-bench** opens the panel.
2. **+** makes a bench in `ServerStorage.rbx-bench.Benches` and opens it.
3. **Run**.

Or select ModuleScripts in the Explorer and press **Bench selection** in the plugin toolbar:

```lua
--!strict
local Bench = require("../Bench")

local Base64 = Bench.Import(game:GetService("ReplicatedStorage").Packages.Base64)
local FastBase64 = Bench.Import(game:GetService("ReplicatedStorage")["fast-base64"])

local Suite = Bench.Suite("Base64", function(Size: number)
	return Size
end)

Suite:Case("Base64", function(Input)
	return Base64(Input)
end):Baseline()

Suite:Case("fast-base64", function(Input)
	return FastBase64(Input)
end)

return Suite
```

Each case calls its module as a function. Edit that line for modules that return a table.

## A bench

```lua
--!strict
local Bench = require("../Bench")
local Base64 = Bench.Import(game:GetService("ReplicatedStorage").Base64)

local Suite = Bench.Suite("Base64", function(Size: number): buffer
	return buffer.create(Size) -- every case is called with this
end)
Suite:Sizes({ 100, 1_000, 100_000 })
Suite:Label(function(Size: number): string
	return `{Size} B`
end)

local Encode = Suite:Span("encode")
local Decode = Suite:Span("decode")

local RoundTrip = Suite:Case("round trip", function(Input: buffer)
	local Mark = Encode:Start()
	local Encoded = Base64.Encode(Input)
	Encode:Stop(Mark)

	Mark = Decode:Start()
	local Decoded = Base64.Decode(Encoded)
	Decode:Stop(Mark)
	return Decoded -- checked against the baseline's output
end):Baseline()

local EncodeOnly = Suite:Case("encode only", function(Input: buffer)
	return Base64.Encode(Input)
end)

Suite:Metric("MB/s", function(Run, Case)
	return Run.Size / Run:Of(Case).Median * 1e3
end)

Suite:Rule("encoding alone is faster", function(Run)
	local Comparison = Run:Compare(EncodeOnly, RoundTrip)
	return Comparison.Ratio < 1, `ratio {Comparison.Ratio}`
end)

return Suite
```

Comparing libraries? Put one adapter module per library inside the bench:

```lua
for _, Library in Bench.Modules(script) do
	Suite:Case(Library.Name, Library.Value.Encode)
end
```

## The panel

| | |
|---|---|
| **Plot** | Each case's timing spread. Hover for the cases in that time bin. |
| **Bars** | One per case, as long as its median. The badge compares it with the baseline: `+17.4%`, `2.80×`, `−25.0%`, `tie`. |
| **Picking** | Click a bar to show only that case in the plot. Shift-click to add or remove more. |
| **Grid** | When the curves would still fill half the plot from 0, the plot and bars share one time scale and one set of grid lines. Otherwise the plot zooms to its samples. |
| **Flame graph** | The spans under each bar. Hover a span for its time, share and calls. |
| **Handle** | Drag to trade plot height for bar room. Double-click to reset. Remembered. |
| **Sizes** | One button per input size. |
| **Rounds** | Samples per case. A run over 20 s asks first. |
| **Run strip** | One column per saved run, as tall as its baseline's median. Click to view, hover for details. |
| **Noisy runs** | When the baseline's two timings per round differ by over 5%, the run is marked `noisy ±x%` and smaller differences count as ties. |
| **Errors** | A failed or rejected run shows why in red. Click it to open the bench at the failing line. |
| **Bench list** | Grouped by folder and collapsible, with a filter. Updates as benches are added, renamed, moved or deleted. |
| **`.disabled`** | A bench, folder or adapter module whose name ends in it is skipped. |

Runs are saved per place.

## API

### Suite

| Call | |
|---|---|
| `Bench.Suite(Name, Input)` | `Input(Size)` builds what every case is called with. |
| `Suite:Sizes({ ... })` | Input sizes. Each gets its own results. |
| `Suite:Label(Describe)` | How a size is shown, such as `50 KB`. |
| `Suite:Fresh()` | Calls `Input` before every call, outside the timing, for cases that change their input. |
| `Suite:Case(Name, Run)` | Chain `:Baseline()` or `:Skip()`. |
| `Suite:Span(Name)` | Wrap part of a case in `Span:Start()` and `Span:Stop(Mark)`. |
| `Suite:Metric(Name, Compute)` | `Compute(Run, Case)` returns a number for the case's hover card. |
| `Suite:Rule(Name, Check)` | `Check(Run)` returns whether the run passes, and a message. A failing rule rejects the run. |
| `Suite:BeforeAll(Hook)` / `AfterAll(Hook)` | Once around the run. `AfterAll` also runs on failure or cancel. |
| `Suite:BeforeEach(Hook)` / `AfterEach(Hook)` | Around every batch of a case's calls, outside the timing. |

### Run

What `Rule` and `Metric` receive. Times are nanoseconds per call.

| | |
|---|---|
| `Run.Size` | The input size. |
| `Run.Cases` | The cases that ran. |
| `Run.Previous` | The same size from the run before, if any. |
| `Run:Of(Case)` | `Min`, `Median`, `Mean`, `P90`, `Low`, `High`, `Spread`, `Samples`. |
| `Run:Compare(First, Second)` | Round-by-round `Ratio`, its `Low` and `High` bounds, and `Significant`. |
| `Run:Span(Case, Span)` | The span's `Time`, `Count` and `Share` of the case. |

### Imports

Studio caches a module the first time it is required. Every run uses fresh copies:

```lua
local Library = Bench.Import(ReplicatedStorage.Library) -- a fresh copy of a module outside the bench
local Adapters = Bench.Modules(script) -- every child ModuleScript as { Name, Value }, in name order
```

Spans are recorded in a separate pass. While timing, a span costs a call and a branch.
