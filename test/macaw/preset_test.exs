defmodule Macaw.PresetTest do
  # Presets and referenced settings (spec/07 §1): a cell's settings inline, or a preset
  # plus local overrides, one fragment stack, validated and explained the same way.
  use ExUnit.Case, async: true

  alias Macaw.{Preset, Registry, Surface}
  alias Macaw.Test.{BadPresetPackage, PresetPackage}

  @sources %{"services" => {%Macaw.Test.Rows{}, nil}}

  defp registry, do: Registry.new!([Macaw.Builtin, PresetPackage])

  defp validated(cell) do
    surface =
      Surface.build!("status",
        cells: [{"macaw.table", [name: "services", source: "services"] ++ cell}]
      )

    Surface.validate(surface, registry(), @sources)
  end

  @tag verifies: "preset-new"
  test "a preset builds from its keys, every fault at once, and a package's presets reach the registry" do
    assert {:ok, %Preset{name: "dense_table", component: "macaw.table"} = preset} =
             Preset.new(name: :dense_table, component: :"macaw.table", settings: %{caption: "S"})

    assert preset.settings == %{"caption" => "S"} and preset.doc == nil
    assert {:ok, %Preset{name: "ops.wide"}} = Preset.new(%{name: "ops.wide", component: "c"})

    assert Preset.new(name: "Bad Name", settings: [], doc: 7, shade: "red") ==
             {:error,
              [
                {[:component], :required},
                {[:doc], {:type, :string}},
                {[:name], {:type, :name}},
                {[:settings], {:type, :map}},
                {[:shade], :unknown_key}
              ]}

    assert Preset.new(name: "p", component: "c", settings: %{"" => 1}) ==
             {:error, [{[:settings, ""], {:type, :name}}]}

    assert Preset.new("dense_table") == {:error, [{[], {:type, :map}}]}
    assert Preset.new([:dense_table]) == {:error, [{[], {:type, :map}}]}

    registry = registry()

    assert {:ok, %Preset{doc: "the services table, newest first"}} =
             Registry.preset(registry, :dense_table)

    assert Registry.preset(registry, "nowhere") == :error
    assert Registry.preset(registry, 7) == :error
    assert Enum.map(Registry.presets(registry), &elem(&1, 0)) == ["big_stat", "dense_table"]
    assert Registry.presets(Registry.new!([Macaw.Builtin])) == []

    # A preset that doesn't build, a name two presets share and a preset of a component no
    # package provides fail the boot, every fault at once.
    assert {:error, faults} = Registry.new([Macaw.Builtin, BadPresetPackage])

    assert {[], {:duplicate_preset, "dense_table", same}} =
             List.keyfind(faults, [], 0)

    assert Enum.sort(same) == [
             {Macaw.Test.DenseTable, BadPresetPackage},
             {Macaw.Test.DenseTableAgain, BadPresetPackage}
           ]

    assert {[BadPresetPackage, Macaw.Test.NowherePreset, :component],
            {:unknown_component, "test.nowhere"}} in faults

    assert {[BadPresetPackage, Macaw.Test.BrokenPreset, :name], {:type, :name}} in faults
    assert {[BadPresetPackage, Macaw.Test.BrokenPreset, :component], :required} in faults
    assert {[BadPresetPackage, Macaw.Test.BrokenPreset, :settings], {:type, :map}} in faults
  end

  @tag verifies: "preset-stack"
  test "a preset plus overrides validates to the inline settings, and explain names each value's layer" do
    {:ok, referenced} = validated(preset: "dense_table", settings: %{"caption" => "Ours"})
    {:ok, inline} = validated(settings: %{"caption" => "Ours", "order" => "desc"})

    cell = referenced.cells["services"]
    assert cell.settings == inline.cells["services"].settings
    assert cell.settings["caption"] == "Ours" and cell.settings["order"] == "desc"
    assert cell.declarations == inline.cells["services"].declarations
    assert cell.bound == inline.cells["services"].bound

    # Rendered, the two are one table.
    env = [now: ~U[2026-11-18 12:00:00Z], ceiling: 1000]
    assert Surface.show(referenced, env) == Surface.show(inline, env)

    assert {:ok, entries} = Surface.explain_settings(referenced, "services")
    by = Map.new(entries, &{&1.path, &1})

    assert by[["caption"]] == %{
             path: ["caption"],
             value: "Ours",
             layer: :cell,
             overrode: [:defaults, {:preset, "dense_table"}]
           }

    assert by[["order"]] == %{
             path: ["order"],
             value: "desc",
             layer: {:preset, "dense_table"},
             overrode: [:defaults]
           }

    assert by[["identity"]].layer == :defaults

    {:ok, entries} = Surface.explain_settings(inline, "services")
    assert Enum.find(entries, &(&1.path == ["order"])).layer == :cell
    assert Surface.explain_settings(inline, "nowhere") == :error

    # The stack is the cascade's: a preset alone is its settings, and with no preset the
    # cell's own.
    {:ok, preset} = Registry.preset(registry(), "dense_table")
    assert Preset.stack(preset, %{}) == preset.settings
    assert Preset.stack(nil, %{"caption" => "x"}) == %{"caption" => "x"}
  end

  @tag verifies: "preset-stack"
  test "an unknown preset, one of another component and a bad stacked setting are faults at the cell's paths" do
    assert {:error, faults} = validated(preset: "nowhere")
    assert {[:cells, "services", :preset], {:unknown_preset, "nowhere"}} in faults

    assert {:error, faults} = validated(preset: "big_stat")

    assert {[:cells, "services", :preset], {:preset_component, "big_stat", "macaw.stat"}} in faults

    # A preset's setting the component refuses is judged where an inline one is, at the
    # cell's settings path, whichever layer gave it.
    {:ok, referenced} =
      Preset.new(name: "loud", component: "macaw.table", settings: %{"order" => "up"})

    registry = %{registry() | presets: %{"loud" => referenced}}

    surface =
      Surface.build!("status",
        cells: [{"macaw.table", name: "services", source: "services", preset: "loud"}]
      )

    inline =
      Surface.build!("status",
        cells: [
          {"macaw.table", name: "services", source: "services", settings: %{"order" => "up"}}
        ]
      )

    assert {:error, from_preset} = Surface.validate(surface, registry, @sources)
    assert {:error, from_inline} = Surface.validate(inline, registry, @sources)
    assert from_preset == from_inline
    assert Enum.any?(from_preset, &match?({[:cells, "services", :settings, "order" | _], _}, &1))

    assert {:error, [{[:cells, "table", :preset], {:type, :name}}]} =
             Surface.new(
               name: "status",
               cells: [%{component: "macaw.table", preset: "Not A Name"}]
             )
  end

  @tag verifies: "preset-forms"
  test "a cell with a preset round-trips through the map and JSON forms, and one without writes no preset" do
    surface =
      Surface.build!("status",
        cells: [
          {"macaw.table",
           name: "services",
           source: "services",
           preset: :dense_table,
           settings: %{"caption" => "Ours"}}
        ]
      )

    assert surface.cells["services"].preset == "dense_table"
    map = Surface.to_map(surface)
    assert map.surface.cells["services"].preset == "dense_table"
    assert Surface.from_map(map) == {:ok, surface}
    assert {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s("preset":"dense_table")
    assert Surface.from_json(json) == {:ok, surface}

    plain =
      Surface.build!("status", cells: [{"macaw.table", name: "services", source: "services"}])

    refute Map.has_key?(Surface.to_map(plain).surface.cells["services"], :preset)
    assert {:ok, json} = Surface.to_json(plain)
    refute json =~ "preset"
  end
end
