defmodule Macaw.PageNavigateTest do
  # Navigate actions validated with the page, the steps an event takes, and state that
  # reads a page param (spec/06 §5).
  use ExUnit.Case, async: true

  alias Macaw.{Page, Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])
  @now ~U[2026-11-18 00:00:00Z]
  @instance "overview-table_services"
  @agg %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  defp target(params \\ nil) do
    {:ok, page} =
      Page.new(
        name: "service",
        path: "/service/:service",
        title: "Service",
        h1: "Service",
        template: ["site"],
        regions: %{"main" => ["detail"]},
        params:
          params ||
            %{
              "service" => %{type: :category},
              "limit" => %{type: :number, values: [10, 25], default: 10}
            }
      )

    page
  end

  defp overview(actions, state \\ %{}) do
    Surface.build!("overview",
      state: state,
      cells: [{"macaw.table", source: "services", actions: actions}]
    )
  end

  defp page(params \\ %{}) do
    {:ok, page} =
      Page.new(
        name: "home",
        path: "/",
        title: "Home",
        h1: "Home",
        template: ["site"],
        regions: %{"main" => ["overview"]},
        params: params
      )

    page
  end

  defp validate(page, surface, pages \\ %{"service" => target()}) do
    Page.validate(page, @registry,
      surfaces: %{"overview" => surface},
      sources: %{"services" => {%Rows{params: @agg}, nil}},
      pages: pages
    )
  end

  @select_and_go [
    %{on: "select", set: "focus", value: {:event, :identity}},
    %{on: :select, navigate: :service, params: %{service: {:event, :identity}, limit: 25}}
  ]

  @tag verifies: "page-navigate-build"
  test "a navigate action builds with event paths and literals and round-trips through the forms" do
    surface = overview(@select_and_go, %{"focus" => %{type: :category}})

    assert [%{on: "select", set: "focus"}, navigate] = surface.cells["table_services"].actions

    assert navigate == %{
             on: "select",
             navigate: "service",
             params: %{"service" => {:event, :identity}, "limit" => 25}
           }

    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    assert {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s("navigate":"service")
    assert Surface.from_json(json) == {:ok, surface}
  end

  @tag verifies: "page-navigate-build"
  test "every bad navigate action is a fault at its path, and an undeclared event at validation" do
    assert {:error, faults} =
             Surface.build("overview",
               cells: [
                 {"macaw.table",
                  source: "services",
                  actions: [
                    %{navigate: "service"},
                    %{on: "select", navigate: "Bad Name", params: []},
                    %{
                      on: "select",
                      navigate: "service",
                      params: %{"Bad Key" => 1, "x" => {:event, :row}}
                    },
                    %{on: "select", navigate: "service", set: "focus", extra: 1}
                  ]}
               ]
             )

    at = [:cells, "table_services", :actions]
    assert {at ++ [0, :on], :required} in faults
    assert {at ++ [1, :navigate], {:type, :name}} in faults
    assert {at ++ [1, :params], {:type, :map}} in faults
    assert {at ++ [2, :params, "Bad Key"], {:type, :name}} in faults
    assert {at ++ [2, :params, "x"], {:type, :event_path}} in faults
    assert {at ++ [3, :navigate], :set_and_navigate} in faults
    assert {at ++ [3, :extra], :unknown_key} in faults

    surface = overview([%{on: "pick", navigate: "service", params: %{"service" => "api"}}])
    assert {:error, faults} = validate(page(), surface)

    assert {[:regions, "main", 0, :cells, "table_services", :actions, 0, :on],
            {:undeclared, "pick"}} in faults
  end

  @tag verifies: "page-navigate-validate"
  test "a navigate to an unknown page, an undeclared or refused param and a missing one are faults from the page" do
    surface =
      overview([
        %{on: "select", navigate: "nowhere"},
        %{on: "select", navigate: "service", params: %{"zoom" => 2, "limit" => 7}},
        %{on: "select", navigate: "service", params: %{"limit" => "many"}}
      ])

    assert {:error, faults} = validate(page(), surface)
    at = [:regions, "main", 0, :cells, "table_services", :actions]

    assert Enum.sort(faults) ==
             Enum.sort([
               {at ++ [0, :navigate], {:unknown_page, "nowhere"}},
               {at ++ [1, :params], {:missing_param, "service"}},
               {at ++ [1, :params, "limit"], {:enum, [10, 25]}},
               {at ++ [1, :params, "zoom"], {:undeclared_param, "zoom"}},
               {at ++ [2, :params], {:missing_param, "service"}},
               {at ++ [2, :params, "limit"], {:type, :number}}
             ])
  end

  @tag verifies: "page-navigate-validate"
  test "a navigate to the page itself or a page in pages: validates, and a bad pages: is a fault by key" do
    surface =
      overview(
        [
          %{on: "select", navigate: "home", params: %{"tab" => "b"}}
          | @select_and_go
        ],
        %{"focus" => %{type: :category}}
      )

    home = page(%{"tab" => %{type: :category, values: ["a", "b"], default: "a"}})
    assert {:ok, v} = validate(home, surface)
    assert Map.keys(v.targets) == ["home", "service"]

    assert {:error, [{[:pages], {:type, :map}}]} = validate(home, surface, [])

    assert validate(home, surface, %{"service" => :not_a_page, "x" => target()}) ==
             {:error, [{[:pages, "service"], {:type, :page}}, {[:pages, "x"], {:type, :page}}]}
  end

  @tag verifies: "page-steps"
  test "steps/2 answers an event's navigate actions in order, read from the event and judged by the target" do
    surface = overview(@select_and_go, %{"focus" => %{type: :category}})
    {:ok, v} = validate(page(), surface)

    event = %Event{
      initiator: :visitor,
      time: @now,
      name: "select",
      instance: @instance,
      identity: "api gateway"
    }

    assert Page.steps(v, event) ==
             {:ok,
              [
                %{
                  to: "service",
                  params: %{"service" => "api gateway", "limit" => 25},
                  href: "/service/api%20gateway?limit=25"
                }
              ]}

    # The href reads back as the step's params through the target's own readers.
    {:ok, [%{href: href, params: params}]} = Page.steps(v, event)
    %URI{path: path, query: query} = URI.parse(href)
    {:ok, path_params} = Page.match(target(), URI.decode(path) |> URI.encode())
    assert Page.params(target(), Map.merge(path_params, URI.decode_query(query))) == {:ok, params}

    # The same event's view change is the state's.
    {:ok, state} = State.new(hd(v.regions["main"]))
    assert {:ok, _state, ["focus", "selection"]} = State.apply(state, event)

    # Another event of the cell takes no step; an unknown instance is a fault.
    assert Page.steps(v, %Event{
             initiator: :visitor,
             time: @now,
             name: "sort",
             instance: @instance,
             value: %{}
           }) == {:ok, []}

    assert Page.steps(v, %{event | instance: "elsewhere-x"}) ==
             {:error, [{[:instance], {:unknown_instance, "elsewhere-x"}}]}
  end

  @tag verifies: "page-steps"
  test "a value the target refuses is a fault at the action's param, and no step is taken" do
    surface =
      overview([
        %{
          on: "select",
          navigate: "service",
          params: %{"limit" => {:event, [:row, "n"]}, "service" => {:event, :identity}}
        }
      ])

    {:ok, v} = validate(page(), surface)

    refused = %Event{
      initiator: :visitor,
      time: @now,
      name: "select",
      instance: @instance,
      identity: "api",
      row: %{"n" => 7}
    }

    assert Page.steps(v, refused) ==
             {:error, [{[:actions, 0, :params, "limit"], {:enum, [10, 25]}}]}

    # A field the event doesn't carry is not given: the target's default fills it, and a
    # required one is refused.
    assert {:ok, [%{params: %{"limit" => 10}, href: "/service/api"}]} =
             Page.steps(v, %{refused | row: nil})

    assert {:error, [{[:actions, 0, :params, "service"], :required}]} =
             Page.steps(v, %{refused | row: nil, identity: nil})
  end

  @tag verifies: "page-steps"
  test "href/2 writes path params in place and other params unlike their defaults in the query" do
    {:ok, page} =
      Page.new(
        name: "list",
        path: "/teams/:team/list",
        title: "L",
        h1: "L",
        template: ["site"],
        params: %{
          "team" => %{type: :text},
          "since" => %{type: :time, default: nil},
          "at" => %{type: :point, default: {0, 0}},
          "fill" => %{type: :color, default: nil}
        }
      )

    assert Page.href(page, %{"team" => "a/b", "since" => ~U[2026-01-01 00:00:00Z]}) ==
             {:ok, "/teams/a%2Fb/list?since=2026-01-01T00%3A00%3A00Z"}

    assert Page.href(page, %{"team" => "x", "at" => {1, 2}}) == {:ok, "/teams/x/list?at=1%2C2"}

    assert Page.href(page, %{"team" => "x", "fill" => {:color, "info"}}) ==
             {:not_found, [{["fill"], :no_text}]}

    assert Page.href(page, %{}) == {:not_found, [{["team"], :required}]}
  end

  @tag verifies: "page-param-initial"
  test "a state reads a page param: declared, round-tripped as $param, and built at the params given" do
    state = %{
      "agg" => %{type: :category, values: ["max", "mean"], initial: {:param, :agg}},
      "since" => %{type: :time, initial: {:param, "since"}}
    }

    surface =
      Surface.build!("overview",
        state: state,
        cells: [{"macaw.table", source: "services", params: %{"agg" => {:state, "agg"}}}]
      )

    assert surface.state["agg"].initial == {:param, "agg"}
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    assert {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s({"$param":"agg"})
    assert Surface.from_json(json) == {:ok, surface}

    assert State.Source.new(%{type: :text, initial: {:param, "Bad Name"}}) ==
             {:error, [{[:initial], {:type, :name}}]}

    params = %{
      "agg" => %{type: :category, values: ["max", "mean"]},
      "since" => %{type: :time, default: nil}
    }

    {:ok, v} = validate(page(params), surface)
    sv = hd(v.regions["main"])

    {:ok, read} = Page.params(page(params), %{"agg" => "max", "since" => "2026-03-01T00:00:00Z"})
    assert {:ok, at} = State.new(sv, params: read)
    assert State.get(at, "agg") == {:ok, "max"}
    assert State.get(at, "since") == {:ok, ~U[2026-03-01 00:00:00Z]}

    # A request param bound to it is fetched at the param's value.
    assert {:ok, [%{reader: {:source, "services", request}}]} =
             Surface.readers(sv,
               sources: %{"services" => {%Rows{params: @agg}, nil}},
               now: @now,
               ceiling: 100,
               state: at
             )

    assert request.params["agg"] == "max"

    assert {:error, faults} = State.new(sv, params: %{"agg" => "sum", "since" => 3})
    assert {[:state, "agg", :initial], {:not_allowed, "sum"}} in faults
    assert {[:state, "since", :initial], {:type, :time}} in faults
    assert {:error, faults} = State.new(sv)
    assert {[:state, "agg", :initial], {:missing_param, "agg"}} in faults
    assert {:error, faults} = State.new(sv, params: [])
    assert {[:params], {:type, :map}} in faults
  end

  @tag verifies: "page-param-initial"
  test "at page validation a param the page lacks, of another type or with other values is a fault" do
    surface =
      Surface.build!("overview",
        state: %{
          "a" => %{type: :category, initial: {:param, "missing"}},
          "b" => %{type: :number, initial: {:param, "text"}},
          "c" => %{type: :category, values: ["x", "y"], initial: {:param, "wide"}},
          "d" => %{type: :category, values: ["x", "y"], initial: {:param, "open"}},
          "e" => %{type: :category, values: ["x", "y"], initial: {:param, "narrow"}}
        },
        cells: [{"macaw.table", source: "services"}]
      )

    params = %{
      "text" => %{type: :text},
      "wide" => %{type: :category, values: ["x", "z"]},
      "open" => %{type: :category},
      "narrow" => %{type: :category, values: ["y"]}
    }

    assert {:error, faults} = validate(page(params), surface)
    at = [:regions, "main", 0, :state]

    assert Enum.sort(faults) == [
             {at ++ ["a", :initial], {:unknown_param, "missing"}},
             {at ++ ["b", :initial], {:param_type, "text", :text, :number}},
             {at ++ ["c", :initial], {:param_values, "wide"}},
             {at ++ ["d", :initial], {:param_values, "open"}}
           ]
  end
end
