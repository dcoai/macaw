defmodule Macaw.PageDescribeCostTest do
  # What describing a page's data flow costs (spec/06 §1.4): the graph's size, one pass
  # over its nodes and edges with the order sorted once. Counted with `Macaw.Test.Work`,
  # so not async: no other test loads or purges code while it counts.
  use ExUnit.Case, async: false

  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Page.Graph
  alias Macaw.Test.{Rows, Work}

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.BoardPackage])
  @params %{"service" => %{type: :category, default: "api"}}
  @sources %{"services" => {%Rows{params: @params}, nil}}
  @category %{type: :category, values: ["api", "db"]}

  # `Macaw.Page.Graph.describe/1`, probed first, so a run without it fails on this
  # assertion.
  defp describe(graph) do
    assert Code.ensure_loaded?(Graph) and function_exported?(Graph, :describe, 1),
           "Macaw.Page.Graph.describe/1 is not defined"

    Graph.describe(graph)
  end

  # A page of `n` surfaces, each exporting a state that the next one mirrors and binds to
  # a table's param.
  defp chain(n) do
    surfaces =
      for i <- 1..n do
        state =
          if i == 1,
            do: %{"s" => @category},
            else: %{"s" => Map.put(@category, :from, {:export, "s#{i - 1}", "e"})}

        Surface.build!("s#{i}",
          state: state,
          exports: %{"e" => "s"},
          cells: [
            %{
              name: "t",
              component: "macaw.table",
              source: "services",
              params: %{"service" => {:state, "s"}}
            }
          ]
        )
      end

    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: ["flat"],
        regions: %{"main" => ["s1"], "sidebar" => for(i <- 2..n, do: "s#{i}")}
      )

    {:ok, validated} =
      Page.validate(page, @registry,
        surfaces: Map.new(surfaces, &{&1.name, &1}),
        sources: @sources
      )

    validated.graph
  end

  # The reductions of one describe/1, per node and edge it answers.
  defp per_item(graph) do
    {_warm, _} = Work.reductions(fn -> describe(graph) end)
    {work, {:ok, described}} = Work.reductions(fn -> Graph.describe(graph) end)
    items = length(described.nodes) + length(described.edges)
    {work / items, items}
  end

  # spec: page-describe-cost
  @tag verifies: "page-describe-cost"
  test "describing a page of 50 surfaces costs per node and edge within a bound of 5 surfaces" do
    {few, small} = per_item(chain(5))
    {many, large} = per_item(chain(50))

    assert large > small * 9

    # Measured 2026-11-19: about 20 reductions per node and edge on 5 surfaces and 21 on
    # 50 (the order's sort is the n log n). describe/1 calls no native kernel.
    assert many <= few * 1.5 + 5,
           "describe/1 cost #{many} reductions per item on 50 surfaces, #{few} on 5"

    assert many <= 40, "describe/1 cost #{many} reductions per item on 50 surfaces"
  end
end
