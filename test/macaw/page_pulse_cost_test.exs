defmodule Macaw.PagePulseCostTest do
  # What a page pulse's bookkeeping costs (spec/03 §6.3, #415): a pulse costs what it runs,
  # the same on a page of 5 exports and derived sources and one of 50, and reading the
  # derived sources' answers costs no engine read. Counted with `Macaw.Test.Work`, so not
  # async: no other test loads or purges code while it counts.
  use ExUnit.Case, async: false

  alias Macaw.{Page, Registry, State, Surface}
  alias Macaw.Data.{Delivery, Derived, Schema}
  alias Macaw.Page.Pulse
  alias Macaw.Test.{Rows, Work}

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.BoardPackage])
  @sources %{"services" => {%Rows{}, nil}}

  # A page of one surface with `n` number states, each exported, and `n` derived sources,
  # the i-th reading the i-th export.
  defp wide(n) do
    names = for i <- 1..n, do: "s#{i}"

    surface =
      Surface.build!("wide",
        state: Map.new(names, &{&1, %{type: :number}}),
        exports: Map.new(names, &{"e" <> &1, &1}),
        cells: [%{name: "t", component: "macaw.table", source: "services"}]
      )

    derived =
      Map.new(names, fn name ->
        {"d" <> name,
         Derived.new!(
           id: String.to_atom("d" <> name),
           from: [{{:source, "wide.e" <> name}, nil}],
           schema: Schema.new!(%{n: %{type: :number}}),
           elixir:
             "fn inputs -> [%{n: inputs |> Enum.flat_map(fn {_k, rows} -> rows end) |> Enum.count()}] end"
         )}
      end)

    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: ["flat"],
        regions: %{"main" => ["wide"]}
      )

    {:ok, validated} =
      Page.validate(page, @registry,
        surfaces: %{"wide" => surface},
        sources: @sources,
        derived: derived
      )

    {:ok, state} = State.new(hd(validated.regions["main"]))
    {:ok, pulse} = Pulse.new(validated, %{"wide" => state}, debounce: 0)
    pulse
  end

  # One state put, and the reductions of the pulse it makes, and that pulse's answer.
  defp one_change(pulse) do
    {:ok, pulse, ["s1"], []} = Pulse.put(pulse, "wide", %{"s1" => 7}, 0)
    Work.reductions(fn -> Pulse.run(pulse, 0) end)
  end

  @tag verifies: "dag-pulse-bookkeeping"
  test "a pulse of one changed export costs the same on 5 exports and derived sources and on 50" do
    {few, {small, changed}} = one_change(wide(5))
    {many, {large, ^changed}} = one_change(wide(50))

    assert changed.derived == ["ds1"]

    assert Pulse.last(large) == [
             {:state, "wide", "s1"},
             {:export, "wide", "es1"},
             {:derived, "ds1"}
           ]

    assert Pulse.last(small) == Pulse.last(large)
    {output, nil} = Pulse.sources(large, %{})["ds1"]
    assert Delivery.rows!(output.delivery) == [%{"n" => 1}]

    assert many <= few * 1.1 + 100,
           "a pulse of one change cost #{many} reductions on 50 exports, #{few} on 5"
  end

  @tag verifies: "dag-pulse-bookkeeping"
  test "reading 50 derived sources' answers costs a merge, no engine read" do
    pulse = wide(50)
    host = %{"services" => :kept}
    {_reads, served} = Work.reductions(fn -> Pulse.sources(pulse, host) end)
    {merge, ^served} = Work.reductions(fn -> Map.merge(host, Map.delete(served, "services")) end)
    {reads, ^served} = Work.reductions(fn -> Pulse.sources(pulse, host) end)

    assert map_size(served) == 51

    assert reads <= merge * 2 + 50,
           "sources/2 cost #{reads} reductions over 50 derived sources, a merge of them #{merge}"
  end
end
