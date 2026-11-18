defmodule Macaw.PageSharedTest do
  # Two surfaces of one page declaring one name at :page hold one value (spec/03 §2.1): the
  # page graph indexes which surfaces share a :page identity (§6.2, #416), and the page's
  # pulse puts a write on one into each of the others through it (§6.3), never a scan of
  # the page's surfaces. Not async: a count of reductions wants no other test loading code.
  use ExUnit.Case, async: false

  alias Macaw.{Page, Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.Page.{Graph, Pulse}
  alias Macaw.Test.{Rows, Work}

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])
  @sources %{"services" => {%Rows{}, nil}}
  @time ~U[2026-11-18 12:00:00Z]

  # A surface whose table's sort sets `filter`, declared at `scope`.
  defp writer(name, scope) do
    Surface.build!(name,
      state: %{"filter" => %{type: :text, scope: scope}},
      cells: [
        %{
          name: "t",
          component: "macaw.table",
          source: "services",
          actions: [%{on: "sort", set: "filter", value: {:event, [:value, "sort"]}}]
        }
      ]
    )
  end

  defp filler(i),
    do:
      Surface.build!("f#{i}", cells: [%{name: "t", component: "macaw.table", source: "services"}])

  # A page of `n` surfaces: `a`, `b` and `d` declaring `filter` at :page, `c` at
  # :surface, and fillers.
  defp page(n) do
    surfaces =
      [writer("a", :page), writer("b", :page), writer("c", :surface), writer("d", :page)] ++
        Enum.map(1..(n - 4)//1, &filler/1)

    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: ["site"],
        regions: %{"main" => Enum.map(surfaces, & &1.name)}
      )

    {:ok, validated} =
      Page.validate(page, @registry,
        surfaces: Map.new(surfaces, &{&1.name, &1}),
        sources: @sources
      )

    states =
      for %{surface: name, validated: v} <- Page.surfaces(validated), into: %{} do
        {:ok, state} = State.new(v)
        {name, state}
      end

    {:ok, pulse} = Pulse.new(validated, states, debounce: 0)
    {validated, pulse}
  end

  defp sort(surface, value) do
    {:ok, event} =
      Event.new(
        name: "sort",
        instance: surface <> "-t",
        value: %{"sort" => value},
        initiator: :visitor,
        time: @time
      )

    event
  end

  defp filter(pulse, surface), do: State.get(Map.fetch!(Pulse.states(pulse), surface), "filter")

  @tag verifies: ["dag-page-shared", "dag-graph-shared"]
  test "a write on one surface's :page state reaches exactly the surfaces that declare it" do
    {validated, pulse} = page(8)

    {:ok, pulse, ["filter"]} = Pulse.apply(pulse, "a", sort("a", "host"), 0)
    assert filter(pulse, "a") == {:ok, "host"}
    assert filter(pulse, "b") == {:ok, "host"}
    assert filter(pulse, "d") == {:ok, "host"}
    assert filter(pulse, "c") == {:ok, nil}

    # The graph holds who shares the identity: each surface's node, judged by its own
    # declaration, and the index between them.
    assert Graph.sharing(validated.graph, {:state, "a", "filter"}) ==
             [{:state, "b", "filter"}, {:state, "d", "filter"}]

    assert Graph.sharing(validated.graph, {:state, "c", "filter"}) == []

    {_pulse, changed} = Pulse.run(pulse, 0)
    assert changed.states == %{"a" => ["filter"], "b" => ["filter"], "d" => ["filter"]}

    # A :surface write of the same name is that surface's alone.
    {:ok, pulse, ["filter"]} = Pulse.apply(pulse, "c", sort("c", "v"), 0)
    assert filter(pulse, "c") == {:ok, "v"}
    assert filter(pulse, "a") == {:ok, "host"}
  end

  @tag verifies: "dag-page-shared"
  test "a :page write costs the same on a page of 5 surfaces as on one of 50" do
    {_validated, small} = page(5)
    {_validated, large} = page(50)

    {few, {:ok, small, _c}} =
      Work.reductions(fn -> Pulse.apply(small, "a", sort("a", "host"), 0) end)

    {many, {:ok, large, _c}} =
      Work.reductions(fn -> Pulse.apply(large, "a", sort("a", "host"), 0) end)

    assert filter(small, "d") == {:ok, "host"}
    assert filter(large, "d") == {:ok, "host"}

    # Measured 2026-11-18: 748 reductions on either page before, when the write reached
    # only its own surface; 1,122 on either after, reaching the two others by the index.
    assert many <= few * 1.1 + 100,
           "a :page write cost #{many} reductions on 50 surfaces, #{few} on 5"
  end
end
