defmodule Macaw.PageGraphTest do
  # The page DAG (spec/03 §6.1, §6.2, §6.4, §6.5): its derived sources, its nodes and
  # edges, a cycle refused in full, the edges that cross processes, and provenance.
  use ExUnit.Case, async: true

  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Data.{Derived, Schema}
  alias Macaw.Page.Graph
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.BoardPackage])

  @params %{
    "service" => %{type: :category, default: "api"},
    "area" => %{type: :category, default: "x"},
    "menu" => %{type: :text, default: "m"}
  }

  @sources %{"services" => {%Rows{params: @params}, nil}}

  defp health(more \\ []) do
    Surface.build!(
      "health",
      Keyword.merge(
        [
          state: %{
            "filter" => %{type: :category, values: ["api", "db"]},
            "note" => %{type: :text},
            "noted" => %{type: :category, from: {:export, "notes", "shown"}}
          },
          exports: %{"service" => "filter"},
          cells: [%{name: "t", component: "macaw.table", source: "services"}]
        ],
        more
      )
    )
  end

  defp notes(source \\ "services") do
    Surface.build!("notes",
      state: %{
        "service" => %{type: :category, from: {:export, "health", "service"}},
        "pagewide" => %{type: :category, scope: :page},
        "menu" => %{type: :text, scope: :session},
        "pick" => %{type: :category}
      },
      exports: %{"shown" => "pick"},
      cells: [
        %{
          name: "n",
          component: "macaw.table",
          source: source,
          params:
            if(source == "services",
              do: %{
                "service" => {:state, "service"},
                "area" => {:state, "pagewide"},
                "menu" => {:state, "menu"}
              },
              else: %{}
            )
        }
      ]
    )
  end

  defp busy(from) do
    Derived.new!(
      id: :busy,
      from: from,
      schema: Schema.new!(%{n: %{type: :number}}),
      elixir: "fn inputs -> [%{n: Enum.count(inputs)}] end"
    )
  end

  defp validate(surfaces, more \\ []) do
    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: [Keyword.get(more, :template, "flat")],
        regions: %{
          "main" => [hd(surfaces).name],
          "sidebar" => Enum.map(tl(surfaces), & &1.name)
        }
      )

    Page.validate(
      page,
      @registry,
      Keyword.merge(
        [surfaces: Map.new(surfaces, &{&1.name, &1}), sources: @sources],
        Keyword.delete(more, :template)
      )
    )
  end

  defp edge?(graph, from, to, via),
    do: Enum.any?(graph.edges, &match?(%{from: ^from, to: ^to, via: ^via}, &1))

  @tag verifies: "dag-derived"
  test "a page's derived source over exports and a feed is defined by one engine and bound by a slot" do
    derived = %{
      "busy" =>
        busy([
          {{:source, "health.service"}, nil},
          {{:source, "notes.shown"}, nil},
          {"services", nil}
        ])
    }

    assert {:ok, validated} = validate([health(), notes("busy")], derived: derived)
    graph = validated.graph
    assert %Macaw.Data.Derived.Engine{} = graph.engine
    assert {:derived, "busy"} in graph.order
    assert edge?(graph, {:export, "health", "service"}, {:derived, "busy"}, {:input, 0})
    assert edge?(graph, {:export, "notes", "shown"}, {:derived, "busy"}, {:input, 1})
    assert edge?(graph, {:feed, "services"}, {:derived, "busy"}, {:input, 2})
    assert edge?(graph, {:derived, "busy"}, {:cell, "notes", "n"}, {:slot, "rows"})
    assert graph.ranks[{:derived, "busy"}] == 2
  end

  @tag verifies: "dag-derived"
  test "every bad derived source is a fault at its path from validate/3" do
    surfaces = [health(), notes()]

    assert {:error, [{[:derived], {:type, :map}}]} = validate(surfaces, derived: [])

    assert {:error, faults} =
             validate(surfaces, derived: %{"x" => 3, "services" => busy([{"services", nil}])})

    assert {[:derived, "x"], {:type, :derived}} in faults
    assert {[:derived, "services"], {:duplicate, "services"}} in faults

    assert {:error, faults} =
             validate(surfaces,
               derived: %{
                 "inside" => busy([{{:source, "health.note"}, nil}]),
                 "lost" => busy([{"nowhere", nil}])
               }
             )

    assert {[:derived, "inside", :from, 0], {:not_exported, "health", "note"}} in faults
    assert {[:derived, "lost", :from, 0], {:unknown_input, "nowhere"}} in faults
  end

  @tag verifies: "dag-graph"
  test "the graph's nodes are the page's sources and its edges its bindings, ranked" do
    assert {:ok, validated} = validate([health(), notes()])
    graph = validated.graph

    for node <- [
          {:feed, "services"},
          {:state, "health", "filter"},
          {:state, "health", "selection"},
          {:state, "notes", "service"},
          {:export, "health", "service"},
          {:export, "notes", "shown"}
        ],
        do: assert(node in graph.order)

    cell = {:cell, "notes", "n"}
    assert edge?(graph, {:state, "health", "filter"}, {:export, "health", "service"}, :export)
    assert edge?(graph, {:export, "health", "service"}, {:state, "notes", "service"}, :mirror)
    assert edge?(graph, {:state, "notes", "service"}, cell, {:request, "rows", "service"})
    assert edge?(graph, {:feed, "services"}, cell, {:slot, "rows"})
    assert edge?(graph, {:state, "notes", "window"}, cell, {:window, "rows"})
    assert edge?(graph, {:state, "notes", "n.sort"}, cell, {:param, "sort"})

    assert graph.ranks[{:state, "health", "filter"}] == 0
    assert graph.ranks[{:export, "health", "service"}] == 1
    assert graph.ranks[{:state, "notes", "service"}] == 2
    ranks = Enum.map(graph.order, &graph.ranks[&1])
    assert ranks == Enum.sort(ranks)

    assert [%{to: {:state, "notes", "service"}, via: :mirror}] =
             Graph.readers(graph, {:export, "health", "service"})

    assert Graph.readers(graph, {:state, "health", "note"}) == []
  end

  @tag verifies: "dag-graph"
  test "a cycle of mirrors across surfaces is refused at the first mirror's from, named in full" do
    health =
      health(
        state: %{"filter" => %{type: :category, from: {:export, "notes", "summary"}}},
        exports: %{"filter" => "filter"}
      )

    notes =
      Surface.build!("notes",
        state: %{"service" => %{type: :category, from: {:export, "health", "filter"}}},
        exports: %{"summary" => "service"},
        cells: [%{name: "n", component: "macaw.table", source: "services"}]
      )

    assert {:error, [fault]} = validate([health, notes])

    assert fault ==
             {[:regions, "sidebar", 0, :state, "service", :from],
              {:cycle,
               [
                 {:export, "health", "filter"},
                 {:state, "notes", "service"},
                 {:export, "notes", "summary"},
                 {:state, "health", "filter"},
                 {:export, "health", "filter"}
               ]}}
  end

  @tag verifies: "dag-crossing"
  test "edges into and out of a template's persistent region cross, marked with their holders" do
    assert {:ok, flat} = validate([health(), notes()])
    assert {:ok, %{graph: graph}} = validate([health(), notes()], template: "board")

    sidebar = {:region, "sidebar"}
    cell = {:cell, "notes", "n"}

    crossing = for e <- Graph.crossing(graph), do: {e.from, e.to, e.crosses}

    assert {{:export, "health", "service"}, {:state, "notes", "service"}, {:page, sidebar}} in crossing

    assert {{:export, "notes", "shown"}, {:state, "health", "noted"}, {sidebar, :page}} in crossing

    assert {{:state, "notes", "pagewide"}, cell, {:page, sidebar}} in crossing
    assert {{:state, "notes", "menu"}, cell, {:visit, sidebar}} in crossing
    assert length(crossing) == 4

    for e <- graph.edges,
        e.crosses == nil,
        do: assert(graph.homes[e.from] in [nil, graph.homes[e.to]])

    assert [%{from: {:state, "notes", "menu"}, crosses: {:visit, :page}}] =
             Graph.crossing(flat.graph)
  end

  @tag verifies: "dag-provenance"
  test "provenance traces a cell back through mirrors, exports and derived inputs, sources first" do
    assert {:ok, validated} = validate([health(), notes()])
    assert {:ok, edges} = Graph.provenance(validated.graph, {:cell, "notes", "n"})

    pairs = for e <- edges, do: {e.from, e.to}
    assert {{:state, "health", "filter"}, {:export, "health", "service"}} in pairs
    assert {{:export, "health", "service"}, {:state, "notes", "service"}} in pairs
    assert {{:feed, "services"}, {:cell, "notes", "n"}} in pairs
    assert pairs == Enum.uniq(pairs)
    ranks = for e <- edges, do: validated.graph.ranks[e.from]
    assert ranks == Enum.sort(ranks)
    refute Enum.any?(pairs, &match?({{:state, "health", "note"}, _}, &1))

    derived = %{"busy" => busy([{{:source, "health.service"}, nil}, {"services", nil}])}
    assert {:ok, validated} = validate([health(), notes("busy")], derived: derived)
    assert {:ok, edges} = Graph.provenance(validated.graph, {:cell, "notes", "n"})
    pairs = for e <- edges, do: {e.from, e.to}
    assert {{:feed, "services"}, {:derived, "busy"}} in pairs
    assert {{:state, "health", "filter"}, {:export, "health", "service"}} in pairs

    assert Graph.provenance(validated.graph, {:state, "nobody", "x"}) == :error
  end
end
