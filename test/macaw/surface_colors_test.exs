defmodule Macaw.SurfaceColorsTest do
  # A surface's colors for a field's values (spec/06 §3.1, #479, #482): judged when built,
  # carried by every cell's render context, written by both forms.
  use ExUnit.Case, async: true

  import Macaw.Layers.Color, only: [sigil_RGB: 2]

  alias Macaw.{Registry, Surface}
  alias Macaw.Component.Context
  alias Macaw.Data.Schema
  alias Macaw.Layers.Fragment
  alias Macaw.Test.Rows

  @now ~U[2026-11-30 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin])
  @schema Schema.new!(%{"platform" => %{type: :category}, "v" => %{type: :number}})
  @sources %{
    "s" => {%Rows{rows: [%{"platform" => "ios", "v" => 1}], schema: @schema}, nil}
  }

  defp surface(colors) do
    Surface.build("ops", cells: [{"macaw.table", name: "t", source: "s"}], colors: colors)
  end

  @tag verifies: "surface-colors"
  test "colors build by field and value, atoms by their spelling" do
    assert {:ok, s} = surface(%{platform: %{:ios => ~RGB"#3b6fa8", "web" => {:color, "good"}}})
    assert s.colors == %{"platform" => %{"ios" => ~RGB"#3b6fa8", "web" => {:color, "good"}}}

    assert {:ok, %{colors: colors}} = surface(%{})
    assert colors == %{}
  end

  @tag verifies: "surface-colors"
  test "every bad field, value and color is a fault at its path, at once" do
    assert {:error, faults} =
             surface(%{
               "" => %{},
               "a" => :red,
               "b" => %{"x" => "#ff0000", "y" => 3, nil => {:color, "good"}}
             })

    assert Enum.sort(faults) ==
             Enum.sort([
               {[:colors, ""], {:type, :name}},
               {[:colors, "a"], {:type, :map}},
               {[:colors, "b", "x"], {:type, :color}},
               {[:colors, "b", "y"], {:type, :color}},
               {[:colors, "b", nil], {:type, :name}}
             ])

    assert surface([:red]) == {:error, [{[:colors], {:type, :map}}]}
  end

  @tag verifies: "surface-colors"
  test "every cell's render context carries the colors" do
    {:ok, s} = surface(%{"platform" => %{"ios" => {:color, "info"}}})
    {:ok, v} = Surface.validate(s, @registry, @sources)

    %Macaw.Surface.Judged{env: env, level: level} =
      Macaw.Surface.Judged.judge(v, [now: @now], [:cells])

    context = Macaw.Surface.Cells.context(v, "t", env, level)
    assert context.colors == %{"platform" => %{"ios" => {:color, "info"}}}
    assert Context.color(context, "platform", "ios") == {:ok, {:color, "info"}}
  end

  @tag verifies: "surface-colors"
  test "both forms round-trip the colors; a surface without them writes none" do
    {:ok, s} = surface(%{"platform" => %{"ios" => ~RGB"#3b6fa8", "web" => {:color, "good"}}})

    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}
    assert {:ok, json} = Surface.to_json(s)
    assert Surface.from_json(json) == {:ok, s}

    assert %{"ios" => %{"$rgb" => "#3b6fa8"}} =
             JSON.decode!(json)["surface"]["colors"]["platform"]

    {:ok, plain} = surface(%{})
    refute Map.has_key?(Surface.to_map(plain).surface, :colors)
  end

  @tag verifies: "surface-colors"
  test "a layer adds a field's colors" do
    {:ok, s} = surface(%{"platform" => %{"ios" => {:color, "info"}}})
    higher = %{surface: %{colors: %{"team" => %{"a" => {:color, "good"}}}}}

    stacked = Fragment.stack(Surface, [Surface.fragment(s), higher])
    assert {:ok, layered} = Surface.from_map(Map.put(stacked, :version, 1))
    assert Map.keys(layered.colors) |> Enum.sort() == ["platform", "team"]
  end
end
