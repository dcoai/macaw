defmodule Macaw.ContainersTest do
  # Containers in the core (spec/05 §5.1–§5.5): panes as surfaces with their own state,
  # rendered lazily and computed eagerly, opened as a step, nested to depth 3.
  use ExUnit.Case, async: true

  alias Macaw.{Container, Page, Registry, State, Surface}
  alias Macaw.Data.{Event, Schema}
  alias Macaw.Surface.Cell
  alias Macaw.Test.Rows

  @registry Registry.new!([
              Macaw.Builtin,
              Macaw.Test.TemplatePackage,
              Macaw.Test.ContainerPackage
            ])
  @now ~U[2026-11-18 12:00:00Z]

  @schema Schema.new!(%{"host" => %{type: :category, identity: true}, "n" => %{type: :number}})

  defp sources(notify \\ nil) do
    %{
      "services" =>
        {%Rows{
           schema: @schema,
           rows: [%{"host" => "api", "n" => 1}],
           notify: notify,
           name: "services"
         }, nil},
      "logs" =>
        {%Rows{
           schema: @schema,
           rows: [%{"host" => "db", "n" => 2}],
           notify: notify,
           name: "logs"
         }, nil}
    }
  end

  @panes [
    %{name: "overview", label: "Overview", surface: "service_overview"},
    %{name: "logs", label: "Logs", surface: "service_logs"}
  ]

  defp home(panes \\ @panes, opts \\ []) do
    Surface.build!("home",
      cells: [
        {"macaw.tabs", [name: "views", panes: panes, settings: %{"label" => "Service"}] ++ opts}
      ]
    )
  end

  defp surfaces(extra \\ %{}) do
    Map.merge(
      %{
        "home" => home(),
        "service_overview" =>
          Surface.build!("service_overview",
            cells: [{"macaw.table", source: "services", settings: %{"caption" => "Services"}}]
          ),
        "service_logs" =>
          Surface.build!("service_logs",
            cells: [
              {"macaw.table",
               source: "logs",
               settings: %{"caption" => "Log lines"},
               actions: [%{on: "select", navigate: "home"}]}
            ]
          )
      },
      extra
    )
  end

  defp page(main \\ ["home"], template \\ ["site"]) do
    {:ok, page} =
      Page.new(
        name: "home",
        path: "/",
        title: "Home",
        h1: "Home",
        template: template,
        regions: %{"main" => main}
      )

    page
  end

  defp validate(page \\ page(), surfaces \\ surfaces()),
    do: Page.validate(page, @registry, surfaces: surfaces, sources: sources())

  defp entry(v, name), do: Enum.find(Page.surfaces(v), &(&1.surface == name))

  defp open_event(value) do
    {:ok, event} =
      Event.new(
        name: "open",
        instance: "home-views",
        value: %{"open" => value},
        initiator: :visitor,
        time: @now
      )

    event
  end

  @env [now: @now, ceiling: 100]

  describe "panes" do
    @tag verifies: "containers-panes"
    test "a cell's panes build, round-trip and take :container" do
      surface = home()
      cell = surface.cells["views"]

      assert cell.panes == [
               %{name: "overview", label: "Overview", surface: "service_overview"},
               %{name: "logs", label: "Logs", surface: "service_logs"}
             ]

      assert {:ok, %Cell{panes: panes}} =
               Cell.new(
                 component: "macaw.tabs",
                 panes: [
                   [name: :overview, label: "Overview", surface: :service_overview],
                   %{name: "logs", label: "Logs", surface: "service_logs"}
                 ]
               )

      assert panes == cell.panes

      assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
      assert {:ok, json} = Surface.to_json(surface)
      assert json =~ ~s("panes":[)
      assert Surface.from_json(json) == {:ok, surface}

      plain = Surface.build!("plain", cells: [{"macaw.table", source: "services"}])
      refute Map.has_key?(Surface.node(plain).cells["table_services"], :panes)

      assert {:ok, v} = Surface.validate(surface, @registry, sources())
      assert %{kind: :container, panes: [%{name: "overview"}, %{name: "logs"}]} = v.cells["views"]
    end

    @tag verifies: "containers-panes"
    test "bad panes are faults at their paths, all at once, and at validation" do
      assert Cell.new(component: "macaw.tabs", panes: []) ==
               {:error, [{[:panes], {:type, {:list, :map}}}]}

      assert {:error, faults} =
               Cell.new(
                 component: "macaw.tabs",
                 panes: [
                   1,
                   %{name: "a", label: "A", surface: "s", extra: 1},
                   %{label: "", surface: "Bad Name"},
                   %{name: "a", label: "A", surface: "s"},
                   %{name: "a", label: "B", surface: "t"}
                 ]
               )

      assert faults == [
               {[:panes, 0], {:type, :map}},
               {[:panes, 1, :extra], :unknown_key},
               {[:panes, 2, :label], {:type, :string}},
               {[:panes, 2, :name], :required},
               {[:panes, 2, :surface], {:type, :name}},
               {[:panes, 4, :name], {:duplicate, "a"}}
             ]

      bare = Surface.build!("bare", cells: [{"macaw.tabs", name: "t", kind: :container}])

      assert {:error, [{[:cells, "t", :panes], :required}]} =
               Surface.validate(bare, @registry, %{})

      other =
        Surface.build!("other",
          cells: [{"test.note", name: "n", kind: :content, panes: @panes}]
        )

      assert {:error, [{[:cells, "n", :panes], {:panes_kind, :content}}]} =
               Surface.validate(other, @registry, %{})

      one = Surface.build!("one", cells: [{"test.pair", name: "p", panes: Enum.take(@panes, 1)}])

      assert {:error, [{[:cells, "p", :panes], {:pane_count, 2, 2}}]} =
               Surface.validate(one, @registry, %{})

      assert {:ok, _v} =
               Surface.validate(
                 Surface.build!("two", cells: [{"test.pair", name: "p", panes: @panes}]),
                 @registry,
                 %{}
               )
    end
  end

  describe "the page" do
    @tag verifies: "containers-page"
    test "the page validates each pane and lists every surface in page order" do
      assert {:ok, v} = validate()

      assert [
               %{surface: "home", at: [:regions, "main", 0], depth: 1, container: nil},
               %{
                 surface: "service_overview",
                 at: [:regions, "main", 0, :cells, "views", :panes, 0],
                 depth: 2,
                 container: %{surface: "home", cell: "views", pane: "overview"}
               },
               %{
                 surface: "service_logs",
                 at: [:regions, "main", 0, :cells, "views", :panes, 1],
                 depth: 2,
                 container: %{surface: "home", cell: "views", pane: "logs"}
               }
             ] = Page.surfaces(v)

      assert v.surfaces == Page.surfaces(v)
      assert Map.keys(v.regions) == ["main"]
      assert [%Surface.Validated{surface: %{name: "home"}}] = v.regions["main"]

      # A pane's cell naming no kind takes :content.
      assert entry(v, "service_logs").validated.cells["table_logs"].kind == :content
      # The plan and the navigations read the panes.
      assert :select in v.plan.observes
      assert [%{navigate: "home"}] = v.navigations["service_logs-table_logs"]
    end

    @tag verifies: "containers-page"
    test "a pane's faults are at its path, and an unknown or held surface is a fault" do
      bad =
        surfaces(%{
          "service_logs" =>
            Surface.build!("service_logs",
              cells: [
                {"macaw.table", source: "nowhere", actions: [%{on: "select", navigate: "away"}]}
              ]
            )
        })

      at = [:regions, "main", 0, :cells, "views", :panes, 1]
      assert {:error, faults} = validate(page(), bad)
      assert {at ++ [:cells, "table_nowhere", :source], {:unknown_source, "nowhere"}} in faults

      unknown = surfaces(%{"home" => home([%{name: "x", label: "X", surface: "nowhere"}])})

      assert {:error,
              [
                {[:regions, "main", 0, :cells, "views", :panes, 0, :surface],
                 {:unknown_surface, "nowhere"}}
              ]} =
               validate(page(), unknown)

      assert {:error, [{[:regions, "main", 1, :surface], {:duplicate, "service_overview"}}]} =
               validate(page(["home", "service_overview"]))

      twice =
        surfaces(%{
          "home" =>
            home([
              %{name: "a", label: "A", surface: "service_overview"},
              %{name: "b", label: "B", surface: "service_overview"}
            ])
        })

      assert {:error,
              [
                {[:regions, "main", 0, :cells, "views", :panes, 1, :surface],
                 {:duplicate, "service_overview"}}
              ]} =
               validate(page(), twice)

      # The container's place allows content and containers, so a pane's navigation is
      # refused there.
      nav =
        surfaces(%{
          "service_overview" =>
            Surface.build!("service_overview",
              cells: [{"test.note", name: "n", kind: :navigation}]
            )
        })

      assert {:error, [{path, {:kind_not_allowed, :navigation, [:content, :container]}}]} =
               validate(page(["home"], ["panels"]), nav)

      assert path == [:regions, "main", 0, :cells, "views", :panes, 0, :cells, "n", :kind]
    end
  end

  @tag verifies: "containers-own-state"
  test "each pane is a surface with its own state" do
    {:ok, v} = validate()
    states = Map.new(Page.surfaces(v), &{&1.surface, elem(State.new(&1.validated), 1)})

    assert states["service_overview"].surface == "service_overview"
    assert {:ok, ""} = State.get(states["service_overview"], "table_services.sort")

    {:ok, sort} =
      Event.new(
        name: "sort",
        instance: "service_overview-table_services",
        value: %{"sort" => "n", "order" => "desc"},
        initiator: :visitor,
        time: @now
      )

    assert {:ok, sorted, changed} = State.apply(states["service_overview"], sort)
    assert changed == ["table_services.order", "table_services.sort"]
    assert {:ok, "n"} = State.get(sorted, "table_services.sort")

    # The other pane's table, of the same name on its own surface, keeps its own.
    assert {:ok, ""} = State.get(states["service_logs"], "table_logs.sort")
    assert State.apply(states["service_logs"], sort) |> elem(0) == :error
  end

  describe "rendering lazily" do
    @tag verifies: "containers-lazy"
    test "shown/3 answers the open pane, and every pane in print and neutral" do
      {:ok, v} = validate()
      home = entry(v, "home").validated

      assert Container.shown(home, "views", []) == {:ok, ["overview"]}
      {:ok, state} = State.new(home)
      {:ok, logs, _changed} = State.apply(state, open_event("logs"))
      assert Container.shown(home, "views", state: logs) == {:ok, ["logs"]}
      {:ok, nowhere, _changed} = State.apply(state, open_event("nowhere"))
      assert Container.shown(home, "views", state: nowhere) == {:ok, ["overview"]}

      for mode <- [:print, :neutral],
          do: assert(Container.shown(home, "views", mode: mode) == {:ok, ["overview", "logs"]})

      assert Container.shown(home, "nope", []) == {:error, [{[:cell], {:unknown_cell, "nope"}}]}

      assert {:error, faults} = Container.shown(home, "views", mode: :loud, state: 1, extra: 1)

      assert faults == [
               {[:extra], :unknown_key},
               {[:mode], {:enum, [:live, :socketless, :neutral, :print]}},
               {[:state], {:type, :state}}
             ]

      assert Container.shown(home, "views", :nope) == {:error, [{[], {:type, :keyword}}]}

      overview = entry(v, "service_overview").validated

      assert Container.shown(overview, "table_services", []) ==
               {:error, [{[:cell], {:not_a_container, "table_services"}}]}
    end

    @tag verifies: "containers-lazy"
    test "cells/3 hands a shown pane's markup and nil for the rest" do
      {:ok, v} = validate()
      home = entry(v, "home").validated
      fetched = Surface.fetch(home, @env)
      env = @env ++ [panes: %{"views" => %{"overview" => {:safe, "<p>O</p>"}}}]
      assert {:ok, [cell]} = Surface.cells(home, fetched, env)

      assert [
               %{
                 "name" => "overview",
                 "label" => "Overview",
                 "open" => true,
                 "html" => {:safe, "<p>O</p>"}
               },
               %{"name" => "logs", "label" => "Logs", "open" => false, "html" => nil}
             ] = cell.assigns.settings["panes"]

      html = home |> Surface.render(fetched, env) |> Phoenix.HTML.safe_to_string()
      assert html =~ "<p>O</p>"
      assert html =~ ~s(id="home-views-panel-logs")
      assert html =~ ~r/id="home-views-panel-logs"[^>]* hidden>/

      # Not handed, a shown pane is empty.
      assert {:ok, [cell]} = Surface.cells(home, fetched, @env)
      assert [%{"html" => {:safe, ""}}, %{"html" => nil}] = cell.assigns.settings["panes"]

      for {panes, fault} <- [
            {"x", {[:panes], {:type, :map}}},
            {%{"views" => 1}, {[:panes, "views"], {:type, :map}}},
            {%{"nope" => %{}}, {[:panes, "nope"], {:not_a_container, "nope"}}},
            {%{"views" => %{"x" => {:safe, ""}}}, {[:panes, "views", "x"], {:unknown_pane, "x"}}},
            {%{"views" => %{"overview" => "<p>"}},
             {[:panes, "views", "overview"], {:type, :safe}}}
          ],
          do: assert(Surface.cells(home, fetched, @env ++ [panes: panes]) == {:error, [fault]})
    end

    @tag verifies: "containers-lazy"
    test "Container.render/3 fetches and renders only the shown panes, while every pane computes" do
      {:ok, v} = validate()
      env = Keyword.merge(@env, sources: sources(self()))

      assert {:ok, html} = Container.render(v, "home", env)
      html = Phoenix.HTML.safe_to_string(html)

      assert_received {:fetched, "services", _budget, _params}
      refute_received {:fetched, "logs", _budget, _params}
      assert html =~ "Services"
      refute html =~ "Log lines"
      assert html =~ ~s(<div class="mw-surface" id="service_overview">)
      # Every pane is a surface of the page all the same, shown or not.
      assert Enum.map(Page.surfaces(v), & &1.surface) == [
               "home",
               "service_overview",
               "service_logs"
             ]

      for mode <- [:print, :neutral] do
        {:ok, all} = Container.render(v, "home", env ++ [mode: mode])
        assert Phoenix.HTML.safe_to_string(all) =~ "Log lines"
      end

      assert Container.render(v, "nowhere", env) ==
               {:error, [{[:name], {:unknown_surface, "nowhere"}}]}

      assert Container.render(v, "home", env ++ [states: 1]) ==
               {:error, [{[:states], {:type, :map}}]}

      {:ok, other} = State.new(entry(v, "service_logs").validated)

      assert Container.render(v, "home", env ++ [states: %{"home" => other}]) ==
               {:error, [{[:states, "home"], {:surface_mismatch, "service_logs"}}]}

      assert Container.render(v, "home", sources: sources(), now: @now) ==
               {:error, [{[:surfaces, "home", :ceiling], :required}]}

      assert Container.render(v, "home", :nope) == {:error, [{[], {:type, :keyword}}]}
    end
  end

  @tag verifies: "containers-open-step"
  test "opening a pane is a view change, never a navigation" do
    {:ok, v} = validate()
    home = entry(v, "home").validated
    {:ok, state} = State.new(home)
    event = open_event("logs")

    assert {:ok, opened, ["views.open"]} = State.apply(state, event)
    assert %{render: ["views"]} = State.affected(opened, ["views.open"])
    assert Page.steps(v, event) == {:ok, []}

    assert {:ok, html} =
             Container.render(
               v,
               "home",
               @env ++ [sources: sources(), states: %{"home" => opened}]
             )

    html = Phoenix.HTML.safe_to_string(html)
    assert html =~ "Log lines"
    refute html =~ "Services"

    links = [to: &("/?" <> Plug.Conn.Query.encode(&1))]
    {:ok, linked} = Container.render(v, "home", @env ++ [sources: sources(), links: links])
    linked = Phoenix.HTML.safe_to_string(linked)

    assert linked =~
             ~r/<a href="\/\?[^"]*" role="tab" class="mw-tabs-tab" id="home-views-tab-logs"/

    refute linked =~ "phx-click"
  end

  @tag verifies: "containers-nesting"
  test "nesting is only through containers, to depth 3, with no cycle" do
    nest = fn name, inner ->
      Surface.build!(name,
        cells: [{"macaw.tabs", name: "t", panes: [%{name: "p", label: "P", surface: inner}]}]
      )
    end

    leaf = Surface.build!("s4", cells: [{"test.note", name: "n"}])

    deep = %{
      "s1" => nest.("s1", "s2"),
      "s2" => nest.("s2", "s3"),
      "s3" => nest.("s3", "s4"),
      "s4" => leaf
    }

    at = [
      :regions,
      "main",
      0,
      :cells,
      "t",
      :panes,
      0,
      :cells,
      "t",
      :panes,
      0,
      :cells,
      "t",
      :panes,
      0
    ]

    assert Page.validate(page(["s1"]), @registry, surfaces: deep, sources: %{}) ==
             {:error, [{at ++ [:surface], {:too_deep, 4, 3}}]}

    three = %{deep | "s3" => Surface.build!("s3", cells: [{"test.note", name: "n"}])}
    assert {:ok, v} = Page.validate(page(["s1"]), @registry, surfaces: three, sources: %{})

    assert Enum.map(Page.surfaces(v), &{&1.surface, &1.depth}) == [
             {"s1", 1},
             {"s2", 2},
             {"s3", 3}
           ]

    assert Container.max_depth() == 3

    cycle = %{"s1" => nest.("s1", "s2"), "s2" => nest.("s2", "s1")}

    assert Page.validate(page(["s1"]), @registry, surfaces: cycle, sources: %{}) ==
             {:error,
              [
                {[:regions, "main", 0, :cells, "t", :panes, 0, :cells, "t", :panes, 0, :surface],
                 {:cycle, ["s1", "s2", "s1"]}}
              ]}

    assert Cell.new(component: "x", surface: "s1") == {:error, [{[:surface], :unknown_key}]}
  end

  # A page whose closed pane exports its level, a region surface mirroring it and the
  # container's open view, and the pane's own mirror of what home doesn't export.
  defp exporting(watcher_state, logs_state \\ %{}) do
    logs =
      Surface.build!("service_logs",
        state:
          Map.merge(
            %{
              "level" => %{type: :category, values: ["info", "error"], initial: "info"},
              "secret" => %{type: :text, initial: "s"}
            },
            logs_state
          ),
        exports: %{"level" => "level"},
        cells: [{"test.note", name: "n"}]
      )

    watcher = Surface.build!("watcher", state: watcher_state, cells: [{"test.note", name: "n"}])

    all =
      surfaces(%{
        "home" => home(@panes, exports: %{"view" => "open"}),
        "service_logs" => logs,
        "watcher" => watcher
      })

    Page.validate(page(["home", "watcher"]), @registry, surfaces: all, sources: sources())
  end

  @tag verifies: "containers-lazy"
  test "a closed pane's export reaches a mirror through the page's pulse, unrendered" do
    mirrors = %{
      "level" => %{
        type: :category,
        values: ["info", "error"],
        from: {:export, "service_logs", "level"}
      },
      "view" => %{type: :text, from: {:export, "home", "view"}}
    }

    assert {:ok, v} = exporting(mirrors)
    assert {:export, "service_logs", "level"} in v.graph.order
    assert {:state, "service_logs", "level"} in v.graph.order

    states = Map.new(Page.surfaces(v), &{&1.surface, elem(State.new(&1.validated), 1)})
    assert Map.keys(states) == ["home", "service_logs", "service_overview", "watcher"]
    assert {:ok, pulse} = Macaw.Page.Pulse.new(v, states)

    # The logs pane is closed: home's tabs show the overview, yet its export computed.
    assert {:ok, ["overview"]} = Container.shown(entry(v, "home").validated, "views", [])
    assert {:ok, "info"} = State.get(Macaw.Page.Pulse.states(pulse)["watcher"], "level")

    {:ok, pulse, _changed, []} =
      Macaw.Page.Pulse.put(pulse, "service_logs", %{"level" => "error"}, 0)

    {pulse, changed} = Macaw.Page.Pulse.run(pulse, Macaw.Page.Pulse.due(pulse))
    assert changed.states["watcher"] == ["level"]
    assert {:ok, "error"} = State.get(Macaw.Page.Pulse.states(pulse)["watcher"], "level")

    # Opening a pane is a step another surface can read, through the container's export.
    {:ok, pulse, _changed} = Macaw.Page.Pulse.apply(pulse, "home", open_event("logs"), 0)
    {pulse, _changed} = Macaw.Page.Pulse.run(pulse, Macaw.Page.Pulse.due(pulse))
    assert {:ok, "logs"} = State.get(Macaw.Page.Pulse.states(pulse)["watcher"], "view")
  end

  @tag verifies: "containers-exports"
  test "a pane's internal state is not exported, and a pane's mirror is judged at its own path" do
    assert {:error,
            [
              {[:regions, "main", 1, :state, "x", :from],
               {:not_exported, "service_logs", "secret"}}
            ]} =
             exporting(%{"x" => %{type: :text, from: {:export, "service_logs", "secret"}}})

    pane_mirror = %{"m" => %{type: :text, from: {:export, "home", "nothing"}}}

    assert {:error, [{path, {:unknown_export, "home", "nothing"}}]} = exporting(%{}, pane_mirror)
    assert path == [:regions, "main", 0, :cells, "views", :panes, 1, :state, "m", :from]
  end

  @tag verifies: "containers-exports"
  test "a container's open is its cell's state, and each pane is a page surface by its name" do
    {:ok, v} = validate()
    home = entry(v, "home").validated

    assert %{type: :text, scope: :surface} = home.state["views.open"]
    assert home.cells["views"].bound == %{"open" => "views.open"}

    assert %{surface: "service_logs", validated: %{surface: %{name: "service_logs"}}} =
             entry(v, "service_logs")
  end
end
