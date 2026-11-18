defmodule Macaw.PageRequestTest do
  # A page read per request from what Page.new built (spec/06 §5, #417): its params' map,
  # its path pattern split and its values_from parsed once, a request's names read once,
  # a step's params read once, and the graph's crossing edges stored. Not async: counts of
  # calls and reductions want no other test loading code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Data.Event
  alias Macaw.Page.Graph
  alias Macaw.Test.{Calls, Rows, Work}

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])

  # A page of 10 declared params, two from data; at a path with `service` and `region` in
  # it, they are its path params, and every other is optional.
  defp page(name \\ "service", path \\ "/service/:service/at/:region") do
    in_path = for ":" <> param <- String.split(path, "/"), do: param

    params =
      %{
        "service" => %{type: :category, values_from: "services.host"},
        "region" => %{type: :category},
        "limit" => %{type: :number, default: 10},
        "order" => %{type: :category, values: ["asc", "desc"], default: "asc"},
        "host" => %{type: :category, default: nil, values_from: "hosts.name"}
      }
      |> Map.merge(for i <- 1..5, into: %{}, do: {"p#{i}", %{type: :text, default: nil}})
      |> Map.new(fn {param, attrs} ->
        if param in in_path, do: {param, attrs}, else: {param, Map.put_new(attrs, :default, nil)}
      end)

    {:ok, page} =
      Page.new(name: name, path: path, title: "S", h1: "S", template: ["site"], params: params)

    page
  end

  @tag verifies: "page-request-built"
  test "params/2, match/2 and values_from/1 read what Page.new built, never rebuilding it" do
    page = page("list", "/list")
    given = %{"limit" => "25", order: "desc"}
    pages = for i <- 1..20, do: page("p#{i}", "/p#{i}/:service/at/:region")

    {{:ok, read}, built} =
      Calls.count({Macaw.Page.Param, :parameter, 1}, fn -> Page.params(page, given) end)

    assert read["limit"] == 25 and read["order"] == "desc" and read["p1"] == nil
    assert built == 0, "params/2 built the parameters map, #{built} params"

    route = fn -> Enum.find_value(pages, &match?({:ok, _}, Page.match(&1, "/p20/api/at/eu"))) end
    {true, splits} = Calls.count({String, :split, 2}, route)
    # The request's path alone, once a page: no page's pattern is split again.
    assert splits == 20, "match/2 across 20 pages split #{splits} times"

    {from, split} = Calls.count({String, :split, 2}, fn -> Page.values_from(page) end)
    assert from == %{"service" => {"services", "host"}, "host" => {"hosts", "name"}}
    assert split == 0

    {params_work, _read} = Work.reductions(fn -> Page.params(page, given) end)
    {match_work, true} = Work.reductions(route)
    # Measured 2026-11-18: params/2 of 10 declared and 2 given 630 reductions before, 314
    # after; match/2 across 20 pages 945 and 785. The bounds are about twice them.
    assert params_work <= 650, "params/2 cost #{params_work} reductions"
    assert match_work <= 1_600, "match/2 across 20 pages cost #{match_work} reductions"
  end

  @tag verifies: "page-request-built"
  test "a step reads its target's params once, and the graph's crossing edges are stored" do
    target = page()

    surface =
      Surface.build!("overview",
        cells: [
          {"macaw.table",
           source: "services",
           actions: [
             %{
               on: "select",
               navigate: "service",
               params: %{service: {:event, :value}, region: "eu", limit: 25}
             }
           ]}
        ]
      )

    {:ok, home} =
      Page.new(
        name: "home",
        path: "/",
        title: "H",
        h1: "H",
        template: ["site"],
        regions: %{"main" => ["overview"]}
      )

    {:ok, v} =
      Page.validate(home, @registry,
        surfaces: %{"overview" => surface},
        sources: %{"services" => {%Rows{}, nil}},
        pages: %{"service" => target}
      )

    {:ok, event} =
      Event.new(
        name: "select",
        instance: "overview-table_services",
        value: "api",
        initiator: :visitor,
        time: ~U[2026-11-18 00:00:00Z]
      )

    {{:ok, [step]}, reads} =
      Calls.count({Macaw.Data.Parameter, :validate, 2}, fn -> Page.steps(v, event) end)

    assert step.href == "/service/api/at/eu?limit=25"
    assert reads == 1, "a step read its target's params #{reads} times"

    {crossing, filters} = Calls.count({Enum, :filter, 2}, fn -> Graph.crossing(v.graph) end)
    assert crossing == Enum.filter(v.graph.edges, & &1.crosses)
    assert filters == 0, "crossing/1 filtered the edges"
  end

  @tag verifies: "page-request-built"
  property "a name given as an atom reads as its string; href/2's path and query read back" do
    page = page()

    check all(
            limit <- integer(1..1000),
            order <- member_of(["asc", "desc"]),
            service <- string(:alphanumeric, min_length: 1, max_length: 8),
            text <- string(:printable, max_length: 6),
            atoms <- boolean(),
            max_runs: 100
          ) do
      given = %{"limit" => Integer.to_string(limit), "order" => order, "p1" => text}

      keyed =
        if atoms,
          do: %{limit: Integer.to_string(limit), order: order, p1: text},
          else: given

      assert Page.params(page, keyed) == Page.params(page, given)

      {:ok, values} =
        Page.params(page, Map.merge(given, %{"service" => service, "region" => "eu"}))

      {:ok, href} = Page.href(page, values)
      %URI{path: path, query: query} = URI.parse(href)
      {:ok, path_params} = Page.match(page, path)

      assert Page.params(page, Map.merge(path_params, URI.decode_query(query || ""))) ==
               {:ok, values}
    end
  end
end
