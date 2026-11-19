defmodule Macaw.PageDescribeTest do
  # The page's data flow described as plain nodes and edges (spec/06 §1.4, #451): over
  # generated pages it is the graph's nodes, cells and edges, each with its kind, id,
  # label and rank, and a change to the page changes it by exactly what changed.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Data.{Derived, Schema}
  alias Macaw.Page.Graph
  alias Macaw.Test.Rows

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

  # A page: `n` surfaces, each with the states `a` and `b`, some of them exported, perhaps
  # a mirror of an earlier surface's export, and one or two tables over the feed, each
  # perhaps with its `service` param bound to a state; perhaps a derived source over the
  # first export and the feed, which a table of the last surface reads.
  defp page_gen do
    gen all(
          n <- integer(1..4),
          surfaces <-
            list_of(
              tuple(
                {list_of(member_of(["a", "b"]), max_length: 2), boolean(),
                 list_of(one_of([constant(nil), member_of(["a", "b", "m"])]),
                   min_length: 1,
                   max_length: 2
                 )}
              ),
              length: n
            ),
          derived? <- boolean()
        ) do
      {surfaces, derived?}
    end
  end

  defp build({specs, derived?}) do
    {surfaces, _exports} =
      specs
      |> Enum.with_index(1)
      |> Enum.map_reduce([], fn {{exported, mirror?, cells}, i}, earlier ->
        name = "s#{i}"
        mirror = if mirror? and earlier != [], do: hd(earlier)

        state =
          %{"a" => @category, "b" => @category}
          |> then(&if(mirror, do: Map.put(&1, "m", Map.put(@category, :from, mirror)), else: &1))

        cells =
          for {bound, j} <- Enum.with_index(cells) do
            bound = if bound == "m" and mirror == nil, do: nil, else: bound
            params = if bound, do: %{"service" => {:state, bound}}, else: %{}
            %{name: "t#{j}", component: "macaw.table", source: "services", params: params}
          end

        exports = Map.new(Enum.uniq(exported), &{"e" <> &1, &1})
        surface = Surface.build!(name, state: state, exports: exports, cells: cells)
        {surface, earlier ++ for({e, _} <- Enum.sort(exports), do: {:export, name, e})}
      end)

    first =
      Enum.find_value(
        surfaces,
        &(Enum.sort(Map.keys(&1.exports)) |> List.first() |> then(fn e -> e && {&1.name, e} end))
      )

    {surfaces, derived} =
      if derived? and first do
        {s, e} = first

        reader =
          Surface.build!("reader",
            cells: [%{name: "d", component: "macaw.table", source: "busy"}]
          )

        {surfaces ++ [reader],
         %{"busy" => busy([{{:source, "#{s}.#{e}"}, nil}, {"services", nil}])}}
      else
        {surfaces, %{}}
      end

    validate(surfaces, derived: derived)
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
        template: ["flat"],
        regions:
          if(tl(surfaces) == [],
            do: %{"main" => [hd(surfaces).name]},
            else: %{
              "main" => [hd(surfaces).name],
              "sidebar" => Enum.map(tl(surfaces), & &1.name)
            }
          )
      )

    Page.validate(
      page,
      @registry,
      Keyword.merge([surfaces: Map.new(surfaces, &{&1.name, &1}), sources: @sources], more)
    )
  end

  # The spec's id and label of a graph node or a cell.
  defp id({:feed, name}), do: "source:" <> name
  defp id({:derived, name}), do: "derived:" <> name
  defp id({kind, surface, name}), do: "#{kind}:#{surface}.#{name}"

  defp label({_kind, name}), do: name
  defp label({_kind, surface, name}), do: surface <> "." <> name

  defp kind({:feed, _}), do: :source
  defp kind(node), do: elem(node, 0)

  defp via(:export), do: {:export, "export"}
  defp via(:mirror), do: {:mirror, "mirror"}
  defp via(:selection), do: {:selection, "selection"}
  defp via({:input, i}), do: {:input, "input #{i}"}
  defp via({:slot, s}), do: {:slot, "slot #{s}"}
  defp via({:request, s, p}), do: {:request, "request #{s}.#{p}"}
  defp via({:param, p}), do: {:param, "param #{p}"}
  defp via({:window, s}), do: {:window, "window #{s}"}

  # What describe/1 must answer of a graph, read from its fields as the spec says.
  defp expected(graph) do
    read = MapSet.new(for e <- graph.edges, do: e.from)

    nodes =
      for node <- graph.order,
          not (match?({:state, _, n} when n in ["window", "selection"], node) and
                 not MapSet.member?(read, node)),
          do: {node, graph.ranks[node]}

    cells =
      for %{to: {:cell, _, _} = cell} <- graph.edges, uniq: true do
        {cell, 1 + Enum.max(for e <- graph.edges, e.to == cell, do: graph.ranks[e.from])}
      end

    described =
      for {node, rank} <- nodes ++ cells do
        surface = if tuple_size(node) == 3, do: elem(node, 1)
        %{id: id(node), kind: kind(node), label: label(node), surface: surface, rank: rank}
      end

    edges =
      for e <- graph.edges do
        {kind, label} = via(e.via)
        %{source: id(e.from), target: id(e.to), kind: kind, label: label}
      end

    {described, edges}
  end

  # spec: page-describe
  @tag verifies: "page-describe"
  property "describe/1 answers the graph's nodes and cells, and its edges, each with its kind and label" do
    check all(spec <- page_gen(), max_runs: 60) do
      assert {:ok, validated} = build(spec)
      graph = validated.graph
      assert {:ok, %{nodes: nodes, edges: edges}} = describe(graph)
      assert {:ok, %{nodes: ^nodes, edges: ^edges}} = describe(validated)

      {want_nodes, want_edges} = expected(graph)
      assert Enum.sort(nodes) == Enum.sort(want_nodes)
      assert edges == want_edges

      ids = Enum.map(nodes, & &1.id)

      # A surface reading only the derived source reads neither standard state.
      if Map.has_key?(validated.graph.ranks, {:derived, "busy"}) do
        refute "state:reader.window" in ids or "state:reader.selection" in ids
      end

      assert ids == Enum.uniq(ids)
      assert Enum.map(nodes, & &1.rank) == Enum.sort(Enum.map(nodes, & &1.rank))

      for e <- edges do
        assert e.source in ids and e.target in ids
        from = Enum.find(nodes, &(&1.id == e.source))
        to = Enum.find(nodes, &(&1.id == e.target))
        assert from.rank < to.rank
      end
    end
  end

  # spec: page-describe
  @tag verifies: "page-describe"
  test "describe/1 of anything but a graph is a type fault" do
    for other <- [nil, %{}, [], "graph", %{graph: nil}] do
      assert describe(other) == {:error, [{[], {:type, :graph}}]}
    end
  end

  # spec: page-describe
  @tag verifies: "page-describe"
  test "a small page describes its source, derived source, states, exports and cells" do
    health =
      Surface.build!("health",
        state: %{"filter" => @category},
        exports: %{"service" => "filter"},
        cells: [%{name: "t", component: "macaw.table", source: "services"}]
      )

    notes =
      Surface.build!("notes",
        state: %{"service" => Map.put(@category, :from, {:export, "health", "service"})},
        cells: [
          %{
            name: "n",
            component: "macaw.table",
            source: "busy",
            params: %{}
          },
          %{
            name: "m",
            component: "macaw.table",
            source: "services",
            params: %{"service" => {:state, "service"}}
          }
        ]
      )

    derived = %{"busy" => busy([{{:source, "health.service"}, nil}, {"services", nil}])}
    assert {:ok, validated} = validate([health, notes], derived: derived)
    assert {:ok, %{nodes: nodes, edges: edges}} = describe(validated)

    by_id = Map.new(nodes, &{&1.id, &1})

    assert by_id["source:services"] == %{
             id: "source:services",
             kind: :source,
             label: "services",
             surface: nil,
             rank: 0
           }

    assert %{kind: :derived, label: "busy", surface: nil, rank: 2} = by_id["derived:busy"]

    assert %{kind: :state, label: "health.filter", surface: "health"} =
             by_id["state:health.filter"]

    assert %{kind: :export, label: "health.service", rank: 1} = by_id["export:health.service"]
    assert %{kind: :state, rank: 2} = by_id["state:notes.service"]
    assert %{kind: :cell, label: "notes.n", rank: 3} = by_id["cell:notes.n"]
    assert %{kind: :cell, label: "notes.m", rank: 3} = by_id["cell:notes.m"]

    assert %{
             source: "export:health.service",
             target: "derived:busy",
             kind: :input,
             label: "input 0"
           } in edges

    assert %{source: "derived:busy", target: "cell:notes.n", kind: :slot, label: "slot rows"} in edges

    assert %{
             source: "state:notes.service",
             target: "cell:notes.m",
             kind: :request,
             label: "request rows.service"
           } in edges

    assert %{
             source: "export:health.service",
             target: "state:notes.service",
             kind: :mirror,
             label: "mirror"
           } in edges

    assert %{
             source: "state:health.filter",
             target: "export:health.service",
             kind: :export,
             label: "export"
           } in edges

    assert %{
             source: "state:notes.window",
             target: "cell:notes.m",
             kind: :window,
             label: "window rows"
           } in edges
  end

  # spec: page-describe-change
  @tag verifies: "page-describe-change"
  test "another cell bound to a state, or another export, adds exactly it and its bindings" do
    surface = fn cells, exports ->
      Surface.build!("health",
        state: %{"filter" => @category, "other" => @category},
        exports: exports,
        cells: cells
      )
    end

    table = %{name: "t", component: "macaw.table", source: "services"}

    bound = %{
      name: "u",
      component: "macaw.table",
      source: "services",
      params: %{"service" => {:state, "other"}}
    }

    {:ok, before} = validate([surface.([table], %{"service" => "filter"})])
    {:ok, celled} = validate([surface.([table, bound], %{"service" => "filter"})])
    {:ok, exported} = validate([surface.([table], %{"service" => "filter", "more" => "other"})])

    {:ok, a} = describe(before)
    {:ok, b} = describe(celled)
    {:ok, c} = describe(exported)

    per_cell =
      for setting <- ["first", "order", "sort"],
          do: %{
            id: "state:health.u." <> setting,
            kind: :state,
            label: "health.u." <> setting,
            surface: "health",
            rank: 0
          }

    assert b.nodes -- a.nodes ==
             per_cell ++
               [
                 %{
                   id: "cell:health.u",
                   kind: :cell,
                   label: "health.u",
                   surface: "health",
                   rank: 1
                 }
               ]

    assert a.nodes -- b.nodes == []

    added = b.edges -- a.edges
    assert Enum.all?(added, &(&1.target == "cell:health.u"))

    assert Enum.sort(for e <- added, do: {e.source, e.kind}) == [
             {"source:services", :slot},
             {"state:health.other", :request},
             {"state:health.selection", :selection},
             {"state:health.u.first", :param},
             {"state:health.u.order", :param},
             {"state:health.u.sort", :param},
             {"state:health.window", :window}
           ]

    assert a.edges -- b.edges == []

    assert c.nodes -- a.nodes == [
             %{
               id: "export:health.more",
               kind: :export,
               label: "health.more",
               surface: "health",
               rank: 1
             }
           ]

    assert a.nodes -- c.nodes == []

    assert c.edges -- a.edges == [
             %{
               source: "state:health.other",
               target: "export:health.more",
               kind: :export,
               label: "export"
             }
           ]

    assert a.edges -- c.edges == []
  end
end
