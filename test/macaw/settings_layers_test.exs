defmodule Macaw.SettingsLayersTest do
  # A cell's settings layers built when explain_settings/2 asks (spec/07 §1.2, #418), not
  # on every validation. Not async: counts of calls and reductions want no other test
  # loading code.
  use ExUnit.Case, async: false

  alias Macaw.{Registry, Surface}
  alias Macaw.Test.{Calls, PresetPackage, Work}

  @sources %{"services" => {%Macaw.Test.Rows{}, nil}}
  @registry Registry.new!([Macaw.Builtin, PresetPackage])

  # 100 table cells, every third through the dense_table preset, every other with its own
  # caption.
  defp surface do
    cells =
      for i <- 1..100 do
        own = if rem(i, 2) == 0, do: [settings: %{"caption" => "T#{i}"}], else: []
        preset = if rem(i, 3) == 0, do: [preset: "dense_table"], else: []

        {"macaw.table",
         [name: "t#{i}", source: "services", place: %{x: rem(i, 12), y: div(i, 12), w: 1, h: 1}] ++
           own ++ preset}
      end

    Surface.build!("status", cells: cells)
  end

  @tag verifies: "preset-explain-lazy"
  test "validating 100 cells builds no settings layers, reading each component's parameters once" do
    surface = surface()
    validate = fn -> Surface.validate(surface, @registry, @sources) end

    # macaw reads a cell's parameters once; macaw_component's settings/2 and
    # declarations/2 read them for themselves.
    {{:ok, _v}, reads} = Calls.count({Macaw.Component, :parameters, 1}, validate)
    assert reads <= 4 * 100, "validating 100 cells read their parameters #{reads} times"

    {work, {:ok, _v}} = Work.reductions(validate)
    # Measured 2026-11-18: 590,485 reductions building each cell's layers and reading its
    # parameters three times, 510,883 building none and reading them once; the bound is
    # about twice it.
    assert work <= 1_020_000, "validating 100 cells cost #{work} reductions"
  end

  @tag verifies: "preset-explain-lazy"
  test "explain_settings/2 answers the layers of each cell's stack, built when asked" do
    {:ok, v} = Surface.validate(surface(), @registry, @sources)
    {:ok, parameters} = Macaw.Component.parameters(Macaw.Builtin.Table)
    defaults = for {name, %{default: default}} <- parameters, into: %{}, do: {name, default}
    {:ok, dense} = Registry.preset(@registry, "dense_table")

    for i <- 1..100 do
      own = if rem(i, 2) == 0, do: %{"caption" => "T#{i}"}, else: %{}
      preset = if rem(i, 3) == 0, do: dense
      layers = Macaw.Preset.layers(defaults, preset, own)

      assert Surface.explain_settings(v, "t#{i}") == {:ok, Macaw.Preset.explain(layers)}
    end

    assert Surface.explain_settings(v, "nowhere") == :error
  end
end
